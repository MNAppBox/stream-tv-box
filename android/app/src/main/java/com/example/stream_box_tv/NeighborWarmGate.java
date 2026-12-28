package com.example.stream_box_tv;

// Main-thread policy. A warm request never owns the playback lifecycle.
final class NeighborWarmGate {
    private long stableSince = -1;
    private long lastStart = -1;
    private int next;

    void reset() {
        stableSince = -1;
        next = 0;
        // Keep the cooldown across channel changes.
    }

    boolean healthy(boolean playing, boolean frame, boolean ready, long bufferMs) {
        return playing && frame && ready && bufferMs >= 6000;
    }

    int observe(long now, boolean healthy, int count) {
        if (!healthy) {
            stableSince = -1;
            return -1;
        }
        if (stableSince < 0) stableSince = now;
        if (now - stableSince < 3000 || next >= count
                || (lastStart >= 0 && now - lastStart < 15000)) return -1;
        lastStart = now;
        return next++;
    }
}
