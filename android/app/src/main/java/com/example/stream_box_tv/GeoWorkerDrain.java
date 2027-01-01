package com.example.stream_box_tv;

import java.util.concurrent.TimeUnit;
import java.util.function.LongSupplier;

/** Counts only jobs observed running at cancellation; queue-only jobs are
 * excluded. A drained job has returned from its application worker body,
 * not necessarily from the Android resolver. No retained job collection. */
public final class GeoWorkerDrain {
    private final LongSupplier nanoTime;
    private long retired, finished, maxMs, lastMs;

    public GeoWorkerDrain() { this(System::nanoTime); }
    GeoWorkerDrain(LongSupplier nanoTime) { this.nanoTime = nanoTime; }

    public Ticket ticket() { return new Ticket(); }

    public final class Ticket {
        private boolean running, done, cancelled, counted;
        private long retiredAt;

        public void start() {
            synchronized (GeoWorkerDrain.this) {
                if (!done && !cancelled) running = true;
            }
        }

        public void retire() {
            synchronized (GeoWorkerDrain.this) {
                if (cancelled) return;
                cancelled = true;
                if (!running || done) return;
                counted = true;
                retiredAt = nanoTime.getAsLong();
                retired++;
            }
        }

        public void finish() {
            synchronized (GeoWorkerDrain.this) {
                if (done) return;
                done = true;
                running = false;
                if (!counted) return;
                lastMs = TimeUnit.NANOSECONDS.toMillis(
                        Math.max(0L, nanoTime.getAsLong() - retiredAt));
                maxMs = Math.max(maxMs, lastMs);
                finished++;
            }
        }
    }

    public synchronized long[] snapshot() {
        return new long[] { retired, finished, retired - finished, maxMs, lastMs };
    }
}
