package com.example.stream_box_tv;

import java.io.IOException;
import java.util.concurrent.TimeUnit;
import okhttp3.Call;
import okhttp3.Callback;
import okhttp3.HttpUrl;
import okhttp3.OkHttpClient;
import okhttp3.Request;
import okhttp3.Response;

// Prime the player's existing pool without requesting a playlist or media.
final class OriginWarmup implements Callback {
    interface FailureSink {
        void record(int stage, RuntimeException error, long ms);
    }
    private final FailureSink failures;
    OriginWarmup(FailureSink failures) { this.failures = failures; }
    private Call active;

    boolean start(OkHttpClient player, String origin) {
        HttpUrl url = HttpUrl.parse(origin);
        if (url == null || !url.isHttps() || url.port() != 443
                || !url.username().isEmpty() || !url.password().isEmpty()
                || !url.encodedPath().equals("/") || url.query() != null
                || url.fragment() != null || !url.host().matches("[a-z0-9.-]+[.][a-z]{2,}")
                || url.host().endsWith(".local") || url.host().endsWith(".localhost")) return false;
        OkHttpClient fast = player.newBuilder()
                .followRedirects(false).followSslRedirects(false)
                .retryOnConnectionFailure(false)
                .callTimeout(2800, TimeUnit.MILLISECONDS)
                .build();
        Request request = new Request.Builder().url(url).head()
                .header("User-Agent", "StreamBoxTV/1.5 (Android)").build();
        Call next = fast.newCall(request);
        Call previous;
        synchronized (this) {
            previous = active;
            active = next;
        }
        cancelCall(previous);
        try { next.enqueue(this); return true; }
        catch (RuntimeException error) {
            finish(next);
            cancelCall(next);
            failures.record(5, error, 0);
            return false;
        }
    }

    void cancel() {
        Call old;
        synchronized (this) {
            old = active;
            active = null;
        }
        cancelCall(old);
    }

    private void cancelCall(Call old) {
        if (old == null) return;
        long start = android.os.SystemClock.elapsedRealtime();
        try { old.cancel(); }
        catch (RuntimeException error) {
            failures.record(1, error, android.os.SystemClock.elapsedRealtime() - start);
        }
    }

    private synchronized void finish(Call call) {
        if (active == call) active = null;
    }

    @Override public void onFailure(Call call, IOException error) {
        finish(call);
    }

    @Override public void onResponse(Call call, Response response) {
        try {
            response.close();
        } finally {
            finish(call);
        }
    }
}
