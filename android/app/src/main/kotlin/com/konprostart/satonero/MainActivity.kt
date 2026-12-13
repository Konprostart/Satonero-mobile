package com.konprostart.satonero

import android.content.Intent
import android.net.Uri
import android.os.Build
import android.provider.Settings
import androidx.core.content.FileProvider
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File

/**
 * Hosts the updater platform channel.
 *
 * The channel exposes the running build's identity (versionName, versionCode,
 * supported ABIs) and hands a verified APK to Android's package installer.
 * It never installs anything silently: the platform shows its own confirmation
 * dialog and the user has to accept.
 */
class MainActivity : FlutterActivity() {

    private companion object {
        const val CHANNEL = "com.konprostart.satonero/updater"
        const val APK_MIME = "application/vnd.android.package-archive"
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL)
            .setMethodCallHandler { call, result ->
                try {
                    when (call.method) {
                        "currentVersionName" ->
                            result.success(packageManager.getPackageInfo(packageName, 0).versionName)

                        "currentVersionCode" -> {
                            val info = packageManager.getPackageInfo(packageName, 0)
                            val code = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
                                info.longVersionCode
                            } else {
                                @Suppress("DEPRECATION")
                                info.versionCode.toLong()
                            }
                            result.success(code.toInt())
                        }

                        "supportedAbis" ->
                            result.success(Build.SUPPORTED_ABIS.toList())

                        "installApk" -> installApk(call.argument<String>("path"), result)
                        else -> result.notImplemented()
                    }
                } catch (e: Exception) {
                    result.error("UPDATER_ERROR", e.message, null)
                }
            }
    }

    /**
     * Starts the package installer for [path].
     *
     * Requires REQUEST_INSTALL_PACKAGES and the user's "install unknown apps"
     * permission for this app. When that permission is missing the channel
     * reports INSTALL_PERMISSION_REQUIRED and opens the settings page so the
     * user can grant it, rather than failing silently.
     */
    private fun installApk(path: String?, result: MethodChannel.Result) {
        if (path.isNullOrEmpty()) {
            result.error("UPDATER_ERROR", "missing path", null)
            return
        }
        val file = File(path)
        if (!file.exists()) {
            result.error("UPDATER_ERROR", "file not found", null)
            return
        }

        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O &&
            !packageManager.canRequestPackageInstalls()
        ) {
            // Send the user to the per-app "install unknown apps" toggle.
            val settings = Intent(
                Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES,
                Uri.parse("package:$packageName")
            )
            settings.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            startActivity(settings)
            result.error("INSTALL_PERMISSION_REQUIRED", "install unknown apps", null)
            return
        }

        val apkUri: Uri = FileProvider.getUriForFile(
            this,
            "$packageName.updater.fileprovider",
            file
        )

        val intent = Intent(Intent.ACTION_VIEW).apply {
            setDataAndType(apkUri, APK_MIME)
            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
            addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        }
        startActivity(intent)
        result.success(true)
    }
}
