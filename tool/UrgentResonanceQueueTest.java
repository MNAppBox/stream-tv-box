package com.example.stream_box_tv;

import java.util.concurrent.CountDownLatch;
import java.util.concurrent.TimeUnit;
import java.util.concurrent.atomic.AtomicInteger;
import java.util.concurrent.atomic.AtomicReference;

public final class UrgentResonanceQueueTest {
    private static int checks;
    private static void check(boolean value, String name) {
        checks++;
        if (!value) throw new AssertionError(name);
    }

    private static void await(CountDownLatch latch) {
        try {
            if (!latch.await(5, TimeUnit.SECONDS)) throw new AssertionError("latch timeout");
        } catch (InterruptedException error) {
            Thread.currentThread().interrupt();
            throw new AssertionError(error);
        }
    }

    public static void main(String[] args) {
        UrgentResonanceQueue q = new UrgentResonanceQueue();
        CountDownLatch occupied = new CountDownLatch(2), release = new CountDownLatch(1);
        CountDownLatch completed = new CountDownLatch(2);
        CountDownLatch oldDone = new CountDownLatch(2);
        AtomicReference<Throwable> workerError = new AtomicReference<>();
        AtomicInteger cancelled = new AtomicInteger(), ran = new AtomicInteger(), active = new AtomicInteger(), peak = new AtomicInteger();
        AtomicReference<UrgentResonanceQueue.Job> old = new AtomicReference<>();
        AtomicReference<UrgentResonanceQueue.Job> first = new AtomicReference<>(), second = new AtomicReference<>();
        try {
            check(q.begin("old", 1), "begin old");
            for (String provider : new String[]{"a", "b"}) {
                check(q.submit("old", provider, job -> {
                    old.set(job);
                    peak.accumulateAndGet(active.incrementAndGet(), Math::max);
                    occupied.countDown();
                    try { await(release); }
                    catch (Throwable error) { workerError.compareAndSet(null, error); }
                    finally { active.decrementAndGet(); oldDone.countDown(); }
                }, cancelled::incrementAndGet) == UrgentResonanceQueue.Admission.ACCEPTED, "old accepted");
            }
            await(occupied);
            check(q.status("old")[1] == 2, "two workers");
            check(q.begin("new", 2), "supersede");
            check(cancelled.get() == 2, "old cancellation replies");
            for (String provider : new String[]{"a", "b"}) {
                check(q.submit("new", provider, job -> ran.incrementAndGet(),
                        cancelled::incrementAndGet) == UrgentResonanceQueue.Admission.ACCEPTED, "queued successor");
            }
            check(q.status("new")[0] == 2, "two pending");
            check(q.status("new")[1] == 0, "old workers not attributed");
            check(q.status("new")[2] == 2, "global workers visible");
            check(q.status("new")[3] == 2, "retired workers visible");
            check(q.submit("new", "a", job -> {}, () -> {}) == UrgentResonanceQueue.Admission.BUSY, "duplicate");
            check(q.submit("new", "c", job -> {}, () -> {}) == UrgentResonanceQueue.Admission.BUSY, "capacity");
            check(!q.begin("old", 1), "old begin rejected");
            check(q.submit("old", "a", job -> {}, () -> {}) == UrgentResonanceQueue.Admission.STALE, "old submit rejected");
            q.cancel("old");
            check(q.owns("new"), "old cancel inert");
            q.cancel("new");
            check(cancelled.get() == 4, "queued cancellation replies");
            check(!q.begin("new", 2), "cancelled group cannot reopen");
            check(q.begin("third", 3), "new group after cancellation");
            for (String provider : new String[]{"a", "b"}) {
                check(q.submit("third", provider, job -> {
                    peak.accumulateAndGet(active.incrementAndGet(), Math::max);
                    if (provider.equals("a")) first.set(job); else second.set(job);
                    active.decrementAndGet();
                    completed.countDown();
                }, cancelled::incrementAndGet) == UrgentResonanceQueue.Admission.ACCEPTED, "third accepted");
            }
            release.countDown();
            await(completed);
            await(oldDone);
            check(workerError.get() == null, "old workers completed without teardown interruption");
            check(ran.get() == 0, "cancelled queued jobs never ran");
            check(peak.get() == 2, "at most two workers");
            check(!old.get().finish(), "old completion rejected");
            check(first.get().finish() && second.get().finish(), "new completions accepted");
            check(!first.get().finish(), "duplicate completion rejected");
            check(q.status("third")[0] == 0 && q.status("third")[1] == 0, "empty group");
            check(q.beginBound("bound", 4, "netA"), "bound group admitted");
            check(q.ownsBound("bound", "netA"), "same handle owned");
            check(!q.ownsBound("bound", "netB"), "different handle rejected");
            check(!q.beginBound("bound", 4, "netB"), "duplicate cannot rebind");
            check(q.ownsBound("bound", "netA"), "original binding preserved");
            check(!q.beginBound("old", 1, "netB"), "obsolete group rejected");
            q.cancel("bound");
            check(!q.ownsBound("bound", "netA"), "cancel clears route ownership");
            check(!q.beginBound("bound", 4, "netA"), "cancelled group not reopened");
            check(q.beginBound("next", 5, "netB"), "new group new handle");
            check(!q.ownsBound("next", "netA"), "new group cannot accept old path");
            q.close();
            check(!q.begin("later", 6), "closed");
            System.out.println("UrgentResonanceQueue: " + checks + " checks passed");
        } finally {
            release.countDown();
            q.close();
        }
    }
}

