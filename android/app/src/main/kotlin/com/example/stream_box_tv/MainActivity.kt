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
    private val geoResonance = UrgentResonanceQueue()
    private val geoClient = okhttp3.OkHttpClient.Builder()
        .connectionPool(okhttp3.ConnectionPool(0, 1, java.util.concurrent.TimeUnit.SECONDS))
        .connectTimeout(1800, java.util.concurrent.TimeUnit.MILLISECONDS)
        .readTimeout(1800, java.util.concurrent.TimeUnit.MILLISECONDS)
        .callTimeout(3600, java.util.concurrent.TimeUnit.MILLISECONDS)
        .followRedirects(false).followSslRedirects(false)
        .retryOnConnectionFailure(false).build()
    private var updates: MethodChannel? = null
    private var diagnostics: MethodChannel? = null
    private var activeDiagnostics: ActiveVpnDiagnostics? = null
    private var live: LiveEngine? = null
    private var wireGuard: WireGuardBridge? = null
    private var reportExport: ReportExportBridge? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        reportExport?.close()
        reportExport = ReportExportBridge(this, flutterEngine.dartExecutor.binaryMessenger)
        activeDiagnostics?.close()
        activeDiagnostics = ActiveVpnDiagnostics(this, flutterEngine.dartExecutor.binaryMessenger)
        val journal = runCatching { DiagnosticJournal.get(this) }.getOrNull()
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
                    "journalBegin", "journalSave", "journalHistory", "journalDartError" -> {
                        val method = call.method
                        val token = call.argument<String>("token")
                        val revision = call.argument<Number>("revision")?.toLong()
                        val report = call.argument<String>("report")
                        val kind = call.argument<String>("kind")
                        val source = call.argument<String>("source")
                        val store = requireNotNull(journal)
                        store.execute {
                            try {
                                val reply: Any = when (method) {
                                    "journalBegin" -> store.begin(
                                        requireNotNull(token), requireNotNull(revision), requireNotNull(report))
                                    "journalSave" -> store.save(
                                        requireNotNull(token), requireNotNull(revision), requireNotNull(report))
                                    "journalDartError" -> store.noteDartError(
                                        requireNotNull(token), requireNotNull(kind), source)
                                    else -> store.history()
                                }
                                runOnUiThread { result.success(reply) }
                            } catch (_: Exception) {
                                runOnUiThread {
                                    result.error("JOURNAL", "Lokaler Bericht nicht gespeichert", null)
                                }
                            }
                        }
                    }
                    "vpnRouteState" -> result.success(vpnRouteState())
                    "vpnGeoBegin" -> {
                        val token = requireNotNull(call.argument<String>("token"))
                        val handle = requireNotNull(call.argument<String>("network"))
                        val sequence = requireNotNull(call.argument<Number>("sequence")).toLong()
                        val owned = geoNetwork(handle) != null &&
                            geoResonance.beginBound(token, sequence, handle)
                        val counts = if (owned) geoResonance.status(token) else intArrayOf(-1, -1, -1, -1)
                        result.success(mapOf("owned" to owned,
                            "cleanWorkers" to (owned && counts.all { it == 0 })))
                    }
                    "vpnGeoCancel" -> {
                        val token = requireNotNull(call.argument<String>("token"))
                        val counts = geoResonance.cancelObserved(token)
                        result.success(if (counts[0] == 0) mapOf("geoCancelOwned" to 0)
                            else mapOf(
                                "geoCancelOwned" to 1,
                                "geoCancelRequests" to counts[1],
                                "geoCancelDnsWaits" to counts[2],
                                "geoCancelActiveBefore" to counts[3],
                                "geoCancelActiveAfter" to counts[4],
                                "geoActiveWorkers" to counts[5],
                                "geoRetiredWorkers" to counts[6]
                            ))
                    }
                    "vpnGeoResonance" -> {
                        val token = requireNotNull(call.argument<String>("token"))
                        val handle = requireNotNull(call.argument<String>("network"))
                        if (!geoResonance.ownsBound(token, handle) || geoNetwork(handle) == null) {
                            if (geoResonance.ownsBound(token, handle)) geoResonance.cancel(token)
                            result.success(mapOf("geoResonanceOutcome" to 4))
                        } else {
                            val counts = geoResonance.status(token)
                            result.success(mapOf(
                                "geoResonanceOutcome" to when {
                                    counts[0] > 0 -> 2
                                    counts[1] > 0 -> 1
                                    else -> 3
                                },
                                "geoQueueDepth" to counts[0],
                                "geoRunningCount" to counts[1],
                                "geoActiveWorkers" to counts[2],
                                "geoRetiredWorkers" to counts[3]
                            ))
                        }
                    }
                    "vpnGeoBound" -> {
                        val handle = requireNotNull(call.argument<String>("network"))
                        val token = requireNotNull(call.argument<String>("token"))
                        val backup = call.argument<Boolean>("backup") == true
                        val network = geoNetwork(handle)
                        if (!geoResonance.ownsBound(token, handle)) {
                            result.success(mapOf("error" to "Geo-Prüfung abgebrochen"))
                        } else if (network == null) {
                            result.success(mapOf("error" to "Tunnel getrennt"))
                        } else {
                            val request = okhttp3.Request.Builder()
                                .url(if (backup) "https://api.country.is/" else "https://ipinfo.io/json")
                                .header("Cache-Control", "no-cache").build()
                            val phase = java.util.concurrent.atomic.AtomicInteger(1)
                            val httpStatus = java.util.concurrent.atomic.AtomicInteger(0)
                            val startedAt = android.os.SystemClock.elapsedRealtime()
                            // All callbacks below belong to this single synchronous call.
                            // Completed intervals only; last completed interval for each phase.
                            val intervals = mutableMapOf<String, Long>()
                            var dnsAt = -1L
                            var connectAt = -1L
                            var tlsAt = -1L
                            var headersAt = -1L
                            var bodyAt = -1L
                            var connects = 0
                            var connectFailures = 0
                            fun mark() = android.os.SystemClock.elapsedRealtime()
                            fun duration(name: String, from: Long) {
                                if (from >= 0L) intervals[name] = mark() - from
                            }
                            val listener = object : okhttp3.EventListener() {
                                override fun dnsStart(call: okhttp3.Call, domainName: String) {
                                    phase.set(2)
                                    dnsAt = mark()
                                }
                                override fun dnsEnd(call: okhttp3.Call, domainName: String,
                                    inetAddressList: List<java.net.InetAddress>) {
                                    duration("geoDnsMs", dnsAt)
                                }
                                override fun connectStart(call: okhttp3.Call, inetSocketAddress: java.net.InetSocketAddress,
                                    proxy: java.net.Proxy) {
                                    phase.set(3)
                                    connects++
                                    connectAt = mark()
                                }
                                override fun secureConnectStart(call: okhttp3.Call) {
                                    phase.set(4)
                                    tlsAt = mark()
                                }
                                override fun secureConnectEnd(call: okhttp3.Call, handshake: okhttp3.Handshake?) {
                                    if (handshake != null) duration("geoTlsMs", tlsAt)
                                }
                                override fun connectEnd(call: okhttp3.Call, inetSocketAddress: java.net.InetSocketAddress,
                                    proxy: java.net.Proxy, protocol: okhttp3.Protocol?) {
                                    // Includes TLS, if used; not an isolated TCP RTT.
                                    duration("geoConnectMs", connectAt)
                                }
                                override fun connectFailed(call: okhttp3.Call, inetSocketAddress: java.net.InetSocketAddress,
                                    proxy: java.net.Proxy, protocol: okhttp3.Protocol?, ioe: java.io.IOException) {
                                    connectFailures++
                                }
                                override fun connectionAcquired(call: okhttp3.Call, connection: okhttp3.Connection) {
                                    phase.set(5)
                                }
                                override fun requestHeadersEnd(call: okhttp3.Call, request: okhttp3.Request) {
                                    phase.set(6)
                                    headersAt = mark()
                                }
                                override fun responseHeadersEnd(call: okhttp3.Call, response: okhttp3.Response) {
                                    httpStatus.set(response.code)
                                    phase.set(7)
                                    duration("geoHeadersMs", headersAt)
                                }
                                override fun responseBodyStart(call: okhttp3.Call) {
                                    phase.set(8)
                                    bodyAt = mark()
                                }
                                override fun responseBodyEnd(call: okhttp3.Call, byteCount: Long) {
                                    duration("geoBodyMs", bodyAt)
                                    if (byteCount >= 0L) intervals["geoBodyBytes"] = byteCount
                                }
                            }
                            val dns = BoundGeoDns(network)
                            val probe = geoClient.newBuilder().eventListener(listener)
                                .socketFactory(network.socketFactory)
                                .dns(dns)
                                .build().newCall(request)
                            val enqueuedAt = android.os.SystemClock.elapsedRealtime()
                            val admission = geoResonance.submitObserved(token, backup.toString(), { job ->
                                val queueMs = android.os.SystemClock.elapsedRealtime() - enqueuedAt
                                // Revalidate the exact network before DNS/socket work.
                                val reply = if (geoNetwork(handle) == network) boundGeo(probe)
                                    else mapOf("error" to "Tunnel getrennt")
                                val timing = mapOf(
                                    "geoHttpStage" to phase.get(),
                                    "geoHttpStatus" to httpStatus.get(),
                                    "geoProbeMs" to android.os.SystemClock.elapsedRealtime() - startedAt,
                                    "geoQueueWaitMs" to queueMs,
                                    "geoDnsMode" to dns.mode(),
                                    "geoResolverWaitMs" to dns.resolverWaitMs(),
                                    "geoDnsAnswers" to dns.answerCount(),
                                    "geoDnsOutcome" to dns.outcome(),
                                    "geoConnectAttempts" to connects,
                                    "geoConnectFailures" to connectFailures
                                ) + intervals.toMap()
                                runOnUiThread {
                                    if (job.finish()) {
                                        val payload = if (geoNetwork(handle) == network) reply
                                            else mapOf("error" to "Tunnel getrennt")
                                        result.success(payload + timing)
                                    }
                                }
                            }, {
                                val released = dns.cancel()
                                try {
                                    probe.cancel()
                                    result.success(mapOf("error" to "Geo-Prüfung abgebrochen"))
                                } catch (_: RuntimeException) {
                                    // A detached result must not hide a closed DNS gate.
                                }
                                released
                            })
                            if (admission != UrgentResonanceQueue.Admission.ACCEPTED) {
                                dns.cancel()
                                probe.cancel()
                                result.success(mapOf("error" to
                                    if (admission == UrgentResonanceQueue.Admission.STALE)
                                        "Geo-Prüfung abgebrochen" else "Geo-Prüfung belegt"))
                            }
                        }
                    }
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
                (link.privateDnsServerName != null) else null,
            // Configured link MTU, NOT measured path MTU. Zero = default/unknown.
            "linkMtu" to if (Build.VERSION.SDK_INT >= 29) link?.mtu?.takeIf { it > 0 } else null,
            "dnsServerCount" to link?.dnsServers?.size
        )
    }

    private fun geoNetwork(handle: String): android.net.Network? = runCatching {
        val manager = getSystemService(Context.CONNECTIVITY_SERVICE) as ConnectivityManager
        val network = manager.activeNetwork
        network?.takeIf {
            it.networkHandle.toString() == handle &&
                manager.getNetworkCapabilities(it)?.hasTransport(NetworkCapabilities.TRANSPORT_VPN) == true
        }
    }.getOrNull()

    // Use Android's per-network DNS and sockets, not the process default
    // resolver. Only fixed HTTPS endpoints are allowed; never follow redirects.
    private fun boundGeo(probe: okhttp3.Call): Map<String, String> {
        return try {
            probe.execute().use { response ->
                if (response.code != 200) return mapOf("error" to "HTTP ${response.code}")
                val source = response.body?.source() ?: return mapOf("error" to "ungültige Antwort")
                if (source.request(32769L)) return mapOf("error" to "Antwort zu groß")
                mapOf("body" to source.readUtf8())
            }
        } catch (_: java.net.UnknownHostException) {
            mapOf("error" to "DNS")
        } catch (_: java.io.InterruptedIOException) {
            mapOf("error" to "Zeitüberschreitung")
        } catch (_: javax.net.ssl.SSLException) {
            mapOf("error" to "TLS-Fehler")
        } catch (_: Exception) {
            mapOf("error" to "DNS oder Netzwerk")
        }
    }

    private fun diagnosticSnapshot(): Map<String, Any> {
        val manager = getSystemService(Context.CONNECTIVITY_SERVICE) as ConnectivityManager
        val network = manager.activeNetwork
        val caps = network?.let { manager.getNetworkCapabilities(it) }
        val link = network?.let { runCatching { manager.getLinkProperties(it) }.getOrNull() }
        val sameNetwork = network != null && manager.activeNetwork == network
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
        // Cheap allocator counters only; no PSS/smaps scan or forced GC.
        // On unsupported devices the original snapshot is still returned.
        val heap = runCatching {
            val runtime = Runtime.getRuntime()
            mapOf<String, Any>(
                "javaHeapUsedBytes" to (runtime.totalMemory() - runtime.freeMemory()).coerceAtLeast(0L),
                "nativeHeapAllocatedBytes" to android.os.Debug.getNativeHeapAllocatedSize().coerceAtLeast(0L)
            )
        }.getOrDefault(emptyMap<String, Any>())
        val drain = geoResonance.drainSnapshot()
        return mapOf(
            "geoDrainRetired" to drain[0],
            "geoDrainCompleted" to drain[1],
            "geoDrainPending" to drain[2],
            "geoDrainMaxMs" to drain[3],
            "geoDrainLastMs" to drain[4],
            "transport" to transport,
            "validated" to (if (caps?.hasCapability(NetworkCapabilities.NET_CAPABILITY_VALIDATED) == true) 1 else 0),
            "rx" to TrafficStats.getUidRxBytes(Process.myUid()),
            "tx" to TrafficStats.getUidTxBytes(Process.myUid()),
            "sdk" to Build.VERSION.SDK_INT,
            "build" to versionCode(),
            "ramTotalMiB" to memory.totalMem / 1048576L,
            "ramAvailableMiB" to memory.availMem / 1048576L
        ) + heap + if (sameNetwork && link != null) {
            buildMap<String, Any> {
                if (Build.VERSION.SDK_INT >= 29 && link.mtu > 0) put("linkMtu", link.mtu)
                put("dnsServerCount", link.dnsServers.size)
                if (Build.VERSION.SDK_INT >= 28) {
                    put("privateDnsActive", if (link.isPrivateDnsActive) 1 else 0)
                    put("privateDnsStrict", if (link.privateDnsServerName != null) 1 else 0)
                }
            }
        } else emptyMap<String, Any>()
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
        if (reportExport?.activityResult(requestCode, resultCode, data) == true) return
        if (wireGuard?.activityResult(requestCode, resultCode, data) == true) return
        super.onActivityResult(requestCode, resultCode, data)
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        reportExport?.close()
        reportExport = null
        activeDiagnostics?.close()
        activeDiagnostics = null
        wireGuard?.close()
        wireGuard = null
        live?.dispose()
        live = null
        updates?.setMethodCallHandler(null)
        updates = null
        diagnostics?.setMethodCallHandler(null)
        diagnostics = null
        geoResonance.resetEngine()
        super.cleanUpFlutterEngine(flutterEngine)
    }

    override fun onStop() {
        activeDiagnostics?.cancel()
        super.onStop()
    }

    override fun onDestroy() {
        reportExport?.close()
        reportExport = null
        activeDiagnostics?.close()
        activeDiagnostics = null
        verifier.shutdownNow()
        geoResonance.close()
        super.onDestroy()
    }
}

