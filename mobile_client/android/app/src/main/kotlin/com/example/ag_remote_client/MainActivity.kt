package com.example.ag_remote_client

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
import java.util.Locale
import java.util.concurrent.Executors

class MainActivity : FlutterActivity() {
    companion object {
        private const val UPDATER_CHANNEL = "com.example.ag_remote_client/updater"
    }

    private val ioExecutor = Executors.newSingleThreadExecutor()

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, UPDATER_CHANNEL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "getAppVersion" -> handleGetAppVersion(result)
                    "getUpdatesDir" -> handleGetUpdatesDir(result)
                    "sha256File" -> handleSha256File(call.argument<String>("path"), result)
                    "canInstallPackages" -> result.success(canInstallPackagesCompat())
                    "openInstallPermissionSettings" -> handleOpenInstallPermissionSettings(result)
                    "installApk" -> handleInstallApk(call.argument<String>("path"), result)
                    else -> result.notImplemented()
                }
            }
    }

    private fun handleGetAppVersion(result: MethodChannel.Result) {
        try {
            val pkgInfo = packageManager.getPackageInfo(packageName, 0)
            val versionCode = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
                pkgInfo.longVersionCode.toInt()
            } else {
                @Suppress("DEPRECATION")
                pkgInfo.versionCode
            }
            val versionName = pkgInfo.versionName ?: "1.0.0"
            result.success(mapOf("versionCode" to versionCode, "versionName" to versionName))
        } catch (e: Exception) {
            result.error("VERSION_ERROR", e.message, null)
        }
    }

    private fun handleGetUpdatesDir(result: MethodChannel.Result) {
        try {
            val dir = File(cacheDir, "updates")
            if (!dir.exists()) {
                dir.mkdirs()
            }
            result.success(dir.absolutePath)
        } catch (e: Exception) {
            result.error("DIR_ERROR", e.message, null)
        }
    }

    private fun handleSha256File(path: String?, result: MethodChannel.Result) {
        if (path.isNullOrBlank()) {
            result.error("INVALID_ARG", "File path is required", null)
            return
        }
        ioExecutor.execute {
            try {
                val file = File(path)
                val digest = MessageDigest.getInstance("SHA-256")
                file.inputStream().use { input ->
                    val buffer = ByteArray(16 * 1024)
                    while (true) {
                        val read = input.read(buffer)
                        if (read <= 0) break
                        digest.update(buffer, 0, read)
                    }
                }
                val hex = digest.digest().joinToString(separator = "") { b ->
                    "%02x".format(Locale.US, b.toInt() and 0xFF)
                }
                runOnUiThread { result.success(hex) }
            } catch (e: Exception) {
                runOnUiThread { result.error("HASH_ERROR", e.message, null) }
            }
        }
    }

    private fun canInstallPackagesCompat(): Boolean {
        return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            try {
                packageManager.canRequestPackageInstalls()
            } catch (_: Exception) {
                false
            }
        } else {
            true
        }
    }

    private fun handleOpenInstallPermissionSettings(result: MethodChannel.Result) {
        try {
            val intent = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                Intent(
                    Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES,
                    Uri.parse("package:$packageName")
                )
            } else {
                Intent(Settings.ACTION_SECURITY_SETTINGS)
            }.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            startActivity(intent)
            result.success(true)
        } catch (e: Exception) {
            result.error("SETTINGS_ERROR", e.message, null)
        }
    }

    private fun handleInstallApk(path: String?, result: MethodChannel.Result) {
        if (path.isNullOrBlank()) {
            result.error("INVALID_ARG", "APK file path is required", null)
            return
        }
        try {
            val apkFile = File(path)
            if (!apkFile.exists() || apkFile.length() <= 0L) {
                result.error("NOT_FOUND", "Berkas APK tidak ditemukan untuk dipasang.", null)
                return
            }
            val uri = FileProvider.getUriForFile(
                this,
                "$packageName.fileprovider",
                apkFile
            )
            val installIntent = Intent(Intent.ACTION_VIEW).apply {
                setDataAndType(uri, "application/vnd.android.package-archive")
                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_GRANT_READ_URI_PERMISSION)
            }
            startActivity(installIntent)
            result.success(true)
        } catch (e: Exception) {
            result.error("INSTALL_ERROR", e.message, null)
        }
    }

    override fun onDestroy() {
        ioExecutor.shutdownNow()
        super.onDestroy()
    }
}
