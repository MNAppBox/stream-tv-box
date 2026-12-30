package com.example.stream_box_tv;

// Standalone tests; no Android runtime or network required.
public final class AdaptiveQualityPolicyTest {
    private static final int LOW = 400_000, MED = 900_000, HD = 2_000_000, FHD = 4_000_000;
    private static final int[] LADDER = {HD, LOW, FHD, MED, MED};
    private static final int NONE = AdaptiveQualityPolicy.UNLIMITED;
    private static int checks;
    private static void eq(long actual, long expected) {
        checks++;
        if (actual != expected) throw new AssertionError("Check " + checks + ": " + actual + " != " + expected);
    }
    private static void absent(AdaptiveQualityPolicy.Decision value) {
        eq(value == null ? 0 : value.reason, 0);
    }
    private static void decision(AdaptiveQualityPolicy p, long now,
                                 AdaptiveQualityPolicy.Decision value, int reason, int cap) {
        if (value == null) throw new AssertionError("Expected decision at " + now);
        eq(value.reason, reason);
        eq(value.capBps, cap);
        p.applied(now, value);
        eq(p.cap(), cap);
    }
    private static void download(AdaptiveQualityPolicy p, long now, long bps) {
        p.sample(now, bps / 8, 1000);
    }
    private static AdaptiveQualityPolicy.Decision play(AdaptiveQualityPolicy p, long now,
                                                       long buffer, int bitrate) {
        return p.observe(now, true, false, buffer, bitrate, LADDER);
    }
    private static AdaptiveQualityPolicy.Decision stall(AdaptiveQualityPolicy p, long now,
                                                        int bitrate) {
        return p.observe(now, false, true, 0, bitrate, LADDER);
    }
    private static AdaptiveQualityPolicy capped() {
        AdaptiveQualityPolicy p = new AdaptiveQualityPolicy();
        absent(stall(p, 0, FHD));
        absent(stall(p, 1000, FHD));
        decision(p, 2000, stall(p, 2000, FHD), AdaptiveQualityPolicy.REBUFFER, HD);
        return p;
    }
    public static void main(String[] args) {
        AdaptiveQualityPolicy p = new AdaptiveQualityPolicy();
        eq(p.cap(), NONE);
        // No guessed speed or reaction to a single slow completion.
        absent(play(p, 0, 4000, FHD));
        download(p, 1000, 800_000);
        absent(play(p, 1000, 1200, FHD));
        absent(play(p, 2000, 500, FHD));
        download(p, 2000, 800_000);
        absent(play(p, 3000, 400, FHD));
        decision(p, 4000, play(p, 4000, 200, FHD), AdaptiveQualityPolicy.LOW_RATE, LOW);
        // One cap per cooldown; lowest rung cannot be reduced further.
        absent(stall(p, 5000, FHD));
        absent(stall(p, 6000, FHD));
        absent(stall(p, 7000, FHD));
        absent(stall(p, 8000, LOW));
        absent(stall(p, 9000, LOW));
        absent(stall(p, 10000, LOW));

        // Step up only with enough new samples and sustained buffer.
        for (long t = 11000; t <= 24000; t += 1000) {
            download(p, t, 3_000_000);
            AdaptiveQualityPolicy.Decision d = play(p, t, 5000, LOW);
            if (t == 24000) {
                // Three fresh samples at 13000, healthy window starts then:
                // 12000 ms reached at 25000, not yet.
                absent(d);
            } else absent(d);
        }
        download(p, 25000, 3_000_000);
        decision(p, 25000, play(p, 25000, 5000, LOW), AdaptiveQualityPolicy.STEP_UP, MED);

        // A sample from the previous cap must never be reused.
        for (long t = 26000; t <= 39000; t += 1000) {
            download(p, t, 8_000_000);
            absent(play(p, t, 6000, MED));
        }
        download(p, 40000, 8_000_000);
        decision(p, 40000, play(p, 40000, 6000, MED), AdaptiveQualityPolicy.STEP_UP, HD);
        for (long t = 41000; t <= 54000; t += 1000) {
            download(p, t, 8_000_000);
            absent(play(p, t, 6000, HD));
        }
        download(p, 55000, 8_000_000);
        decision(p, 55000, play(p, 55000, 6000, HD), AdaptiveQualityPolicy.RESTORE, NONE);

        // Fast healthy downloads and stable low-latency buffer = no cap.
        p = new AdaptiveQualityPolicy();
        for (long t = 0; t <= 20000; t += 1000) {
            download(p, t, 10_000_000);
            absent(play(p, t, 1500, FHD));
        }
        // One low observation then rebound must not cap.
        download(p, 21000, 500_000);
        download(p, 22000, 500_000);
        absent(play(p, 22000, 400, FHD));
        absent(play(p, 23000, 4500, FHD));
        absent(play(p, 24000, 400, FHD));
        absent(play(p, 25000, 2500, FHD));
        // Paused/focus suppressed: clear samples and continuity.
        p.suspend();
        absent(play(p, 26000, 400, FHD));
        absent(play(p, 27000, 300, FHD));
        absent(play(p, 28000, 200, FHD));

        // No action on a non-adaptive source or missing bitrate.
        p = new AdaptiveQualityPolicy();
        for (long t = 0; t <= 5000; t += 1000) {
            absent(p.observe(t, false, true, 0, FHD, new int[] {FHD}));
        }
        for (long t = 6000; t <= 10000; t += 1000) {
            absent(p.observe(t, false, true, 0, 0, LADDER));
        }
        // Stale downloads cannot predict a drop. Invalid samples ignored.
        p = new AdaptiveQualityPolicy();
        download(p, 0, 200_000);
        download(p, 1, 200_000);
        p.sample(7000, 0, 10);
        p.sample(8000, Long.MAX_VALUE, 1000);
        p.sample(8500, 100_000, 0);
        absent(play(p, 9000, 600, FHD));
        absent(play(p, 10000, 300, FHD));
        // No pressure after interruption from a skipped tick.
        p = new AdaptiveQualityPolicy();
        absent(stall(p, 0, FHD));
        absent(stall(p, 5000, FHD));
        absent(stall(p, 6000, FHD));
        decision(p, 7000, stall(p, 7000, FHD), AdaptiveQualityPolicy.REBUFFER, HD);

        // A cap never leaks across attempts. No restore from unknown ladder,
        // but a positively known single rung restores the baseline.
        p = capped();
        absent(p.observe(3000, true, false, 5000, HD, null));
        decision(p, 4000, p.observe(4000, true, false, 5000, HD, new int[] {FHD}),
                AdaptiveQualityPolicy.RESTORE, NONE);
        p = capped();
        eq(new AdaptiveQualityPolicy().cap(), NONE);
        eq(p.cap(), HD);
        // A pause during the up window requires a full new healthy window.
        for (long t = 3000; t <= 12000; t += 1000) {
            download(p, t, 10_000_000);
            absent(play(p, t, 5000, HD));
        }
        p.suspend();
        for (long t = 13000; t <= 26000; t += 1000) {
            download(p, t, 10_000_000);
            absent(play(p, t, 5000, HD));
        }
        download(p, 27000, 10_000_000);
        decision(p, 27000, play(p, 27000, 5000, HD), AdaptiveQualityPolicy.RESTORE, NONE);
        // A short live buffer can recover slowly, but only with twice the
        // next rung's bitrate for 25 continuous seconds.
        p = capped();
        for (long t = 3000; t <= 29000; t += 1000) {
            download(p, t, 9_000_000);
            absent(play(p, t, 2200, HD));
        }
        download(p, 30000, 9_000_000);
        decision(p, 30000, play(p, 30000, 2200, HD), AdaptiveQualityPolicy.RESTORE, NONE);
        // A normal six-second segment cadence is enough for safe recovery.
        p = capped();
        for (long t = 3000; t <= 26000; t += 1000) {
            if ((t - 3000) % 6000 == 0) download(p, t, 9_000_000);
            absent(play(p, t, 5000, HD));
        }
        download(p, 27000, 9_000_000);
        decision(p, 27000, play(p, 27000, 5000, HD), AdaptiveQualityPolicy.RESTORE, NONE);
        // A request already running when the cap changed cannot seed the
        // new cap's evidence window, even if its completion arrives later.
        p = capped();
        download(p, 2500, 400_000);
        download(p, 8000, 400_000);
        absent(play(p, 8000, 500, HD));
        absent(play(p, 9000, 400, HD));
        System.out.println("Phase 4B: " + checks + " native policy checks PASS");
    }
}
