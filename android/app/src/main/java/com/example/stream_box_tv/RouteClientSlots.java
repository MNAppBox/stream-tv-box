package com.example.stream_box_tv;

import java.io.InterruptedIOException;
import java.util.EnumMap;
import java.util.concurrent.atomic.AtomicBoolean;
import java.util.function.Consumer;
import java.util.function.Predicate;

/**
 * Main-thread-only owner of at most two transport pools for one generation.
 * The default (unbound) pool is exclusive; ordinary direct and warm-direct
 * are different bindings and may never occupy separate physical slots.
 */
final class RouteClientSlots<T> {
    enum Lane { DEFAULT, DIRECT, WARM_DIRECT, VPN }

    private final EnumMap<Lane, T> entries = new EnumMap<>(Lane.class);
    private final Consumer<T> retire;
    private long generation;
    private boolean bound, prepared;

    RouteClientSlots(Consumer<T> retire) { this.retire = retire; }

    void prepare(long nextGeneration, boolean nextBound) {
        if (!prepared || generation != nextGeneration || bound != nextBound) {
            clear();
            generation = nextGeneration;
            bound = nextBound;
            prepared = true;
        }
    }

    T get(Lane lane) { return entries.get(lane); }

    void put(Lane lane, T value) {
        if (!prepared || value == null || bound == (lane == Lane.DEFAULT)) {
            throw new IllegalStateException("Incompatible playback pool");
        }
        if (lane == Lane.DIRECT) remove(Lane.WARM_DIRECT);
        if (lane == Lane.WARM_DIRECT) remove(Lane.DIRECT);
        T previous = entries.put(lane, value);
        if (previous != null && previous != value) retire.accept(previous);
    }

    void prune(Predicate<T> valid) {
        for (Lane lane : Lane.values()) {
            T value = entries.get(lane);
            if (value != null && !valid.test(value)) remove(lane);
        }
    }

    // After leaving playback entirely, retain bound pools no longer than
    // the existing socket keep-alive window (checked by a local timer).
    static boolean idleExpired(long since, long now) {
        return now >= since && now - since >= 60_000L;
    }

    boolean hasBoundPools() { return bound && !entries.isEmpty(); }
    int size() { return entries.size(); }

    private void remove(Lane lane) {
        T old = entries.remove(lane);
        if (old != null) retire.accept(old);
    }

    void clear() {
        for (Lane lane : Lane.values()) remove(lane);
    }

    /**
     * A session is not a pool. Permanently seal a retired session even if
     * an asynchronous loader tries to create a call after cancelAll.
     */
    static final class RequestScope {
        private final AtomicBoolean closed = new AtomicBoolean();
        void close() { closed.set(true); }
        void requireOpen() throws InterruptedIOException {
            if (closed.get()) throw new InterruptedIOException("Playback session closed");
        }
    }
}
