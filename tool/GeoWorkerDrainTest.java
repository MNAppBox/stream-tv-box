package com.example.stream_box_tv;

import java.util.Arrays;
import java.util.concurrent.CountDownLatch;
import java.util.concurrent.TimeUnit;
import java.util.concurrent.atomic.AtomicLong;

public final class GeoWorkerDrainTest {
    private static int checks;
    private static void equal(long[] actual, long... expected) {
        checks++;
        if (!Arrays.equals(actual, expected)) throw new AssertionError(
                Arrays.toString(actual) + " != " + Arrays.toString(expected));
    }
    private static void check(boolean ok) {
        checks++;
        if (!ok) throw new AssertionError("queue drain check");
    }
    private static void await(CountDownLatch latch) throws Exception {
        check(latch.await(5, TimeUnit.SECONDS));
    }
    public static void main(String[] args) throws Exception {
        AtomicLong clock = new AtomicLong();
        GeoWorkerDrain drain = new GeoWorkerDrain(clock::get);
        equal(drain.snapshot(), 0, 0, 0, 0, 0);
        GeoWorkerDrain.Ticket queued = drain.ticket();
        queued.retire(); queued.start(); queued.finish();
        equal(drain.snapshot(), 0, 0, 0, 0, 0);
        GeoWorkerDrain.Ticket completed = drain.ticket();
        completed.start(); completed.finish(); completed.retire();
        equal(drain.snapshot(), 0, 0, 0, 0, 0);
        GeoWorkerDrain.Ticket a = drain.ticket(), b = drain.ticket();
        a.start(); b.start(); a.retire(); a.retire();
        equal(drain.snapshot(), 1, 0, 1, 0, 0);
        clock.set(5_000_000L); b.retire();
        equal(drain.snapshot(), 2, 0, 2, 0, 0);
        clock.set(12_000_000L); a.finish(); a.finish();
        equal(drain.snapshot(), 2, 1, 1, 12, 12);
        clock.set(14_000_000L); b.finish();
        equal(drain.snapshot(), 2, 2, 0, 12, 9);
        GeoWorkerDrain.Ticket fast = drain.ticket();
        fast.start(); fast.retire(); fast.finish();
        equal(drain.snapshot(), 3, 3, 0, 12, 0);

        UrgentResonanceQueue queue = new UrgentResonanceQueue();
        CountDownLatch running = new CountDownLatch(2), release = new CountDownLatch(1);
        CountDownLatch successor = new CountDownLatch(2), successorRelease = new CountDownLatch(1);
        try {
            check(queue.begin("old", 1));
            for (String provider : new String[]{"a", "b"}) {
                check(queue.submit("old", provider, job -> {
                    running.countDown();
                    try { release.await(); }
                    catch (InterruptedException e) { Thread.currentThread().interrupt(); }
                }, () -> {}) == UrgentResonanceQueue.Admission.ACCEPTED);
            }
            await(running);
            queue.cancelObserved("old");
            equal(queue.drainSnapshot(), 2, 0, 2, 0, 0);
            queue.resetEngine();
            check(queue.begin("new", 1));
            for (String provider : new String[]{"a", "b"}) {
                check(queue.submit("new", provider, job -> {
                    successor.countDown();
                    try { successorRelease.await(); }
                    catch (InterruptedException e) { Thread.currentThread().interrupt(); }
                }, () -> {})
                        == UrgentResonanceQueue.Admission.ACCEPTED);
            }
            release.countDown();
            await(successor);
            long[] snapshot = queue.drainSnapshot();
            check(snapshot[0] == 2 && snapshot[1] == 2 && snapshot[2] == 0);
            check(snapshot[3] >= snapshot[4]);
        } finally {
            release.countDown();
            successorRelease.countDown();
            queue.close();
        }
        System.out.println("GeoWorkerDrain: " + checks + " checks passed");
    }
}
