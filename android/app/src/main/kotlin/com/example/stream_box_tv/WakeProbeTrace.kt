package com.example.stream_box_tv

import android.os.SystemClock
import okhttp3.Call
import okhttp3.Connection
import okhttp3.EventListener
import okhttp3.Handshake
import okhttp3.Protocol
import okhttp3.Response
import java.io.IOException
import java.io.InterruptedIOException
import java.net.ConnectException
import java.net.InetAddress
import java.net.InetSocketAddress
import java.net.Proxy
import java.net.ProtocolException
import java.net.SocketTimeoutException
import java.net.UnknownHostException
import javax.net.ssl.SSLException

/**
 * One listener per measured HTTPS call. Timestamps only; never records
 * addresses, hostnames, raw errors, TLS details, response headers or bodies.
 */
internal class WakeProbeTrace(private val startedAt: Long,
                              private val trackConnection: Boolean = false) : EventListener() {
    // Ephemeral object identity only; never exported or persisted.
    private var acquired: Connection? = null
    private var acquiredCount = 0
    private val events = ArrayList<Map<String, Any>>(24)
    private var truncated = false
    private var result = "unknown"
    private var code: Int? = null

    @Synchronized private fun mark(stage: String) {
        if (events.size >= 24) {
            truncated = true
            return
        }
        events.add(mapOf("stage" to stage,
            "atMs" to (SystemClock.elapsedRealtime() - startedAt).coerceAtLeast(0L)))
    }

    override fun callStart(call: Call) = mark("callStart")
    // This is OkHttp's pinned-address lookup, NOT a fresh network DNS query.
    override fun dnsStart(call: Call, domainName: String) = mark("pinnedLookupStart")
    override fun dnsEnd(call: Call, domainName: String,
                        inetAddressList: List<InetAddress>) = mark("pinnedLookupEnd")
    override fun connectStart(call: Call, inetSocketAddress: InetSocketAddress,
                              proxy: Proxy) = mark("connectStart")
    override fun secureConnectStart(call: Call) = mark("tlsStart")
    override fun secureConnectEnd(call: Call, handshake: Handshake?) =
        mark(if (handshake == null) "tlsEndUnknown" else "tlsEnd")
    override fun connectEnd(call: Call, inetSocketAddress: InetSocketAddress,
                            proxy: Proxy, protocol: Protocol?) = mark("connectEnd")
    override fun connectFailed(call: Call, inetSocketAddress: InetSocketAddress,
                               proxy: Proxy, protocol: Protocol?, ioe: IOException) =
        mark("connectFailed")
    @Synchronized override fun connectionAcquired(call: Call, connection: Connection) {
        if (trackConnection) {
            acquiredCount++
            acquired = connection
        }
        mark("connectionAcquired")
    }
    @Synchronized fun singleConnection(): Connection? =
        if (acquiredCount == 1) acquired else null
    override fun requestHeadersStart(call: Call) = mark("requestStart")
    override fun requestHeadersEnd(call: Call, request: okhttp3.Request) = mark("requestEnd")
    override fun responseHeadersStart(call: Call) = mark("headersStart")
    override fun responseHeadersEnd(call: Call, response: Response) = mark("headersEnd")
    override fun responseBodyStart(call: Call) = mark("bodyStart")
    override fun responseBodyEnd(call: Call, byteCount: Long) = mark("bodyEnd")
    override fun callEnd(call: Call) = mark("callEnd")
    override fun callFailed(call: Call, ioe: IOException) = mark("callFailed")

    @Synchronized fun outcome(value: String) { result = value }
    @Synchronized fun httpStatus(value: Int) { if (value in 100..599) code = value }

    @Synchronized fun report(startMs: Long, elapsedMs: Long): Map<String, Any> {
        val safe = events.filter { (it["atMs"] as Long) <= elapsedMs }
        val fields = linkedMapOf<String, Any>(
            "startMs" to startMs, "elapsedMs" to elapsedMs,
            "outcome" to result, "events" to safe,
            "truncated" to (truncated || safe.size != events.size))
        code?.let { fields["httpStatus"] = it }
        return fields
    }

    companion object {
        // Report exception category, not an asserted root cause.
        fun failure(error: Exception): String = when (error) {
            is SocketTimeoutException -> "socketTimeout"
            is UnknownHostException -> "lookupFailed"
            is SSLException -> "tlsError"
            is ConnectException -> "connectError"
            is ProtocolException -> "protocolError"
            is InterruptedIOException -> "interruptedIo"
            is IOException -> "ioError"
            else -> "error"
        }
    }
}
