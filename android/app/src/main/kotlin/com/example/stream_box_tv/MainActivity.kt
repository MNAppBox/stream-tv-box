package com.example.stream_box_tv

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
    private var live: LiveEngine? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        live?.dispose()
        live = LiveEngine(this, flutterEngine)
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

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        live?.dispose()
        live = null
        updates?.setMethodCallHandler(null)
        updates = null
        super.cleanUpFlutterEngine(flutterEngine)
    }

    override fun onDestroy() {
        verifier.shutdownNow()
        super.onDestroy()
    }
}
