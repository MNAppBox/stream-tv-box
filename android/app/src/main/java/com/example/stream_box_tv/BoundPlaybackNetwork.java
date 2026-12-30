package com.example.stream_box_tv;

import android.content.Context;
import android.net.ConnectivityManager;
import android.net.Network;
import android.net.NetworkCapabilities;
import android.net.LinkProperties;
import java.net.Proxy;
import java.net.InetAddress;
import java.net.UnknownHostException;
import java.util.Arrays;
import java.util.List;
import okhttp3.Interceptor;
import okhttp3.OkHttpClient;
import okhttp3.Response;

/**
 * Experimental native transport. Ordinary bindings use the validated default.
 * Explicit warm-direct bindings use one validated physical network while the
 * same validated VPN remains default. No process-wide bind or route change.
 * Android still decides whether the bound sockets can reach the destination.
 */
final class BoundPlaybackNetwork {
    static final class RouteUnavailable extends UnknownHostException {
        RouteUnavailable() { super("Bound playback route unavailable"); }
    }

    private final ConnectivityManager manager;
    private final Network network;
    private final PlaybackRouteLease<Network> lease;
    private final Network warmVpn;

    private BoundPlaybackNetwork(ConnectivityManager manager, Network network,
                                 boolean vpn, Network warmVpn) {
        this.manager = manager;
        this.network = network;
        this.warmVpn = warmVpn;
        lease = new PlaybackRouteLease<>(network, vpn);
    }

    static BoundPlaybackNetwork capture(Context context, boolean vpn) {
        try {
            ConnectivityManager manager = (ConnectivityManager)
                    context.getSystemService(Context.CONNECTIVITY_SERVICE);
            if (manager == null) return null;
            Network network = manager.getActiveNetwork();
            if (network == null) return null;
            BoundPlaybackNetwork binding = new BoundPlaybackNetwork(manager, network, vpn, null);
            return binding.current() ? binding : null;
        } catch (RuntimeException unavailable) {
            return null;
        }
    }

    private static boolean eligible(NetworkCapabilities caps, boolean vpn) {
        return caps != null
                && caps.hasCapability(NetworkCapabilities.NET_CAPABILITY_INTERNET)
                && caps.hasCapability(NetworkCapabilities.NET_CAPABILITY_VALIDATED)
                && caps.hasTransport(NetworkCapabilities.TRANSPORT_VPN) == vpn
                && caps.hasCapability(NetworkCapabilities.NET_CAPABILITY_NOT_VPN) != vpn;
    }

    // Reuse the same conservative local-network candidate selector as the
    // existing dual-route diagnostic; no synthetic map entries are trusted.
    @SuppressWarnings("deprecation")
    private static Network physical(ConnectivityManager manager) {
        if (manager.getAllNetworks().length > 16) return null;
        return DualRouteEvidence.physical(manager);
    }

    static BoundPlaybackNetwork captureWarmDirect(Context context) {
        try {
            ConnectivityManager manager = (ConnectivityManager)
                    context.getSystemService(Context.CONNECTIVITY_SERVICE);
            if (manager == null) return null;
            Network vpn = manager.getActiveNetwork();
            if (vpn == null || !eligible(manager.getNetworkCapabilities(vpn), true)) return null;
            Network direct = physical(manager);
            if (direct == null || direct.equals(vpn)) return null;
            BoundPlaybackNetwork binding =
                    new BoundPlaybackNetwork(manager, direct, false, vpn);
            return binding.current() ? binding : null;
        } catch (RuntimeException unavailable) {
            return null;
        }
    }

    boolean matches(boolean vpn, boolean warm) {
        return PlaybackRouteLease.sameLane(vpn, lease.wantsVpn(), warm, warmVpn != null)
                && current();
    }

    private boolean warmCurrent(Network active) {
        // Do not ignore a configured proxy or use an unverified proxy path.
        LinkProperties links = manager.getLinkProperties(network);
        return warmVpn.equals(active)
                && eligible(manager.getNetworkCapabilities(warmVpn), true)
                && network.equals(physical(manager))
                && links != null && links.getHttpProxy() == null
                && manager.getDefaultProxy() == null;
    }

    boolean current() {
        if (lease.isRevoked()) return false;
        try {
            Network active = manager.getActiveNetwork();
            NetworkCapabilities caps = manager.getNetworkCapabilities(network);
            if (warmVpn != null) {
                if (!warmCurrent(active)) {
                    lease.revoke();
                    return false;
                }
                // Validate the captured physical network, not the VPN default.
                active = network;
            }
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
        if (warmVpn != null) builder.proxy(Proxy.NO_PROXY);
        builder.socketFactory(network.getSocketFactory())
                .dns(this::lookup)
                // Application guard covers pooled requests. Network guard covers
                // actual exchanges, including follow-ups and redirects.
                .addInterceptor(this::guarded)
                .addNetworkInterceptor(this::guarded);
    }
}
