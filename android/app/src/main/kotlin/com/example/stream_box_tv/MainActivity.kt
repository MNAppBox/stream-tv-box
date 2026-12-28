package com.example.stream_box_tv

import android.app.ActivityManager
import android.content.Context
import android.net.ConnectivityManager
import android.net.NetworkCapabilities
import android.net.TrafficStats
import android.os.Process

import android.content.ActivityNotFoundException
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.provider.Settings
import androidx.core.content.FileProvider
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.security.MessageDigest
import java.util.concurrent.Executors
import android.content.pm.PackageManager

// Own subclass, so it cannot clash with a plugin's FileProvider.
class UpdateProvider : FileProvider()

class MainActivity : FlutterActivity() {
    private val verifier = Executors.newSingleThreadExecutor()
    private var updates: MethodChannel? = null
    private var diagnostics: MethodChannel? = null
    private var live: LiveEngine? = null
    private var wireGuard: WireGuardBridge? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        live?.dispose()
        live = LiveEngine(this, flutterEngine)
        wireGuard?.close()
        wireGuard = WireGuardBridge(this, flutterEngine.dartExecutor.binaryMessenger)
        diagnostics?.setMethodCallHandler(null)
        diagnostics = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "stream_box_tv/diagnostics")
        diagnostics?.setMethodCallHandler { call, result ->
            try {
                when (call.method) {
                    "snapshot" -> result.success(diagnosticSnapshot())
                    "vpnRouteState" -> result.success(vpnRouteState())
                    "share" -> {
                        val report = requireNotNull(call.argument<String>("report"))
                        require(report.isNotBlank() && report.length <= 220000)
                        val send = Intent(Intent.ACTION_SEND).setType("text/plain")
                            .putExtra(Intent.EXTRA_SUBJECT, "Stream Box TV – Fehlerbericht")
                            .putExtra(Intent.EXTRA_TEXT, report)
                        startActivity(Intent.createChooser(send, "Fehlerbericht teilen"))
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            } catch (_: Exception) {
                result.error("DIAGNOSTICS", "Diagnose nicht verfügbar", null)
            }
        }
        updates?.setMethodCallHandler(null)
        updates = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "stream_box_tv/update")
        updates?.setMethodCallHandler { call, result ->
                try {
                    when (call.method) {
                        "version" -> result.success(versionCode())
                        "directory" -> result.success(File(cacheDir, "update").path)
                        "install" -> {
                            val build = requireNotNull(call.argument<Int>("build"))
                            val digest = requireNotNull(call.argument<String>("digest"))
                            val apk = File(cacheDir, "update/update-$build.apk")
                            val channel = updates
                            verifier.execute {
                                val valid = runCatching { verify(apk, build, digest) }.getOrDefault(false)
                                runOnUiThread {
                                    if (channel !== updates || isFinishing || isDestroyed || !hasWindowFocus()) {
                                        result.error("INACTIVE", "App nicht aktiv", null)
                                    } else if (!valid) {
                                        result.error("INVALID_APK", "APK ungültig", null)
                                    } else {
                                        try {
                                            result.success(install(apk))
                                        } catch (e: Exception) {
                                            result.error("INSTALL", e.message, null)
                                        }
                                    }
                                }
                            }
                        }
                        else -> result.notImplemented()
                    }
                } catch (e: Exception) {
                    result.error("UPDATE", e.message, null)
                }
            }
    }

    // Per-app route, not the physical Wi-Fi/cellular bearer. The handle is
    // returned only to the in-memory VPN verifier and is never logged.
    private fun vpnRouteState(): Map<String, Any?> {
        val manager = getSystemService(Context.CONNECTIVITY_SERVICE) as ConnectivityManager
        val network = manager.activeNetwork ?: return emptyMap()
        val caps = manager.getNetworkCapabilities(network) ?: return emptyMap()
        val isVpn = caps.hasTransport(NetworkCapabilities.TRANSPORT_VPN)
        val isDirect = !isVpn && caps.hasCapability(NetworkCapabilities.NET_CAPABILITY_NOT_VPN)
        val link = manager.getLinkProperties(network)
        // Reject inconsistent data if the default network changed mid-read.
        if (manager.activeNetwork != network) return emptyMap()
        return mapOf(
            "network" to network.networkHandle.toString(),
            "vpn" to when {
                isVpn -> true
                isDirect -> false
                else -> null
            },
            "validated" to caps.hasCapability(NetworkCapabilities.NET_CAPABILITY_VALIDATED),
            "privateDnsActive" to if (Build.VERSION.SDK_INT >= 28) link?.isPrivateDnsActive else null,
            // Record only whether a strict name exists, never the name itself.
            "privateDnsStrict" to if (Build.VERSION.SDK_INT >= 28 && link != null)
                (link.privateDnsServerName != null) else null
        )
    }

    private fun diagnosticSnapshot(): Map<String, Any> {
        val manager = getSystemService(Context.CONNECTIVITY_SERVICE) as ConnectivityManager
        val caps = manager.activeNetwork?.let { manager.getNetworkCapabilities(it) }
        val transport = when {
            caps == null -> "offline"
            caps.hasTransport(NetworkCapabilities.TRANSPORT_VPN) -> "vpn"
            caps.hasTransport(NetworkCapabilities.TRANSPORT_WIFI) -> "wifi"
            caps.hasTransport(NetworkCapabilities.TRANSPORT_CELLULAR) -> "cellular"
            caps.hasTransport(NetworkCapabilities.TRANSPORT_ETHERNET) -> "ethernet"
            else -> "other"
        }
        val memory = ActivityManager.MemoryInfo()
        (getSystemService(Context.ACTIVITY_SERVICE) as ActivityManager).getMemoryInfo(memory)
        return mapOf(
            "transport" to transport,
            "validated" to (if (caps?.hasCapability(NetworkCapabilities.NET_CAPABILITY_VALIDATED) == true) 1 else 0),
            "rx" to TrafficStats.getUidRxBytes(Process.myUid()),
            "tx" to TrafficStats.getUidTxBytes(Process.myUid()),
            "sdk" to Build.VERSION.SDK_INT,
            "build" to versionCode(),
            "ramTotalMiB" to memory.totalMem / 1048576L,
            "ramAvailableMiB" to memory.availMem / 1048576L
        )
    }

    @Suppress("DEPRECATION")
    private fun versionCode(): Long {
        val info = packageManager.getPackageInfo(packageName, 0)
        return if (Build.VERSION.SDK_INT >= 28) info.longVersionCode else info.versionCode.toLong()
    }

    @Suppress("DEPRECATION")
    private fun verify(file: File, build: Int, expected: String): Boolean {
        if (!file.isFile || build.toLong() <= versionCode()) return false
        val hash = MessageDigest.getInstance("SHA-256")
        file.inputStream().buffered().use { input ->
            val bytes = ByteArray(65536)
            while (true) {
                val n = input.read(bytes)
                if (n < 0) break
                hash.update(bytes, 0, n)
            }
        }
        if (hash.digest().joinToString("") { "%02x".format(it.toInt() and 255) } != expected) return false
        val flags = PackageManager.GET_SIGNATURES
        val archive = packageManager.getPackageArchiveInfo(file.path, flags) ?: return false
        val code = if (Build.VERSION.SDK_INT >= 28) archive.longVersionCode else archive.versionCode.toLong()
        if (archive.packageName != packageName || code != build.toLong()) return false
        val installed = packageManager.getPackageInfo(packageName, flags).signatures
        val incoming = archive.signatures
        return !installed.isNullOrEmpty() && !incoming.isNullOrEmpty() &&
            installed.toSet() == incoming.toSet()
    }

    private fun install(apk: File): Boolean {
        if (Build.VERSION.SDK_INT >= 26 && !packageManager.canRequestPackageInstalls()) {
            try {
                startActivity(Intent(Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES,
                    Uri.parse("package:$packageName")))
                return false
            } catch (_: ActivityNotFoundException) {
                // Some TV boxes lack this page. The installer then asks itself.
            }
        }
        val uri = FileProvider.getUriForFile(this, "$packageName.update", apk)
        startActivity(Intent(Intent.ACTION_VIEW)
            .setDataAndType(uri, "application/vnd.android.package-archive")
            .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION))
        return true
    }

    @Deprecated("Activity result API is required by FlutterActivity")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        if (wireGuard?.activityResult(requestCode, resultCode, data) == true) return
        super.onActivityResult(requestCode, resultCode, data)
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        wireGuard?.close()
        wireGuard = null
        live?.dispose()
        live = null
        updates?.setMethodCallHandler(null)
        updates = null
        diagnostics?.setMethodCallHandler(null)
        diagnostics = null
        super.cleanUpFlutterEngine(flutterEngine)
    }

    override fun onDestroy() {
        verifier.shutdownNow()
        super.onDestroy()
    }
}
