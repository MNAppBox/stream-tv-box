package com.example.stream_box_tv;

import java.net.UnknownHostException;
import java.util.concurrent.CountDownLatch;
import java.util.concurrent.TimeUnit;

/** One DNS lookup. Cancellation releases the application worker even if the
 * platform resolver never calls back. Late results cannot reopen the gate. */
final class GeoDnsWait<T> {
    private final CountDownLatch done = new CountDownLatch(1);
    private final Runnable cancelResolver;
    private boolean terminal, cancelled;
    private T answer;

    GeoDnsWait(Runnable cancelResolver) {
        this.cancelResolver = cancelResolver;
    }

    synchronized void complete(T value) {
        if (terminal) return;
        terminal = true;
        answer = value;
        done.countDown();
    }

    /** True only when this call closed a still-pending DNS gate. */
    boolean cancel() {
        final boolean pending;
        synchronized (this) {
            if (cancelled) return false;
            pending = !terminal;
            cancelled = true;
            terminal = true;
            answer = null;
            done.countDown();
        }
        try { cancelResolver.run(); } catch (RuntimeException ignored) {
            // The application wait has already been released.
        }
        return pending;
    }

    T await(long timeoutMs) throws UnknownHostException {
        try {
            if (!done.await(timeoutMs, TimeUnit.MILLISECONDS)) {
                cancel();
                throw failure();
            }
        } catch (InterruptedException error) {
            Thread.currentThread().interrupt();
            cancel();
            throw failure();
        }
        synchronized (this) {
            if (cancelled || answer == null) throw failure();
            return answer;
        }
    }

    static UnknownHostException failure() {
        return new UnknownHostException("Bound geo DNS unavailable");
    }
}
