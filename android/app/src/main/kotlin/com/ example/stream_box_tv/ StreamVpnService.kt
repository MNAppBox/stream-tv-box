package com.example.stream_box_tv

import android.content.Intent
import android.net.VpnService
import android.os.ParcelFileDescriptor

class StreamVpnService : VpnService() {
    private var vpnInterface: ParcelFileDescriptor? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        when (intent?.action) {
            ACTION_STOP -> {
                stopTunnel()
                stopSelf()
                return START_NOT_STICKY
            }
            ACTION_START, null -> {
                startTunnel()
                return START_STICKY
            }
        }
        return START_STICKY
    }

    private fun startTunnel() {
        if (vpnInterface != null) return
        val builder = Builder()
            .setSession("StreamBoxTV")
            .addAddress("172.16.0.2", 32)
            .addDnsServer("1.1.1.1")
            .setMtu(1280)
        vpnInterface = builder.establish()
    }

    private fun stopTunnel() {
        vpnInterface?.close()
        vpnInterface = null
    }

    override fun onDestroy() {
        stopTunnel()
        super.onDestroy()
    }

    companion object {
        const val ACTION_START = "com.example.stream_box_tv.action.START_VPN"
        const val ACTION_STOP = "com.example.stream_box_tv.action.STOP_VPN"
        const val EXTRA_ENDPOINT = "endpoint"
    }
}
