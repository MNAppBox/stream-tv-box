package com.example.stream_box_tv;

import java.io.InterruptedIOException;
import java.util.ArrayList;
import java.util.List;
import java.util.concurrent.CountDownLatch;
import java.util.concurrent.atomic.AtomicBoolean;

/** JVM-only policy checks. Does not perform HTTP or claim Android route proof. */
public final class RouteClientSlotsTest {
    private static int assertions;
    private static void expect(boolean condition) {
        assertions++;
        if (!condition) throw new AssertionError("case " + assertions);
    }

    private static final class Pool {
        boolean valid = true;
        int retirements;
    }

    private static void requireClosed(RouteClientSlots.RequestScope scope) throws Exception {
        try {
            scope.requireOpen();
            throw new AssertionError("Closed scope accepted a late request");
        } catch (InterruptedIOException expected) {
            expect(true);
        }
    }

    public static void main(String[] args) throws Exception {
        var direct = RouteClientSlots.Lane.DIRECT;
        var warm = RouteClientSlots.Lane.WARM_DIRECT;
        var vpn = RouteClientSlots.Lane.VPN;
        var normal = RouteClientSlots.Lane.DEFAULT;
        List<Pool> retired = new ArrayList<>();
        RouteClientSlots<Pool> slots = new RouteClientSlots<>(p -> {
            p.retirements++;
            p.valid = false;
            retired.add(p);
        });

        Pool physical = new Pool(), tunnel = new Pool();
        slots.prepare(6, true);
        slots.put(warm, physical);
        slots.put(vpn, tunnel);
        // Alternation must never retire either valid pool.
        for (int i = 0; i < 50; i++) {
            slots.prepare(6, true);
            slots.prune(p -> p.valid);
            expect(slots.get(warm) == physical);
            expect(slots.get(vpn) == tunnel);
            expect(slots.size() == 2);
            expect(retired.isEmpty());
        }
        expect(slots.hasBoundPools());
        expect(slots.get(normal) == null);
        expect(slots.get(direct) == null);

        // Physical network loss invalidates only its captured binding.
        physical.valid = false;
        slots.prune(p -> p.valid);
        expect(slots.get(warm) == null);
        expect(physical.retirements == 1);
        expect(slots.get(vpn) == tunnel);
        expect(tunnel.retirements == 0);
        Pool replacement = new Pool();
        slots.put(warm, replacement);
        expect(slots.size() == 2);
        // VPN network loss invalidates that lane immediately on observation.
        tunnel.valid = false;
        slots.prune(p -> p.valid);
        expect(slots.get(vpn) == null);
        expect(tunnel.retirements == 1);
        expect(slots.get(warm) == replacement);
        // A new tunnel generation cannot resurrect either old pool.
        Pool newVpn = new Pool();
        slots.put(vpn, newVpn);
        slots.prepare(7, true);
        expect(slots.size() == 0);
        expect(replacement.retirements == 1);
        expect(newVpn.retirements == 1);
        expect(!slots.hasBoundPools());

        // DIRECT and WARM_DIRECT must not live together, even on a bad caller.
        Pool d = new Pool(), w = new Pool(), v = new Pool();
        slots.put(direct, d);
        slots.put(vpn, v);
        slots.put(warm, w);
        expect(slots.get(direct) == null);
        expect(d.retirements == 1);
        expect(slots.get(warm) == w);
        expect(slots.get(vpn) == v);
        expect(slots.size() == 2);
        try {
            slots.put(normal, new Pool());
            throw new AssertionError("Default pool admitted in bound mode");
        } catch (IllegalStateException expected) { expect(true); }
        // Opt-out / legacy warmup mode is exclusive, even in same generation.
        slots.prepare(7, false);
        expect(w.retirements == 1);
        expect(v.retirements == 1);
        Pool unbound = new Pool();
        slots.put(normal, unbound);
        slots.prepare(7, false);
        expect(slots.get(normal) == unbound);
        expect(!slots.hasBoundPools());
        try {
            slots.put(vpn, new Pool());
            throw new AssertionError("VPN pool admitted in unbound mode");
        } catch (IllegalStateException expected) { expect(true); }
        slots.prepare(7, true);
        expect(unbound.retirements == 1);
        expect(slots.size() == 0);
        Pool last = new Pool();
        slots.put(vpn, last);
        slots.clear();
        slots.clear();
        expect(last.retirements == 1);
        expect(slots.size() == 0);
        expect(!slots.hasBoundPools());
        for (Pool p : retired) expect(p.retirements == 1);

        // No idle expiry before the bounded 60-second inactivity window.
        expect(!RouteClientSlots.idleExpired(1000, 60_999));
        expect(RouteClientSlots.idleExpired(1000, 61_000));
        expect(RouteClientSlots.idleExpired(1000, 65_000));
        expect(!RouteClientSlots.idleExpired(1000, 999));

        var old = new RouteClientSlots.RequestScope();
        var next = new RouteClientSlots.RequestScope();
        old.requireOpen();
        next.requireOpen();
        CountDownLatch start = new CountDownLatch(1);
        AtomicBoolean rejected = new AtomicBoolean();
        Thread lateLoader = new Thread(() -> {
            try {
                start.await();
                old.requireOpen();
            } catch (InterruptedIOException expected) {
                rejected.set(true);
            } catch (InterruptedException interrupted) {
                Thread.currentThread().interrupt();
            }
        });
        lateLoader.start();
        old.close();
        start.countDown();
        lateLoader.join();
        expect(rejected.get());
        requireClosed(old);
        old.close();
        requireClosed(old);
        next.requireOpen();
        next.close();
        requireClosed(next);

        System.out.println("PASS: " + assertions + " dual route slot / scope assertions");
    }
}
