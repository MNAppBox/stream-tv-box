package com.example.stream_box_tv;

import android.app.ActivityManager;
import android.app.ApplicationExitInfo;
import android.content.Context;
import android.os.Build;
import android.os.Process;
import android.util.AtomicFile;

import org.json.JSONObject;

import java.io.ByteArrayOutputStream;
import java.io.File;
import java.io.FileInputStream;
import java.io.FileOutputStream;
import java.io.IOException;
import java.nio.charset.StandardCharsets;
import java.util.ArrayList;
import java.util.Collections;
import java.util.List;
import java.util.UUID;
import java.util.concurrent.atomic.AtomicBoolean;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;
import java.util.regex.Matcher;
import java.util.regex.Pattern;

/** Process-wide, private session journal. Only sanitized Dart reports are accepted.
 * All normal disk operations run on one worker, never on the UI thread. */
public final class DiagnosticJournal {
    private static final int KEEP = 5;
    private static final int REPORT_LIMIT = 110000;
    private static final int FILE_LIMIT = 180000;
    private static final String HEADER = "Stream Box TV – Hilfe & Fehlerbericht";
    private static final Pattern NAME = Pattern.compile("session-([1-9][0-9]{0,15})\\.json(?:\\.bak|\\.new)?");
    private static DiagnosticJournal instance;
    private final Context app;
    private final String processMarker = UUID.randomUUID().toString();
    private final AtomicBoolean crashWritten = new AtomicBoolean();
    private final File directory;
    private final ExecutorService worker = Executors.newSingleThreadExecutor();
    // A separate crash file avoids competing with an in-flight AtomicFile write.
    private volatile long activeId;
    private String activeToken = "";
    private JSONObject active;
    private long revision = -1;

    public static synchronized DiagnosticJournal get(Context context) {
        if (instance == null) instance = new DiagnosticJournal(context.getApplicationContext());
        return instance;
    }

    private DiagnosticJournal(Context context) {
        app = context;
        directory = new File(app.getNoBackupFilesDir(), "diagnostics-63");
        Thread.UncaughtExceptionHandler previous = Thread.getDefaultUncaughtExceptionHandler();
        if (previous != null) {
            Thread.setDefaultUncaughtExceptionHandler((thread, error) -> {
                try {
                    long id = activeId;
                    if (id > 0 && crashWritten.compareAndSet(false, true)) writeCrash(id, error);
                } catch (Throwable ignored) {
                    // In particular, never mask an original out-of-memory crash.
                } finally {
                    previous.uncaughtException(thread, error);
                }
            });
        }
    }

    public void execute(Runnable action) { worker.execute(action); }

    /** Called only by the journal worker. Repeated begin for the same token is idempotent. */
    public List<String> begin(String token, long rev, String report) throws Exception {
        requireReport(report);
        if (!token.matches("[a-f0-9]{32}") || rev < 0) throw new IOException("invalid session");
        if (active != null && activeToken.equals(token)) {
            save(token, rev, report);
            return history();
        }
        if (!directory.isDirectory() && !directory.mkdirs()) throw new IOException("journal directory");
        List<Long> ids = ids();
        // If a former deletion failed, do not accumulate unlimited sessions.
        if (ids.size() > KEEP) {
            prune(ids);
            ids = ids();
            if (ids.size() > KEEP) throw new IOException("journal retention");
        }
        long next = ids.isEmpty() ? 1 : ids.get(ids.size() - 1) + 1;
        if (next > 9999999999999999L) throw new IOException("journal sequence");
        JSONObject entry = new JSONObject();
        entry.put("pid", Process.myPid());
        entry.put("process", processMarker);
        entry.put("start", System.currentTimeMillis());
        entry.put("saved", entry.getLong("start"));
        entry.put("report", report);
        // Keep the previous sessions intact if creating this one fails.
        write(session(next), entry);
        active = entry;
        activeToken = token;
        revision = rev;
        activeId = next;
        ids.add(next);
        prune(ids);
        return history();
    }

    private void prune(List<Long> ids) {
        while (ids.size() > KEEP) {
            long old = ids.remove(0);
            session(old).delete();
            crash(old).delete();
            dartError(old).delete();
        }
    }

    /** Small separate checkpoint for an observed Dart/Flutter exception.
     * This is evidence of an error, NOT evidence that it terminated the process. */
    public boolean noteDartError(String token, String kind, String source) throws Exception {
        if (active == null || !activeToken.equals(token)) return false;
        if (!kind.matches("state|argument|range|type|assertion|format|timeout|platform|missingPlugin|unsupported|flutter|other"))
            return false;
        String location = source != null && source.matches("[a-zA-Z0-9_/]{1,160}\\.dart:[0-9]{1,7}")
                ? " @ " + source : "";
        write(dartError(activeId), new JSONObject().put("marker", kind + location));
        return true;
    }

    public boolean save(String token, long rev, String report) throws Exception {
        if (active == null || !activeToken.equals(token)) return false;
        if (rev <= revision) return true;
        requireReport(report);
        JSONObject entry = new JSONObject(active.toString());
        entry.put("report", report);
        entry.put("saved", System.currentTimeMillis());
        write(session(activeId), entry);
        active = entry;
        revision = rev;
        return true;
    }

    public List<String> history() {
        List<Long> ids = ids();
        List<String> result = new ArrayList<>();
        long upper = active == null ? System.currentTimeMillis() : active.optLong("start");
        String nextProcess = active == null ? "" : active.optString("process");
        // Newest first. The next session start bounds the previous process's exit.
        for (int i = ids.size() - 1; i >= 0 && result.size() < KEEP - 1; i--) {
            long id = ids.get(i);
            if (id >= activeId) continue;
            try {
                JSONObject entry = read(session(id), FILE_LIMIT);
                long start = entry.getLong("start");
                long saved = entry.getLong("saved");
                int pid = entry.getInt("pid");
                String report = entry.getString("report");
                requireReport(report);
                String process = entry.optString("process");
                String reason = entry.optString("exit", "");
                if (reason.isEmpty() && !process.isEmpty() && process.equals(nextProcess)) {
                    reason = "Neue Sitzung im selben Prozess (kein Prozessende dazwischen)";
                }
                if (reason.isEmpty() && Build.VERSION.SDK_INT >= 30 && start > 0
                        && saved >= start && upper >= saved && pid > 0) {
                    reason = Api30.exitReason(app, pid, start, saved, upper);
                    if (!reason.isEmpty()) {
                        // Retain a confirmed record even after Android rotates its history.
                        entry.put("exit", reason);
                        try { write(session(id), entry); } catch (Exception ignored) {}
                    }
                }
                String marker = "";
                try {
                    JSONObject crash = read(crash(id), 4096);
                    marker = crash.optString("marker", "");
                } catch (Exception ignored) {}
                String dart = "";
                try {
                    dart = read(dartError(id), 4096).optString("marker", "");
                } catch (Exception ignored) {}
                if (reason.isEmpty()) reason = Build.VERSION.SDK_INT >= 30
                        ? "Nicht eindeutig ermittelbar (kein passender Android-Datensatz)"
                        : "Nicht verfügbar (Android unter 11)";
                result.add("Beendigungsgrund: " + reason
                        + (marker.isEmpty() ? "" : "\nJava/Kotlin: " + marker)
                        + (dart.isEmpty() ? "" : "\nDart/Flutter Fehlerhinweis (nicht zwingend Absturz): " + dart)
                        + "\nLetzter dauerhaft gespeicherter Stand:\n" + report);
                upper = start;
                nextProcess = process;
            } catch (Exception ignored) {
                // A missing/corrupt session makes the older matching interval uncertain.
                upper = 0;
                nextProcess = "";
            }
        }
        return result;
    }

    private static final class Api30 {
        static String exitReason(Context app, int pid, long start, long saved, long upper) {
            try {
                ActivityManager manager = (ActivityManager) app.getSystemService(Context.ACTIVITY_SERVICE);
                ApplicationExitInfo match = null;
                for (ApplicationExitInfo info : manager.getHistoricalProcessExitReasons(app.getPackageName(), pid, 32)) {
                    long at = info.getTimestamp();
                    if (info.getPid() != pid || !app.getPackageName().equals(info.getProcessName())
                            || at < start || at < saved || at >= upper) continue;
                    if (match != null) return ""; // ambiguous, never guess
                    match = info;
                }
                if (match == null) return "";
                String reason;
                switch (match.getReason()) {
                    case ApplicationExitInfo.REASON_EXIT_SELF: reason = "Prozess selbst beendet"; break;
                    case ApplicationExitInfo.REASON_SIGNALED: reason = "Systemsignal"; break;
                    case ApplicationExitInfo.REASON_LOW_MEMORY: reason = "Speichermangel"; break;
                    case ApplicationExitInfo.REASON_CRASH: reason = "Java/Kotlin-Absturz"; break;
                    case ApplicationExitInfo.REASON_CRASH_NATIVE: reason = "Nativer Absturz"; break;
                    case ApplicationExitInfo.REASON_ANR: reason = "ANR (App antwortete nicht)"; break;
                    case ApplicationExitInfo.REASON_INITIALIZATION_FAILURE: reason = "Initialisierung fehlgeschlagen"; break;
                    case ApplicationExitInfo.REASON_PERMISSION_CHANGE: reason = "Berechtigung geändert"; break;
                    case ApplicationExitInfo.REASON_EXCESSIVE_RESOURCE_USAGE: reason = "Ressourcenlimit"; break;
                    case ApplicationExitInfo.REASON_USER_REQUESTED: reason = "Vom Benutzer/System angefordert"; break;
                    case ApplicationExitInfo.REASON_USER_STOPPED: reason = "Benutzer gestoppt"; break;
                    case ApplicationExitInfo.REASON_DEPENDENCY_DIED: reason = "Abhängiger Prozess beendet"; break;
                    default: reason = "Anderer oder unbekannter Android-Grund"; break;
                }
                return reason + " (reason=" + match.getReason() + ", status=" + match.getStatus() + ")";
            } catch (Exception ignored) { return ""; }
        }
    }

    private void writeCrash(long id, Throwable error) throws Exception {
        // Android may wrap the original exception in a RuntimeException.
        Throwable cause = error;
        for (int i = 0; i < 4; i++) {
            Throwable next = cause.getCause();
            if (next == null || next == cause) break;
            cause = next;
        }
        String kind = cause instanceof OutOfMemoryError ? "OutOfMemoryError"
                : cause instanceof StackOverflowError ? "StackOverflowError"
                : cause instanceof NullPointerException ? "NullPointerException"
                : cause instanceof IllegalStateException ? "IllegalStateException"
                : cause instanceof IllegalArgumentException ? "IllegalArgumentException"
                : cause instanceof SecurityException ? "SecurityException"
                : cause instanceof LinkageError ? "LinkageError"
                : cause instanceof IOException ? "IOException" : "Unbehandelte Ausnahme";
        String location = "";
        // No message, thread name, raw stack trace, URL or process ID in the report.
        for (StackTraceElement frame : cause.getStackTrace()) {
            String name = frame.getClassName();
            String method = frame.getMethodName();
            if (name.startsWith("com.example.stream_box_tv.")
                    && name.matches("[a-zA-Z0-9_.$]{1,160}")
                    && method.matches("[a-zA-Z0-9_.$<>]{1,80}")) {
                location = " @ " + name + "." + method + ":" + Math.max(0, frame.getLineNumber());
                break;
            }
        }
        write(crash(id), new JSONObject().put("marker", kind + location));
    }

    private List<Long> ids() {
        List<Long> result = new ArrayList<>();
        String[] files = directory.list();
        if (files != null) for (String file : files) {
            Matcher m = NAME.matcher(file);
            if (m.matches()) {
                long id = Long.parseLong(m.group(1));
                if (!result.contains(id)) result.add(id);
            }
        }
        Collections.sort(result);
        return result;
    }

    private AtomicFile session(long id) { return new AtomicFile(new File(directory, "session-" + id + ".json")); }
    private AtomicFile dartError(long id) { return new AtomicFile(new File(directory, "dart-" + id + ".json")); }
    private AtomicFile crash(long id) { return new AtomicFile(new File(directory, "crash-" + id + ".json")); }

    private static void requireReport(String report) throws IOException {
        if (report == null || report.length() > REPORT_LIMIT || !report.startsWith(HEADER))
            throw new IOException("invalid report");
    }

    private static JSONObject read(AtomicFile file, int max) throws Exception {
        try (FileInputStream input = file.openRead();
             ByteArrayOutputStream output = new ByteArrayOutputStream()) {
            byte[] buffer = new byte[4096];
            int n;
            while ((n = input.read(buffer)) != -1) {
                if (output.size() + n > max) throw new IOException("journal too large");
                output.write(buffer, 0, n);
            }
            return new JSONObject(new String(output.toByteArray(), StandardCharsets.UTF_8));
        }
    }

    private static void write(AtomicFile file, JSONObject value) throws Exception {
        byte[] bytes = value.toString().getBytes(StandardCharsets.UTF_8);
        if (bytes.length > FILE_LIMIT) throw new IOException("journal too large");
        FileOutputStream out = file.startWrite();
        try {
            out.write(bytes);
            // Surface sync failure rather than acknowledging an unsaved checkpoint.
            out.getFD().sync();
            file.finishWrite(out);
        } catch (Exception error) {
            file.failWrite(out);
            throw error;
        }
        try (FileInputStream input = file.openRead()) {
            byte[] buffer = new byte[4096];
            int offset = 0, n;
            while ((n = input.read(buffer)) != -1) {
                if (offset + n > bytes.length) throw new IOException("journal verification");
                for (int i = 0; i < n; i++) {
                    if (bytes[offset + i] != buffer[i]) throw new IOException("journal verification");
                }
                offset += n;
            }
            if (offset != bytes.length) throw new IOException("journal verification");
        }
    }
}
