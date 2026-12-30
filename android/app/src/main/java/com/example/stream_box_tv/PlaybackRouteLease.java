package com.example.stream_box_tv;

/** One immutable network + route intent. A revoked lease is never revived. */
final class PlaybackRouteLease<T> {
    private final T network;
    private final boolean vpn;
    private boolean revoked;

    PlaybackRouteLease(T network, boolean vpn) {
        if (network == null) throw new IllegalArgumentException("Network missing");
        this.network = network;
        this.vpn = vpn;
    }

    synchronized boolean check(T active, boolean internet, boolean validated,
                               boolean vpnTransport, boolean notVpnCapability) {
        if (!revoked && (!network.equals(active) || !internet || !validated
                || vpnTransport != vpn || notVpnCapability == vpn)) {
            revoked = true;
        }
        return !revoked;
    }

    static boolean replaceClient(long oldTunnel, long requestedTunnel,
                                 boolean requestedBound, boolean hasLease,
                                 boolean validLease) {
        return oldTunnel != requestedTunnel || requestedBound != hasLease
                || (requestedBound && !validLease);
    }

    static boolean sameLane(boolean requestedVpn, boolean capturedVpn,
                            boolean requestedWarm, boolean capturedWarm) {
        return requestedVpn == capturedVpn && requestedWarm == capturedWarm
                && !(requestedVpn && requestedWarm);
    }

    synchronized boolean isRevoked() { return revoked; }

    synchronized void revoke() { revoked = true; }

    boolean wantsVpn() { return vpn; }
}
