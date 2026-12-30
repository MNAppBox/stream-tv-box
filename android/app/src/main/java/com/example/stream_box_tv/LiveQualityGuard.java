package com.example.stream_box_tv;

import androidx.media3.common.C;
import androidx.media3.common.Format;
import androidx.media3.common.Player;
import androidx.media3.common.TrackSelectionParameters;
import androidx.media3.common.Tracks;
import androidx.media3.common.util.UnstableApi;
import androidx.media3.exoplayer.ExoPlayer;
import androidx.media3.exoplayer.source.LoadEventInfo;
import androidx.media3.exoplayer.source.MediaLoadData;
import java.util.Arrays;

// Adapter only. All methods run on the existing player/application looper.
@UnstableApi
final class LiveQualityGuard {
    private AdaptiveQualityPolicy policy;
    private TrackSelectionParameters baseline;
    private boolean disabled, dirty;
    private Tracks cachedTracks;
    private int[] cachedLadder;

    void begin(ExoPlayer player, boolean enabled) {
        policy = enabled ? new AdaptiveQualityPolicy() : null;
        baseline = enabled ? player.getTrackSelectionParameters() : null;
        disabled = dirty = false;
        cachedTracks = null;
        cachedLadder = null;
    }

    static boolean active(ExoPlayer p) {
        return p.getPlayWhenReady()
                && p.getPlaybackSuppressionReason() == Player.PLAYBACK_SUPPRESSION_REASON_NONE;
    }

    void suspend() {
        if (policy != null) policy.suspend();
    }

    void sample(long now, ExoPlayer p, LoadEventInfo info, MediaLoadData data) {
        if (policy == null || disabled || data.dataType != C.DATA_TYPE_MEDIA) return;
        Format format = data.trackFormat;
        boolean video = data.trackType == C.TRACK_TYPE_VIDEO
                || (data.trackType == C.TRACK_TYPE_UNKNOWN && format != null
                    && format.height > 0 && format.width > 0);
        if (video && active(p)) policy.sample(now, info.bytesLoaded, info.loadDurationMs);
    }

    // Only an adaptive, selected video group and device-supported rungs.
    // No increase of the original maximum bitrate or resolution constraints.
    private int[] ladder(ExoPlayer p) {
        Tracks tracks = p.getCurrentTracks();
        if (tracks == cachedTracks) return cachedLadder;
        cachedLadder = calculateLadder(tracks);
        cachedTracks = tracks;
        return cachedLadder;
    }

    private int[] calculateLadder(Tracks tracks) {
        for (Tracks.Group group : tracks.getGroups()) {
            if (group.getType() != C.TRACK_TYPE_VIDEO || !group.isSelected()) continue;
            if (!group.isAdaptiveSupported()) return new int[0];
            int[] values = new int[group.length];
            int count = 0;
            for (int i = 0; i < group.length; i++) {
                Format f = group.getTrackFormat(i);
                if (group.isTrackSupported(i) && f.bitrate > 0
                        && f.bitrate <= baseline.maxVideoBitrate
                        && f.height > 0 && f.width > 0
                        && f.height <= baseline.maxVideoHeight && f.width <= baseline.maxVideoWidth
                        && f.height >= baseline.minVideoHeight && f.width >= baseline.minVideoWidth
                        && f.bitrate >= baseline.minVideoBitrate
                        && (f.frameRate <= 0 || (f.frameRate <= baseline.maxVideoFrameRate
                            && f.frameRate >= baseline.minVideoFrameRate))) {
                    values[count++] = f.bitrate;
                }
            }
            return count == 0 ? null : Arrays.copyOf(values, count);
        }
        return null;
    }

    AdaptiveQualityPolicy.Decision observe(long now, ExoPlayer p, boolean started) {
        if (policy == null || disabled) return null;
        try {
            if (!started || !active(p)) {
                suspend();
                return null;
            }
            Format video = p.getVideoFormat();
            if (video == null || video.bitrate <= 0) {
                suspend();
                return null;
            }
            AdaptiveQualityPolicy.Decision decision = policy.observe(now, p.isPlaying(),
                    p.getPlaybackState() == Player.STATE_BUFFERING,
                    p.getTotalBufferedDuration(), video.bitrate, ladder(p));
            if (decision == null) return null;
            // "dirty" is set before applying: a partially failed setter must
            // not let a cap survive a reused player into the next selection.
            dirty = true;
            p.setTrackSelectionParameters(decision.capBps == AdaptiveQualityPolicy.UNLIMITED
                    ? baseline : baseline.buildUpon().setMaxVideoBitrate(decision.capBps).build());
            dirty = decision.capBps != AdaptiveQualityPolicy.UNLIMITED;
            policy.applied(now, decision);
            return decision;
        } catch (RuntimeException failure) {
            disable(p);
            throw failure;
        }
    }

    void disable(ExoPlayer p) {
        disabled = true;
        // A failed guard must not restart playback or take over Recovery.
        // Best-effort restore. A failed restoration prevents parking/reuse.
        try { restore(p); } catch (RuntimeException ignored) { /* retry on park */ }
    }

    // Call only after stop/clearMediaItems when parking. If it throws, retire
    // the player; never reuse an ExoPlayer with uncertain quality parameters.
    void restore(ExoPlayer p) {
        if (dirty && baseline != null) {
            p.setTrackSelectionParameters(baseline);
            dirty = false;
        }
    }

    void discard() {
        policy = null;
        baseline = null;
        cachedTracks = null;
        cachedLadder = null;
        disabled = dirty = false;
    }
}
