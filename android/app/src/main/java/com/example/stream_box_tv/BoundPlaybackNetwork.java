package com.example.stream_box_tv;

import android.content.Context;
import android.net.ConnectivityManager;
import android.net.Network;
import android.net.NetworkCapabilities;
import java.net.InetAddress;
import java.net.UnknownHostException;
import java.util.Arrays;
import java.util.List;
import okhttp3.Interceptor;
import okhttp3.OkHttpClient;
import okhttp3.Response;

/**
 * Experimental native transport. Only the already selected, validated default
 * network is eligible. No process-wide bind, route change or VPN bypass.
 */
final class BoundPlaybackNetwork {
    static final class RouteUnavailable extends UnknownHostException {
        RouteUnavailable() { super("Bound playback route unavailable"); }
    }

    private final ConnectivityManager manager;
    private final Network network;
    private final PlaybackRouteLease<Network> lease;

    private BoundPlaybackNetwork(ConnectivityManager manager, Network network, boolean vpn) {
        this.manager = manager;
        this.network = network;
        lease = new PlaybackRouteLease<>(network, vpn);
    }

    static BoundPlaybackNetwork capture(Context context, boolean vpn) {
        try {
            ConnectivityManager manager = (ConnectivityManager)
                    context.getSystemService(Context.CONNECTIVITY_SERVICE);
            if (manager == null) return null;
            Network network = manager.getActiveNetwork();
            if (network == null) return null;
            BoundPlaybackNetwork binding = new BoundPlaybackNetwork(manager, network, vpn);
            return binding.current() ? binding : null;
        } catch (RuntimeException unavailable) {
            return null;
        }
    }

    boolean matches(boolean vpn) { return lease.wantsVpn() == vpn && current(); }

    boolean current() {
        if (lease.isRevoked()) return false;
        try {
            Network active = manager.getActiveNetwork();
            NetworkCapabilities caps = manager.getNetworkCapabilities(network);
            return lease.check(active,
                    caps != null && caps.hasCapability(NetworkCapabilities.NET_CAPABILITY_INTERNET),
                    caps != null && caps.hasCapability(NetworkCapabilities.NET_CAPABILITY_VALIDATED),
                    caps != null && caps.hasTransport(NetworkCapabilities.TRANSPORT_VPN),
                    caps != null && caps.hasCapability(NetworkCapabilities.NET_CAPABILITY_NOT_VPN));
        } catch (RuntimeException unavailable) {
            lease.revoke();
            return false;
        }
    }

    boolean isRevoked() { return lease.isRevoked(); }

    void revoke() { lease.revoke(); }

    private void requireCurrent() throws RouteUnavailable {
        if (!current()) throw new RouteUnavailable();
    }

    private List<InetAddress> lookup(String host) throws UnknownHostException {
        requireCurrent();
        List<InetAddress> addresses;
        try {
            addresses = Arrays.asList(network.getAllByName(host));
        } catch (RuntimeException unavailable) {
            lease.revoke();
            throw new RouteUnavailable();
        }
        requireCurrent();
        return addresses;
    }

    private Response guarded(Interceptor.Chain chain) throws java.io.IOException {
        requireCurrent();
        Response response = chain.proceed(chain.request());
        try {
            requireCurrent();
            return response;
        } catch (RouteUnavailable unavailable) {
            response.close();
            throw unavailable;
        }
    }

    void configure(OkHttpClient.Builder builder) {
        builder.socketFactory(network.getSocketFactory())
                .dns(this::lookup)
                // Application guard covers pooled requests. Network guard covers
                // actual exchanges, including follow-ups and redirects.
                .addInterceptor(this::guarded)
                .addNetworkInterceptor(this::guarded);
    }
}
