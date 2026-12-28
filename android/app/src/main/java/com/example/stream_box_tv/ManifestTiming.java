package com.example.stream_box_tv;

import android.os.SystemClock;
import java.io.IOException;
import java.net.InetAddress;
import java.net.InetSocketAddress;
import java.net.Proxy;
import java.util.ArrayList;
import java.util.HashMap;
import java.util.List;
import java.util.Map;
import okhttp3.Call;
import okhttp3.Connection;
import okhttp3.EventListener;
import okhttp3.Handshake;
import okhttp3.Protocol;
import okhttp3.Response;

/**
 * Numeric-only timings of the first manifest HTTP call and up to four
 * additional initial manifest calls. Segments, warmups and old sessions
 * are not sampled. Stop assigning followups when media starts.
 * A derived OkHttpClient shares the existing pool and dispatcher.
 */
final class ManifestTiming extends EventListener implements EventListener.Factory {
    // All values are relative to elapsedRealtime; -1 means unavailable.
    private boolean assigned;
    private static final int MAX_FOLLOWUPS = 4;
    private final List<ManifestTiming> followups = new ArrayList<>();
    private boolean followupsSealed;
    private long started = -1, ended = -1;
    private long dnsAt = -1, connectAt = -1, tlsAt = -1, requestAt = -1, bodyAt = -1;
    private long dnsMs = -1, connectMs = -1, tlsMs = -1, headersMs = -1, bodyMs = -1;
    private int stage, result, status, reused = -1, responses;

    synchronized int responseStatus() { return status; }

    @Override public synchronized EventListener create(Call call) {
        if (!assigned) {
            assigned = true;
            return this;
        }
        if (followupsSealed || followups.size() >= MAX_FOLLOWUPS) {
            return EventListener.NONE;
        }
        ManifestTiming sample = new ManifestTiming();
        followups.add(sample);
        return sample;
    }

    private static long now() { return SystemClock.elapsedRealtime(); }

    private static long add(long total, long start, long end) {
        if (start < 0 || end < start) return total;
        return Math.max(0, total) + end - start;
    }

    @Override public synchronized void callStart(Call call) {
        started = now();
        stage = 1;
    }

    @Override public synchronized void dnsStart(Call call, String domainName) {
        dnsAt = now();
        stage = 2;
    }

    @Override public synchronized void dnsEnd(Call call, String domainName,
                                               List<InetAddress> addresses) {
        dnsMs = add(dnsMs, dnsAt, now());
        dnsAt = -1;
    }

    @Override public synchronized void connectStart(Call call, InetSocketAddress address,
                                                     Proxy proxy) {
        connectAt = now();
        tlsAt = -1;
        stage = 3;
    }

    @Override public synchronized void secureConnectStart(Call call) {
        long at = now();
        connectMs = add(connectMs, connectAt, at);
        connectAt = -1;
        tlsAt = at;
        stage = 4;
    }

    @Override public synchronized void secureConnectEnd(Call call, Handshake handshake) {
        tlsMs = add(tlsMs, tlsAt, now());
        tlsAt = -1;
    }

    @Override public synchronized void connectEnd(Call call, InetSocketAddress address,
                                                   Proxy proxy, Protocol protocol) {
        connectMs = add(connectMs, connectAt, now());
        connectAt = -1;
    }

    @Override public synchronized void connectFailed(Call call, InetSocketAddress address,
            Proxy proxy, Protocol protocol, IOException failure) {
        long at = now();
        connectMs = add(connectMs, connectAt, at);
        tlsMs = add(tlsMs, tlsAt, at);
        connectAt = tlsAt = -1;
    }

    @Override public synchronized void connectionAcquired(Call call, Connection connection) {
        if (reused < 0) reused = connectMs < 0 && tlsMs < 0 ? 1 : 0;
        stage = 5;
    }

    @Override public synchronized void requestHeadersEnd(Call call, okhttp3.Request request) {
        requestAt = now();
        status = 0;
        stage = 6;
    }

    @Override public synchronized void responseHeadersEnd(Call call, Response response) {
        headersMs = add(headersMs, requestAt, now());
        requestAt = -1;
        status = response.code();
        responses++;
        stage = 7;
    }

    @Override public synchronized void responseBodyStart(Call call) {
        bodyAt = now();
        stage = 8;
    }

    @Override public synchronized void responseBodyEnd(Call call, long byteCount) {
        bodyMs = add(bodyMs, bodyAt, now());
        bodyAt = -1;
    }

    @Override public synchronized void callEnd(Call call) {
        ended = now();
        result = 1;
    }

    @Override public synchronized void callFailed(Call call, IOException failure) {
        ended = now();
        result = 2;
    }

    synchronized void sealFollowups() {
        followupsSealed = true;
    }

    /** Keep the final snapshot through the first-frame event, then release it. */
    synchronized void clearFollowups() {
        followupsSealed = true;
        followups.clear();
    }

    synchronized void append(Map<String, Object> statusMap) {
        appendSample(statusMap);
        if (!followups.isEmpty()) {
            List<Map<String, Object>> samples = new ArrayList<>(followups.size());
            for (int i = 0; i < followups.size(); i++) {
                Map<String, Object> sample = new HashMap<>();
                followups.get(i).appendSample(sample);
                if (!sample.isEmpty()) {
                    sample.put("followupIndex", i + 1);
                    samples.add(sample);
                }
            }
            if (!samples.isEmpty()) statusMap.put("followupManifests", samples);
        }
    }

    /** Snapshot only after the actual call starts, without retaining its URL. */
    private synchronized void appendSample(Map<String, Object> statusMap) {
        if (started < 0) return;
        long at = ended >= 0 ? ended : now();
        statusMap.put("httpStage", stage);
        statusMap.put("httpResult", result);
        statusMap.put("httpElapsedMs", at - started);
        statusMap.put("httpDnsMs", dnsMs);
        statusMap.put("httpConnectMs", connectMs);
        statusMap.put("httpTlsMs", tlsMs);
        statusMap.put("httpHeadersMs", headersMs);
        statusMap.put("httpBodyMs", bodyMs);
        statusMap.put("httpReuse", reused);
        statusMap.put("httpResponses", responses);
        if (status >= 100 && status <= 599) statusMap.put("httpStatus", status);
    }
}
