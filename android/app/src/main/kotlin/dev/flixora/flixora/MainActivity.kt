package dev.flixora.flixora

import android.content.Intent
import android.content.pm.PackageInfo
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.provider.Settings
import androidx.core.content.FileProvider
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.security.MessageDigest

class MainActivity : FlutterActivity() {
    companion object {
        private const val UPDATER_CHANNEL = "dev.flixora.flixora/updater"
        private const val REQUIRED_ABI = "arm64-v8a"
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)

        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            UPDATER_CHANNEL
        ).setMethodCallHandler { call, result ->
            when (call.method) {
                "canRequestPackageInstalls" -> {
                    result.success(canInstallUnknownPackages())
                }

                "isArm64Supported" -> {
                    result.success(Build.SUPPORTED_ABIS.any { it == REQUIRED_ABI })
                }

                "openUnknownAppSourcesSettings" -> {
                    openUnknownSourcesSettings(result)
                }

                "installApk" -> {
                    val filePath = call.argument<String>("filePath")
                    installVerifiedApk(filePath, result)
                }

                else -> result.notImplemented()
            }
        }
    }

    private fun canInstallUnknownPackages(): Boolean {
        return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            packageManager.canRequestPackageInstalls()
        } else {
            true
        }
    }

    private fun openUnknownSourcesSettings(result: MethodChannel.Result) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) {
            result.success(true)
            return
        }
        val intent = Intent(
            Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES,
            Uri.parse("package:$packageName")
        ).apply {
            addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        }
        if (intent.resolveActivity(packageManager) == null) {
            result.error(
                "SETTINGS_UNAVAILABLE",
                "Unknown app installation settings screen is unavailable.",
                null
            )
            return
        }
        try {
            startActivity(intent)
            result.success(true)
        } catch (e: Exception) {
            result.error(
                "SETTINGS_LAUNCH_FAILED",
                e.message ?: "Failed to open unknown app sources settings.",
                null
            )
        }
    }

    private fun installVerifiedApk(filePath: String?, result: MethodChannel.Result) {
        if (filePath.isNullOrBlank()) {
            result.error("INVALID_PATH", "APK file path is required.", null)
            return
        }

        if (!Build.SUPPORTED_ABIS.any { it == REQUIRED_ABI }) {
            result.error(
                "UNSUPPORTED_ABI",
                "Device does not support $REQUIRED_ABI.",
                null
            )
            return
        }

        if (!canInstallUnknownPackages()) {
            result.error(
                "INSTALL_PERMISSION_REQUIRED",
                "Permission to install unknown apps is required.",
                null
            )
            return
        }

        val updatesDir = File(cacheDir, "flixora_updates").canonicalFile
        val apkFile = File(filePath).canonicalFile
        if (!apkFile.exists() ||
            !apkFile.isFile ||
            !apkFile.path.startsWith(updatesDir.path + File.separator)
        ) {
            result.error(
                "UNTRUSTED_APK_PATH",
                "APK must reside inside the verified update cache directory.",
                null
            )
            return
        }

        if (!matchesInstalledSigningIdentity(apkFile)) {
            result.error(
                "SIGNING_IDENTITY_MISMATCH",
                "APK package ID or signing certificate does not match the installed app.",
                null
            )
            return
        }

        val contentUri: Uri = try {
            FileProvider.getUriForFile(
                this,
                "$packageName.fileprovider",
                apkFile
            )
        } catch (e: Exception) {
            result.error(
                "FILE_PROVIDER_ERROR",
                e.message ?: "Failed to create content URI for APK.",
                null
            )
            return
        }

        val installIntent = Intent(Intent.ACTION_VIEW).apply {
            setDataAndType(contentUri, "application/vnd.android.package-archive")
            addFlags(
                Intent.FLAG_GRANT_READ_URI_PERMISSION or
                    Intent.FLAG_ACTIVITY_NEW_TASK
            )
        }

        if (installIntent.resolveActivity(packageManager) == null) {
            result.error(
                "INSTALLER_UNAVAILABLE",
                "No Android package installer activity is available.",
                null
            )
            return
        }

        try {
            startActivity(installIntent)
            result.success(true)
        } catch (e: Exception) {
            result.error(
                "INSTALL_LAUNCH_FAILED",
                e.message ?: "Failed to launch Android package installer.",
                null
            )
        }
    }

    /**
     * Verifies that the archive's package ID and signing certificate match
     * the currently installed application.
     *
     * Limitation: Exact set equality (`installedDigests == archiveDigests`)
     * assumes a single consistent release keystore. If Flixora later adopts
     * APK Signature Scheme v3 key rotation, replace this check with
     * `PackageManager.hasSigningCertificate(packageName, certBytes,
     * PackageManager.CERT_INPUT_SHA256)` on API 28+ against the archive's
     * signing certificate history.
     */
    @Suppress("DEPRECATION")
    private fun matchesInstalledSigningIdentity(apkFile: File): Boolean {
        return try {
            val flags = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
                PackageManager.GET_SIGNING_CERTIFICATES
            } else {
                PackageManager.GET_SIGNATURES
            }
            val installedInfo = packageManager.getPackageInfo(packageName, flags)
            val archiveInfo = packageManager.getPackageArchiveInfo(apkFile.path, flags)
                ?: return false

            if (archiveInfo.packageName != packageName) {
                return false
            }

            val installedDigests = extractSignerDigests(installedInfo)
            val archiveDigests = extractSignerDigests(archiveInfo)
            installedDigests.isNotEmpty() && installedDigests == archiveDigests
        } catch (_: Exception) {
            false
        }
    }

    @Suppress("DEPRECATION")
    private fun extractSignerDigests(info: PackageInfo): Set<String> {
        val signatures = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
            val signingInfo = info.signingInfo ?: return emptySet()
            if (signingInfo.hasMultipleSigners()) {
                signingInfo.apkContentsSigners
            } else {
                signingInfo.signingCertificateHistory
            }
        } else {
            info.signatures
        } ?: return emptySet()

        val md = MessageDigest.getInstance("SHA-256")
        return signatures.map { sig ->
            md.digest(sig.toByteArray()).joinToString("") { "%02x".format(it) }
        }.toSet()
    }
}
