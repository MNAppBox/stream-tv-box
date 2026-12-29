package com.example.stream_box_tv

import android.app.Activity
import android.content.Context
import android.content.Intent
import android.net.ConnectivityManager
import android.net.NetworkCapabilities
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import java.net.Inet4Address
import java.util.concurrent.Executors

/** Explicit export only; no route binding, VPN changes or persistent server. */
internal class ReportExportBridge(
    private val activity: Activity,
    messenger: BinaryMessenger
) {
    companion object {
        private const val SAVE = 48130
        private const val MAX_CHARS = 220000
    }

    private val channel = MethodChannel(messenger, "stream_box_tv/report_export")
    private val worker = Executors.newSingleThreadExecutor()
    private var pending: MethodChannel.Result? = null
    private var snapshot: String? = null
    private var closed = false

    init {
        channel.setMethodCallHandler { call, result ->
            try {
                when (call.method) {
                    "lanAddresses" -> result.success(lanAddresses())
                    "save" -> {
                        val report = requireNotNull(call.argument<String>("report"))
                        require(report.isNotBlank() && report.length <= MAX_CHARS)
                        check(pending == null && !closed)
                        pending = result
                        snapshot = report
                        try {
                            activity.startActivityForResult(
                                Intent(Intent.ACTION_CREATE_DOCUMENT).apply {
                                    addCategory(Intent.CATEGORY_OPENABLE)
                                    type = "text/plain"
                                    putExtra(Intent.EXTRA_TITLE, "Stream-Box-TV-Fehlerbericht.txt")
                                }, SAVE
                            )
                        } catch (_: Exception) {
                            pending = null
                            snapshot = null
                            result.error("SAVE", "Dateiauswahl nicht verfügbar", null)
                        }
                    }
                    else -> result.notImplemented()
                }
            } catch (_: Exception) {
                result.error("EXPORT", "Export nicht verfügbar", null)
            }
        }
    }

    private fun lanAddresses(): List<Map<String, Any>> {
        val manager = activity.getSystemService(Context.CONNECTIVITY_SERVICE) as ConnectivityManager
        val addresses = mutableListOf<Map<String, Any>>()
        val active = manager.activeNetwork
        for (network in manager.allNetworks.sortedBy { if (it == active) 0 else 1 }) {
            val caps = manager.getNetworkCapabilities(network) ?: continue
            if (caps.hasTransport(NetworkCapabilities.TRANSPORT_VPN) ||
                !caps.hasCapability(NetworkCapabilities.NET_CAPABILITY_NOT_VPN) ||
                !(caps.hasTransport(NetworkCapabilities.TRANSPORT_WIFI) ||
                  caps.hasTransport(NetworkCapabilities.TRANSPORT_ETHERNET))) continue
            val links = manager.getLinkProperties(network) ?: continue
            for (link in links.linkAddresses) {
                val ip = link.address as? Inet4Address ?: continue
                if (!ip.isSiteLocalAddress || link.prefixLength !in 1..30) continue
                val value = ip.hostAddress ?: continue
                val entry = mapOf<String, Any>("address" to value, "prefix" to link.prefixLength)
                if (entry !in addresses) addresses.add(entry)
            }
        }
        return addresses
    }

    fun activityResult(requestCode: Int, resultCode: Int, data: Intent?): Boolean {
        if (requestCode != SAVE) return false
        val reply = pending ?: return true
        val report = snapshot
        snapshot = null
        val uri = data?.data
        if (resultCode != Activity.RESULT_OK || uri == null || report == null) {
            pending = null
            reply.success(false)
            return true
        }
        try {
            worker.execute {
                val saved = runCatching {
                    val stream = requireNotNull(
                        activity.contentResolver.openOutputStream(uri, "wt")
                    )
                    stream.use { it.write(report.toByteArray(Charsets.UTF_8)) }
                }.isSuccess
                activity.runOnUiThread {
                    if (pending === reply && !closed) {
                        pending = null
                        if (saved) reply.success(true)
                        else reply.error("SAVE", "Datei nicht gespeichert", null)
                    }
                }
            }
        } catch (_: Exception) {
            pending = null
            reply.error("SAVE", "Datei nicht gespeichert", null)
        }
        return true
    }

    fun close() {
        if (closed) return
        closed = true
        channel.setMethodCallHandler(null)
        pending?.error("CLOSED", "Export beendet", null)
        pending = null
        snapshot = null
        worker.shutdownNow()
    }
}
