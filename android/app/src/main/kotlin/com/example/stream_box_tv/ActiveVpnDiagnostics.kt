package com.example.stream_box_tv

import android.content.Context
import android.net.ConnectivityManager
import android.net.Network
import android.net.NetworkCapabilities
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import okhttp3.*
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.RequestBody.Companion.toRequestBody
import java.net.Proxy
import java.net.UnknownHostException
import java.io.InterruptedIOException
import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicReference

/**
 * Explicit opt-in probes only. Never starts/stops a VPN, uses a protected
 * socket, accesses a stream URL, or trains the routing policy.
 */
internal class ActiveVpnDiagnostics(context: Context, messenger: BinaryMessenger) {
    private val manager = context.getSystemService(Context.CONNECTIVITY_SERVICE) as ConnectivityManager
    private val main = Handler(Looper.getMainLooper())
    private val worker = Executors.newSingleThreadExecutor()
    private val channel = MethodChannel(messenger, "stream_box_tv/active_diagnostics")
    private var active: Run? = null // main thread only
    private var closed = false

    companion object {
        private const val BASE = "https://speed.cloudflare.com"
        private const val DOWNLOAD = 4 * 1024 * 1024
        private const val UPLOAD = 1024 * 1024
        private const val CALL_MS = 5000L
        private fun now() = SystemClock.elapsedRealtime()
    }

    private fun matches(network: Network, vpn: Boolean): Boolean = try {
        val caps = manager.getNetworkCapabilities(network)
        manager.activeNetwork == network && caps != null &&
            caps.hasCapability(NetworkCapabilities.NET_CAPABILITY_INTERNET) &&
            caps.hasTransport(NetworkCapabilities.TRANSPORT_VPN) == vpn &&
            (vpn || caps.hasCapability(NetworkCapabilities.NET_CAPABILITY_NOT_VPN))
    } catch (_: Exception) { false }

    init {
        channel.setMethodCallHandler { call, result ->
            when (call.method) {
                "run" -> {
                    val id = call.argument<Number>("id")?.toLong()
                    val vpn = call.argument<Boolean>("vpn")
                    val mode = call.argument<String>("mode")
                    if (id == null || id <= 0 || vpn == null ||
                        (mode != "quick" && mode != "stability")) {
                        result.success(mapOf("status" to "invalid"))
                    } else start(id, vpn, requireNotNull(mode), result)
                }
                "cancel" -> {
                    if (active?.id == call.argument<Number>("id")?.toLong()) cancel()
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }
    }

    private fun start(id: Long, vpn: Boolean, mode: String, result: MethodChannel.Result) {
        if (closed || active != null) {
            result.success(mapOf("status" to "busy"))
            return
        }
        val network = manager.activeNetwork
        if (network == null || !matches(network, vpn)) {
            result.success(mapOf("status" to "routeUnavailable"))
            return
        }
        val run = try { Run(id, network, vpn, mode) } catch (_: Exception) {
            result.success(mapOf("status" to "error"))
            return
        }
        active = run
        try {
            manager.registerDefaultNetworkCallback(run.callback)
            run.registered = true
            worker.execute {
                val measured = try { run.measure() } catch (_: Exception) {
                    mapOf("status" to (run.stop.get() ?: "error"))
                }
                main.post {
                    if (active === run) {
                        active = null
                        // A change during the final worker-to-main handoff also invalidates.
                        val reason = run.stop.get() ?: if (!matches(network, vpn)) "routeChanged" else null
                        run.release()
                        result.success(if (reason == null) measured else mapOf("status" to reason))
                    } else {
                        run.release()
                    }
                }
            }
        } catch (_: Exception) {
            run.release()
            active = null
            result.success(mapOf("status" to "error"))
        }
    }

    fun cancel() { active?.abort("cancelled") }

    fun close() {
        if (closed) return
        closed = true
        channel.setMethodCallHandler(null)
        cancel()
        active?.detach()
        // Allow a queued (already cancelled) run to settle and release.
        worker.shutdown()
    }

    private inner class Run(val id: Long, val network: Network, val vpn: Boolean, val mode: String) {
        val stop = AtomicReference<String?>(null)
        val current = AtomicReference<Call?>(null)
        var registered = false
        private val begin = now()
        private val deadline = begin + if (mode == "quick") 35000L else 70000L

        val callback = object : ConnectivityManager.NetworkCallback() {
            override fun onAvailable(n: Network) {
                if (n != network) abort("routeChanged")
            }
            override fun onLost(n: Network) {
                if (n == network) abort("routeChanged")
            }
            override fun onCapabilitiesChanged(n: Network, c: NetworkCapabilities) {
                if (n == network &&
                    (c.hasTransport(NetworkCapabilities.TRANSPORT_VPN) != vpn ||
                     !c.hasCapability(NetworkCapabilities.NET_CAPABILITY_INTERNET))) {
                    abort("routeChanged")
                }
            }
        }
        private val client = OkHttpClient.Builder()
            .socketFactory(network.socketFactory)
            .dns(object : Dns {
                override fun lookup(hostname: String): List<java.net.InetAddress> {
                    guard()
                    return network.getAllByName(hostname).toList().also { guard() }
                }
            })
            .proxy(Proxy.NO_PROXY)
            .connectionPool(ConnectionPool(1, 15, TimeUnit.SECONDS))
            .connectTimeout(3000, TimeUnit.MILLISECONDS)
            .readTimeout(3000, TimeUnit.MILLISECONDS)
            .writeTimeout(3000, TimeUnit.MILLISECONDS)
            .callTimeout(CALL_MS, TimeUnit.MILLISECONDS)
            .retryOnConnectionFailure(false)
            .followRedirects(false).followSslRedirects(false)
            .build()

        fun abort(reason: String) {
            stop.compareAndSet(null, reason)
            current.get()?.cancel()
        }

        private fun guard() {
            if (stop.get() == null && !matches(network, vpn)) abort("routeChanged")
            if (stop.get() == null && now() >= deadline) abort("deadline")
            if (stop.get() != null || Thread.currentThread().isInterrupted) {
                throw InterruptedIOException("stopped")
            }
        }

        fun detach() {
            if (registered) {
                runCatching { manager.unregisterNetworkCallback(callback) }
                registered = false
            }
        }

        fun release() {
            current.getAndSet(null)?.cancel()
            detach()
            client.connectionPool.evictAll()
            client.dispatcher.executorService.shutdown()
        }

        private fun waitUntil(at: Long) {
            while (now() < at) {
                guard()
                Thread.sleep(minOf(100L, at - now()).coerceAtLeast(1L))
            }
        }

        private fun probe(kind: String, size: Int): Map<String, Any> {
            guard()
            val timing = linkedMapOf<String, Any>("kind" to kind)
            var dnsAt = -1L
            var tlsAt = -1L
            var connectAt = -1L
            var sent = 0L
            var received = 0L
            var status = "error"
            val listener = object : EventListener() {
                override fun dnsStart(call: Call, domainName: String) { dnsAt = now() }
                override fun dnsEnd(call: Call, domainName: String, inetAddressList: List<java.net.InetAddress>) {
                    if (dnsAt >= 0) timing["dnsMs"] = now() - dnsAt
                }
                override fun connectStart(call: Call, inetSocketAddress: java.net.InetSocketAddress, proxy: Proxy) {
                    connectAt = now()
                }
                override fun secureConnectStart(call: Call) { tlsAt = now() }
                override fun secureConnectEnd(call: Call, handshake: Handshake?) {
                    if (tlsAt >= 0 && handshake != null) timing["tlsMs"] = now() - tlsAt
                }
                override fun connectEnd(call: Call, inetSocketAddress: java.net.InetSocketAddress, proxy: Proxy, protocol: Protocol?) {
                    if (connectAt >= 0) timing["connectIncludingTlsMs"] = now() - connectAt
                }
                override fun requestBodyEnd(call: Call, byteCount: Long) { sent = byteCount }
            }
            val builder = Request.Builder().header("Cache-Control", "no-cache, no-store")
                .header("Accept-Encoding", "identity")
            // The payload contains synthetic random bytes only, never user data.
            val request = if (kind == "upload") {
                val payload = ByteArray(size)
                java.security.SecureRandom().nextBytes(payload)
                builder.url("$BASE/__up").post(payload.toRequestBody("application/octet-stream".toMediaType())).build()
            } else {
                builder.url("$BASE/__down?bytes=$size").get().build()
            }
            val remaining = deadline - now()
            guard()
            val once = java.util.concurrent.atomic.AtomicBoolean(false)
            val call = client.newBuilder().eventListener(listener)
                .addNetworkInterceptor { chain ->
                    // Also block HTTP follow-up/replay of a synthetic upload.
                    if (!once.compareAndSet(false, true)) throw java.io.IOException("replay blocked")
                    guard()
                    chain.proceed(chain.request())
                }
                .callTimeout(minOf(CALL_MS, remaining.coerceAtLeast(1L)), TimeUnit.MILLISECONDS)
                .build().newCall(request)
            current.set(call)
            val started = now()
            try {
                guard()
                call.execute().use { response ->
                    timing["httpStatus"] = response.code
                    if (!response.isSuccessful) {
                        status = "http"
                    } else if (kind == "upload") {
                        // Server acknowledged completed upload. Do not fetch an unbounded reply.
                        status = if (sent == size.toLong()) "ok" else "sizeMismatch"
                    } else {
                        val input = response.body?.byteStream()
                        if (input != null) {
                            val buffer = ByteArray(16384)
                            // Read at most expected payload + one byte to detect oversized replies.
                            while (received <= size.toLong()) {
                                guard()
                                val count = input.read(buffer, 0,
                                    minOf(buffer.size.toLong(), size + 1L - received).toInt())
                                if (count < 0) break
                                received += count
                                if (received > size) break
                            }
                            status = if (received == size.toLong()) "ok" else "sizeMismatch"
                        } else status = "sizeMismatch"
                    }
                }
            } catch (_: UnknownHostException) {
                status = "dns"
            } catch (_: javax.net.ssl.SSLException) {
                status = "tls"
            } catch (_: InterruptedIOException) {
                status = "timeout"
            } catch (_: java.io.IOException) {
                status = "io"
            } finally {
                current.compareAndSet(call, null)
            }
            guard()
            timing["status"] = status
            timing["elapsedMs"] = (now() - started).coerceAtLeast(1L)
            timing["receivedBytes"] = received
            timing["sentBytes"] = sent
            return timing
        }

        fun measure(): Map<String, Any> {
            val samples = mutableListOf<Map<String, Any>>()
            val rounds = if (mode == "stability") 7 else 5
            val start = now()
            for (i in 0 until rounds) {
                if (mode == "stability") waitUntil(start + i * 10000L)
                else if (i > 0) waitUntil(now() + 200L)
                samples.add(probe("latency", 1))
            }
            // Avoid large transfers if the reference service never returned a valid sample.
            if (mode == "quick" && samples.any { it["status"] == "ok" }) {
                samples.add(probe("download", DOWNLOAD))
                samples.add(probe("upload", UPLOAD))
            }
            guard()
            val link = manager.getLinkProperties(network)
            val summary = mutableMapOf<String, Any>(
                "status" to "complete", "vpn" to vpn, "mode" to mode,
                "elapsedMs" to (now() - begin), "samples" to samples
            )
            if (Build.VERSION.SDK_INT >= 29) link?.mtu?.takeIf { it > 0 }?.let { summary["linkMtu"] = it }
            link?.dnsServers?.size?.let { summary["dnsServerCount"] = it }
            if (Build.VERSION.SDK_INT >= 28 && link != null) {
                summary["privateDnsActive"] = link.isPrivateDnsActive
                summary["privateDnsStrict"] = link.privateDnsServerName != null
            }
            return summary
        }
    }
}
