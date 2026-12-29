package com.example.stream_box_tv

import android.content.Context
import android.os.SystemClock
import android.util.AtomicFile
import java.io.File

// Do not hide truly fatal VM conditions; capture ordinary exceptions,
// AssertionError and LinkageError at the isolated diagnostic boundary.
internal fun checkRecoverable(error: Throwable) {
    if (error is VirtualMachineError || error is ThreadDeath) throw error
}

// Fixed labels only: no message, address, host, stack, or user content.
internal fun activeFault(error: Throwable): String = when (error) {
    is java.net.UnknownHostException -> "unknownHost"
    is javax.net.ssl.SSLException -> "ssl"
    is java.net.SocketTimeoutException -> "socketTimeout"
    is java.io.InterruptedIOException -> "interruptedIo"
    is java.io.IOException -> "io"
    is SecurityException -> "security"
    is IllegalStateException -> "illegalState"
    is IllegalArgumentException -> "illegalArgument"
    is NullPointerException -> "nullPointer"
    is AssertionError -> "assertion"
    is LinkageError -> "linkage"
    is RuntimeException -> "runtime"
    else -> "other"
}

/** Small independent last-run checkpoint. Written only on diagnostic worker.
 * No disk access on UI, network callbacks or normal playback paths.
 */
internal class ActiveTestTrace(context: Context) {
    companion object {
        private const val MAX_BYTES = 16384
        private const val MAX_ROWS = 80
        private val lock = Any()
        private val stageNames = setOf("start", "routeCheck", "registerCallback",
            "createClient", "probeStart", "dns", "tcp", "tls", "request", "headers",
            "uploadBody", "downloadBody", "probeEnd", "error", "cleanup",
            "cleanupError", "finished")
        private val kinds = setOf("latency", "download", "upload")
        private val outcomes = setOf("ok", "http", "sizeMismatch", "dns", "tls",
            "timeout", "io", "error", "complete", "routeUnavailable",
            "routeChanged", "cancelled", "deadline")
        private val faults = setOf("unknownHost", "ssl", "socketTimeout", "interruptedIo",
            "io", "security", "illegalState", "illegalArgument", "nullPointer",
            "assertion", "linkage", "runtime", "other")
        private val header = Regex("activeTrace=1 mode=(quick|stability) vpn=[01]")
        private val row = Regex("""\+\d{1,12}ms stage=([A-Za-z]+)(?: probe=([a-z]+) index=([1-7]))?(?: fault=([A-Za-z]+))?(?: outcome=([A-Za-z]+))?""")
    }

    private val file = AtomicFile(File(context.noBackupFilesDir, "active-test-trace-v1.txt"))
    private val lines = ArrayList<String>()
    private var start = 0L

    fun begin(vpn: Boolean, mode: String) {
        lines.clear()
        if (mode != "quick" && mode != "stability") return
        start = SystemClock.elapsedRealtime()
        lines.add("activeTrace=1 mode=$mode vpn=${if (vpn) 1 else 0}")
        mark("start")
    }

    fun mark(stage: String, kind: String? = null, index: Int = 0,
             fault: String? = null, outcome: String? = null) {
        if (lines.isEmpty() || stage !in stageNames) return
        if (kind != null && (kind !in kinds || index !in 1..7)) return
        if (fault != null && fault !in faults) return
        if (outcome != null && outcome !in outcomes) return
        if (lines.size >= MAX_ROWS + 1) lines.removeAt(1)
        lines.add(buildString {
            append("+${(SystemClock.elapsedRealtime() - start).coerceIn(0L, 999999999999L)}ms stage=$stage")
            if (kind != null) append(" probe=$kind index=$index")
            if (fault != null) append(" fault=$fault")
            if (outcome != null) append(" outcome=$outcome")
        })
        synchronized(lock) {
            try {
                val out = file.startWrite()
                try {
                    out.write(lines.joinToString("\n").toByteArray(Charsets.UTF_8))
                    file.finishWrite(out)
                } catch (error: Throwable) {
                    file.failWrite(out)
                    checkRecoverable(error)
                }
            } catch (error: Throwable) {
                checkRecoverable(error)
                // A failed diagnostic write must not interrupt measurement.
            }
        }
    }

    fun read(): String? = synchronized(lock) {
        try {
            val data = file.openRead().use { input ->
                val bytes = ByteArray(MAX_BYTES + 1)
                var size = 0
                while (size < bytes.size) {
                    val n = input.read(bytes, size, bytes.size - size)
                    if (n <= 0) break
                    size += n
                }
                if (size > MAX_BYTES) return@synchronized null
                String(bytes, 0, size, Charsets.UTF_8)
            }
            val saved = data.split('\n')
            if (saved.size !in 2..(MAX_ROWS + 1) || !header.matches(saved.first()))
                return@synchronized null
            if (!saved.drop(1).all { line ->
                val fields = row.matchEntire(line) ?: return@all false
                fields.groupValues[1] in stageNames &&
                    (fields.groupValues[2].isEmpty() || fields.groupValues[2] in kinds) &&
                    (fields.groupValues[4].isEmpty() || fields.groupValues[4] in faults) &&
                    (fields.groupValues[5].isEmpty() || fields.groupValues[5] in outcomes)
            }) return@synchronized null
            data
        } catch (error: Throwable) {
            checkRecoverable(error)
            null
        }
    }
}
