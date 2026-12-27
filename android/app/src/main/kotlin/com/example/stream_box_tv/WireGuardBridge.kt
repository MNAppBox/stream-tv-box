package com.example.stream_box_tv

import android.app.Activity
import android.content.Context
import android.content.Intent
import android.net.ConnectivityManager
import android.net.NetworkCapabilities
import android.net.VpnService
import android.util.AtomicFile
import com.wireguard.android.backend.GoBackend
import com.wireguard.android.backend.Tunnel
import com.wireguard.config.Config
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import java.io.ByteArrayOutputStream
import java.io.File
import java.util.concurrent.Executors

/** The backend belongs to the process, not to the activity or a Flutter widget. */
internal class WireGuardBridge(
    private val activity: Activity,
    messenger: BinaryMessenger
) {
    companion object {
        private const val IMPORT = 48120
        private const val PERMISSION = 48121
        private const val MAX_BYTES = 65536
        private val worker = Executors.newSingleThreadExecutor()
        private var backend: GoBackend? = null
        private val tunnel = object : Tunnel {
            override fun getName() = "StreamBoxWG"
            override fun onStateChange(newState: Tunnel.State) = Unit
        }
    }

    private val context = activity.applicationContext
    private val file = AtomicFile(File(context.noBackupFilesDir, "streambox-wg.conf"))
    private val channel = MethodChannel(messenger, "stream_box_tv/wireguard")
    private var pending: MethodChannel.Result? = null
    private var pendingCode = 0

    init {
        channel.setMethodCallHandler { call, result ->
            try {
                when (call.method) {
                    "hasProfile" -> work(result) { file.baseFile.isFile }
                    "import" -> launch(
                        Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
                            addCategory(Intent.CATEGORY_OPENABLE)
                            type = "*/*"
                        }, IMPORT, result
                    )
                    "remove" -> work(result) { file.delete(); true }
                    "start" -> {
                        val permission = VpnService.prepare(activity)
                        if (permission == null) start(result)
                        else launch(permission, PERMISSION, result)
                    }
                    "stop" -> work(result) {
                        val engine = backend
                        if (engine != null) {
                            val wasUp = engine.getState(tunnel) == Tunnel.State.UP
                            check(engine.setState(tunnel, Tunnel.State.DOWN, null) == Tunnel.State.DOWN)
                            if (wasUp) {
                                val deadline = android.os.SystemClock.elapsedRealtime() + 2500
                                while (vpnNetwork() && android.os.SystemClock.elapsedRealtime() < deadline) {
                                    Thread.sleep(50)
                                }
                                check(!vpnNetwork())
                            }
                        }
                        true
                    }
                    "status" -> work(result) { status() }
                    else -> result.notImplemented()
                }
            } catch (_: Exception) {
                result.error("WG_OPERATION", "WireGuard nicht verfügbar", null)
            }
        }
    }

    private fun work(result: MethodChannel.Result, block: () -> Any?) {
        worker.execute {
            try {
                val value = block()
                activity.runOnUiThread { result.success(value) }
            } catch (_: Exception) {
                activity.runOnUiThread {
                    result.error("WG_OPERATION", "WireGuard-Vorgang fehlgeschlagen", null)
                }
            } catch (_: LinkageError) {
                activity.runOnUiThread {
                    result.error("WG_LIBRARY", "WireGuard-Bibliothek nicht verfügbar", null)
                }
            }
        }
    }

    @Suppress("DEPRECATION")
    private fun launch(intent: Intent, code: Int, result: MethodChannel.Result) {
        if (pending != null) {
            result.error("WG_BUSY", "Ein Dialog ist bereits geöffnet", null)
            return
        }
        pending = result
        pendingCode = code
        try {
            activity.startActivityForResult(intent, code)
        } catch (_: Exception) {
            pending = null
            pendingCode = 0
            result.error("WG_DIALOG", "Dateiauswahl/VPN-Freigabe nicht verfügbar", null)
        }
    }

    fun activityResult(code: Int, resultCode: Int, data: Intent?): Boolean {
        if (code != IMPORT && code != PERMISSION) return false
        if (code != pendingCode) return true
        val result = pending ?: return true
        pending = null
        pendingCode = 0
        if (resultCode != Activity.RESULT_OK) {
            result.success(false)
            return true
        }
        if (code == PERMISSION) {
            start(result)
        } else {
            val uri = data?.data
            if (uri == null) {
                result.success(false)
                return true
            }
            work(result) {
                val raw = context.contentResolver.openInputStream(uri)?.use { input ->
                    val out = ByteArrayOutputStream()
                    val buffer = ByteArray(4096)
                    while (true) {
                        val n = input.read(buffer)
                        if (n < 0) break
                        require(out.size() + n <= MAX_BYTES)
                        out.write(buffer, 0, n)
                    }
                    out.toByteArray()
                } ?: error("No profile")
                // Validate before replacing a previously working profile.
                parse(raw)
                val output = file.startWrite()
                try {
                    output.write(raw)
                    file.finishWrite(output)
                } catch (e: Exception) {
                    file.failWrite(output)
                    throw e
                } finally {
                    raw.fill(0)
                }
                true
            }
        }
        return true
    }

    private fun parse(raw: ByteArray): Config {
        require(raw.isNotEmpty() && raw.size <= MAX_BYTES)
        // Do not honor imported per-app exclusions; only our package may use it.
        val lines = raw.toString(Charsets.UTF_8).removePrefix("\uFEFF").lines()
        val clean = buildString {
            for (line in lines) {
                val visible = line.substringBefore('#').trim()
                val key = visible.substringBefore('=').trim()
                if (key.equals("IncludedApplications", true) ||
                    key.equals("ExcludedApplications", true)) continue
                append(line).append('\n')
                if (visible.equals("[Interface]", true)) {
                    append("IncludedApplications = ").append(context.packageName).append('\n')
                }
            }
        }
        val config = clean.byteInputStream().use { Config.parse(it) }
        val iface = config.getInterface()
        require(iface.includedApplications == setOf(context.packageName))
        require(iface.excludedApplications.isEmpty() && iface.dnsServers.isNotEmpty())
        require(iface.addresses.isNotEmpty() && config.peers.size == 1)
        val peer = config.peers.single()
        require(peer.endpoint.isPresent)
        val routes = peer.allowedIps.map { it.toString() }
        require("0.0.0.0/0" in routes)
        // A single default-route peer prevents other address families from bypassing
        // via GoBackend; if IPv6 is configured, require its default route as well.
        if (iface.addresses.any { it.address is java.net.Inet6Address }) {
            require("::/0" in routes || "0:0:0:0:0:0:0:0/0" in routes)
        }
        return config
    }

    private fun vpnNetwork(): Boolean {
        val manager = context.getSystemService(Context.CONNECTIVITY_SERVICE) as ConnectivityManager
        val network = manager.activeNetwork ?: return false
        return manager.getNetworkCapabilities(network)
            ?.hasTransport(NetworkCapabilities.TRANSPORT_VPN) == true
    }

    private fun start(result: MethodChannel.Result) = work(result) {
        check(VpnService.prepare(context) == null)
        val deadline = android.os.SystemClock.elapsedRealtime() + 2500
        while (vpnNetwork() && android.os.SystemClock.elapsedRealtime() < deadline) {
            Thread.sleep(50)
        }
        check(!vpnNetwork())
        val raw = file.readFully()
        val config = try { parse(raw) } finally { raw.fill(0) }
        val engine = backend ?: GoBackend(context).also { backend = it }
        engine.setState(tunnel, Tunnel.State.UP, config) == Tunnel.State.UP
    }

    private fun status(): Map<String, Any> {
        val engine = backend
        val manager = context.getSystemService(Context.CONNECTIVITY_SERVICE) as ConnectivityManager
        val network = manager.activeNetwork
        val vpn = network != null &&
            manager.getNetworkCapabilities(network)?.hasTransport(NetworkCapabilities.TRANSPORT_VPN) == true
        val up = engine?.getState(tunnel) == Tunnel.State.UP
        if (engine == null || !up || !vpn) return mapOf("up" to false)
        val stats = engine.getStatistics(tunnel)
        val handshake = stats.peers().mapNotNull { stats.peer(it)?.latestHandshakeEpochMillis() }.maxOrNull() ?: 0L
        return mapOf("up" to true, "handshake" to handshake,
            "network" to network!!.networkHandle.toString(),
            "rx" to stats.totalRx(), "tx" to stats.totalTx())
    }

    fun close() {
        channel.setMethodCallHandler(null)
        pending?.error("WG_INACTIVE", "VPN-Dialog beendet", null)
        pending = null
        pendingCode = 0
    }
}
