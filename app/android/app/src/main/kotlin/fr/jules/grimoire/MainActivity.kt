package fr.jules.grimoire

import android.content.ActivityNotFoundException
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.provider.Settings
import androidx.core.content.FileProvider
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    private var pendingPermission: MethodChannel.Result? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        // Mise à jour de l'appli : autorisation d'installer, puis installateur d'Android.
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "fr.jules.grimoire/apk_install")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "canInstall" -> result.success(canInstall())
                    "requestPermission" -> requestInstallPermission(result)
                    "install" -> {
                        val path = call.argument<String>("path")
                        if (path == null) {
                            result.error("ARG", "Chemin de l'APK manquant", null)
                        } else {
                            try {
                                installApk(path)
                                result.success(null)
                            } catch (e: Exception) {
                                result.error("INSTALL", e.message, null)
                            }
                        }
                    }
                    else -> result.notImplemented()
                }
            }
    }

    private fun canInstall(): Boolean =
        Build.VERSION.SDK_INT < Build.VERSION_CODES.O || packageManager.canRequestPackageInstalls()

    private fun requestInstallPermission(result: MethodChannel.Result) {
        if (canInstall()) {
            result.success(true)
            return
        }
        pendingPermission?.success(false)
        pendingPermission = result
        val intent = Intent(Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES, Uri.parse("package:$packageName"))
        try {
            @Suppress("DEPRECATION")
            startActivityForResult(intent, INSTALL_PERMISSION_REQUEST)
        } catch (e: ActivityNotFoundException) {
            // Appareil sans écran « Installer des applis inconnues » : on répond tout de suite.
            pendingPermission = null
            result.success(false)
        }
    }

    @Deprecated("Deprecated in Java")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        @Suppress("DEPRECATION")
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode == INSTALL_PERMISSION_REQUEST) {
            pendingPermission?.success(canInstall())
            pendingPermission = null
        }
    }

    private fun installApk(path: String) {
        val uri = FileProvider.getUriForFile(this, "$packageName.fichiers", java.io.File(path))
        val intent = Intent(Intent.ACTION_VIEW).apply {
            setDataAndType(uri, "application/vnd.android.package-archive")
            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_ACTIVITY_NEW_TASK)
        }
        startActivity(intent)
    }

    companion object {
        private const val INSTALL_PERMISSION_REQUEST = 4242
    }
}
