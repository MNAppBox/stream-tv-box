package com.example.stream_box_tv;

/** Standalone test of the exact lease policy used by BoundPlaybackNetwork. */
public final class PlaybackRouteLeaseTest {
    private static int assertions;
    private static void expect(boolean actual, boolean expected) {
        assertions++;
        if (actual != expected) throw new AssertionError("case " + assertions);
    }

    public static void main(String[] args) {
        PlaybackRouteLease<String> vpn = new PlaybackRouteLease<>("vpn-1", true);
        expect(vpn.wantsVpn(), true);
        expect(vpn.check(new String("vpn-1"), true, true, true, false), true);
        expect(vpn.check("vpn-1", true, true, true, false), true);
        expect(vpn.check("vpn-2", true, true, true, false), false);
        expect(vpn.check("vpn-1", true, true, true, false), false);
        PlaybackRouteLease<String> direct = new PlaybackRouteLease<>("wifi", false);
        expect(direct.wantsVpn(), false);
        expect(direct.check("wifi", true, true, false, true), true);
        expect(direct.check("wifi", true, true, true, false), false);
        expect(direct.check("wifi", true, true, false, true), false);
        expect(new PlaybackRouteLease<>("wifi", false)
                .check(null, true, true, false, true), false);
        expect(new PlaybackRouteLease<>("wifi", false)
                .check("wifi", false, true, false, true), false);
        expect(new PlaybackRouteLease<>("wifi", false)
                .check("wifi", true, false, false, true), false);
        expect(new PlaybackRouteLease<>("wifi", false)
                .check("wifi", true, true, false, false), false);
        expect(new PlaybackRouteLease<>("vpn", true)
                .check("vpn", true, true, true, true), false);
        expect(new PlaybackRouteLease<>("vpn", true)
                .check("vpn", true, true, false, true), false);
        expect(new PlaybackRouteLease<>("vpn", true)
                .check("vpn", true, false, true, false), false);
        PlaybackRouteLease<String> revoked = new PlaybackRouteLease<>("wifi", false);
        revoked.revoke();
        expect(revoked.check("wifi", true, true, false, true), false);
        expect(revoked.isRevoked(), true);
        expect(PlaybackRouteLease.replaceClient(1, 1, false, false, false), false);
        expect(PlaybackRouteLease.replaceClient(1, 2, false, false, false), true);
        expect(PlaybackRouteLease.replaceClient(1, 1, true, false, false), true);
        expect(PlaybackRouteLease.replaceClient(1, 1, false, true, false), true);
        expect(PlaybackRouteLease.replaceClient(1, 1, true, true, true), false);
        expect(PlaybackRouteLease.replaceClient(1, 1, true, true, false), true);
        expect(PlaybackRouteLease.replaceClient(1, 2, true, true, true), true);
        expect(PlaybackRouteLease.sameLane(false, false, true, true), true);
        expect(PlaybackRouteLease.sameLane(false, false, true, false), false);
        expect(PlaybackRouteLease.sameLane(false, false, false, true), false);
        expect(PlaybackRouteLease.sameLane(true, false, false, true), false);
        expect(PlaybackRouteLease.sameLane(true, true, true, true), false);
        expect(PlaybackRouteLease.sameLane(true, true, false, false), true);
        System.out.println("PASS: " + assertions + " route lease assertions");
    }
}
