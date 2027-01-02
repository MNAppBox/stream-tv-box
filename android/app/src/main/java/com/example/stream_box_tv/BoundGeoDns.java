package com.example.stream_box_tv;

import android.annotation.TargetApi;
import android.net.DnsResolver;
import android.net.Network;
import android.os.Build;
import android.os.CancellationSignal;

import java.net.InetAddress;
import java.net.UnknownHostException;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.List;
import java.util.concurrent.atomic.AtomicBoolean;
import java.util.concurrent.atomic.AtomicReference;

import okhttp3.Dns;

/** Per-call DNS, bound only to the same Network as the HTTPS socket.
 * No global resolver, alternate network, or verification bypass. */
public final class BoundGeoDns implements Dns {
    private static final long DNS_WAIT_MS = 3600;
    private final Network network;
    // Per-call observations, never store resolved IPs beyond lookup.
    private volatile long resolverWaitMs;
    private volatile int answerCount, outcome;
    public long resolverWaitMs() { return resolverWaitMs; }
    public int answerCount() { return answerCount; }
    public int outcome() { return outcome; }
    private final AtomicBoolean cancelled = new AtomicBoolean();
    private final AtomicReference<GeoDnsWait<List<InetAddress>>> active =
            new AtomicReference<>();

    public BoundGeoDns(Network network) {
        this.network = network;
    }

    public int mode() {
        return Build.VERSION.SDK_INT >= 29 ? 2 : 1;
    }

    /** True if a pending application DNS gate was released; not a
     * confirmation of platform resolver or worker termination. */
    public boolean cancel() {
        cancelled.set(true);
        GeoDnsWait<List<InetAddress>> wait = active.get();
        return wait != null && wait.cancel();
    }

    @Override public List<InetAddress> lookup(String hostname) throws UnknownHostException {
        final long started = android.os.SystemClock.elapsedRealtime();
        outcome = 0;
        answerCount = 0;
        try {
            if (cancelled.get()) throw GeoDnsWait.failure();
            List<InetAddress> addresses;
            if (Build.VERSION.SDK_INT >= 29) {
                addresses = Api29.lookup(network, hostname, cancelled, active);
            } else {
                addresses = Arrays.asList(network.getAllByName(hostname));
            }
            if (cancelled.get() || addresses.isEmpty()) throw GeoDnsWait.failure();
            answerCount = addresses.size();
            outcome = 1;
            return addresses;
        } catch (UnknownHostException failure) {
            outcome = cancelled.get() ? 3 : 2;
            throw failure;
        } finally {
            resolverWaitMs = android.os.SystemClock.elapsedRealtime() - started;
        }
    }

    @TargetApi(29)
    private static final class Api29 {
        static List<InetAddress> lookup(Network network, String hostname,
                AtomicBoolean cancelled,
                AtomicReference<GeoDnsWait<List<InetAddress>>> active)
                throws UnknownHostException {
            CancellationSignal signal = new CancellationSignal();
            GeoDnsWait<List<InetAddress>> wait = new GeoDnsWait<>(signal::cancel);
            if (!active.compareAndSet(null, wait)) throw GeoDnsWait.failure();
            try {
                if (cancelled.get()) throw GeoDnsWait.failure();
                DnsResolver.getInstance().query(network, hostname, DnsResolver.FLAG_EMPTY,
                        Runnable::run, signal, new DnsResolver.Callback<List<InetAddress>>() {
                            @Override public void onAnswer(List<InetAddress> answer, int rcode) {
                                wait.complete(rcode == 0 && !answer.isEmpty()
                                        ? new ArrayList<>(answer) : null);
                            }

                            @Override public void onError(DnsResolver.DnsException error) {
                                wait.complete(null);
                            }
                        });
                return wait.await(DNS_WAIT_MS);
            } catch (RuntimeException error) {
                throw GeoDnsWait.failure();
            } finally {
                wait.cancel();
                active.compareAndSet(wait, null);
            }
        }
    }
}

