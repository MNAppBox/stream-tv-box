package com.example.stream_box_tv;

import android.app.Activity;
import android.content.Context;
import android.net.ConnectivityManager;
import android.net.Network;
import android.net.NetworkCapabilities;
import android.os.Handler;
import android.os.SystemClock;
import okhttp3.ConnectionPool;
import android.os.Looper;
import android.view.Surface;
import android.view.WindowManager;
import androidx.media3.common.AudioAttributes;
import androidx.media3.common.C;
import androidx.media3.common.MediaItem;
import androidx.media3.common.PlaybackException;
import androidx.media3.common.Player;
import androidx.media3.common.VideoSize;
import androidx.media3.common.util.UnstableApi;
import androidx.media3.datasource.HttpDataSource;
import androidx.media3.datasource.okhttp.OkHttpDataSource;
import androidx.media3.exoplayer.DefaultLoadControl;
import androidx.media3.exoplayer.DefaultRenderersFactory;
import androidx.media3.exoplayer.ExoPlayer;
import androidx.media3.exoplayer.analytics.AnalyticsListener;
import androidx.media3.exoplayer.hls.HlsMediaSource;
import androidx.media3.exoplayer.hls.HlsDataSourceFactory;
import androidx.media3.exoplayer.source.LoadEventInfo;
import androidx.media3.exoplayer.source.MediaLoadData;
import androidx.media3.exoplayer.upstream.DefaultBandwidthMeter;
import androidx.media3.exoplayer.upstream.DefaultLoadErrorHandlingPolicy;
import androidx.media3.exoplayer.upstream.LoadErrorHandlingPolicy.LoadErrorInfo;
import io.flutter.embedding.engine.FlutterEngine;
import io.flutter.plugin.common.MethodCall;
import io.flutter.plugin.common.MethodChannel;
import io.flutter.view.TextureRegistry;
import java.util.HashMap;
import java.util.List;
import java.util.ArrayList;
import java.util.Map;
import java.util.concurrent.TimeUnit;
import javax.net.ssl.SSLException;
import javax.net.ssl.SSLPeerUnverifiedException;
import java.security.cert.CertificateException;
import okhttp3.OkHttpClient;
import okhttp3.Call;
import android.util.Log;

@UnstableApi
public final class LiveEngine implements MethodChannel.MethodCallHandler {
    private final Activity activity;
    private final TextureRegistry registry;
    private final MethodChannel channel;
    private final Handler handler = new Handler(Looper.getMainLooper());
    private ExoPlayer player;
    private Player.Listener playbackListener;
    private AnalyticsListener analyticsListener;
    private boolean parked, playerResilient, releaseFailed, disposed;
    private int lastIntentReason, openStage;
    private boolean userWantsPlay, focusRetryUsed;
    private long playerSeed;
    private final Runnable expirePark = () -> {
        try { release(); } catch (RuntimeException ignored) { /* Already detached. */ }
    };
    private TextureRegistry.SurfaceTextureEntry texture;
    private Surface surface;
    private OkHttpClient client;
    private BoundPlaybackNetwork playbackBinding;
    private RouteHttpSession httpSession;
    private long httpIdleSince;
    private final RouteClientSlots<ClientSlot> httpSlots =
            new RouteClientSlots<>(this::retireSlot);

    private static final class ClientSlot {
        final BoundPlaybackNetwork binding;
        final OkHttpClient base;

        ClientSlot(BoundPlaybackNetwork binding) {
            this.binding = binding;
            OkHttpClient.Builder builder = new OkHttpClient.Builder()
                    .connectionPool(new ConnectionPool(6, 60, TimeUnit.SECONDS))
                    .connectTimeout(7, TimeUnit.SECONDS)
                    .readTimeout(12, TimeUnit.SECONDS);
            if (binding != null) binding.configure(builder);
            base = builder.build();
        }

        boolean current() { return binding == null || binding.current(); }
    }

    // Only local Android network snapshots; no HEAD, DNS or geo requests.
    private final Runnable routeSweep = new Runnable() {
        @Override public void run() {
            if (disposed) return;
            if (player == null && client == null && RouteClientSlots.idleExpired(
                    httpIdleSince, SystemClock.elapsedRealtime())) {
                clearPool();
                return;
            }
            httpSlots.prune(ClientSlot::current);
            if (httpSlots.hasBoundPools()) handler.postDelayed(this, 5000);
        }
    };

    private void scheduleRouteSweep() {
        handler.removeCallbacks(routeSweep);
        if (httpSlots.hasBoundPools()) handler.postDelayed(routeSweep, 5000);
    }
    private long session, tunnel, opened, manifestMs, mediaMs, setupMs, frameMs;
    private long manifestRequestMs, manifestLoadMs, mediaCompleteMs, firstPlayingMs;
    private final OriginWarmup warmup = new OriginWarmup(this::cleanupFailure);
    private ManifestTiming manifestTiming;
    private final NeighborWarmGate neighborGate = new NeighborWarmGate();
    private final LiveQualityGuard quality = new LiveQualityGuard();
    private boolean reached720, reached1080;
    private final List<String> neighborOrigins = new ArrayList<>();

    private void resetNeighborWarm() {
        neighborGate.reset();
        neighborOrigins.clear();
        warmup.cancel();
    }

    private void observeNeighborWarm() {
        boolean healthy = error.isEmpty() && neighborGate.healthy(
                player.isPlaying(), frame, player.getPlaybackState() == Player.STATE_READY,
                player.getTotalBufferedDuration());
        int index = neighborGate.observe(SystemClock.elapsedRealtime(), healthy,
                neighborOrigins.size());
        if (!healthy) warmup.cancel();
        if (index >= 0 && client != null) {
            try {
                // Bound clients keep the request on the captured lane.
                if (playbackBinding != null && !playbackBinding.current()) return;
                if (warmup.start(client, neighborOrigins.get(index))) {
                    Map<String, Object> status = new HashMap<>();
                    status.put("id", session);
                    channel.invokeMethod("neighborWarm", status);
                }
            } catch (RuntimeException failure) {
                cleanupFailure(5, failure, 0);
                warmup.cancel();
            }
        }
    }

    private void beginHttpSession(ClientSlot slot) {
        // A separate dispatcher per session prevents a late cancellation from
        // touching the next player's calls. Only this lane's base pool is shared.
        httpSession = RouteHttpSession.open(slot.base);
        client = httpSession.client;
        playbackBinding = slot.binding;
    }

    private void sealHttpSession() {
        if (httpSession != null) httpSession.seal();
    }

    private void endHttpSession() {
        sealHttpSession();
        final OkHttpClient old = client;
        client = null;
        httpSession = null;
        warmup.cancel();
        if (old == null) return;
        httpIdleSince = SystemClock.elapsedRealtime();
        cancelCalls(old);
        // Keep the lane's pool, but never reuse the previous session dispatcher.
        clean(13, () -> old.dispatcher().executorService().shutdown());
    }

    private void retireSlot(ClientSlot slot) {
        if (slot.binding != null) {
            slot.binding.revoke();
            if (slot.binding == playbackBinding && client != null) {
                // A passive sweep may discover loss while a player still exists.
                // Terminate only that session; tick/recovery reports the loss.
                sealHttpSession();
                warmup.cancel();
                cancelCalls(client);
            }
        }
        // Base client is never used to execute a request; only derived sessions
        // use its pool. Their scopes and dispatchers are retired separately.
        clean(4, () -> slot.base.connectionPool().evictAll());
    }

    private ClientSlot prepareSlot(long generation, boolean bound,
                                   Boolean expectedVpn, boolean warmDirect) {
        if (bound && expectedVpn == null) return null;
        httpSlots.prepare(generation, bound);
        tunnel = generation;
        httpSlots.prune(ClientSlot::current);
        RouteClientSlots.Lane lane = !bound ? RouteClientSlots.Lane.DEFAULT
                : warmDirect ? RouteClientSlots.Lane.WARM_DIRECT
                : expectedVpn ? RouteClientSlots.Lane.VPN : RouteClientSlots.Lane.DIRECT;
        ClientSlot slot = httpSlots.get(lane);
        if (slot != null && slot.current()) return slot;
        BoundPlaybackNetwork binding = bound
                ? (warmDirect ? BoundPlaybackNetwork.captureWarmDirect(activity)
                              : BoundPlaybackNetwork.capture(activity, expectedVpn))
                : null;
        if (bound && binding == null) return null;
        openStage = 4;
        slot = new ClientSlot(binding);
        httpSlots.put(lane, slot);
        return slot;
    }

    private void cleanupFailure(int stage, RuntimeException error, long ms) {
        // Never log exception messages, URLs or request objects.
        StringBuilder safe = new StringBuilder(error.getClass().getName());
        int count = 0;
        for (StackTraceElement frame : error.getStackTrace()) {
            String name = frame.getClassName();
            if (name.startsWith("com.example.stream_box_tv.")
                    || name.startsWith("okhttp3.") || name.startsWith("okio.")) {
                safe.append(" ").append(name).append(".").append(frame.getMethodName())
                        .append(":").append(frame.getLineNumber());
                if (++count == 3) break;
            }
        }
        Log.w("StreamBoxNative", "stage=" + stage + " ms=" + ms + " " + safe);
        Map<String, Object> data = new HashMap<>();
        data.put("stage", stage);
        data.put("originSession", session);
        data.put("originTunnel", tunnel);
        data.put("ms", ms);
        data.put("type", error instanceof NullPointerException ? 1
                : error instanceof java.util.ConcurrentModificationException ? 2
                : error instanceof ClassCastException ? 3
                : error instanceof IllegalStateException ? 4
                : error instanceof SecurityException ? 6
                : error instanceof java.util.concurrent.RejectedExecutionException ? 7
                : error instanceof IllegalArgumentException ? 8
                : error instanceof java.io.UncheckedIOException ? 9
                : error instanceof UnsupportedOperationException ? 10
                : error instanceof IndexOutOfBoundsException ? 11 : 5);
        // Numeric-only persistent report; stack details remain in logcat.
        handler.post(() -> { if (!disposed) channel.invokeMethod("nativeCleanup", data); });
    }

    private boolean clean(int stage, Runnable action) {
        long start = SystemClock.elapsedRealtime();
        try { action.run(); return true; }
        catch (RuntimeException error) {
            cleanupFailure(stage, error, SystemClock.elapsedRealtime() - start);
            return false;
        }
    }

    private void cancelCalls(OkHttpClient old) {
        if (old == null) return;
        if (!clean(2, () -> old.dispatcher().cancelAll())) {
            clean(3, () -> {
                List<Call> calls = new ArrayList<>(old.dispatcher().queuedCalls());
                calls.addAll(old.dispatcher().runningCalls());
                for (Call call : calls) clean(3, call::cancel);
            });
        }
    }

    private void clearPool() {
        endHttpSession();
        playbackBinding = null;
        httpSlots.clear();
        handler.removeCallbacks(routeSweep);
    }
    private boolean frame, addedScreenFlag;
    private int height, segments;
    private long videoBytes, videoLoadMs, mediaBytes, mediaLoads, manifestBytes, manifestLoads;
    private double ratio, rate;
    private String error = "";

    public LiveEngine(Activity activity, FlutterEngine engine) {
        this.activity = activity;
        registry = engine.getRenderer();
        channel = new MethodChannel(engine.getDartExecutor().getBinaryMessenger(),
                "stream_box_tv/live15");
        channel.setMethodCallHandler(this);
    }

    @Override public void onMethodCall(MethodCall call, MethodChannel.Result result) {
        if (disposed) {
            result.error("PLAYER", "Player nicht verfügbar", null);
            return;
        }
        if ("directNetwork".equals(call.method)) {
            try {
                ConnectivityManager manager = (ConnectivityManager)
                        activity.getSystemService(Context.CONNECTIVITY_SERVICE);
                Network network = manager == null ? null : manager.getActiveNetwork();
                NetworkCapabilities caps = network == null
                        ? null : manager.getNetworkCapabilities(network);
                boolean direct = caps != null
                        && caps.hasCapability(NetworkCapabilities.NET_CAPABILITY_INTERNET)
                        && caps.hasCapability(NetworkCapabilities.NET_CAPABILITY_VALIDATED)
                        && caps.hasCapability(NetworkCapabilities.NET_CAPABILITY_NOT_VPN)
                        && !caps.hasTransport(NetworkCapabilities.TRANSPORT_VPN);
                result.success(direct ? Long.toString(network.getNetworkHandle()) : null);
            } catch (RuntimeException ignored) {
                result.success(null);
            }
            return;
        }
        if ("warm".equals(call.method) || "cancelWarm".equals(call.method)) {
            try {
                if ("cancelWarm".equals(call.method)) {
                    warmup.cancel();
                } else if (player == null) {
                    Number network = call.argument("tunnel");
                    String origin = call.argument("origin");
                    if (network != null && network.longValue() > 0 && origin != null) {
                        // Unbound home warming is exclusive; never borrow a
                        // bound client's sockets or DNS.
                        endHttpSession();
                        ClientSlot slot = prepareSlot(network.longValue(), false, null, false);
                        beginHttpSession(slot);
                        scheduleRouteSweep();
                        warmup.start(client, origin);
                    }
                }
            } catch (RuntimeException failure) {
                cleanupFailure(5, failure, 0);
                warmup.cancel();
            }
            result.success(null);
            return;
        }
        Number id = call.argument("id");
        if (id == null) {
            result.error("INPUT", "Sitzung fehlt", null);
            return;
        }
        openStage = 0;
        try {
            if ("open".equals(call.method) || "openBound".equals(call.method)
                    || "openWarmDirect".equals(call.method)) {
                openStage = 1;
                if (releaseFailed) {
                    result.error("PLAYER", "Player nicht verfügbar", 1200);
                    return;
                }
                String url = call.argument("url");
                Number initial = call.argument("initial");
                Number network = call.argument("tunnel");
                if (url == null || initial == null || network == null) {
                    result.error("INPUT", "Quelle fehlt", null);
                    return;
                }
                boolean resilient = Boolean.TRUE.equals(call.argument("resilient"));
                // The distinct method prevents an older engine from silently
                // opening an unbound stream for an opted-in Flutter caller.
                boolean warmDirect = "openWarmDirect".equals(call.method);
                boolean bound = warmDirect || "openBound".equals(call.method)
                        || Boolean.TRUE.equals(call.argument("boundPlayback"));
                Boolean expectedVpn = call.argument("expectedVpn");
                if (warmDirect && !Boolean.FALSE.equals(expectedVpn)) {
                    result.error("BOUND_ROUTE", "Netzwerkpfad nicht verfügbar", null);
                    return;
                }
                boolean validBinding = bound && expectedVpn != null
                        && playbackBinding != null && playbackBinding.matches(expectedVpn, warmDirect);
                boolean replaceClient = PlaybackRouteLease.replaceClient(
                        tunnel, network.longValue(), bound, playbackBinding != null, validBinding);
                if (!parked || replaceClient
                        || resilient != playerResilient
                        || initial.longValue() < playerSeed
                        || Boolean.TRUE.equals(call.argument("freshEstimate"))) release();
                openStage = 2;
                // Player replacement (decoder lifecycle) is still governed by
                // the original rules. A lane change is not a pool retirement.
                endHttpSession();
                RouteClientSlots.Lane lane = !bound ? RouteClientSlots.Lane.DEFAULT
                        : warmDirect ? RouteClientSlots.Lane.WARM_DIRECT
                        : Boolean.TRUE.equals(expectedVpn) ? RouteClientSlots.Lane.VPN
                        : RouteClientSlots.Lane.DIRECT;
                // Compare identity with the result of generation/lease validation.
                // Outcome=2 means the base client was retained, not that any
                // particular HTTP call reused a socket.
                ClientSlot previous = httpSlots.get(lane);
                ClientSlot selected = prepareSlot(network.longValue(), bound, expectedVpn, warmDirect);
                if (selected == null || !selected.current()) {
                    clearPool();
                    result.error("BOUND_ROUTE", "Netzwerkpfad nicht verfügbar", null);
                    return;
                }
                boolean retained = bound && selected == previous;
                openStage = 4;
                beginHttpSession(selected);
                scheduleRouteSweep();
                resetNeighborWarm();
                List<?> origins = call.argument("neighborOrigins");
                // Only the new Flutter policy may opt the bound warm-direct
                // lane into origin-only warming.
                if ((!warmDirect || Boolean.TRUE.equals(call.argument("warmNeighborOrigins")))
                        && origins != null) {
                    for (Object origin : origins) {
                        if (neighborOrigins.size() >= 2) break;
                        if (origin instanceof String && !neighborOrigins.contains(origin)) {
                            neighborOrigins.add((String) origin);
                        }
                    }
                }
                open(id.longValue(), url, initial.longValue(),
                        Boolean.TRUE.equals(call.argument("inspectTracks")), resilient,
                        Boolean.TRUE.equals(call.argument("adaptiveQuality")));
                reportBoundPlayback(id.longValue(), bound ? (retained ? 2 : 1) : 5);
                result.success(texture.id());
                return;
            }
            if (player != null && id.longValue() == session) {
                switch (call.method) {
                    case "stop": release(); break;
                    case "park": park(); break;
                    case "pause": userWantsPlay = false; quality.suspend(); warmup.cancel(); neighborGate.observe(0, false, 0);
                        player.pause(); screen(false); break;
                    case "play": userWantsPlay = true; player.play(); screen(true); break;
                    default: result.notImplemented(); return;
                }
            }
            result.success(null);
        } catch (RuntimeException e) {
            int kind = e instanceof IllegalStateException ? 1
                    : e instanceof IllegalArgumentException ? 2
                    : e instanceof SecurityException ? 3 : 4;
            int stage = openStage;
            int type = e instanceof NullPointerException ? 1
                    : e instanceof UnsupportedOperationException ? 2
                    : e instanceof IndexOutOfBoundsException ? 3 : 0;
            cleanupFailure(20 + stage, e, 0);
            try { release(); } catch (RuntimeException cleanup) {
                cleanupFailure(19, cleanup, 0);
            }
            clearPool();
            result.error("PLAYER", "Player nicht verfügbar",
                    1000 + stage * 100 + type * 10 + kind);
        }
    }

    private void reportBoundPlayback(long id, int outcome) {
        Map<String, Object> status = new HashMap<>();
        status.put("id", id);
        status.put("outcome", outcome);
        channel.invokeMethod("boundPlayback", status);
    }

    private void open(long id, String url, long initial, boolean inspectTracks,
                      boolean resilient, boolean adaptiveQuality) {
        session = id;
        opened = SystemClock.elapsedRealtime();
        manifestMs = mediaMs = setupMs = frameMs = -1;
        manifestRequestMs = manifestLoadMs = mediaCompleteMs = firstPlayingMs = -1;
        frame = false;
        reached720 = reached1080 = false;
        segments = height = 0;
        videoBytes = videoLoadMs = mediaBytes = mediaLoads = manifestBytes = manifestLoads = 0;
        ratio = 16.0 / 9;
        rate = 0;
        error = "";
        Context context = activity.getApplicationContext();
        handler.removeCallbacks(expirePark);
        parked = false;
        openStage = 3;
        if (texture == null) {
            texture = registry.createSurfaceTexture();
            surface = new Surface(texture.surfaceTexture());
        }
        openStage = 4;
        OkHttpDataSource.Factory http = new OkHttpDataSource.Factory(client)
                .setUserAgent("StreamBoxTV/1.5 (Android)");
        // Only track the first actual manifest call; no extra requests.
        manifestTiming = new ManifestTiming();
        OkHttpDataSource.Factory timedManifest = new OkHttpDataSource.Factory(
                client.newBuilder()
                        .connectTimeout(4, TimeUnit.SECONDS)
                        .eventListenerFactory(manifestTiming).build())
                .setUserAgent("StreamBoxTV/1.5 (Android)");
        HlsDataSourceFactory hls = type -> type == C.DATA_TYPE_MANIFEST
                ? timedManifest.createDataSource() : http.createDataSource();
        openStage = 5;
        if (player == null) {
            DefaultBandwidthMeter meter = new DefaultBandwidthMeter.Builder(context)
                    .setInitialBitrateEstimate(initial).build();
            DefaultLoadControl buffers = new DefaultLoadControl.Builder()
                    .setBufferDurationsMs(resilient ? 16000 : 12000, 30000, resilient ? 2000 : 750,
                            resilient ? 4500 : 3000)
                    .setTargetBufferBytes(24 * 1024 * 1024).build();
            player = new ExoPlayer.Builder(context, new DefaultRenderersFactory(context)
                    .setEnableDecoderFallback(true))
                    .setLoadControl(buffers).setBandwidthMeter(meter).build();
            playerSeed = initial;
            playerResilient = resilient;
        }
        openStage = 6;
        final ExoPlayer p = player;
        // Quality guard is optional and cannot break a previously valid open.
        try { quality.begin(p, adaptiveQuality && !inspectTracks); }
        catch (RuntimeException failure) {
            quality.discard();
            cleanupFailure(30, failure, 0);
        }
        p.setVideoSurface(surface);
        p.setAudioAttributes(AudioAttributes.DEFAULT, true);
        userWantsPlay = true;
        focusRetryUsed = false;
        lastIntentReason = -1;
        playbackListener = new Player.Listener() {
            @Override public void onPlayWhenReadyChanged(boolean ready, int reason) {
                if (p != player || parked || session != id) return;
                lastIntentReason = reason;
                if (!ready) quality.suspend();
                // A single startup-only retry. Never override an explicit pause,
                // background activity or a focus loss after playback has begun.
                if (!ready && reason == Player.PLAY_WHEN_READY_CHANGE_REASON_AUDIO_FOCUS_LOSS
                        && userWantsPlay && !focusRetryUsed && firstPlayingMs < 0) {
                    focusRetryUsed = true;
                    handler.postDelayed(() -> {
                        if (p == player && !parked && session == id && userWantsPlay
                                && firstPlayingMs < 0 && activity.hasWindowFocus()
                                && !p.getPlayWhenReady() && error.isEmpty()) {
                            p.play();
                        }
                    }, 250);
                }
            }
            @Override public void onPlaybackSuppressionReasonChanged(int reason) {
                if (p == player && !parked && session == id
                        && reason != Player.PLAYBACK_SUPPRESSION_REASON_NONE) quality.suspend();
            }
            @Override public void onRenderedFirstFrame() {
                if (p != player || parked || session != id || frame) return;
                frame = true;
                frameMs = SystemClock.elapsedRealtime() - opened;
                if (manifestTiming != null) manifestTiming.sealFollowups();
                emit();
                if (manifestTiming != null) manifestTiming.clearFollowups();
            }
            @Override public void onVideoSizeChanged(VideoSize size) {
                if (p != player || parked || session != id || size.width <= 0 || size.height <= 0) return;
                height = size.height;
                ratio = size.width * (double) size.pixelWidthHeightRatio / height;
                texture.surfaceTexture().setDefaultBufferSize(size.width, size.height);
                emit();
            }
            @Override public void onPlaybackStateChanged(int state) {
                if (p != player || parked || session != id) return;
                if (state == Player.STATE_ENDED) error = "Ende";
                emit();
            }
            @Override public void onIsPlayingChanged(boolean isPlaying) {
                if (p == player && !parked && session == id) emit();
            }
            @Override public void onPlayerError(PlaybackException e) {
                if (p != player || parked || session != id) return;
                error = playbackBinding != null && !playbackBinding.current()
                        ? "Gebundener Netzwerkpfad"
                        : manifestMs < 0 && manifestTiming != null
                        && manifestTiming.responseStatus() == 204
                        ? "HTTP 204" : classify(e);
                emit();
            }
        };
        p.addListener(playbackListener);
        analyticsListener = new AnalyticsListener() {
            @Override public void onLoadStarted(EventTime time, LoadEventInfo info,
                                                 MediaLoadData data) {
                if (p == player && !parked && session == id
                        && manifestRequestMs < 0 && data.dataType == C.DATA_TYPE_MANIFEST) {
                    manifestRequestMs = SystemClock.elapsedRealtime() - opened;
                }
                if (p == player && !parked && session == id && mediaMs < 0 && data.dataType == C.DATA_TYPE_MEDIA
                        && data.trackType != C.TRACK_TYPE_AUDIO
                        && data.trackType != C.TRACK_TYPE_TEXT) {
                    mediaMs = SystemClock.elapsedRealtime() - opened;
                    if (manifestTiming != null) manifestTiming.sealFollowups();
                    emit();
                }
            }

            @Override public void onLoadCompleted(EventTime time, LoadEventInfo info,
                                                   MediaLoadData data) {
                if (p != player || parked || session != id) return;
                if (firstPlayingMs >= 0 && userWantsPlay && error.isEmpty()) {
                    try { quality.sample(SystemClock.elapsedRealtime(), p, info, data); }
                    catch (RuntimeException failure) {
                        quality.disable(p);
                        reportQualityFailure(33, failure);
                    }
                }
                if (data.dataType == C.DATA_TYPE_MANIFEST) {
                    manifestBytes += Math.max(0L, info.bytesLoaded);
                    manifestLoads++;
                    if (manifestMs < 0) {
                        manifestMs = SystemClock.elapsedRealtime() - opened;
                        manifestLoadMs = info.loadDurationMs;
                        emit();
                    }
                }
                if (data.dataType == C.DATA_TYPE_MEDIA) {
                    mediaBytes += Math.max(0L, info.bytesLoaded);
                    mediaLoads++;
                }
                if (data.dataType != C.DATA_TYPE_MEDIA ||
                        data.trackType == C.TRACK_TYPE_AUDIO ||
                        data.trackType == C.TRACK_TYPE_TEXT ||
                        info.bytesLoaded <= 0 || info.loadDurationMs <= 0) return;
                if (mediaCompleteMs < 0) mediaCompleteMs = SystemClock.elapsedRealtime() - opened;
                videoBytes += info.bytesLoaded;
                videoLoadMs += info.loadDurationMs;
                double sample = info.bytesLoaded * 8.0 / (info.loadDurationMs * 1000.0);
                rate = segments++ == 0 ? sample : 0.65 * rate + 0.35 * sample;
            }
        };
        p.addAnalyticsListener(analyticsListener);
        openStage = 7;
        p.setMediaSource(new HlsMediaSource.Factory(hls)
                .setLoadErrorHandlingPolicy(new PlaylistPolicy())
                .setAllowChunklessPreparation(!inspectTracks)
                .createMediaSource(MediaItem.fromUri(url)));
        setupMs = SystemClock.elapsedRealtime() - opened;
        openStage = 8;
        p.prepare();
        p.play();
        screen(true);
        handler.postDelayed(tick, 1000);
    }

    // Stop repeating a refused playlist. Preserve Media3 fallback for individual chunks.
    private static final class PlaylistPolicy extends DefaultLoadErrorHandlingPolicy {
        @Override public long getRetryDelayMsFor(LoadErrorInfo info) {
            for (Throwable cause = info.exception; cause != null; cause = cause.getCause()) {
                if (cause instanceof BoundPlaybackNetwork.RouteUnavailable) return C.TIME_UNSET;
            }
            if (info.mediaLoadData.dataType == C.DATA_TYPE_MANIFEST) {
                for (Throwable cause = info.exception; cause != null; cause = cause.getCause()) {
                    // Do not retry an explicit certificate validation rejection.
                    if (cause instanceof SSLPeerUnverifiedException
                            || cause instanceof CertificateException) return C.TIME_UNSET;
                    if (cause instanceof HttpDataSource.InvalidResponseCodeException) {
                        int code = ((HttpDataSource.InvalidResponseCodeException) cause).responseCode;
                        if (code == 401 || code == 403 || code == 410 || code == 429 || code == 441
                                || (code == 404 && info.errorCount >= 2)) {
                            return C.TIME_UNSET;
                        }
                        break;
                    }
                }
            }
            return super.getRetryDelayMsFor(info);
        }
    }

    private static String classify(PlaybackException e) {
        for (Throwable x = e; x != null; x = x.getCause()) {
            if (x instanceof BoundPlaybackNetwork.RouteUnavailable) return "Gebundener Netzwerkpfad";
            if (x instanceof HttpDataSource.InvalidResponseCodeException) {
                return "HTTP " + ((HttpDataSource.InvalidResponseCodeException) x).responseCode;
            }
            if (x instanceof SSLException || x instanceof CertificateException) return "TLS";
        }
        int group = e.errorCode / 1000;
        if (group == 6) return "DRM";
        if (group == 4 || group == 5) return "Decoder";
        if (group == 3) return "Format";
        return group == 2 ? "Netzwerk" : "Player";
    }

    private final Runnable tick = new Runnable() {
        @Override public void run() {
            if (player == null || !error.isEmpty()) return;
            if (playbackBinding != null && !playbackBinding.current()) {
                error = "Gebundener Netzwerkpfad";
                sealHttpSession();
                warmup.cancel();
                cancelCalls(client);
                clean(14, player::pause);
                emit();
                return;
            }
            observeQuality();
            emit();
            handler.postDelayed(this, 1000);
        }
    };

    private void observeQuality() {
        if (player == null || parked || !userWantsPlay || !error.isEmpty()) return;
        try {
            AdaptiveQualityPolicy.Decision decision = quality.observe(
                    SystemClock.elapsedRealtime(), player, firstPlayingMs >= 0);
            if (decision == null) return;
            Map<String, Object> status = new HashMap<>();
            status.put("id", session);
            status.put("qualityAction", decision.reason);
            status.put("qualityCapKbps", decision.capBps == AdaptiveQualityPolicy.UNLIMITED
                    ? 0 : decision.capBps / 1000.0);
            if (decision.rateBps > 0) status.put("qualityRateKbps", decision.rateBps / 1000.0);
            status.put("bufferMs", player.getTotalBufferedDuration());
            status.put("height", height);
            channel.invokeMethod("qualityAction", status);
        } catch (RuntimeException failure) {
            reportQualityFailure(31, failure);
        }
    }

    private void reportQualityFailure(int stage, RuntimeException failure) {
        cleanupFailure(stage, failure, 0);
        Map<String, Object> status = new HashMap<>();
        status.put("id", session);
        status.put("qualityAction", 5);
        channel.invokeMethod("qualityAction", status);
    }

    private void qualityMilestone(int target, long now) {
        Map<String, Object> status = new HashMap<>();
        status.put("id", session);
        status.put("qualityTarget", target);
        status.put("totalMs", now - opened);
        status.put("height", height);
        channel.invokeMethod("qualityMilestone", status);
    }

    private void emit() {
        if (player == null || parked) return;
        if (playbackBinding != null && playbackBinding.isRevoked()) {
            error = "Gebundener Netzwerkpfad";
        }
        observeNeighborWarm();
        if (firstPlayingMs < 0 && frame && player.isPlaying()) {
            firstPlayingMs = SystemClock.elapsedRealtime() - opened;
        }
        Map<String, Object> status = new HashMap<>();
        status.put("id", session);
        status.put("setup", setupMs);
        status.put("manifest", manifestMs);
        status.put("media", mediaMs);
        status.put("frame", frame);
        status.put("frameMs", frameMs);
        status.put("manifestRequestMs", manifestRequestMs);
        status.put("manifestLoadMs", manifestLoadMs);
        status.put("mediaCompleteMs", mediaCompleteMs);
        status.put("firstPlayingMs", firstPlayingMs);
        status.put("waiting", !frame || player.getPlaybackState() == Player.STATE_BUFFERING);
        status.put("positionMs", player.getCurrentPosition());
        status.put("playing", player.isPlaying());
        status.put("playerState", player.getPlaybackState());
        status.put("playIntent", player.getPlayWhenReady() ? 1 : 0);
        status.put("suppression", player.getPlaybackSuppressionReason());
        status.put("intentReason", lastIntentReason);
        status.put("segments", segments);
        status.put("rate", rate);
        status.put("videoBytes", videoBytes);
        status.put("videoLoadMs", videoLoadMs);
        status.put("mediaBytes", mediaBytes);
        status.put("mediaLoads", mediaLoads);
        status.put("manifestBytes", manifestBytes);
        status.put("manifestLoads", manifestLoads);
        status.put("ratio", ratio);
        status.put("height", height);
        status.put("buffer", player.getTotalBufferedDuration());
        status.put("error", error);
        if (manifestTiming != null) manifestTiming.append(status);
        channel.invokeMethod("status", status);
        if (firstPlayingMs >= 0 && userWantsPlay && player.isPlaying()
                && error.isEmpty() && height > 0) {
            long now = SystemClock.elapsedRealtime();
            if (!reached720 && height >= 720) {
                reached720 = true;
                qualityMilestone(720, now);
            }
            if (!reached1080 && height >= 1080) {
                reached1080 = true;
                qualityMilestone(1080, now);
            }
        }
    }

    private void screen(boolean active) {
        int flag = WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON;
        if (active && (activity.getWindow().getAttributes().flags & flag) == 0) {
            activity.getWindow().addFlags(flag);
            addedScreenFlag = true;
        } else if (!active && addedScreenFlag) {
            activity.getWindow().clearFlags(flag);
            addedScreenFlag = false;
        }
    }

    private void park() {
        if (parked) return;
        resetNeighborWarm();
        manifestTiming = null;
        parked = true;
        handler.removeCallbacks(tick);
        screen(false);
        if (playbackListener != null) player.removeListener(playbackListener);
        if (analyticsListener != null) player.removeAnalyticsListener(analyticsListener);
        playbackListener = null;
        analyticsListener = null;
        userWantsPlay = false;
        sealHttpSession();
        player.pause();
        player.setAudioAttributes(AudioAttributes.DEFAULT, false);
        player.stop();
        player.clearMediaItems();
        try { quality.restore(player); }
        catch (RuntimeException failure) {
            cleanupFailure(32, failure, 0);
            release();
            return;
        }
        quality.discard();
        endHttpSession();
        handler.postDelayed(expirePark, 3000);
    }

    private void release() {
        final ExoPlayer old = player;
        final Player.Listener oldListener = playbackListener;
        final AnalyticsListener oldAnalytics = analyticsListener;
        final Surface oldSurface = surface;
        final TextureRegistry.SurfaceTextureEntry oldTexture = texture;
        player = null;
        quality.discard();
        playbackListener = null;
        analyticsListener = null;
        surface = null;
        texture = null;
        manifestTiming = null;
        parked = false;
        userWantsPlay = false;
        playerSeed = 0;
        playerResilient = false;
        handler.removeCallbacks(expirePark);
        handler.removeCallbacks(tick);
        resetNeighborWarm();
        sealHttpSession();
        clean(6, () -> screen(false));
        boolean released = true;
        if (old != null) {
            if (oldListener != null) clean(7, () -> old.removeListener(oldListener));
            if (oldAnalytics != null) clean(8, () -> old.removeAnalyticsListener(oldAnalytics));
            clean(9, old::clearVideoSurface);
            released = clean(10, old::release);
        }
        if (oldSurface != null) clean(11, oldSurface::release);
        if (oldTexture != null) clean(12, oldTexture::release);
        endHttpSession();
        if (!released) {
            releaseFailed = true;
            clearPool();
            // Do not immediately create another native decoder after failed release.
            throw new IllegalStateException("Native release failed");
        }
    }

    public void dispose() {
        if (disposed) return;
        disposed = true;
        channel.setMethodCallHandler(null);
        try { release(); }
        catch (RuntimeException failure) { cleanupFailure(19, failure, 0); }
        finally { clearPool(); handler.removeCallbacksAndMessages(null); }
    }
}
