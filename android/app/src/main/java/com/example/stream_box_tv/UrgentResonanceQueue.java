package com.example.stream_box_tv;

import java.util.ArrayList;
import java.util.HashMap;
import java.util.Map;
import java.util.Set;
import java.util.concurrent.ConcurrentHashMap;
import java.util.concurrent.ArrayBlockingQueue;
import java.util.concurrent.RejectedExecutionException;
import java.util.concurrent.ThreadPoolExecutor;
import java.util.concurrent.TimeUnit;
import java.util.function.Consumer;
import java.util.function.BooleanSupplier;

/** Two geo workers, at most two waiting probes. Control methods run on the
 * activity thread; workers publish completion back to that thread. */
public final class UrgentResonanceQueue {
    private static final int CAPACITY = 2;
    private final ThreadPoolExecutor executor = new ThreadPoolExecutor(
            CAPACITY, CAPACITY, 0, TimeUnit.MILLISECONDS,
            new ArrayBlockingQueue<>(CAPACITY));
    private final Map<String, Job> jobs = new HashMap<>();
    private final Set<Job> executing = ConcurrentHashMap.newKeySet();
    // Monotonic, activity-lifetime job drain observations. No additional
    // worker, timer, DNS call or scheduler admission.
    private final GeoWorkerDrain drain = new GeoWorkerDrain();
    private String token, networkHandle;
    private boolean closed;
    private long lastSequence;

    public enum Admission { ACCEPTED, STALE, BUSY }

    public final class Job implements Runnable {
        private final String group, provider;
        private final Consumer<Job> operation;
        private final BooleanSupplier cancellation;
        private volatile boolean cancelled, started;
        private final GeoWorkerDrain.Ticket drainTicket = drain.ticket();

        private Job(String group, String provider, Consumer<Job> operation,
                    BooleanSupplier cancellation) {
            this.group = group;
            this.provider = provider;
            this.operation = operation;
            this.cancellation = cancellation;
        }

        @Override public void run() {
            drainTicket.start();
            executing.add(this);
            started = true;
            try {
                if (!cancelled) operation.accept(this);
            } finally {
                executing.remove(this);
                drainTicket.finish();
            }
        }

        /** Activity thread only. Cancellation has already replied. */
        public boolean finish() {
            if (cancelled || !owns(group) || jobs.get(provider) != this)
                return false;
            jobs.remove(provider);
            return true;
        }

        private boolean cancel() {
            cancelled = true;
            drainTicket.retire();
            executor.remove(this);
            try { return cancellation.getAsBoolean(); } catch (RuntimeException ignored) {
                // A detached Flutter result must not prevent other cancellations.
                return false;
            }
        }
    }

    public boolean owns(String group) {
        return !closed && group != null && group.equals(token);
    }

    public boolean ownsBound(String group, String handle) {
        return owns(group) && handle != null && handle.equals(networkHandle);
    }

    public boolean begin(String group, long sequence) {
        return beginBound(group, sequence, null);
    }

    public boolean beginBound(String group, long sequence, String handle) {
        if (closed || group == null || group.isEmpty()) return false;
        if (owns(group)) return sequence == lastSequence &&
                java.util.Objects.equals(networkHandle, handle);
        if (sequence <= lastSequence) return false;
        lastSequence = sequence;
        cancelAll();
        token = group;
        networkHandle = handle;
        return true;
    }

    public Admission submit(String group, String provider,
                            Consumer<Job> operation, Runnable cancellation) {
        return submitObserved(group, provider, operation, () -> {
            cancellation.run();
            return false;
        });
    }

    /** Cancellation callback returns whether it closed a pending DNS gate. */
    public Admission submitObserved(String group, String provider,
                            Consumer<Job> operation, BooleanSupplier cancellation) {
        if (!owns(group)) return Admission.STALE;
        if (jobs.containsKey(provider) || jobs.size() >= CAPACITY)
            return Admission.BUSY;
        Job job = new Job(group, provider, operation, cancellation);
        jobs.put(provider, job);
        try {
            executor.execute(job);
            return Admission.ACCEPTED;
        } catch (RejectedExecutionException ignored) {
            jobs.remove(provider, job);
            return Admission.BUSY;
        }
    }

    public void cancel(String group) {
        if (owns(group)) cancelAll();
    }

    /** No new wait: snapshots of this group's executing workers around
     * existing cancellation, with number of pending DNS gates closed.
     * A stale token never cancels or observes a successor. */
    public int[] cancelObserved(String group) {
        if (!owns(group)) return new int[] {0};
        int before = executingCount(group);
        token = null;
        networkHandle = null;
        ArrayList<Job> old = new ArrayList<>(jobs.values());
        jobs.clear();
        int dns = 0;
        for (Job job : old) if (job.cancel()) dns++;
        int after = executingCount(group);
        int[] global = executingStatus();
        return new int[] {1, old.size(), dns, before, after, global[0], global[1]};
    }

    private int executingCount(String group) {
        int count = 0;
        for (Job job : executing) if (group.equals(job.group)) count++;
        return count;
    }

    public void cancelAll() {
        token = null;
        networkHandle = null;
        ArrayList<Job> old = new ArrayList<>(jobs.values());
        jobs.clear();
        for (Job job : old) job.cancel();
    }

    /** Owned pending/started probes, then global executing/retired workers.
     * Global counts are a concurrent snapshot, not an atomic history. */
    public int[] status(String group) {
        if (!owns(group)) return new int[] {-1, -1, -1, -1};
        int pending = 0, running = 0;
        for (Job job : jobs.values()) {
            if (job.started) running++;
            else pending++;
        }
        int[] global = executingStatus();
        return new int[] {pending, running, global[0], global[1]};
    }

    private int[] executingStatus() {
        int active = 0, retired = 0;
        for (Job job : executing) {
            active++;
            if (job.cancelled) retired++;
        }
        return new int[] {active, retired};
    }

    /** [retired while running, exited, outstanding, maximum ms, last ms].
     * Activity-lifetime totals intentionally survive a Flutter engine reset. */
    public long[] drainSnapshot() {
        return drain.snapshot();
    }

    public void resetEngine() {
        cancelAll();
        lastSequence = 0;
    }

    public void close() {
        closed = true;
        cancelAll();
        executor.shutdownNow();
    }
}

