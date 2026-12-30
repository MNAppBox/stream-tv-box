package com.example.stream_box_tv;

// Main-thread, per-attempt safety layer. Media3 still owns ABR and decoding.
// No route estimate, source URL, disk state, timer or speculative request.
final class AdaptiveQualityPolicy {
    static final int UNLIMITED = Integer.MAX_VALUE;
    static final int LOW_RATE = 1, REBUFFER = 2, STEP_UP = 3, RESTORE = 4;
    private static final long FRESH_MS = 8000, UP_WINDOW_MS = 18000, DOWN_COOLDOWN_MS = 6000;
    private static final long UP_STABLE_MS = 12000, UP_COOLDOWN_MS = 15000;
    private final long[] sampleAt = new long[3];
    private final long[] sampleBps = new long[3];
    private int used, next, cap = UNLIMITED;
    private long lowSince = -1, stallSince = -1, healthySince = -1, shortHealthySince = -1;
    private long priorBuffer = -1, lastChange = -1, lastTick = -1;

    static final class Decision {
        final int reason, capBps;
        final long rateBps;
        Decision(int reason, int capBps, long rateBps) {
            this.reason = reason;
            this.capBps = capBps;
            this.rateBps = rateBps;
        }
    }

    // Only completions identified as video by the native adapter reach here.
    void sample(long now, long bytes, long durationMs) {
        if (now < 0 || bytes < 16384 || bytes > 128L * 1024 * 1024
                || durationMs < 20 || durationMs > 60000) return;
        if (lastChange >= 0 && now - durationMs < lastChange) return;
        long measured = bytes * 8000L / durationMs;
        if (measured <= 0 || measured > 1_000_000_000L) return;
        sampleAt[next] = now;
        sampleBps[next] = measured;
        next = (next + 1) % sampleAt.length;
        used = Math.min(used + 1, sampleAt.length);
    }

    private long rate(long now, int minimumSamples, long windowMs) {
        long min = Long.MAX_VALUE, newest = -1;
        int valid = 0;
        for (int i = 0; i < used; i++) {
            if (now >= sampleAt[i] && now - sampleAt[i] <= windowMs) {
                min = Math.min(min, sampleBps[i]);
                newest = Math.max(newest, sampleAt[i]);
                valid++;
            }
        }
        return valid >= minimumSamples && now - newest <= FRESH_MS ? min : 0;
    }

    // Pause/focus loss or a gap in observation invalidates transient evidence.
    // The existing cap stays until a fresh, safe recovery or the attempt ends.
    void suspend() {
        used = next = 0;
        lowSince = stallSince = healthySince = shortHealthySince = priorBuffer = lastTick = -1;
    }

    int cap() { return cap; }

    Decision observe(long now, boolean playing, boolean buffering, long bufferMs,
                     int currentBps, int[] ladder) {
        if (now < 0 || bufferMs < 0 || (!playing && !buffering)) {
            suspend();
            return null;
        }
        if (lastTick >= 0 && (now <= lastTick || now - lastTick > 2500)) {
            suspend();
        }
        lastTick = now;
        long slow = rate(now, 2, FRESH_MS);
        // Long HLS segments may finish only every six seconds. Keep three
        // samples for up to 18 s, but still require a completion within 8 s.
        long strong = rate(now, 3, UP_WINDOW_MS);

        // A live manifest may replace its variant group. Never leave a cap
        // below every available format, or constrain a single-format source.
        if (ladder == null) {
            lowSince = stallSince = healthySince = shortHealthySince = -1;
            priorBuffer = bufferMs;
            return null;
        }
        int min = UNLIMITED, max = 0;
        for (int bps : ladder) {
            if (bps > 0) { min = Math.min(min, bps); max = Math.max(max, bps); }
        }
        if (max == 0 || min == max || cap < min || (cap != UNLIMITED && cap >= max)) {
            lowSince = stallSince = healthySince = shortHealthySince = -1;
            priorBuffer = bufferMs;
            return cap != UNLIMITED ? new Decision(RESTORE, UNLIMITED, slow) : null;
        }
        if (currentBps <= 0) {
            lowSince = stallSince = healthySince = shortHealthySince = -1;
            priorBuffer = bufferMs;
            return null;
        }

        final boolean falling = priorBuffer >= 0 && priorBuffer - bufferMs >= 250;
        priorBuffer = bufferMs;
        final boolean pressure = playing && bufferMs < 1800 && slow > 0
                && slow * 100L < currentBps * 115L && (falling || bufferMs < 700);
        if (!pressure) lowSince = -1;
        else if (lowSince < 0) lowSince = now;
        if (!buffering || bufferMs >= 500) stallSince = -1;
        else if (stallSince < 0) stallSince = now;
        boolean stalled = stallSince >= 0 && now - stallSince >= 1500;
        boolean low = lowSince >= 0 && now - lowSince >= 1000;

        if ((stalled || low)
                && (lastChange < 0 || now - lastChange >= DOWN_COOLDOWN_MS)) {
            int below = 0;
            int affordable = 0;
            int ceiling = Math.min(currentBps, cap);
            // Choose an available supported lower rung, never force a format.
            for (int bps : ladder) {
                if (bps > 0 && bps < ceiling) {
                    below = Math.max(below, bps);
                    if (slow > 0 && bps * 3L <= slow * 2L)
                        affordable = Math.max(affordable, bps);
                }
            }
            if (below > 0) {
                return new Decision(stalled ? REBUFFER : LOW_RATE,
                        affordable > 0 ? affordable : (slow > 0 ? min : below), slow);
            }
        }

        // Release one rung at a time; require fresh repeated downloads and
        // continuous healthy buffer. For short live buffers use a longer
        // stable window and a stricter throughput margin.
        int nextRung = UNLIMITED;
        if (cap != UNLIMITED) {
            for (int bps : ladder) if (bps > cap) nextRung = Math.min(nextRung, bps);
        }
        boolean canRaise = cap != UNLIMITED && playing && !buffering
                && strong > 0 && currentBps <= cap && nextRung != UNLIMITED;
        boolean healthy = canRaise && bufferMs >= 4000 && strong * 2L >= nextRung * 3L;
        boolean shortHealthy = canRaise && bufferMs >= 2000 && strong >= nextRung * 2L;
        if (!healthy) healthySince = -1;
        else if (healthySince < 0) healthySince = now;
        if (!shortHealthy) shortHealthySince = -1;
        else if (shortHealthySince < 0) shortHealthySince = now;
        boolean stable = (healthySince >= 0 && now - healthySince >= UP_STABLE_MS)
                || (shortHealthySince >= 0 && now - shortHealthySince >= 25000);
        if (stable && lastChange >= 0 && now - lastChange >= UP_COOLDOWN_MS) {
            return new Decision(nextRung == max ? RESTORE : STEP_UP,
                    nextRung == max ? UNLIMITED : nextRung, strong);
        }
        return null;
    }

    void applied(long now, Decision decision) {
        cap = decision.capBps;
        lastChange = now;
        // Never reuse a pre-change download window for the next decision.
        suspend();
    }
}
