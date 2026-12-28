package com.example.stream_box_tv;

// Standalone regression test: javac -d out NeighborWarmGate.java NeighborWarmGateTest.java
// java -cp out com.example.stream_box_tv.NeighborWarmGateTest
public final class NeighborWarmGateTest {
    private static void eq(int actual, int expected) {
        if (actual != expected) throw new AssertionError(actual + " != " + expected);
    }
    public static void main(String[] args) {
        NeighborWarmGate gate = new NeighborWarmGate();
        if (gate.healthy(true, true, true, 5999)) throw new AssertionError();
        if (gate.healthy(false, true, true, 9000)) throw new AssertionError();
        if (!gate.healthy(true, true, true, 6000)) throw new AssertionError();
        eq(gate.observe(0, true, 2), -1);
        eq(gate.observe(2999, true, 2), -1);
        eq(gate.observe(3000, false, 2), -1);
        eq(gate.observe(4000, true, 2), -1);
        eq(gate.observe(7000, true, 2), 0);
        eq(gate.observe(21999, true, 2), -1);
        eq(gate.observe(22000, true, 2), 1);
        eq(gate.observe(40000, true, 2), -1);
        gate.reset();
        eq(gate.observe(40001, true, 1), -1);
        eq(gate.observe(43001, true, 1), 0);
        gate.reset();
        eq(gate.observe(44000, true, 1), -1);
        eq(gate.observe(47000, true, 1), -1);
        eq(gate.observe(58001, true, 1), 0);
        System.out.println("PASS: health, stability, cancellation, limits, cooldown");
    }
}
