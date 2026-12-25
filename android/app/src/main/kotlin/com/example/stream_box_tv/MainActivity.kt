package com.example.stream_box_tv

import android.app.Activity
import android.content.Context
import android.content.Intent
import android.net.VpnService
import com.wireguard.android.backend.GoBackend
import com.wireguard.android.backend.Tunnel
import com.wireguard.config.Config
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.util.concurrent.Executors

object Wg : Tunnel {
    private var backend: GoBackend? = null
    val executor = Executors.newSingleThreadExecutor()
    override fun getName() = "streambox"
    override fun onStateChange(newState: Tunnel.State) {}
    fun backend(context: Context) =
        backend ?: GoBackend(context.applicationContext).also { backend = it }
}

class MainActivity : FlutterActivity() {
    private val requestCode = 2408
    private var pendingResult: MethodChannel.Result? = null
    private var pendingConfig: String? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "com.example.stream_box_tv/vpn")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "start" -> {
                        if (pendingResult != null) {
                            result.error("busy", "Permission request already open", null)
                            return@setMethodCallHandler
                        }
                        pendingConfig = call.argument<String>("config")
                        pendingResult = result
                        val intent = VpnService.prepare(this)
                        if (intent != null) startActivityForResult(intent, requestCode) else connect()
                    }
                    "stop" -> setTunnel(Tunnel.State.DOWN, null, result)
                    else -> result.notImplemented()
                }
            }
    }

    private fun connect() {
        val result = pendingResult ?: return
        pendingResult = null
        setTunnel(Tunnel.State.UP, pendingConfig, result)
    }

    private fun setTunnel(state: Tunnel.State, text: String?, result: MethodChannel.Result) {
        Wg.executor.execute {
            try {
                val config = text?.let { Config.parse(it.byteInputStream()) }
                val newState = Wg.backend(this).setState(Wg, state, config)
                runOnUiThread { result.success(newState == Tunnel.State.UP) }
            } catch (e: Exception) {
                runOnUiThread { result.error("vpn", e.toString(), null) }
            }
        }
    }

    override fun onActivityResult(code: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(code, resultCode, data)
        if (code != requestCode) return
        if (resultCode == Activity.RESULT_OK) {
            connect()
        } else {
            pendingResult?.success(false)
            pendingResult = null
        }
    }
}