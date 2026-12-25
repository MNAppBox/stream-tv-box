package com.example.stream_box_tv

import android.app.Activity
import android.content.Intent
import android.net.VpnService
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    private val channelName = "com.example.stream_box_tv/vpn"
    private val vpnRequestCode = 2408
    private var pendingResult: MethodChannel.Result? = null
    private var pendingEndpoint: String = "engage.cloudflareclient.com:2408"

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, channelName)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "startVpn" -> {
                        pendingEndpoint =
                            call.argument<String>("endpoint")
                                ?: "engage.cloudflareclient.com:2408"
                        startVpnFlow(result)
                    }
                    "stopVpn" -> {
                        stopVpnFlow(result)
                    }
                    else -> result.notImplemented()
                }
            }
    }

    private fun startVpnFlow(result: MethodChannel.Result) {
        val prepareIntent = VpnService.prepare(this)
        if (prepareIntent != null) {
            pendingResult = result
            startActivityForResult(prepareIntent, vpnRequestCode)
            return
        }
        launchTunnelService()
        result.success(true)
    }

    private fun stopVpnFlow(result: MethodChannel.Result) {
        val intent = Intent(this, StreamVpnService::class.java).apply {
            action = StreamVpnService.ACTION_STOP
        }
        startService(intent)
        result.success(false)
    }

    private fun launchTunnelService() {
        val intent = Intent(this, StreamVpnService::class.java).apply {
            action = StreamVpnService.ACTION_START
            putExtra(StreamVpnService.EXTRA_ENDPOINT, pendingEndpoint)
        }
        startService(intent)
    }

    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode == vpnRequestCode) {
            val granted = resultCode == Activity.RESULT_OK
            if (granted) {
                launchTunnelService()
            }
            pendingResult?.success(granted)
            pendingResult = null
        }
    }
}
