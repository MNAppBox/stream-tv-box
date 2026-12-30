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
import java.util.concurrent.CyclicBarrier
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicReference
import java.util.concurrent.atomic.AtomicBoolean

/**
 * Explicit opt-in probes only. Never starts/stops a VPN, uses a protected
 * socket, accesses a stream URL, or trains the routing policy.
 */
internal class ActiveVpnDiagnostics(context: Context, messenger: BinaryMessenger) {
    private val manager = context.getSystemService(Context.CONNECTIVITY_SERVICE) as ConnectivityManager
    private val main = Handler(Looper.getMainLooper())
    private val worker = Executors.newSingleThreadExecutor()
    private val trace = ActiveTestTrace(context.applicationContext)
    private val channel = MethodChannel(messenger, "stream_box_tv/active_diagnostics")
    private var active: Run? = null // main thread only
    private var closed = false

    companion object {
        // Also protects against a recreated Activity while a previous DNS call settles.
        private val occupied = AtomicBoolean(false)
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
    } catch (error: Throwable) { checkRecoverable(error); false }

    init {
        channel.setMethodCallHandler { call, result ->
            try {
                when (call.method) {
                    "run" -> {
                        val id = call.argument<Number>("id")?.toLong()
                        val vpn = call.argument<Boolean>("vpn")
                        val mode = call.argument<String>("mode")
                        val family = call.argument<Number>("family")?.toInt()
                        val mapOnly = mode == "routeMap"
                        val targetOnly = mode == "targetRoute"
                        val targeted = mode == "targetedDual"
                        val concurrent = mode == "concurrentDual"
                        val sleepWake = mode == "sleepWake"
                        val warmWake = mode == "warmWake"
                        if (id == null || id <= 0 || vpn == null ||
                            (mode != "quick" && mode != "stability" && !(((mode == "dual" || mapOnly || targetOnly) && vpn && (family == 4 || family == 6)) || ((targeted || concurrent || sleepWake || warmWake) && vpn && family == 4)))) {
                            reply(result, mapOf("status" to "invalid"))
                        } else start(id, vpn, if (mapOnly || targetOnly || targeted || concurrent || sleepWake || warmWake) "dual" else requireNotNull(mode), family, mapOnly, targetOnly, targeted, concurrent, sleepWake, warmWake, result)
                    }
                    "cancel" -> {
                        if (active?.id == call.argument<Number>("id")?.toLong()) cancel()
                        reply(result, null)
                    }
                    "discover" -> if (closed || active != null) reply(result, mapOf("status" to "busy"))
                        else NetworkDiscovery.dispatch(manager, worker, main, occupied) {
                            if (!closed) reply(result, it)
                        }
                    "trace" -> {
                        // Never queue a read behind a possibly stalled DNS call.
                        if (closed || active != null || occupied.get()) reply(result, null)
                        else worker.execute {
                            val saved = trace.read()
                            main.post { if (!closed) reply(result, saved) }
                        }
                    }
                    else -> result.notImplemented()
                }
            } catch (error: Throwable) {
                checkRecoverable(error)
                reply(result, mapOf("status" to "error"))
            }
        }
    }

    private fun reply(result: MethodChannel.Result, value: Any?) {
        try {
            result.success(value)
        } catch (error: Throwable) {
            checkRecoverable(error)
            // A detached Flutter engine cannot receive a late response.
        }
    }

    private fun start(id: Long, vpn: Boolean, mode: String, family: Int?, mapOnly: Boolean, targetOnly: Boolean, targeted: Boolean, concurrent: Boolean, sleepWake: Boolean, warmWake: Boolean, result: MethodChannel.Result) {
        if (closed || active != null || !occupied.compareAndSet(false, true)) {
            reply(result, mapOf("status" to "busy"))
            return
        }
        val run = try {
            Run(id, vpn, mode, family, mapOnly, targetOnly, targeted, concurrent, sleepWake, warmWake)
        } catch (error: Throwable) {
            occupied.set(false)
            checkRecoverable(error)
            reply(result, mapOf("status" to "error"))
            return
        }
        active = run
        try {
            worker.execute {
                var measured: Map<String, Any> = mapOf("status" to "error")
                try {
                    // Before touching networking or constructing OkHttp.
                    if (mode != "dual") {
                        trace.begin(vpn, mode)
                        trace.mark("routeCheck")
                    }
                    val network = manager.activeNetwork
                    if (network == null || !matches(network, vpn)) {
                        measured = mapOf("status" to "routeUnavailable")
                    } else {
                        run.network = network
                        measured = run.execute()
                    }
                } catch (error: Throwable) {
                    checkRecoverable(error)
                    val reason = run.stop.get()
                    if (reason == null && mode != "dual") trace.mark("error", fault = activeFault(error))
                    measured = mapOf("status" to (reason ?: "error"))
                } finally {
                    try {
                        if (mode != "dual") trace.mark("cleanup")
                        if (!run.release()) {
                            measured = mapOf("status" to "error")
                        }
                        if (mode != "dual") trace.mark("finished", outcome = measured["status"] as? String ?: "error")
                    } finally {
                        occupied.set(false)
                        main.post {
                            if (active === run) {
                                active = null
                                val network = run.network
                                val reason = run.stop.get() ?: if (
                                    (network != null && !matches(network, vpn)) || run.physicalChanged()
                                ) "routeChanged" else null
                                if (!closed) reply(result, if (reason == null) measured
                                    else mapOf("status" to reason))
                            }
                        }
                    }
                }
            }
        } catch (error: Throwable) {
            checkRecoverable(error)
            active = null
            occupied.set(false)
            reply(result, mapOf("status" to "error"))
        }
    }

    fun cancel() { active?.abort("cancelled") }

    fun close() {
        if (closed) return
        closed = true
        channel.setMethodCallHandler(null)
        cancel()
        // The worker is the sole resource owner. It will unregister and release,
        // even after Activity recreation. Never interrupt a native DNS call and
        // then begin an overlapping measurement.
        worker.shutdown()
    }

    private inner class Run(val id: Long, val vpn: Boolean, val mode: String, family: Int?, private val mapOnly: Boolean, private val targetOnly: Boolean, private val targeted: Boolean, private val concurrent: Boolean, private val sleepWake: Boolean, private val warmWake: Boolean) {
        private val familyControl = if (mode == "dual") IpFamilyControl(manager, requireNotNull(family)) else null
        val stop = AtomicReference<String?>(null)
        val current = AtomicReference<Call?>(null)
        private val pairVpn = AtomicReference<Call?>(null)
        private val pairDirect = AtomicReference<Call?>(null)
        @Volatile var network: Network? = null // assigned only by worker; published before callback registration
        private var registered = false
        private var client: OkHttpClient? = null
        private var probeIndex = 0
        private val begin = now()
        private val deadline = begin + when (mode) {
            "dual" -> if (warmWake) 90000L else if (sleepWake) 45000L else 18000L
            "quick" -> 35000L
            else -> 70000L
        }
        @Volatile private var physical: Network? = null
        private var directClient: OkHttpClient? = null
        private var warmClient: OkHttpClient? = null

        private val callback by lazy { object : ConnectivityManager.NetworkCallback() {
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
        } }
        private fun createClient(bound: Network) = OkHttpClient.Builder()
            .socketFactory(bound.socketFactory)
            .dns(object : Dns {
                override fun lookup(hostname: String): List<java.net.InetAddress> {
                    guard()
                    return (familyControl?.resolve(bound, hostname, bound == network)
                        ?: bound.getAllByName(hostname).toList()).also { guard() }
                }
            })
            .proxy(Proxy.NO_PROXY)
            .connectionPool(ConnectionPool(if (mode == "dual") 0 else 1, 15, TimeUnit.SECONDS))
            .apply { if (mode == "dual") protocols(listOf(Protocol.HTTP_1_1)) }
            .connectTimeout(3000, TimeUnit.MILLISECONDS)
            .readTimeout(3000, TimeUnit.MILLISECONDS)
            .writeTimeout(3000, TimeUnit.MILLISECONDS)
            .callTimeout(CALL_MS, TimeUnit.MILLISECONDS)
            .retryOnConnectionFailure(false)
            .followRedirects(false).followSslRedirects(false)
            .build()

        private fun createTargetedClient(bound: Network,
                target: TargetRouteVerification.PreparedTarget,
                exchange: ((Interceptor.Chain) -> Response)? = null,
                window: LongArray? = null, keepAlive: Boolean = false): OkHttpClient {
            var lastCall: Call? = null
            return OkHttpClient.Builder()
                .socketFactory(bound.socketFactory)
                .dns(object : Dns {
                    override fun lookup(hostname: String): List<java.net.InetAddress> {
                        guardTarget(target)
                        if (hostname != TargetRouteVerification.HOST) throw UnknownHostException("Unexpected host")
                        return listOf(target.address)
                    }
                })
                .proxy(Proxy.NO_PROXY)
                .protocols(listOf(Protocol.HTTP_1_1))
                .connectionPool(ConnectionPool(if (keepAlive) 1 else 0,
                    if (keepAlive) 30L else 15L, TimeUnit.SECONDS))
                .connectTimeout(3000, TimeUnit.MILLISECONDS)
                .readTimeout(3000, TimeUnit.MILLISECONDS)
                .writeTimeout(3000, TimeUnit.MILLISECONDS)
                .callTimeout(CALL_MS, TimeUnit.MILLISECONDS)
                .retryOnConnectionFailure(false)
                .followRedirects(false).followSslRedirects(false)
                .apply {
                    if (window != null) eventListener(object : EventListener() {
                        override fun requestHeadersStart(call: Call) {
                            window[0] = now() - begin
                        }
                        override fun responseHeadersEnd(call: Call, response: Response) {
                            window[1] = now() - begin
                        }
                    })
                }
                .addNetworkInterceptor { chain ->
                    guardTarget(target)
                    // No second HTTP request for one call, even on a protocol follow-up.
                    if (lastCall === chain.call()) throw InterruptedIOException("Repeated request")
                    lastCall = chain.call()
                    val peer = chain.connection()?.route()?.socketAddress?.address
                    if (peer != target.address) throw InterruptedIOException("Unexpected peer")
                    if (exchange == null) chain.proceed(chain.request()) else exchange(chain)
                }
                .build()
        }

        private fun guardTarget(target: TargetRouteVerification.PreparedTarget) {
            guard()
            if (!target.isCurrent()) abort("routeChanged")
            guard()
        }

        fun abort(reason: String) {
            stop.compareAndSet(null, reason)
            for (slot in listOf(current, pairVpn, pairDirect)) {
                try { slot.get()?.cancel() }
                catch (error: Throwable) { checkRecoverable(error) }
            }
        }

        fun physicalChanged(): Boolean = physical?.let {
            DualRouteEvidence.physical(manager) != it
        } ?: false

        private fun guard() {
            if (stop.get() == null && network?.let { matches(it, vpn) } != true) abort("routeChanged")
            if (stop.get() == null && physicalChanged()) abort("routeChanged")
            if (stop.get() == null && now() >= deadline) abort("deadline")
            if (stop.get() != null || Thread.currentThread().isInterrupted) {
                throw InterruptedIOException("stopped")
            }
        }

        fun execute(): Map<String, Any> {
            guard()
            val bound = requireNotNull(network)
            if (mode != "dual") trace.mark("registerCallback")
            manager.registerDefaultNetworkCallback(callback)
            registered = true
            guard()
            if (mode != "dual") trace.mark("createClient")
            if (!mapOnly && !targetOnly && !targeted && !concurrent && !sleepWake && !warmWake) client = createClient(bound)
            guard()
            return if (mode == "dual") measureDual() else measure()
        }

        fun release(): Boolean {
            var ok = true
            fun clean(action: () -> Unit) {
                try { action() } catch (error: Throwable) {
                    checkRecoverable(error)
                    if (mode != "dual") trace.mark("cleanupError", fault = activeFault(error))
                    ok = false
                }
            }
            clean { current.getAndSet(null)?.cancel() }
            clean { pairVpn.getAndSet(null)?.cancel() }
            clean { pairDirect.getAndSet(null)?.cancel() }
            if (registered) {
                registered = false
                clean { manager.unregisterNetworkCallback(callback) }
            }
            val owned = listOfNotNull(client, directClient, warmClient)
            client = null
            directClient = null
            warmClient = null
            for (http in owned) {
                clean { http.connectionPool.evictAll() }
                clean { http.dispatcher.executorService.shutdown() }
            }
            return ok
        }

        // Manual test only. Never change VPN policy or route the process.
        // Each request uses a dedicated network-bound DNS resolver and sockets.
        private fun routeSample(http: OkHttpClient,
                slot: AtomicReference<Call?> = current,
                observer: WakeProbeTrace? = null, keepAlive: Boolean = false): DualRouteEvidence.Sample? {
            guard()
            // Builder copies share the original network-bound socket factory,
            // interceptors, dispatcher, pool and timeout configuration.
            val measuredHttp = if (observer == null) http else
                http.newBuilder().eventListener(observer).build()
            val call = measuredHttp.newCall(Request.Builder()
                .url("https://api.country.is/")
                .header("Cache-Control", "no-cache, no-store")
                .apply { if (!keepAlive) header("Connection", "close") }.build())
            slot.set(call)
            return try {
                guard()
                call.execute().use { response ->
                    guard()
                    observer?.httpStatus(response.code)
                    if (response.code != 200) {
                        observer?.outcome("httpStatus")
                        null
                    } else {
                        val source = response.body?.source()
                        if (source == null) {
                            observer?.outcome("bodyMissing")
                            null
                        } else if (source.request(4097L)) {
                            observer?.outcome("bodyTooLarge")
                            null
                        } else {
                            val decoded = DualRouteEvidence.decode(source.readUtf8())
                            observer?.outcome(if (decoded != null) "ok" else "bodyInvalid")
                            decoded
                        }
                    }
                }
            } catch (error: Exception) {
                observer?.outcome(WakeProbeTrace.failure(error))
                guard() // cancellation/route change must not become probe failure
                null
            } finally {
                slot.compareAndSet(call, null)
            }
        }

        private fun measureDual(): Map<String, Any> {
            val check = requireNotNull(familyControl)
            val timing = linkedMapOf<String, Any>()
            fun result(status: String, details: Map<String, Any> = emptyMap()) =
                mapOf<String, Any>("status" to status, "detailVersion" to 2,
                    "elapsedMs" to (now() - begin)) + timing + details + check.report()
            fun sample(http: OkHttpClient, name: String, stage: String): DualRouteEvidence.Sample? {
                check.beforeProbe()
                val started = now()
                val value = routeSample(http)
                guard()
                timing[name] = now() - started
                if (value == null) check.failProbe(stage)
                return value
            }
            guard()
            val inventory = NetworkDiscovery.capture(manager)
            guard()
            timing["discovery"] = inventory.report
            val direct = (if (inventory.report["status"] == "tooManyNetworks")
                DualRouteEvidence.physical(manager) else inventory.candidate)
                ?: return result("physicalUnavailable")
            physical = direct
            guard()
            val vpnNetwork = requireNotNull(network)
            if (warmWake) return measureWarmWake(vpnNetwork, direct, timing)
            if (sleepWake) return measureSleepWake(vpnNetwork, direct, timing)
            if (concurrent) return measureConcurrent(vpnNetwork, direct, timing)
            if (targeted) {
                return measureTargeted(vpnNetwork, direct, timing)
            }
            if (targetOnly) {
                val evidence = TargetRouteVerification(manager, check.family)
                    .measure(vpnNetwork, direct, ::guard)
                    ?: return mapOf("status" to "routeChanged")
                guard()
                return result("targetRouteCaptured", mapOf("targetRoute" to evidence))
            }
            val covered = check.inspect(vpnNetwork, direct, includeMap = mapOnly)
            guard()
            if (mapOnly) {
                if (!check.mapSnapshotStable) return mapOf("status" to "routeChanged")
                return result("routeMapCaptured")
            }
            if (!covered) {
                check.fail("preflight", "vpnRouteNotCovered")
                return result("vpnFamilyRouteUnavailable")
            }
            directClient = createClient(direct)
            val tunnel = requireNotNull(client)
            val first = sample(tunnel, "vpnBeforeMs", "vpnBefore")
                ?: return result("vpnProbeFailed")
            if (!check.observe("vpnBefore", first)) return result("familyEgressMismatch")
            if (first.country != "DE") return result("vpnNotVerified")
            if (!check.vpnCovered(vpnNetwork)) return result("routeChanged")
            val local = sample(requireNotNull(directClient), "directMs", "direct")
                ?: return result("directProbeFailed")
            if (!check.observe("direct", local)) return result("familyEgressMismatch")
            if (!check.vpnCovered(vpnNetwork)) return result("routeChanged")
            val last = sample(tunnel, "vpnAfterMs", "vpnAfter")
                ?: return result("vpnProbeFailed")
            if (!check.observe("vpnAfter", last)) return result("familyEgressMismatch")
            guard()
            if (!check.vpnCovered(vpnNetwork)) return result("routeChanged")
            return result(DualRouteEvidence.compare(first, local, last),
                DualRouteEvidence.details(first, local, last))
        }

        private fun measureTargeted(vpnNetwork: Network, direct: Network,
                                    timing: Map<String, Any>): Map<String, Any> {
            var prepared: TargetRouteVerification.PreparedTarget? = null
            val preflight = TargetRouteVerification(manager, 4)
                .measure(vpnNetwork, direct, ::guard) { prepared = it }
                ?: return mapOf("status" to "routeChanged")
            guard()
            val evidence = linkedMapOf<String, Any>("targetRoute" to preflight,
                "selectedTarget" to (prepared != null))
            fun finish(status: String) = mapOf<String, Any>(
                "status" to "targetedDualCaptured", "detailVersion" to 2,
                "requestedFamily" to 4, "elapsedMs" to (now() - begin),
                "targetedDual" to (evidence.toMap() + ("status" to status))
            ) + timing
            val target = prepared ?: return finish("targetUnavailable")
            guardTarget(target)
            client = createTargetedClient(vpnNetwork, target)
            directClient = createTargetedClient(direct, target)
            fun run(http: OkHttpClient, stage: String): DualRouteEvidence.Sample? {
                guardTarget(target)
                val started = now()
                val value = routeSample(http)
                guardTarget(target)
                evidence[stage + "Ms"] = now() - started
                if (value != null) evidence[stage + "Family"] =
                    if (value.address.address.size == 4) 4 else 6
                return value
            }
            val first = run(requireNotNull(client), "vpnBefore")
                ?: return finish("vpnBeforeFailed")
            if (first.address.address.size != 4) return finish("familyMismatch")
            evidence["vpnBeforeVerified"] = first.country == "DE"
            if (first.country != "DE") return finish("vpnNotVerified")
            val local = run(requireNotNull(directClient), "direct")
                ?: return finish("directFailed")
            if (local.address.address.size != 4) return finish("familyMismatch")
            val last = run(requireNotNull(client), "vpnAfter")
                ?: return finish("vpnAfterFailed")
            if (last.address.address.size != 4) return finish("familyMismatch")
            guardTarget(target)
            val changed = first.address != last.address
            val equalBefore = local.address == first.address
            val equalAfter = local.address == last.address
            val verified = last.country == "DE"
            evidence["vpnAfterVerified"] = verified
            evidence["vpnEgressChanged"] = changed
            evidence["directEqualsVpnBefore"] = equalBefore
            evidence["directEqualsVpnAfter"] = equalAfter
            evidence["sameTargetObserved"] = true
            evidence["sameNetworkObserved"] = true
            return finish(TargetedDualPolicy.comparison(verified, changed, equalBefore, equalAfter))
        }

        // A new, manual diagnostic only. Both pair clients own independent
        // network-bound sockets; neither shares the sequential call slot.
        private fun measureConcurrent(vpnNetwork: Network, direct: Network,
                                      timing: Map<String, Any>): Map<String, Any> {
            var prepared: TargetRouteVerification.PreparedTarget? = null
            val preflight = TargetRouteVerification(manager, 4)
                .measure(vpnNetwork, direct, ::guard) { prepared = it }
                ?: return mapOf("status" to "routeChanged")
            guard()
            val evidence = linkedMapOf<String, Any>(
                "targetRoute" to preflight, "selectedTarget" to (prepared != null))
            fun finish(status: String): Map<String, Any> {
                guard()
                return mapOf<String, Any>("status" to "concurrentDualCaptured",
                    "detailVersion" to 2, "requestedFamily" to 4,
                    "elapsedMs" to (now() - begin),
                    "concurrentDual" to (evidence.toMap() + ("status" to status))) + timing
            }
            val target = prepared ?: return finish("targetUnavailable")
            guardTarget(target)
            client = createTargetedClient(vpnNetwork, target)
            val tunnel = requireNotNull(client)
            val beforeStart = now()
            val before = routeSample(tunnel)
            val beforeMs = now() - beforeStart
            guardTarget(target)
            if (before == null) return finish("vpnBeforeFailed")
            if (before.address.address.size != 4) return finish("familyMismatch")
            if (before.country != "DE") return finish("vpnNotVerified")

            val gate = CyclicBarrier(2)
            // Written exclusively by its lane and read only after both workers
            // have terminated. Intervals exclude DNS, TCP, TLS and barrier wait.
            val vpnWindow = LongArray(2) { -1L }
            val directWindow = LongArray(2) { -1L }
            val exchange: (Interceptor.Chain) -> Response = { chain ->
                guardTarget(target)
                try {
                    gate.await(3000L, TimeUnit.MILLISECONDS)
                } catch (_: Exception) {
                    throw InterruptedIOException("Pair rendezvous failed")
                }
                guardTarget(target)
                chain.proceed(chain.request())
            }
            val pairTunnel = createTargetedClient(vpnNetwork, target, exchange, vpnWindow)
            var pairLocal: OkHttpClient? = null
            val executor = Executors.newFixedThreadPool(2)
            var parallelVpn: DualRouteEvidence.Sample? = null
            var parallelDirect: DualRouteEvidence.Sample? = null
            try {
                val local = createTargetedClient(direct, target, exchange, directWindow)
                pairLocal = local
                val vpnFuture = executor.submit<DualRouteEvidence.Sample?> {
                    routeSample(pairTunnel, pairVpn)
                }
                val directFuture = executor.submit<DualRouteEvidence.Sample?> {
                    routeSample(local, pairDirect)
                }
                parallelVpn = vpnFuture.get()
                parallelDirect = directFuture.get()
            } catch (error: Throwable) {
                abort("error")
                checkRecoverable(error)
                throw error
            } finally {
                // A cancelled or failed lane cannot outlive this run's exclusive
                // ownership. Do not release occupied until both workers exit.
                pairVpn.get()?.cancel()
                pairDirect.get()?.cancel()
                executor.shutdown()
                var interrupted = false
                while (!executor.isTerminated) {
                    try {
                        executor.awaitTermination(1, TimeUnit.SECONDS)
                    } catch (_: InterruptedException) {
                        interrupted = true
                    }
                }
                try {
                    for (http in listOfNotNull(pairTunnel, pairLocal)) {
                        http.connectionPool.evictAll()
                        http.dispatcher.executorService.shutdown()
                    }
                } finally {
                    if (interrupted) Thread.currentThread().interrupt()
                }
            }
            guardTarget(target)
            val middle = parallelVpn ?: return finish("pairFailed")
            val local = parallelDirect ?: return finish("pairFailed")
            if (middle.address.address.size != 4 || local.address.address.size != 4)
                return finish("familyMismatch")
            if (middle.country != "DE") return finish("vpnNotVerified")
            if (vpnWindow.any { it < 0 } || directWindow.any { it < 0 })
                return finish("pairFailed")
            val afterStart = now()
            val after = routeSample(tunnel)
            val afterMs = now() - afterStart
            guardTarget(target)
            if (after == null) return finish("vpnAfterFailed")
            if (after.address.address.size != 4) return finish("familyMismatch")
            if (after.country != "DE") return finish("vpnNotVerified")

            val stable = before.address == middle.address && middle.address == after.address
            val equal = local.address == middle.address
            val overlap = ConcurrentDualPolicy.overlap(vpnWindow[0], vpnWindow[1],
                directWindow[0], directWindow[1])
            evidence.putAll(mapOf(
                "vpnBeforeMs" to beforeMs, "vpnAfterMs" to afterMs,
                "vpnRequestStartMs" to vpnWindow[0], "vpnHeadersEndMs" to vpnWindow[1],
                "directRequestStartMs" to directWindow[0], "directHeadersEndMs" to directWindow[1],
                "overlapMs" to overlap, "allIpv4" to true, "allVpnVerified" to true,
                "vpnEgressStable" to stable, "directEqualsConcurrentVpn" to equal,
                "sameTargetObserved" to true, "sameNetworkObserved" to true))
            return finish(ConcurrentDualPolicy.outcome(stable, equal, overlap))
        }

        // A separate paired experiment: same prepared IPv4 target, two independent
        // VPN pools, no background keepalive traffic and no production routing.
        private fun measureWarmWake(vpnNetwork: Network, direct: Network,
                                    timing: Map<String, Any>): Map<String, Any> {
            var prepared: TargetRouteVerification.PreparedTarget? = null
            val preflight = TargetRouteVerification(manager, 4)
                .measure(vpnNetwork, direct, ::guard) { prepared = it }
                ?: return mapOf("status" to "routeChanged")
            guard()
            val evidence = linkedMapOf<String, Any>("targetRoute" to preflight,
                "selectedTarget" to (prepared != null))
            val target = prepared
            if (target == null) {
                evidence["status"] = "targetUnavailable"
            } else {
                guardTarget(target)
                client = createTargetedClient(vpnNetwork, target)
                directClient = createTargetedClient(direct, target)
                warmClient = createTargetedClient(vpnNetwork, target, keepAlive = true)
                evidence.putAll(WarmWakeComparison.run(
                    cold = requireNotNull(client), warm = requireNotNull(warmClient),
                    direct = requireNotNull(directClient), begin = begin,
                    warmFirst = id % 2L == 0L,
                    guard = { guardTarget(target) },
                    probe = { http, keep, observer ->
                        routeSample(http, observer = observer, keepAlive = keep)
                    }))
            }
            guard()
            return mapOf<String, Any>("status" to "warmWakeCaptured",
                "detailVersion" to 2, "requestedFamily" to 4,
                "elapsedMs" to (now() - begin), "warmWake" to evidence) + timing
        }

        // A bounded, explicit simulation of home -> 10 direct visits -> home.
        // No player access, background traffic, VPN restart, or policy training.
        private fun measureSleepWake(vpnNetwork: Network, direct: Network,
                                     timing: Map<String, Any>): Map<String, Any> {
            var prepared: TargetRouteVerification.PreparedTarget? = null
            val preflight = TargetRouteVerification(manager, 4)
                .measure(vpnNetwork, direct, ::guard) { prepared = it }
                ?: return mapOf("status" to "routeChanged")
            guard()
            val evidence = linkedMapOf<String, Any>(
                "targetRoute" to preflight, "selectedTarget" to (prepared != null))
            var completed = 0
            fun finish(status: String): Map<String, Any> {
                guard()
                return mapOf<String, Any>("status" to "sleepWakeCaptured",
                    "detailVersion" to 2, "requestedFamily" to 4,
                    "elapsedMs" to (now() - begin),
                    "sleepWake" to (evidence.toMap() +
                        mapOf("status" to status, "completedDirectCount" to completed))) + timing
            }
            val target = prepared ?: return finish("targetUnavailable")
            guardTarget(target)
            client = createTargetedClient(vpnNetwork, target)
            directClient = createTargetedClient(direct, target)
            val tunnel = requireNotNull(client)
            val local = requireNotNull(directClient)
            val memory = SleepWakeRouteMap()
            val analysis = linkedMapOf<String, Any>()
            evidence["wakeAnalysis"] = analysis
            val beforeAt = now()
            val beforeStart = beforeAt - begin
            val beforeTrace = WakeProbeTrace(beforeAt)
            val before = routeSample(tunnel, observer = beforeTrace)
            val beforeEnd = now() - begin
            guardTarget(target)
            analysis["before"] = beforeTrace.report(beforeStart, beforeEnd - beforeStart)
            if (before == null) return finish("vpnBeforeFailed")
            if (before.address.address.size != 4) return finish("familyMismatch")
            if (before.country != "DE") return finish("vpnNotVerified")
            check(memory.rememberVerified(0, SleepWakeRouteMap.Lane.VPN))

            val visits = ArrayList<Map<String, Long>>(SleepWakeRouteMap.DIRECT_COUNT)
            var directEgress: java.net.InetAddress? = null
            var lastEnd = beforeEnd
            repeat(SleepWakeRouteMap.DIRECT_COUNT) { index ->
                val due = begin + lastEnd + SleepWakeRouteMap.GAP_MS
                while (now() < due) {
                    guardTarget(target)
                    Thread.sleep(minOf(100L, due - now()).coerceAtLeast(1L))
                }
                guardTarget(target)
                val started = now() - begin
                val sample = routeSample(local)
                val ended = now() - begin
                guardTarget(target)
                if (sample == null) return finish("directFailed")
                if (sample.address.address.size != 4) return finish("familyMismatch")
                if (sample.address == before.address) return finish("sameEgress")
                if (directEgress != null && sample.address != directEgress)
                    return finish("directEgressChanged")
                directEgress = sample.address
                check(memory.rememberVerified(index + 1, SleepWakeRouteMap.Lane.DIRECT))
                visits.add(mapOf("startMs" to started, "endMs" to ended))
                lastEnd = ended
                completed++
            }

            // The return lane must be selected by the run-local memory, not
            // inferred from a failed direct attempt or a channel index.
            val lookupAt = SystemClock.elapsedRealtimeNanos()
            val returnLane = memory.lookup(0)
            analysis["mapLookupUs"] = (SystemClock.elapsedRealtimeNanos() - lookupAt) / 1000L
            analysis["mapHit"] = returnLane == SleepWakeRouteMap.Lane.VPN
            if (returnLane != SleepWakeRouteMap.Lane.VPN) return finish("mapMiss")
            guardTarget(target)
            val wakeAt = now()
            val wakeStart = wakeAt - begin
            val wakeTrace = WakeProbeTrace(wakeAt)
            // returnLane was read from the map and must be the verified VPN lane.
            val wake = routeSample(tunnel, observer = wakeTrace)
            val wakeEnd = now() - begin
            guardTarget(target)
            analysis["wake"] = wakeTrace.report(wakeStart, wakeEnd - wakeStart)
            analysis["vpnIdleMs"] = wakeStart - beforeEnd
            if (wake == null) return finish("wakeFailed")
            if (wake.address.address.size != 4) return finish("familyMismatch")
            if (wake.country != "DE") return finish("vpnNotVerified")
            if (wake.address != before.address) return finish("vpnEgressChanged")
            evidence.putAll(mapOf(
                "beforeStartMs" to beforeStart, "beforeEndMs" to beforeEnd,
                "directVisits" to visits, "wakeStartMs" to wakeStart,
                "wakeEndMs" to wakeEnd, "wakeMs" to (wakeEnd - wakeStart),
                "vpnIdleMs" to (wakeStart - beforeEnd),
                "mapEntries" to memory.size, "wakeMapHit" to true,
                "allIpv4" to true, "vpnBeforeAfterVerified" to true,
                "vpnEgressStable" to true, "directEgressStable" to true,
                "directDistinct" to true, "sameTargetObserved" to true,
                "sameNetworkObserved" to true))
            return finish("sleepWakeVerified")
        }

        private fun waitUntil(at: Long) {
            while (now() < at) {
                guard()
                Thread.sleep(minOf(100L, at - now()).coerceAtLeast(1L))
            }
        }

        private fun probe(kind: String, size: Int): Map<String, Any> {
            guard()
            val index = ++probeIndex
            trace.mark("probeStart", kind, index)
            val timing = linkedMapOf<String, Any>("kind" to kind)
            // Only first occurrence of each phase per call; never log addresses.
            val marked = mutableSetOf<String>()
            fun phase(stage: String) {
                if ((index == 1 || kind != "latency") && marked.add(stage))
                    trace.mark(stage, kind, index)
            }
            var dnsAt = -1L
            var tlsAt = -1L
            var connectAt = -1L
            var sent = 0L
            var received = 0L
            var status = "error"
            val listener = object : EventListener() {
                override fun dnsStart(call: Call, domainName: String) { phase("dns"); dnsAt = now() }
                override fun dnsEnd(call: Call, domainName: String, inetAddressList: List<java.net.InetAddress>) {
                    if (dnsAt >= 0) timing["dnsMs"] = now() - dnsAt
                }
                override fun connectStart(call: Call, inetSocketAddress: java.net.InetSocketAddress, proxy: Proxy) {
                    phase("tcp")
                    connectAt = now()
                }
                override fun secureConnectStart(call: Call) { phase("tls"); tlsAt = now() }
                override fun secureConnectEnd(call: Call, handshake: Handshake?) {
                    if (tlsAt >= 0 && handshake != null) timing["tlsMs"] = now() - tlsAt
                }
                override fun connectEnd(call: Call, inetSocketAddress: java.net.InetSocketAddress, proxy: Proxy, protocol: Protocol?) {
                    if (connectAt >= 0) timing["connectIncludingTlsMs"] = now() - connectAt
                }
                override fun requestHeadersStart(call: Call) { phase("request") }
                override fun responseHeadersStart(call: Call) { phase("headers") }
                override fun requestBodyStart(call: Call) { phase("uploadBody") }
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
            val call = requireNotNull(client).newBuilder().eventListener(listener)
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
                        phase("downloadBody")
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
            trace.mark("probeEnd", kind, index, outcome = status)
            return timing
        }

        private fun measure(): Map<String, Any> {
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
            val link = manager.getLinkProperties(requireNotNull(network))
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
