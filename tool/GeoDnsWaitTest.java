package com.example.stream_box_tv;

import java.net.UnknownHostException;
import java.util.concurrent.CountDownLatch;
import java.util.concurrent.TimeUnit;
import java.util.concurrent.atomic.AtomicInteger;
import java.util.concurrent.atomic.AtomicReference;

public final class GeoDnsWaitTest {
    private static int checks;
    private static void check(boolean value, String name) {
        checks++;
        if (!value) throw new AssertionError(name);
    }

    private static void rejects(GeoDnsWait<String> wait, long timeout) {
        try {
            wait.await(timeout);
            throw new AssertionError("Unexpected DNS answer");
        } catch (UnknownHostException expected) {
            // Expected fail-closed.
        }
    }

    public static void main(String[] args) throws Exception {
        AtomicInteger cancelled = new AtomicInteger();
        GeoDnsWait<String> ready = new GeoDnsWait<>(cancelled::incrementAndGet);
        ready.complete("answer");
        check("answer".equals(ready.await(300)), "success");
        check(!ready.cancel(), "completed gate not counted");
        ready.complete("late");
        rejects(ready, 300);
        check(!ready.cancel(), "duplicate gate not counted");
        check(cancelled.get() == 1, "idempotent cancellation");
        GeoDnsWait<String> expired = new GeoDnsWait<>(cancelled::incrementAndGet);
        rejects(expired, 10);
        expired.complete("late");
        rejects(expired, 300);
        check(cancelled.get() == 2, "timeout cancels resolver");
        GeoDnsWait<String> failed = new GeoDnsWait<>(() -> {});
        failed.complete(null);
        failed.complete("late");
        rejects(failed, 300);
        check(true, "failure cannot reopen");
        GeoDnsWait<String> throwing = new GeoDnsWait<>(() -> { throw new IllegalStateException(); });
        throwing.cancel();
        rejects(throwing, 300);
        check(true, "cancellation hook failure cannot reopen");
        UrgentResonanceQueue q = new UrgentResonanceQueue();
        CountDownLatch occupied = new CountDownLatch(2), successors = new CountDownLatch(2);
        CountDownLatch oldDone = new CountDownLatch(2);
        AtomicInteger oldExited = new AtomicInteger();
        AtomicReference<Throwable> workerError = new AtomicReference<>();
        try {
            check(q.begin("old", 1), "old group");
            GeoDnsWait<String> a = new GeoDnsWait<>(() -> {});
            GeoDnsWait<String> b = new GeoDnsWait<>(() -> {});
            for (GeoDnsWait<String> gate : java.util.Arrays.asList(a, b)) {
                check(q.submitObserved("old", gate == a ? "a" : "b", job -> {
                    occupied.countDown();
                    try { rejects(gate, 30000); oldExited.incrementAndGet(); }
                    catch (Throwable error) { workerError.set(error); }
                    finally { oldDone.countDown(); }
                }, gate::cancel) == UrgentResonanceQueue.Admission.ACCEPTED, "old worker");
            }
            check(occupied.await(5, TimeUnit.SECONDS), "both occupied");
            int[] cancelledGroup = q.cancelObserved("old");
            check(cancelledGroup[0] == 1 && cancelledGroup[1] == 2, "owned cancellation snapshot");
            check(cancelledGroup[2] == 2, "both pending gates counted");
            check(cancelledGroup[3] == 2 && cancelledGroup[4] >= 0
                    && cancelledGroup[4] <= 2, "worker snapshots");
            check(cancelledGroup[5] >= 0 && cancelledGroup[5] <= 2 &&
                    cancelledGroup[6] == cancelledGroup[5], "global retired snapshot");
            check(q.begin("new", 2), "supersede");
            check(q.cancelObserved("old")[0] == 0 && q.owns("new"),
                    "stale cancellation cannot observe or cancel successor");
            for (String provider : new String[]{"a", "b"}) {
                check(q.submit("new", provider, job -> successors.countDown(), () -> {})
                        == UrgentResonanceQueue.Admission.ACCEPTED, "successor accepted");
            }
            check(successors.await(5, TimeUnit.SECONDS), "successors run without old DNS callbacks");
            check(oldDone.await(5, TimeUnit.SECONDS) && oldExited.get() == 2
                    && workerError.get() == null, "both old workers exited");
            a.complete("late");
            b.complete("late");
            rejects(a, 300);
            rejects(b, 300);
            check(true, "old answers rejected");
        } finally {
            q.close();
        }
        System.out.println("GeoDnsWait: " + checks + " checks passed");
    }
}
