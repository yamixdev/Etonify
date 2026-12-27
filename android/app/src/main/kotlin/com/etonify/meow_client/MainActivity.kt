package com.etonify.meow_client

import android.app.ActivityManager
import android.app.StatusBarManager
import android.Manifest
import android.content.ComponentName
import android.content.Intent
import android.content.IntentFilter
import android.content.pm.ApplicationInfo
import android.content.pm.PackageInfo
import android.content.pm.PackageManager
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.drawable.Drawable
import android.graphics.drawable.Icon
import android.net.Uri
import android.net.VpnService
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import android.provider.Settings
import android.util.AtomicFile
import android.util.Log
import androidx.activity.result.ActivityResultLauncher
import androidx.activity.result.contract.ActivityResultContracts
import androidx.core.content.FileProvider
// Legacy Happ native crypt5 path is intentionally disabled. Crypt5/5.1 is now
// decrypted in Dart from extracted selector/key tables.
// import com.etonify.meow_client.happcrypto.Crypto5IsolatedService
import com.etonify.meow_client.singbox.CallbackTaskExecutor
import com.etonify.meow_client.singbox.MeowBoxService
import com.etonify.meow_client.singbox.MeowDefaultNetworkMonitor
import com.etonify.meow_client.singbox.MeowDiagnostics
import com.etonify.meow_client.singbox.MeowLogSanitizer
import com.etonify.meow_client.singbox.MeowProxyService
import com.etonify.meow_client.singbox.MeowProbeService
import com.etonify.meow_client.singbox.MeowVpnPlatformInterface
import com.etonify.meow_client.singbox.MeowVpnService
import com.etonify.meow_client.singbox.NetworkServerProfile
import com.etonify.meow_client.singbox.OfflineProbeLaunchLease
import com.etonify.meow_client.singbox.OfflineProbeStart
import com.etonify.meow_client.singbox.OfflineProbeStartFailure
import com.etonify.meow_client.singbox.OwnProcessMemory
import com.etonify.meow_client.singbox.PersistentDnsCache
import com.etonify.meow_client.singbox.RuntimeMeasurement
import com.etonify.meow_client.singbox.SingboxController
import com.etonify.meow_client.singbox.SpeedTestChannel
import com.etonify.meow_client.singbox.VpnServiceLifecyclePolicy
import com.etonify.meow_client.generated.ApkInspectionMessage
import com.etonify.meow_client.generated.FlutterError as PigeonFlutterError
import com.etonify.meow_client.generated.HttpHeaderMessage
import com.etonify.meow_client.generated.InstalledAppMessage
import com.etonify.meow_client.generated.NetworkInterfaceStateMessage
import com.etonify.meow_client.generated.NetworkServerHostApi
import com.etonify.meow_client.generated.OutboundFetchRequestMessage
import com.etonify.meow_client.generated.RuntimeFlagsMessage
import com.etonify.meow_client.generated.SingboxHostApi
import com.etonify.meow_client.generated.UnderlyingNetworkDownloadRequestMessage
import com.etonify.meow_client.generated.UnderlyingNetworkDownloadResponseMessage
import com.etonify.meow_client.generated.UnderlyingNetworkFetchRequestMessage
import com.etonify.meow_client.generated.UnderlyingNetworkFetchResponseMessage
import com.etonify.meow_client.generated.UrlTestRequestMessage
import com.etonify.meow_client.generated.VpnNotificationPresentationMessage
import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodChannel
import io.nekohasekai.libbox.Libbox
import org.json.JSONObject
import java.io.ByteArrayOutputStream
import java.io.File
import java.io.FileOutputStream
import java.net.HttpURLConnection
import java.net.URL
import java.nio.ByteBuffer
import java.nio.charset.CharacterCodingException
import java.nio.charset.CodingErrorAction
import java.security.MessageDigest
import java.time.Instant
import java.util.concurrent.Executors
import java.util.concurrent.atomic.AtomicBoolean

class MainActivity : FlutterFragmentActivity() {
    companion object {
        private const val TAG = "MeowMainActivity"
        private const val QUICK_TILE_LABEL_FILE = "quick_tile_label.txt"
        // Bump when the diagnostic export disclosure changes materially.
        private const val LOG_EXPORT_PRIVACY_REVISION = "0.4.1-1"
        private const val LOG_EXPORT_PRIVACY_REVISION_KEY = "accepted_revision"
        private const val MAX_SUBSCRIPTION_REDIRECTS = 5
        private val SUBSCRIPTION_REDIRECT_CODES = setOf(301, 302, 303, 307, 308)
    }
    private val eventChannelName = "meow_client/singbox_events"
    private val deepLinkMethodChannelName = "meow_client/deep_links"
    private val deepLinkEventChannelName = "meow_client/deep_link_events"
    private val secureStorageMethodChannelName = "meow_client/secure_storage"
    private val quickSettingsMethodChannelName = "meow_client/quick_settings"
    private val batteryOptimizationMethodChannelName = "meow_client/battery_optimization"
    private var subscriptionRefreshChannel: MethodChannel? = null
    private var speedTestChannel: SpeedTestChannel? = null
    private val vpnPermissionRequest = ActivityResultRequest<MethodChannel.Result>()
    private var pendingExportResult: MethodChannel.Result? = null
    private var pendingExportContent: ByteArray? = null
    private var exportDocumentOpen = false
    private val installSettingsRequest = ActivityResultRequest<MethodChannel.Result>()
    private val apkInstallRequest = ApkInstallRequestGate<MethodChannel.Result>()
    private val notificationPermissionRequest = ActivityResultRequest<MethodChannel.Result>()
    private var deepLinkEventSink: EventChannel.EventSink? = null
    private var pendingDeepLinkPayload: Map<String, Any?>? = null
    @Volatile
    private var singboxEventSinkRegistration = 0L
    private val mainHandler = Handler(Looper.getMainLooper())
    private val ioExecutor = Executors.newSingleThreadExecutor()
    private val ioTasks = CallbackTaskExecutor(ioExecutor) { command -> mainHandler.post(command) }
    private val statusExecutor = Executors.newSingleThreadExecutor()
    private val statusTasks = CallbackTaskExecutor(statusExecutor) { command -> mainHandler.post(command) }
    private var startupTasks: StartupTaskRunner? = null
    private val subscriptionNetworkExecutor = Executors.newFixedThreadPool(2)
    @Volatile private var engineGeneration = 0L
    private var probeStartLease: String? = null
    private val pendingConfigDispatches = mutableSetOf<MethodChannel.Result>()
    private val downloadAbortExecutor = Executors.newSingleThreadExecutor()
    private val underlyingDownloads = UnderlyingDownloadQueue<UnderlyingNetworkDownloadResponseMessage>(
        worker = subscriptionNetworkExecutor,
        delivery = { command ->
            if (Looper.myLooper() == mainHandler.looper) command.run() else mainHandler.post(command)
        },
        disconnect = { connection ->
            runCatching { downloadAbortExecutor.execute { runCatching { connection.disconnect() } } }
                .onFailure { MeowDiagnostics.log(TAG, "Could not schedule native download abort", it) }
        },
    )
    private val endpointDnsExecutor = Executors.newFixedThreadPool(2)
    private val appIconExecutor = Executors.newFixedThreadPool(3)
    private var lastPerformanceSnapshotUptimeMs = 0L
    private var lastPerformanceSnapshotCpuMs = 0L

    private val vpnPermissionLauncher: ActivityResultLauncher<Intent> =
        registerForActivityResult(ActivityResultContracts.StartActivityForResult()) {
            vpnPermissionRequest.complete()?.let { result ->
                runCatching { VpnService.prepare(this) == null }
                    .onSuccess(result::success)
                    .onFailure { result.error("vpn_permission_failed", it.message, null) }
            }
        }

    private val exportDocumentLauncher: ActivityResultLauncher<String> =
        registerForActivityResult(ActivityResultContracts.CreateDocument("text/plain")) { uri ->
            completeLogExport(uri)
        }

    private val installSettingsLauncher: ActivityResultLauncher<Intent> =
        registerForActivityResult(ActivityResultContracts.StartActivityForResult()) {
            installSettingsRequest.complete()?.let { result ->
                runCatching(::canRequestApkInstalls)
                    .onSuccess(result::success)
                    .onFailure { result.error("install_settings_failed", it.message, null) }
            }
        }

    private val notificationPermissionLauncher: ActivityResultLauncher<String> =
        registerForActivityResult(ActivityResultContracts.RequestPermission()) { granted ->
            notificationPermissionRequest.complete()?.success(granted)
        }

    private class PigeonMethodResult<T>(
        private val callback: (Result<T>) -> Unit,
        private val transform: (Any?) -> T,
    ) : MethodChannel.Result {
        private val completed = AtomicBoolean()

        override fun success(result: Any?) {
            if (!completed.compareAndSet(false, true)) return
            runCatching { transform(result) }
                .onSuccess { callback(Result.success(it)) }
                .onFailure { callback(Result.failure(it)) }
        }

        override fun error(errorCode: String, errorMessage: String?, errorDetails: Any?) {
            if (!completed.compareAndSet(false, true)) return
            callback(Result.failure(PigeonFlutterError(errorCode, errorMessage, errorDetails)))
        }

        override fun notImplemented() {
            if (!completed.compareAndSet(false, true)) return
            callback(
                Result.failure(
                    PigeonFlutterError(
                        "not_implemented",
                        "Android host method is not implemented.",
                        null,
                    ),
                ),
            )
        }
    }

    private fun unitResult(callback: (Result<Unit>) -> Unit): MethodChannel.Result =
        PigeonMethodResult(callback) { Unit }

    private fun boolResult(callback: (Result<Boolean>) -> Unit): MethodChannel.Result =
        PigeonMethodResult(callback) { result -> result == true }

    private fun nullableStringResult(callback: (Result<String?>) -> Unit): MethodChannel.Result =
        PigeonMethodResult(callback) { result -> result as String? }

    private fun errorResult(
        code: String,
        message: String?,
        details: Any? = null,
    ): Result<Nothing> = Result.failure(PigeonFlutterError(code, message, details))

    private fun pigeonMap(source: Map<*, *>): Map<String?, Any?> =
        source.entries.associate { entry -> entry.key?.toString() to entry.value }

    private fun notificationPresentationArguments(
        presentation: VpnNotificationPresentationMessage,
    ): Map<String, Any?> = linkedMapOf(
        "detailed" to presentation.detailed,
        "trafficDisplayMode" to presentation.trafficDisplayMode,
        "trafficRefreshSeconds" to presentation.trafficRefreshSeconds,
        "title" to presentation.title,
        "latencyMillis" to presentation.latencyMillis,
        "groupTag" to presentation.groupTag,
        "targetOutboundTag" to presentation.targetOutboundTag,
        "priorityOutboundTag" to presentation.priorityOutboundTag,
        "excludeOutboundTag" to presentation.excludeOutboundTag,
        "url" to presentation.url,
        "timeoutMillis" to presentation.timeoutMillis,
        "concurrency" to presentation.concurrency,
        "deadlineMillis" to presentation.deadlineMillis,
        "connectedText" to presentation.connectedText,
        "checkingText" to presentation.checkingText,
        "unavailableText" to presentation.unavailableText,
        "totalLabel" to presentation.totalLabel,
        "refreshLabel" to presentation.refreshLabel,
        "stopLabel" to presentation.stopLabel,
    )

    private fun underlyingNetworkFetchResponse(
        response: Map<String, Any>,
    ): UnderlyingNetworkFetchResponseMessage {
        val headers = (response["headers"] as? Map<*, *>)
            .orEmpty()
            .mapNotNull { (name, value) ->
                val normalizedName = name?.toString()?.trim().orEmpty()
                if (normalizedName.isEmpty()) {
                    null
                } else {
                    HttpHeaderMessage(normalizedName, value?.toString().orEmpty())
                }
            }
        return UnderlyingNetworkFetchResponseMessage(
            statusCode = (response["statusCode"] as? Number)?.toLong() ?: 0L,
            body = response["body"]?.toString().orEmpty(),
            headers = headers,
            finalUrl = response["finalUrl"]?.toString().orEmpty(),
            network = response["network"]?.toString().orEmpty(),
        )
    }

    private fun underlyingNetworkDownloadResponse(
        response: Map<String, Any>,
    ): UnderlyingNetworkDownloadResponseMessage {
        val headers = (response["headers"] as? Map<*, *>)
            .orEmpty()
            .mapNotNull { (name, value) ->
                val normalizedName = name?.toString()?.trim().orEmpty()
                if (normalizedName.isEmpty()) {
                    null
                } else {
                    HttpHeaderMessage(normalizedName, value?.toString().orEmpty())
                }
            }
        return UnderlyingNetworkDownloadResponseMessage(
            statusCode = (response["statusCode"] as? Number)?.toLong() ?: 0L,
            downloadedBytes = (response["downloadedBytes"] as? Number)?.toLong() ?: 0L,
            headers = headers,
            finalUrl = response["finalUrl"]?.toString().orEmpty(),
            network = response["network"]?.toString().orEmpty(),
        )
    }

    private fun apkInspectionMessage(inspection: Map<String, Any>): ApkInspectionMessage =
        ApkInspectionMessage(
            valid = inspection["valid"] == true,
            packageName = inspection["packageName"]?.toString().orEmpty(),
            installedPackageName = inspection["installedPackageName"]?.toString().orEmpty(),
            versionName = inspection["versionName"]?.toString().orEmpty(),
            versionCode = (inspection["versionCode"] as? Number)?.toLong() ?: 0L,
            minSdk = (inspection["minSdk"] as? Number)?.toLong() ?: 0L,
            targetSdk = (inspection["targetSdk"] as? Number)?.toLong() ?: 0L,
            deviceSdk = (inspection["deviceSdk"] as? Number)?.toLong() ?: 0L,
            signingCertificateSha256 = (inspection["signingCertificateSha256"] as? Iterable<*>)
                ?.mapNotNull { value -> value?.toString() }
                ?: emptyList(),
            installedCertificateSha256 = (inspection["installedCertificateSha256"] as? Iterable<*>)
                ?.mapNotNull { value -> value?.toString() }
                ?: emptyList(),
        )

    private fun installedAppMessages(): List<InstalledAppMessage> =
        getInstalledApps().map { app ->
            InstalledAppMessage(
                packageName = app["packageName"]?.toString().orEmpty(),
                label = app["label"]?.toString().orEmpty(),
                system = app["system"] == true,
                launchable = app["launchable"] == true,
            )
        }

    private fun getOwnPackageInfoCompat(): PackageInfo =
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            packageManager.getPackageInfo(
                packageName,
                PackageManager.PackageInfoFlags.of(0),
            )
        } else {
            @Suppress("DEPRECATION")
            packageManager.getPackageInfo(packageName, 0)
        }

    private fun getAppVersionInfo(): Map<String, Any> {
        val info = getOwnPackageInfoCompat()
        val versionCode = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
            info.longVersionCode
        } else {
            @Suppress("DEPRECATION")
            info.versionCode.toLong()
        }
        return linkedMapOf(
            "packageName" to packageName,
            "versionName" to (info.versionName ?: ""),
            "versionCode" to versionCode,
        )
    }

    private fun getEtonifyCoreCapabilities(): String =
        runCatching {
            val capabilityMethod = Libbox::class.java.methods.firstOrNull { method ->
                method.parameterCount == 0 &&
                    method.name.equals("etonifyCapabilities", ignoreCase = true)
            }
            capabilityMethod?.invoke(null) as? String ?: ""
        }.onFailure { error ->
            Log.w(TAG, "Core capability handshake is unavailable", error)
        }.getOrDefault("")

    private fun canRequestApkInstalls(): Boolean = packageManager.canRequestPackageInstalls()

    private fun notificationsGranted(): Boolean =
        Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU ||
            checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) ==
                PackageManager.PERMISSION_GRANTED

    private fun ensureNotificationPermission(result: MethodChannel.Result) {
        if (notificationsGranted()) {
            result.success(true)
            return
        }
        if (!notificationPermissionRequest.begin(result)) {
            result.error(
                "notification_permission_in_progress",
                "A notification permission request is already active.",
                null,
            )
            return
        }
        runCatching {
            notificationPermissionLauncher.launch(Manifest.permission.POST_NOTIFICATIONS)
        }.onFailure { error ->
            notificationPermissionRequest.complete()
            result.error("notification_permission_launch_failed", error.message, null)
        }
    }

    private fun launchVpnPermission(intent: Intent, result: MethodChannel.Result) {
        if (!vpnPermissionRequest.begin(result)) {
            result.error(
                "vpn_permission_in_progress",
                "A VPN permission request is already active.",
                null,
            )
            return
        }
        runCatching { vpnPermissionLauncher.launch(intent) }
            .onFailure { error ->
                vpnPermissionRequest.complete()
                result.error("vpn_permission_launch_failed", error.message, null)
            }
    }

    private fun openApkInstallSettings(result: MethodChannel.Result) {
        if (!installSettingsRequest.begin(result)) {
            result.error(
                "install_settings_in_progress",
                "APK install settings are already open.",
                null,
            )
            return
        }
        runCatching {
            installSettingsLauncher.launch(Intent(
                Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES,
                Uri.parse("package:$packageName"),
            ))
        }
            .onFailure { error ->
                installSettingsRequest.complete()
                result.error("open_install_settings_failed", error.message, null)
            }
    }

    private fun requireApkInstallForeground() {
        check(!isFinishing && !isDestroyed) { "The update screen has closed." }
        check(apkInstallRequest.isResumed && hasWindowFocus()) {
            "Keep Etonify open and try installing the update again."
        }
    }

    private fun installDownloadedApk(result: MethodChannel.Result) {
        requireApkInstallForeground()
        apkInstallRequest.begin(result)
        ioTasks.execute(task = {
            val file = UpdateApkLocator.resolveSingleExisting(filesDir)
            requireTrustedUpdateIdentity(file)
            FileProvider.getUriForFile(this, "$packageName.fileprovider", file)
        }) { verified ->
            if (!apkInstallRequest.isCurrent(result)) return@execute
            runCatching { openVerifiedApkInstaller(verified.getOrThrow(), result) }
                .onFailure { error ->
                    if (apkInstallRequest.finish(result)) {
                        result.error("install_apk_failed", error.message ?: error.toString(), null)
                    }
                }
        }
    }

    private fun openVerifiedApkInstaller(uri: Uri, result: MethodChannel.Result) {
        // Verification ran off the main thread. Do not stop a VPN for a request
        // whose UI is no longer in the foreground.
        requireApkInstallForeground()
        check(canRequestApkInstalls()) { "APK install permission is not granted." }
        val intent = Intent(Intent.ACTION_VIEW).apply {
            setDataAndType(uri, "application/vnd.android.package-archive")
            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_ACTIVITY_NEW_TASK)
            putExtra(Intent.EXTRA_NOT_UNKNOWN_SOURCE, true)
        }
        val launchInstaller: (Boolean) -> Unit = launch@{ stopped ->
            if (!apkInstallRequest.finish(result)) return@launch
            if (!stopped) {
                result.error("stop_timeout", "VPN did not stop before installing the update.", null)
                return@launch
            }
            // Stopping the VPN can take seconds. Never launch from the
            // background, and never retry automatically after resuming.
            runCatching {
                requireApkInstallForeground()
                check(canRequestApkInstalls()) { "APK install permission is not granted." }
                startActivity(intent)
            }
                .onSuccess { result.success(null) }
                .onFailure { error ->
                    result.error("install_apk_failed", error.message, null)
                }
        }
        val reason = "app_update"
        SingboxController.recordExternalStop(reason)
        MeowVpnService.cancelScheduledRestart(this, reason)
        if (SingboxController.running || MeowBoxService.hasActiveRuntimeOwner() ||
            MeowApplication.isRecordedServiceAlive()
        ) {
            dispatchStopRuntime(reason, launchInstaller)
        } else {
            launchInstaller(true)
        }
    }

    private fun requireTrustedUpdateIdentity(file: File) {
        val inspection = inspectDownloadedApk(file.absolutePath)
        require(inspection["valid"] == true) { "Android could not read the update APK." }
        require(inspection["packageName"] == packageName) {
            "Update APK package does not match Etonify."
        }
        val archiveCertificates = digestSet(inspection["signingCertificateSha256"])
        val installedCertificates = digestSet(inspection["installedCertificateSha256"])
        require(
            archiveCertificates.isNotEmpty() &&
                installedCertificates.isNotEmpty() &&
                archiveCertificates.any(installedCertificates::contains),
        ) { "Update APK signature does not match installed Etonify." }
    }

    private fun digestSet(value: Any?): Set<String> =
        (value as? Iterable<*>)
            ?.mapNotNull { digest ->
                digest?.toString()?.trim()?.lowercase()?.takeIf(String::isNotEmpty)
            }
            ?.toSet()
            .orEmpty()

    private fun logExportPreferences() = getSharedPreferences("log_export_privacy", MODE_PRIVATE)

    private fun hasAcceptedLogExportPrivacy(): Boolean =
        logExportPreferences().getString(LOG_EXPORT_PRIVACY_REVISION_KEY, null) == LOG_EXPORT_PRIVACY_REVISION

    private fun launchLogExport(
        content: String,
        suggestedName: String,
        result: MethodChannel.Result,
    ) {
        if (pendingExportResult != null || exportDocumentOpen) {
            result.error("export_in_progress", "A log export is already active.", null)
            return
        }
        pendingExportResult = result
        ioTasks.execute(task = {
            check(hasAcceptedLogExportPrivacy()) { "Log export privacy consent is required." }
            logsWithNativeDiagnostics(content).toByteArray(Charsets.UTF_8)
        }) { prepared ->
            if (pendingExportResult !== result) return@execute
            runCatching {
                check(!isFinishing && !isDestroyed) { "The log export screen has closed." }
                pendingExportContent = prepared.getOrThrow()
                exportDocumentOpen = true
                exportDocumentLauncher.launch(
                    suggestedName.ifBlank { "meow-logs-${System.currentTimeMillis()}.txt" },
                )
            }.onFailure { error ->
                exportDocumentOpen = false
                finishLogExport(result, Result.failure(error))
            }
        }
    }

    private fun completeLogExport(uri: Uri?) {
        if (!exportDocumentOpen) return
        exportDocumentOpen = false
        val result = pendingExportResult ?: return
        val content = pendingExportContent
        pendingExportContent = null
        if (uri == null) {
            finishLogExport(result, Result.success(null))
            return
        }
        if (content == null) {
            finishLogExport(result, Result.failure(IllegalStateException("The log export content is missing.")))
            return
        }
        ioTasks.execute(task = {
            contentResolver.openOutputStream(uri)?.use { stream ->
                stream.write(content)
                stream.flush()
            } ?: error("Failed to open output stream")
            uri.toString()
        }) { written ->
            finishLogExport(result, written)
        }
    }

    private fun finishLogExport(result: MethodChannel.Result, outcome: Result<String?>) {
        if (pendingExportResult !== result) return
        pendingExportResult = null
        pendingExportContent = null
        outcome.onSuccess(result::success)
            .onFailure { result.error("export_logs_failed", it.message ?: it.toString(), null) }
    }

    private fun inspectDownloadedApk(path: String): Map<String, Any> {
        val file = File(path)
        require(file.exists() && file.isFile) { "APK file does not exist." }
        require(file.name.lowercase().endsWith(".apk")) { "File is not an APK." }
        val flags = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
            PackageManager.GET_SIGNING_CERTIFICATES
        } else {
            @Suppress("DEPRECATION")
            PackageManager.GET_SIGNATURES
        }
        val archiveInfo = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            packageManager.getPackageArchiveInfo(
                file.absolutePath,
                PackageManager.PackageInfoFlags.of(flags.toLong()),
            )
        } else {
            @Suppress("DEPRECATION")
            packageManager.getPackageArchiveInfo(file.absolutePath, flags)
        } ?: return linkedMapOf("valid" to false)
        archiveInfo.applicationInfo?.apply {
            sourceDir = file.absolutePath
            publicSourceDir = file.absolutePath
        }
        val installedInfo = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            packageManager.getPackageInfo(
                packageName,
                PackageManager.PackageInfoFlags.of(flags.toLong()),
            )
        } else {
            @Suppress("DEPRECATION")
            packageManager.getPackageInfo(packageName, flags)
        }
        val archiveVersionCode = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
            archiveInfo.longVersionCode
        } else {
            @Suppress("DEPRECATION")
            archiveInfo.versionCode.toLong()
        }
        return linkedMapOf(
            "valid" to true,
            "packageName" to archiveInfo.packageName,
            "installedPackageName" to packageName,
            "versionName" to (archiveInfo.versionName ?: ""),
            "versionCode" to archiveVersionCode,
            "minSdk" to (archiveInfo.applicationInfo?.minSdkVersion ?: 0),
            "targetSdk" to (archiveInfo.applicationInfo?.targetSdkVersion ?: 0),
            "deviceSdk" to Build.VERSION.SDK_INT,
            "signingCertificateSha256" to signingCertificateDigests(archiveInfo),
            "installedCertificateSha256" to signingCertificateDigests(installedInfo),
        )
    }

    private fun signingCertificateDigests(info: PackageInfo): List<String> {
        val signatures = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
            val signingInfo = info.signingInfo ?: return emptyList()
            if (signingInfo.hasMultipleSigners()) {
                signingInfo.apkContentsSigners
            } else {
                signingInfo.signingCertificateHistory
            }
        } else {
            @Suppress("DEPRECATION")
            info.signatures
        }
        return signatures
            .orEmpty()
            .map { signature ->
                MessageDigest.getInstance("SHA-256")
                    .digest(signature.toByteArray())
                    .joinToString("") { byte -> "%02x".format(byte.toInt() and 0xff) }
            }
            .distinct()
    }

    private fun resolveHostOnUnderlyingNetwork(rawHost: String): List<String> {
        val host = rawHost.trim().removePrefix("[").removeSuffix("]")
        require(host.isNotEmpty()) { "Host is empty." }
        require(host.length <= 253) { "Host is too long." }
        val network = MeowDefaultNetworkMonitor.requirePhysicalNetwork()
        val addresses = network.getAllByName(host)
            .mapNotNull { address -> address.hostAddress?.trim() }
            .filter { address -> address.isNotEmpty() }
            .distinct()
        require(addresses.isNotEmpty()) { "Host did not resolve to an IP address." }
        return addresses
    }

    private fun fetchUrlOnUnderlyingNetwork(
        rawUrl: String,
        headers: Map<String, String>,
        maxBytes: Int,
        timeoutMs: Int,
    ): Map<String, Any> {
        val network = MeowDefaultNetworkMonitor.requirePhysicalNetwork()
        val boundedTimeout = timeoutMs.coerceIn(3_000, 60_000)
        val deadline = SystemClock.elapsedRealtime() + boundedTimeout
        var url = URL(rawUrl)
        var requestHeaders = headers.toMap()
        var redirectCount = 0
        while (true) {
            validateSubscriptionRequest(url)
            val remaining = deadline - SystemClock.elapsedRealtime()
            require(remaining > 0L) { "Subscription request timed out." }
            val connection = network.openConnection(url) as HttpURLConnection
            val requestTimeout = remaining.coerceAtMost(Int.MAX_VALUE.toLong()).toInt()
            val abortOnDeadline = Runnable { connection.disconnect() }
            mainHandler.postDelayed(abortOnDeadline, remaining)
            try {
                connection.requestMethod = "GET"
                connection.instanceFollowRedirects = false
                connection.connectTimeout = requestTimeout
                connection.readTimeout = requestTimeout
                connection.useCaches = false
                for ((name, value) in requestHeaders) {
                    if (name.isBlank() || name.any { it == '\r' || it == '\n' }) continue
                    if (value.any { it == '\r' || it == '\n' }) continue
                    connection.setRequestProperty(name, value)
                }
                val statusCode = connection.responseCode
                if (statusCode in SUBSCRIPTION_REDIRECT_CODES) {
                    require(redirectCount < MAX_SUBSCRIPTION_REDIRECTS) {
                        "Too many subscription redirects."
                    }
                    val location = connection.getHeaderField("Location")?.trim().orEmpty()
                    require(location.isNotEmpty()) { "Subscription redirect has no Location header." }
                    val redirectedUrl = URL(url, location)
                    require(!(url.protocol == "https" && redirectedUrl.protocol == "http")) {
                        "HTTPS to HTTP subscription redirect is not allowed."
                    }
                    if (!sameOrigin(url, redirectedUrl)) {
                        requestHeaders = requestHeaders.filterKeys(::isSafeCrossOriginHeader)
                    }
                    url = redirectedUrl
                    redirectCount++
                    continue
                }
                val declaredLength = connection.contentLengthLong
                require(declaredLength <= maxBytes || declaredLength < 0) {
                    "Response is larger than $maxBytes bytes."
                }
                val stream = if (statusCode in 200..299) {
                    connection.inputStream
                } else {
                    connection.errorStream
                }
                val output = ByteArrayOutputStream(
                    declaredLength.coerceIn(0, maxBytes.toLong()).toInt(),
                )
                stream?.use { input ->
                    val buffer = ByteArray(DEFAULT_BUFFER_SIZE)
                    var total = 0
                    while (true) {
                        val read = input.read(buffer)
                        if (read < 0) break
                        total += read
                        require(total <= maxBytes) { "Response is larger than $maxBytes bytes." }
                        output.write(buffer, 0, read)
                    }
                }
                val responseHeaders = linkedMapOf<String, String>()
                for ((name, values) in connection.headerFields) {
                    if (name == null || values.isNullOrEmpty()) continue
                    responseHeaders[name.lowercase()] = values.joinToString(", ")
                }
                return linkedMapOf(
                    "statusCode" to statusCode,
                    "body" to decodeSubscriptionUtf8(output.toByteArray()),
                    "headers" to responseHeaders,
                    "finalUrl" to url.toString(),
                    "network" to MeowDefaultNetworkMonitor.describeNetwork(network),
                )
            } finally {
                mainHandler.removeCallbacks(abortOnDeadline)
                connection.disconnect()
            }
        }
    }

    private fun downloadUrlOnUnderlyingNetwork(
        rawUrl: String,
        headers: Map<String, String>,
        destinationPath: String,
        maxBytes: Long,
        responseStartTimeoutMs: Int,
        idleTimeoutMs: Int,
        abort: UnderlyingDownloadAbort,
    ): Map<String, Any> {
        abort.check()
        if (getSystemService(android.net.ConnectivityManager::class.java).activeNetwork == null) {
            throw java.io.IOException("network_unavailable")
        }
        val network = MeowDefaultNetworkMonitor.requirePhysicalNetwork()
        val destination = requirePrivateDownloadTarget(destinationPath)
        val boundedResponseTimeout = responseStartTimeoutMs.coerceIn(1_000, 30_000)
        val boundedIdleTimeout = idleTimeoutMs.coerceIn(1_000, 60_000)
        var url = URL(rawUrl)
        var requestHeaders = headers.toMap()
        var redirectCount = 0
        try {
            while (true) {
                abort.check()
                validateSubscriptionRequest(url)
                val connection = network.openConnection(url) as HttpURLConnection
                abort.connection.set(connection)
                val responseDeadline = ResponseStartDeadline(boundedResponseTimeout)
                val abortBeforeResponse = Runnable {
                    responseDeadline.expire { connection.disconnect() }
                }
                try {
                    abort.check()
                    connection.requestMethod = "GET"
                    connection.instanceFollowRedirects = false
                    connection.connectTimeout = boundedResponseTimeout
                    // Before responseCode this timeout limits time to the first
                    // response bytes. Once headers arrive, use the longer
                    // per-read idle timeout for the actual file stream.
                    connection.readTimeout = boundedResponseTimeout
                    connection.useCaches = false
                    for ((name, value) in requestHeaders) {
                        if (name.isBlank() || name.any { it == '\r' || it == '\n' }) continue
                        if (value.any { it == '\r' || it == '\n' }) continue
                        connection.setRequestProperty(name, value)
                    }
                    mainHandler.postDelayed(
                        abortBeforeResponse,
                        boundedResponseTimeout.toLong(),
                    )
                    val statusCode = connection.responseCode
                    mainHandler.removeCallbacks(abortBeforeResponse)
                    if (statusCode in SUBSCRIPTION_REDIRECT_CODES) {
                        require(redirectCount < MAX_SUBSCRIPTION_REDIRECTS) {
                            "Too many remote download redirects."
                        }
                        val location = connection.getHeaderField("Location")?.trim().orEmpty()
                        require(location.isNotEmpty()) { "Remote redirect has no Location header." }
                        val redirectedUrl = URL(url, location)
                        require(!(url.protocol == "https" && redirectedUrl.protocol == "http")) {
                            "HTTPS to HTTP remote redirect is not allowed."
                        }
                        if (!sameOrigin(url, redirectedUrl)) {
                            requestHeaders = requestHeaders.filterKeys(::isSafeCrossOriginHeader)
                        }
                        url = redirectedUrl
                        redirectCount++
                        continue
                    }

                    val declaredLength = connection.contentLengthLong
                    require(declaredLength <= maxBytes || declaredLength < 0L) {
                        "Response is larger than $maxBytes bytes."
                    }
                    var downloadedBytes = 0L
                    if (statusCode in 200..299) {
                        connection.readTimeout = boundedIdleTimeout
                        destination.parentFile?.mkdirs()
                        connection.inputStream.use { input ->
                            FileOutputStream(destination, false).use { output ->
                                val buffer = ByteArray(DEFAULT_BUFFER_SIZE)
                                while (true) {
                                    abort.check()
                                    val read = input.read(buffer)
                                    if (read < 0) break
                                    abort.check()
                                    downloadedBytes += read
                                    require(downloadedBytes <= maxBytes) {
                                        "Response is larger than $maxBytes bytes."
                                    }
                                    output.write(buffer, 0, read)
                                }
                                output.fd.sync()
                            }
                        }
                    }
                    val responseHeaders = linkedMapOf<String, String>()
                    for ((name, values) in connection.headerFields) {
                        if (name == null || values.isNullOrEmpty()) continue
                        responseHeaders[name.lowercase()] = values.joinToString(", ")
                    }
                    abort.check()
                    return linkedMapOf(
                        "statusCode" to statusCode,
                        "downloadedBytes" to downloadedBytes,
                        "headers" to responseHeaders,
                        "finalUrl" to url.toString(),
                        "network" to MeowDefaultNetworkMonitor.describeNetwork(network),
                    )
                } catch (error: Exception) {
                    throw responseDeadline.failure(error)
                } finally {
                    mainHandler.removeCallbacks(abortBeforeResponse)
                    abort.connection.compareAndSet(connection, null)
                    connection.disconnect()
                }
            }
        } catch (error: Throwable) {
            runCatching { if (destination.exists()) destination.delete() }
            throw error
        }
    }

    private fun requirePrivateDownloadTarget(rawPath: String): File {
        return PrivateDownloadPathPolicy.requireTarget(
            rawPath = rawPath,
            privateDataDirectory = File(applicationInfo.dataDir),
        )
    }

    private fun validateSubscriptionRequest(url: URL) {
        SubscriptionTransportPolicy.validate(url)
    }

    private fun decodeSubscriptionUtf8(bytes: ByteArray): String = try {
        Charsets.UTF_8.newDecoder()
            .onMalformedInput(CodingErrorAction.REPORT)
            .onUnmappableCharacter(CodingErrorAction.REPORT)
            .decode(ByteBuffer.wrap(bytes))
            .toString()
    } catch (error: CharacterCodingException) {
        throw IllegalArgumentException("Subscription response is not valid UTF-8.", error)
    }

    private fun isSafeCrossOriginHeader(name: String): Boolean =
        name.equals("User-Agent", ignoreCase = true) ||
            name.equals("Accept", ignoreCase = true)

    private fun sameOrigin(first: URL, second: URL): Boolean =
        first.protocol.equals(second.protocol, ignoreCase = true) &&
            first.host.equals(second.host, ignoreCase = true) &&
            effectivePort(first) == effectivePort(second)

    private fun effectivePort(url: URL): Int = when {
        url.port >= 0 -> url.port
        url.protocol == "https" -> 443
        else -> 80
    }

    internal fun buildImportDeepLinkPayload(uri: Uri?): Map<String, Any?>? {
        if (uri == null || !uri.isHierarchical) {
            return null
        }
        val scheme = uri.scheme?.lowercase() ?: return null
        fun importPayload(sourceType: String, url: String, name: String = ""): Map<String, Any?> =
            linkedMapOf(
                "scheme" to scheme,
                "sourceType" to sourceType,
                "url" to url,
                "name" to name,
            )

        if (scheme == "happ") {
            val host = uri.host?.lowercase().orEmpty()
            val path = uri.path.orEmpty().trim('/').lowercase()
            if (
                host == "routing" ||
                path == "routing" ||
                path.startsWith("routing/")
            ) {
                return null
            }
            val importUrl = uri.getQueryParameter("url")?.trim().orEmpty()
            val name = uri.getQueryParameter("name")?.trim().orEmpty()
            val sourceType = when {
                host == "add" || path == "add" || path.startsWith("add/") -> "happAdd"
                host == "crypt" || host == "crypt2" || host == "crypt3" ||
                    host == "crypt4" || host == "crypt5" ||
                    path == "crypt" || path == "crypt2" || path == "crypt3" ||
                    path == "crypt4" || path == "crypt5" ||
                    path.startsWith("crypt/") || path.startsWith("crypt2/") ||
                    path.startsWith("crypt3/") || path.startsWith("crypt4/") ||
                    path.startsWith("crypt5/") -> "happCrypto"
                else -> "happAdd"
            }
            return importPayload(
                sourceType,
                if (importUrl.isNotBlank()) importUrl else uri.toString(),
                name,
            )
        }
        if (scheme == "sing-box") {
            val host = uri.host?.lowercase().orEmpty()
            val path = uri.path.orEmpty().trim('/').lowercase()
            if (host != "import-remote-profile" && path != "import-remote-profile") {
                return null
            }
            val url = uri.getQueryParameter("url")?.trim().orEmpty()
            if (url.isBlank()) {
                return null
            }
            val name = uri.getQueryParameter("name")?.trim().orEmpty()
            return importPayload("singBoxRemoteProfile", url, name)
        }
        if (scheme != "etonify" && scheme != "meowvpn") {
            return null
        }
        val host = uri.host?.lowercase().orEmpty()
        val path = uri.path.orEmpty().trim('/').lowercase()
        if (host != "import" && path != "import") {
            return null
        }
        val url = uri.getQueryParameter("url")?.trim().orEmpty()
        if (url.isBlank()) {
            return null
        }
        val name = uri.getQueryParameter("name")?.trim().orEmpty()
        return importPayload("etonifyImport", url, name)
    }

    private fun dispatchImportDeepLink(intent: Intent?) {
        val payload = buildImportDeepLinkPayload(intent?.data) ?: return
        mainHandler.post {
            val sink = deepLinkEventSink
            if (sink != null) {
                sink.success(payload)
            } else {
                pendingDeepLinkPayload = payload
            }
        }
        intent?.data = null
        setIntent(Intent(Intent.ACTION_MAIN).setClass(this, MainActivity::class.java))
    }

    private fun writeConfigAtomically(config: String, checkCurrent: () -> Unit = {}) {
        checkCurrent()
        val target = MeowApplication.configFile
        val directory = target.parentFile ?: throw IllegalStateException("Config directory missing")
        directory.mkdirs()
        val previousConfig = target.takeIf { it.isFile }?.readText(Charsets.UTF_8)
        val dnsChanged = dnsConfigurationChanged(previousConfig, config)
        val atomicFile = AtomicFile(target)
        var output: FileOutputStream? = null
        try {
            output = atomicFile.startWrite()
            output.write(config.toByteArray(Charsets.UTF_8))
            // A detached caller must not intentionally commit its old config.
            // AtomicFile's own fsync/rename is still outside this lease check.
            checkCurrent()
            atomicFile.finishWrite(output)
        } catch (error: Throwable) {
            output?.let(atomicFile::failWrite)
            throw error
        }
        if (dnsChanged) {
            PersistentDnsCache.requestClear(
                MeowApplication.singboxWorkingDirectory,
                "config_dns_changed",
            )
            MeowDiagnostics.log(TAG, "persistent DNS cache clear requested after config change")
        }
    }

    private fun dnsConfigurationChanged(previousConfig: String?, nextConfig: String): Boolean {
        if (previousConfig == null) {
            return File(MeowApplication.singboxWorkingDirectory, "cache.db").exists()
        }
        val previousDns = runCatching { JSONObject(previousConfig).opt("dns")?.toString() }.getOrNull()
        val nextDns = runCatching { JSONObject(nextConfig).opt("dns")?.toString() }.getOrNull()
        return previousDns == null || nextDns == null || previousDns != nextDns
    }

    private fun writeConfigAndDispatch(
        config: String,
        result: MethodChannel.Result,
        onSuccess: () -> Unit,
    ) {
        val generation = engineGeneration
        prepareConfigAndDispatch(result, "write_config_failed", {
            writeConfigAtomically(config) { requireConfigDispatchGeneration(generation) }
        }, onSuccess)
    }

    private fun requireConfigDispatchGeneration(generation: Long) {
        if (generation != engineGeneration) {
            throw PigeonFlutterError("runtime_dispatch_cancelled", "The runtime screen has closed.", null)
        }
    }

    private fun withPreparedConfig(
        result: MethodChannel.Result,
        onSuccess: () -> Unit,
    ) = prepareConfigAndDispatch(result, "empty_config", {
        val target = MeowApplication.configFile
        check(target.exists() && target.length() > 0L) { "Config is empty" }
    }, onSuccess)

    private fun prepareConfigAndDispatch(
        result: MethodChannel.Result,
        prepareError: String,
        prepare: () -> Unit,
        dispatch: () -> Unit,
    ) {
        val generation = engineGeneration
        pendingConfigDispatches.add(result)
        ioTasks.prepareAndDispatch(
            checkCurrent = { requireConfigDispatchGeneration(generation) },
            prepare = prepare,
            onPrepareFailure = { error ->
                if (pendingConfigDispatches.remove(result) && generation == engineGeneration) {
                    if (error is PigeonFlutterError) {
                        result.error(error.code, error.message, error.details)
                    } else {
                        result.error(prepareError, error.message, null)
                    }
                }
            },
            onDispatchFailure = { error ->
                MeowDiagnostics.log(TAG, "Runtime service dispatch failed", error)
                if (generation == engineGeneration) {
                    if (error is PigeonFlutterError) {
                        result.error(error.code, error.message, error.details)
                    } else {
                        result.error("runtime_dispatch_failed", error.message ?: error.toString(), null)
                    }
                }
            },
        ) {
            // File I/O may finish after an Activity/engine has detached. Do
            // not dispatch the old caller's command into a new engine.
            if (!pendingConfigDispatches.remove(result) || generation != engineGeneration) return@prepareAndDispatch
            if (isDestroyed) {
                result.error("runtime_dispatch_cancelled", "The runtime screen has closed.", null)
            } else {
                dispatch()
            }
        }
    }

    private fun currentRuntimeModeForStop(): String {
        val controllerMode = SingboxController.serviceMode.trim().lowercase()
        if (controllerMode == "vpn" || controllerMode == "proxy" || controllerMode == "probe") {
            return controllerMode
        }
        MeowBoxService.pendingRuntimeMode()?.let { return it }
        val recordedMode = MeowApplication.readServiceState()?.mode?.trim()?.lowercase().orEmpty()
        return when (recordedMode) {
            "proxy" -> "proxy"
            "probe" -> "probe"
            else -> "vpn"
        }
    }

    private fun runtimeStopTargetForMode(mode: String): Class<out android.app.Service> {
        return when (mode) {
            "proxy" -> MeowProxyService::class.java
            "probe" -> MeowProbeService::class.java
            else -> MeowVpnService::class.java
        }
    }

    private fun runtimeCleanupTargets(
        primary: Class<out android.app.Service>,
    ): List<Class<out android.app.Service>> {
        return listOf(
            primary,
            MeowVpnService::class.java,
            MeowProxyService::class.java,
            MeowProbeService::class.java,
        ).distinct()
    }

    private fun cleanupStoppedRuntimeState(
        reason: String,
        source: String,
        stopRequestedAtMillis: Long,
        targets: List<Class<out android.app.Service>>,
        force: Boolean,
    ): Boolean {
        val runtimeIntent = MeowApplication.readRuntimeIntent()
        val freshStartAfterStop =
            runtimeIntent != null &&
                runtimeIntent.updatedAtMillis > stopRequestedAtMillis &&
                MeowApplication.isRuntimeIntentFresh(runtimeIntent.mode)
        if (freshStartAfterStop) {
            MeowDiagnostics.log(
                TAG,
                "cleanupStoppedRuntimeState skipped fresh start reason=$reason source=$source " +
                    "intent=${MeowApplication.describeRuntimeIntent()}",
            )
            return false
        }
        if (force) {
            SingboxController.log(
                "warning",
                "force runtime cleanup reason=$reason source=$source " +
                    "running=${SingboxController.running} mode=${SingboxController.serviceMode} " +
                    "activeOwner=${MeowBoxService.hasActiveRuntimeOwner(SingboxController.serviceMode)}",
            )
            MeowBoxService.requestStopAll("force_cleanup:$reason:$source")
            MeowBoxService.requestTerminalForceStopAll("force_cleanup:$reason:$source")
            MeowDefaultNetworkMonitor.stop()
        }
        for (serviceClass in targets) {
            runCatching {
                stopService(Intent(this, serviceClass))
            }.onFailure {
                MeowDiagnostics.log(TAG, "stopService failed target=${serviceClass.simpleName}", it)
            }
        }
        MeowApplication.clearServiceState()
        MeowApplication.clearRuntimeIntent()
        MeowQuickSettingsTileService.requestRefresh(this)
        val stopped = VpnServiceLifecyclePolicy.runtimeFullyStopped(
            runtimeRunning = SingboxController.running,
            activeRuntimeOwner = MeowBoxService.hasActiveRuntimeOwner(),
        )
        MeowDiagnostics.log(
            TAG,
            "cleanupStoppedRuntimeState completed reason=$reason source=$source force=$force " +
                "stopped=$stopped targets=${targets.joinToString { it.simpleName }}",
        )
        return stopped
    }

    private fun completeStopAfterOwnerRelease(
        timeoutMillis: Long,
        onComplete: (Boolean) -> Unit,
    ) {
        val deadline = SystemClock.uptimeMillis() + timeoutMillis
        lateinit var verify: Runnable
        verify = Runnable {
            val stopped = VpnServiceLifecyclePolicy.runtimeFullyStopped(
                runtimeRunning = SingboxController.running,
                activeRuntimeOwner = MeowBoxService.hasActiveRuntimeOwner(),
            )
            if (stopped || SystemClock.uptimeMillis() >= deadline) {
                onComplete(stopped)
            } else {
                mainHandler.postDelayed(verify, 100L)
            }
        }
        verify.run()
    }

    private fun dispatchStopRuntime(reason: String, onComplete: (Boolean) -> Unit) {
        val modeAtRequest = currentRuntimeModeForStop()
        val primaryTarget = runtimeStopTargetForMode(modeAtRequest)
        val cleanupTargets = runtimeCleanupTargets(primaryTarget)
        val stopRequestedAtMillis = System.currentTimeMillis()
        MeowDiagnostics.log(
            TAG,
            "dispatchStopRuntime reason=$reason running=${SingboxController.running} " +
                "mode=${SingboxController.serviceMode} requestedMode=$modeAtRequest " +
                "primary=${primaryTarget.simpleName} cleanup=${cleanupTargets.joinToString { it.simpleName }}",
        )
        SingboxController.log(
            "warning",
            "android stop requested reason=$reason running=${SingboxController.running} " +
                "mode=${SingboxController.serviceMode}",
        )
        // Persist the user's stop intent before native cleanup. If Android
        // kills the process during cleanup, START_STICKY must not resurrect a
        // VPN the user has just stopped.
        MeowApplication.clearRuntimeIntent()

        val stopRequestedDirectly = MeowBoxService.requestStopForMode(
            modeAtRequest,
            "main_activity_stop:$reason",
        )

        if (!stopRequestedDirectly) {
            runCatching {
                startService(
                    Intent(this, primaryTarget)
                        .setAction(MeowBoxService.ACTION_STOP)
                        .putExtra(MeowBoxService.EXTRA_STOP_REASON, reason),
                )
            }.onFailure {
                MeowDiagnostics.log(
                    TAG,
                    "ACTION_STOP failed target=${primaryTarget.simpleName}",
                    it,
                )
            }
        }
        mainHandler.postDelayed({
            if (!SingboxController.running) {
                cleanupStoppedRuntimeState(
                    reason = reason,
                    source = "safety_delay",
                    stopRequestedAtMillis = stopRequestedAtMillis,
                    targets = cleanupTargets,
                    force = false,
                )
            } else {
                MeowDiagnostics.log(
                    TAG,
                    "dispatchStopRuntime safety stopService skipped reason=$reason " +
                        "running=${SingboxController.running} " +
                        "activeOwner=${MeowBoxService.hasActiveRuntimeOwner(modeAtRequest)} " +
                        "intent=${MeowApplication.describeRuntimeIntent()}",
                )
            }
        }, 1_200L)
        if (!SingboxController.running) {
            val cleanupConfirmed = cleanupStoppedRuntimeState(
                reason = reason,
                source = "already_stopped",
                stopRequestedAtMillis = stopRequestedAtMillis,
                targets = cleanupTargets,
                force = false,
            )
            if (cleanupConfirmed) {
                onComplete(true)
            } else {
                completeStopAfterOwnerRelease(2_000L, onComplete)
            }
            return
        }
        SingboxController.awaitStopped { stopped ->
            if (!stopped) {
                cleanupStoppedRuntimeState(
                    reason = reason,
                    source = "await_timeout",
                    stopRequestedAtMillis = stopRequestedAtMillis,
                    targets = cleanupTargets,
                    force = true,
                )
                // Give Service.onDestroy() and the native cleanup worker a short
                // final window, but never turn a timeout into a fake success.
                mainHandler.postDelayed({
                    val verifiedStopped = VpnServiceLifecyclePolicy.runtimeFullyStopped(
                        runtimeRunning = SingboxController.running,
                        activeRuntimeOwner = MeowBoxService.hasActiveRuntimeOwner(),
                    )
                    MeowDiagnostics.log(
                        TAG,
                        "dispatchStopRuntime timeout verification reason=$reason " +
                            "stopped=$verifiedStopped running=${SingboxController.running} " +
                            "activeOwner=${MeowBoxService.hasActiveRuntimeOwner()}",
                    )
                    onComplete(verifiedStopped)
                }, 750L)
                return@awaitStopped
            }
            val cleanupConfirmed = cleanupStoppedRuntimeState(
                reason = reason,
                source = "await_stopped",
                stopRequestedAtMillis = stopRequestedAtMillis,
                targets = cleanupTargets,
                force = false,
            )
            if (cleanupConfirmed) {
                onComplete(true)
            } else {
                completeStopAfterOwnerRelease(2_000L, onComplete)
            }
        }
    }

    private fun dispatchStartAfterConfigWrite(
        useVpn: Boolean,
        result: MethodChannel.Result,
        expectedExternalStopRevision: Long? = null,
    ) {
        if (expectedExternalStopRevision != null &&
            expectedExternalStopRevision != SingboxController.externalStopRevision
        ) {
            result.error("runtime_start_cancelled", "Start superseded by external stop", null)
            return
        }
        Log.i(TAG, "start requested useVpn=$useVpn running=${SingboxController.running} mode=${SingboxController.serviceMode}")
        SingboxController.log(
            "info",
            "android start requested useVpn=$useVpn running=${SingboxController.running} mode=${SingboxController.serviceMode}",
        )
        MeowDiagnostics.log(
            TAG,
            "start requested useVpn=$useVpn running=${SingboxController.running} mode=${SingboxController.serviceMode}",
        )
        val targetMode = if (useVpn) "vpn" else "proxy"
        val targetService = if (useVpn) {
            MeowVpnService::class.java
        } else {
            MeowProxyService::class.java
        }
        if (SingboxController.running && SingboxController.serviceMode == targetMode) {
            val serviceIntent = runtimeStartIntent(targetService, expectedExternalStopRevision)
            Log.i(TAG, "start forwarding idempotent ACTION_START mode=$targetMode")
            MeowDiagnostics.log(TAG, "start forwarding idempotent ACTION_START mode=$targetMode")
            startForegroundService(serviceIntent)
            result.success(true)
            return
        }
        if (SingboxController.running && SingboxController.serviceMode != targetMode) {
            val currentService = runtimeStopTargetForMode(SingboxController.serviceMode)
            val stopRequestedAtMillis = System.currentTimeMillis()
            val cleanupTargets = runtimeCleanupTargets(currentService)
            MeowDiagnostics.log(
                TAG,
                "issuing ACTION_STOP for mode switch currentMode=${SingboxController.serviceMode} targetMode=$targetMode currentService=${currentService.simpleName}",
            )
            MeowBoxService.requestStopForMode(
                SingboxController.serviceMode,
                "mode_switch_to_$targetMode",
            )
            startService(
                Intent(this, currentService)
                    .setAction(MeowBoxService.ACTION_STOP)
                    .putExtra(MeowBoxService.EXTRA_STOP_REASON, "mode_switch_to_$targetMode"),
            )
            SingboxController.awaitStopped { stopped ->
                runCatching {
                    if (expectedExternalStopRevision != null &&
                        expectedExternalStopRevision != SingboxController.externalStopRevision
                    ) return@awaitStopped
                    if (!stopped) {
                        val cleaned = cleanupStoppedRuntimeState(
                            reason = "mode_switch_to_$targetMode",
                            source = "await_timeout",
                            stopRequestedAtMillis = stopRequestedAtMillis,
                            targets = cleanupTargets,
                            force = true,
                        )
                        if (!cleaned) {
                            SingboxController.log(
                                "error",
                                "mode switch aborted: previous VPN stop was not confirmed target=$targetMode",
                            )
                            MeowDiagnostics.log(
                                TAG,
                                "mode switch start blocked target=$targetMode running=${SingboxController.running} " +
                                    "activeOwner=${MeowBoxService.hasActiveRuntimeOwner()}",
                            )
                            return@awaitStopped
                        }
                    }
                    val serviceIntent = runtimeStartIntent(targetService, expectedExternalStopRevision)
                    Log.i(TAG, "starting target service after mode switch target=${targetService.simpleName} stopped=$stopped")
                    MeowDiagnostics.log(
                        TAG,
                        "starting target service after mode switch target=${targetService.simpleName} stopped=$stopped",
                    )
                    startForegroundService(serviceIntent)
                }.onFailure { error ->
                    // The mode switch request has already been acknowledged.
                    // Report the native failure, not a second RPC response.
                    SingboxController.log("error", "mode switch service start failed: ${error.message}")
                    MeowDiagnostics.log(TAG, "mode switch service start failed target=$targetMode", error)
                }
            }
        } else {
            val serviceIntent = runtimeStartIntent(targetService, expectedExternalStopRevision)
            Log.i(TAG, "starting target service target=${targetService.simpleName}")
            MeowDiagnostics.log(TAG, "starting target service target=${targetService.simpleName}")
            startForegroundService(serviceIntent)
        }
        result.success(true)
    }

    private fun runtimeStartIntent(target: Class<out android.app.Service>, revision: Long?): Intent =
        Intent(this, target).setAction(MeowBoxService.ACTION_START).apply {
            SingboxController.nextStartToken("activity_start_request")
            if (revision != null) putExtra(MeowBoxService.EXTRA_EXPECTED_EXTERNAL_STOP_REVISION, revision)
        }

    private fun dispatchApplyConfigAfterConfigWrite(
        useVpn: Boolean,
        restartCore: Boolean,
        result: MethodChannel.Result,
        expectedExternalStopRevision: Long,
    ) {
        if (expectedExternalStopRevision != SingboxController.externalStopRevision) {
            result.error("runtime_start_cancelled", "Apply superseded by external stop", null)
            return
        }
        val dnsCacheClearPending = PersistentDnsCache.isClearPending(
            MeowApplication.singboxWorkingDirectory,
        )
        val effectiveRestartCore = restartCore || dnsCacheClearPending
        val targetMode = if (useVpn) "vpn" else "proxy"
        val serviceClass = if (useVpn) MeowVpnService::class.java else MeowProxyService::class.java
        Log.i(
            TAG,
            "applyConfig useVpn=$useVpn restartCore=$effectiveRestartCore dnsCacheClearPending=$dnsCacheClearPending running=${SingboxController.running} mode=${SingboxController.serviceMode} target=${serviceClass.simpleName}",
        )
        SingboxController.log(
            "info",
            "android applyConfig requested useVpn=$useVpn restartCore=$effectiveRestartCore " +
                "dnsCacheClearPending=$dnsCacheClearPending " +
                "running=${SingboxController.running} mode=${SingboxController.serviceMode}",
        )
        MeowDiagnostics.log(
            TAG,
            "applyConfig useVpn=$useVpn restartCore=$effectiveRestartCore dnsCacheClearPending=$dnsCacheClearPending running=${SingboxController.running} mode=${SingboxController.serviceMode} target=${serviceClass.simpleName}",
        )
        if (SingboxController.running && SingboxController.serviceMode == targetMode) {
            if (effectiveRestartCore) {
                startService(runtimeStartIntent(serviceClass, expectedExternalStopRevision).setAction(MeowBoxService.ACTION_RESTART_CORE))
                result.success(true)
            } else {
                startService(runtimeStartIntent(serviceClass, expectedExternalStopRevision).setAction(MeowBoxService.ACTION_RELOAD))
                result.success(true)
            }
        } else {
            val serviceIntent = runtimeStartIntent(serviceClass, expectedExternalStopRevision)
            startForegroundService(serviceIntent)
            result.success(true)
        }
    }

    private fun writeQuickSettingsTileLabel(label: String?) {
        val normalized = label?.trim().orEmpty()
        val target = File(filesDir, QUICK_TILE_LABEL_FILE)
        runCatching {
            if (normalized.isEmpty()) {
                if (target.exists() && !target.delete()) {
                    Log.w(TAG, "failed to clear quick tile label ${target.absolutePath}")
                }
            } else {
                target.writeText(normalized, Charsets.UTF_8)
            }
            MeowQuickSettingsTileService.requestRefresh(this)
        }.onFailure { error ->
            Log.w(TAG, "failed to write quick tile label", error)
        }
    }

    private fun getHappCrypt5Support(): Map<String, Any> {
        val requiredAssets = listOf(
            "assets/happ_crypto/selectors.json",
            "assets/happ_crypto/expanded_rsa_keys.json",
            "assets/happ_crypto/crypt51_rsa_keys.json",
            "assets/happ_crypto/native_rsa_keys.json",
        )
        val missingAssets = requiredAssets.filterNot { assetPath ->
            runCatching {
                assets.open("flutter_assets/$assetPath").use { input ->
                    input.read() != -1
                }
            }.getOrDefault(false)
        }
        val supported = missingAssets.isEmpty()
        return linkedMapOf(
            "supported" to supported,
            "detail" to if (supported) {
                "Happ crypt5 compatibility assets are bundled."
            } else {
                "Happ crypt5 compatibility assets are unavailable in this build."
            },
            "abi" to Build.SUPPORTED_ABIS.firstOrNull().orEmpty(),
            "abis" to Build.SUPPORTED_ABIS.toList(),
            "missingAssets" to missingAssets,
        )
    }

    private fun buildPerformanceSnapshot(): Map<String, Any?> {
        val memoryInfo = ActivityManager.MemoryInfo()
        val activityManager = getSystemService(ActivityManager::class.java)
        activityManager.getMemoryInfo(memoryInfo)
        val processMemory = OwnProcessMemory.capture()
        val runtime = Runtime.getRuntime()
        val snapshotUptimeMs = SystemClock.elapsedRealtime()
        val processCpuMs = android.os.Process.getElapsedCpuTime()
        val processCpuPercent = if (lastPerformanceSnapshotUptimeMs > 0L) {
            val wallDeltaMs = snapshotUptimeMs - lastPerformanceSnapshotUptimeMs
            val cpuDeltaMs = processCpuMs - lastPerformanceSnapshotCpuMs
            if (wallDeltaMs > 0L && cpuDeltaMs >= 0L) {
                cpuDeltaMs.toDouble() * 100.0 / wallDeltaMs.toDouble()
            } else {
                null
            }
        } else {
            null
        }
        lastPerformanceSnapshotUptimeMs = snapshotUptimeMs
        lastPerformanceSnapshotCpuMs = processCpuMs
        val batteryIntent = registerReceiver(
            null,
            IntentFilter(Intent.ACTION_BATTERY_CHANGED),
        )
        val batteryTemperatureTenths = batteryIntent
            ?.getIntExtra("temperature", Int.MIN_VALUE)
            ?: Int.MIN_VALUE
        return linkedMapOf(
            "pid" to android.os.Process.myPid(),
            "wakeLockEnabled" to MeowApplication.wakeLockEnabled,
            "networkHeartbeatEnabled" to MeowApplication.networkHeartbeatEnabled,
            "networkHeartbeatIntervalSeconds" to MeowApplication.networkHeartbeatIntervalSeconds,
            "memoryLimitEnabled" to MeowApplication.memoryLimitEnabled,
            "goMemoryLimitBytes" to MeowApplication.appliedGoMemoryLimitBytes,
            "serviceState" to MeowApplication.describeRecordedServiceState(),
            "runtimeIntent" to MeowApplication.describeRuntimeIntent(),
            "totalPssKb" to processMemory.totalPssKb,
            "totalRssKb" to processMemory.totalRssKb,
            "totalSwapPssKb" to processMemory.totalSwapPssKb,
            "totalSwapKb" to processMemory.totalSwapKb,
            "totalPrivateDirtyKb" to processMemory.totalPrivateDirtyKb,
            "dalvikPssKb" to processMemory.dalvikPssKb,
            "nativePssKb" to processMemory.nativePssKb,
            "otherPssKb" to processMemory.otherPssKb,
            "graphicsPssKb" to processMemory.graphicsPssKb,
            "codePssKb" to processMemory.codePssKb,
            "stackPssKb" to processMemory.stackPssKb,
            "privateOtherPssKb" to processMemory.privateOtherPssKb,
            "systemPssKb" to processMemory.systemPssKb,
            "nativeHeapAllocatedKb" to processMemory.nativeHeapAllocatedKb,
            "nativeHeapSizeKb" to processMemory.nativeHeapSizeKb,
            "javaHeapUsedKb" to ((runtime.totalMemory() - runtime.freeMemory()) / 1024L),
            "javaHeapMaxKb" to (runtime.maxMemory() / 1024L),
            "coreMemoryBytes" to SingboxController.coreMemoryBytes,
            "coreGoroutines" to SingboxController.coreGoroutines,
            "connectionsIn" to SingboxController.connectionsIn,
            "connectionsOut" to SingboxController.connectionsOut,
            "processCpuPercent" to processCpuPercent,
            "systemAvailMemKb" to (memoryInfo.availMem / 1024L),
            "systemLowMemory" to memoryInfo.lowMemory,
            "batteryTemperatureC" to if (batteryTemperatureTenths == Int.MIN_VALUE) {
                null
            } else {
                batteryTemperatureTenths / 10.0
            },
        )
    }

    private fun runtimeStatusMap(): Map<String?, Any?> {
        val recordedService = MeowApplication.recordedServiceSnapshot()
        val recordedState = recordedService.state
        val runtimeIntent = MeowApplication.readRuntimeIntent()
        val now = System.currentTimeMillis()
        val runtimeState = SingboxController.runtimeStateSnapshot(
            runtimeIntentFresh = runtimeIntent != null && now >= runtimeIntent.updatedAtMillis,
        )
        val recordedServiceAlive = recordedService.alive
        val activeRuntimeOwner = MeowBoxService.hasActiveRuntimeOwner(
            (runtimeState["mode"] as? String)?.takeIf { it.isNotBlank() },
        )
        val nativeRecoveryPending =
            runtimeState["running"] != true && (recordedServiceAlive || activeRuntimeOwner)
        return mapOf(
            "uplink" to SingboxController.uplink,
            "downlink" to SingboxController.downlink,
            "uplinkTotal" to SingboxController.uplinkTotal,
            "downlinkTotal" to SingboxController.downlinkTotal,
            "coreMemoryBytes" to SingboxController.coreMemoryBytes,
            "coreGoroutines" to SingboxController.coreGoroutines,
            "connectionsIn" to SingboxController.connectionsIn,
            "connectionsOut" to SingboxController.connectionsOut,
            "recordedServiceAlive" to recordedServiceAlive,
            "recordedServiceMode" to recordedState?.mode,
            "recordedServicePid" to recordedState?.pid,
            "recordedServiceUpdatedAtMillis" to recordedState?.updatedAtMillis,
            "recordedServiceState" to recordedService.description(),
            "activeRuntimeOwner" to activeRuntimeOwner,
            "nativeRecoveryPending" to nativeRecoveryPending,
            // Status is intentionally read-only. Recovery belongs to explicit
            // stop/timeout paths so polling cannot interrupt a normal restart.
            "staleRuntimeStateCleaned" to false,
            "runtimeIntentMode" to runtimeIntent?.mode,
            "runtimeIntentReason" to runtimeIntent?.reason,
            "runtimeIntentPid" to runtimeIntent?.pid,
            "runtimeIntentUpdatedAtMillis" to runtimeIntent?.updatedAtMillis,
            "runtimeIntentState" to MeowApplication.describeRuntimeIntent(runtimeIntent, now),
        ) + runtimeState
    }

    private fun logsWithNativeDiagnostics(content: String): String {
        val nativeDiagnostics = MeowDiagnostics.readTail()
        val crashReport = MeowDiagnostics.readCrashReportTail()
        val oomReport = MeowDiagnostics.readLatestOomReportMetadata()
        val appVersion = runCatching { getAppVersionInfo() }.getOrDefault(emptyMap())
        val coreVersion = runCatching { Libbox.version() }.getOrDefault("unknown")
        val networkTransport = runCatching { MeowDefaultNetworkMonitor.diagnosticTransport() }
            .getOrDefault("unknown")
        val runtimeSnapshot = runCatching { runtimeStatusMap() }.getOrDefault(emptyMap())
        val splitSnapshot = MeowVpnPlatformInterface.describeLastTunPackages()
        return MeowLogSanitizer.redact(buildString {
            appendLine("# Etonify diagnostic report")
            appendLine("Maintainer: MeowTeam (yamixdev, dudosxdev)")
            appendLine("App version: ${appVersion["versionName"] ?: "unknown"} (build ${appVersion["versionCode"] ?: "unknown"})")
            appendLine("Core version: $coreVersion")
            appendLine("Exported at: ${Instant.now()}")
            appendLine("Device: ${Build.MANUFACTURER} ${Build.MODEL}")
            appendLine("System: Android ${Build.VERSION.RELEASE} (API ${Build.VERSION.SDK_INT})")
            appendLine("ABI: ${Build.SUPPORTED_ABIS.firstOrNull() ?: "unknown"}")
            appendLine("Network: $networkTransport")
            appendLine()
            appendLine("# Runtime snapshot")
            for (key in listOf(
                "mode", "running", "runtimeGeneration", "recordedServiceState", "nativeRecoveryPending",
                "coreMemoryBytes", "coreGoroutines", "connectionsIn", "connectionsOut",
            )) {
                runtimeSnapshot[key]?.let { appendLine("$key: $it") }
            }
            appendLine("Split tunneling: $splitSnapshot")
            if (content.isNotBlank()) {
                appendLine()
                appendLine(content)
            }
            if (nativeDiagnostics.isNotBlank()) {
                append("\n# Native diagnostics\n")
                append(nativeDiagnostics)
            }
            if (crashReport.isNotBlank()) {
                append("\n# Native crash report\n")
                append(crashReport)
            }
            if (oomReport.isNotBlank()) {
                append("\n# Latest OOM report\n")
                append(oomReport)
            }
        })
    }

    private fun getInstalledApps(): List<Map<String, Any>> {
        val packageManager = packageManager
        val installedApps = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            packageManager.getInstalledApplications(
                android.content.pm.PackageManager.ApplicationInfoFlags.of(0),
            )
        } else {
            @Suppress("DEPRECATION")
            packageManager.getInstalledApplications(0)
        }
        val launchIntent = Intent(Intent.ACTION_MAIN).addCategory(Intent.CATEGORY_LAUNCHER)
        val launcherApps = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            packageManager.queryIntentActivities(
                launchIntent,
                android.content.pm.PackageManager.ResolveInfoFlags.of(0),
            )
        } else {
            @Suppress("DEPRECATION")
            packageManager.queryIntentActivities(launchIntent, 0)
        }
        val launchablePackages = launcherApps
            .mapNotNull { it.activityInfo?.packageName }
            .toMutableSet()
        val appsByPackage = linkedMapOf<String, ApplicationInfo>()
        for (appInfo in installedApps) {
            appsByPackage[appInfo.packageName] = appInfo
        }
        for (packageName in launchablePackages) {
            if (appsByPackage.containsKey(packageName)) {
                continue
            }
            runCatching {
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                    packageManager.getApplicationInfo(
                        packageName,
                        android.content.pm.PackageManager.ApplicationInfoFlags.of(0),
                    )
                } else {
                    @Suppress("DEPRECATION")
                    packageManager.getApplicationInfo(packageName, 0)
                }
            }.onSuccess { appInfo ->
                appsByPackage[appInfo.packageName] = appInfo
            }
        }
        return appsByPackage.values
            .asSequence()
            .filterNot { it.packageName == packageName }
            .map { appInfo ->
                val label = runCatching {
                    packageManager.getApplicationLabel(appInfo).toString().trim()
                }.getOrDefault(appInfo.packageName)
                val isSystem =
                    (appInfo.flags and ApplicationInfo.FLAG_SYSTEM) != 0 ||
                        (appInfo.flags and ApplicationInfo.FLAG_UPDATED_SYSTEM_APP) != 0
                linkedMapOf(
                    "packageName" to appInfo.packageName,
                    "label" to if (label.isNotEmpty()) label else appInfo.packageName,
                    "system" to isSystem,
                    "launchable" to (appInfo.packageName in launchablePackages),
                )
            }
            .sortedWith(
                compareByDescending<Map<String, Any>> { it["launchable"] == true }
                    .thenBy<Map<String, Any>> { it["system"] == true }
                    .thenBy(String.CASE_INSENSITIVE_ORDER) { it["label"]?.toString().orEmpty() }
                    .thenBy(String.CASE_INSENSITIVE_ORDER) { it["packageName"]?.toString().orEmpty() },
            )
            .toList()
    }

    private fun getInstalledAppIcon(packageName: String?, sizePx: Int?): ByteArray? {
        val normalizedPackage = packageName?.trim().orEmpty()
        if (!isAndroidPackageName(normalizedPackage) || normalizedPackage == this.packageName) {
            return null
        }
        val size = (sizePx ?: 48).coerceIn(24, 96)
        val icon = runCatching {
            packageManager.getApplicationIcon(normalizedPackage)
        }.getOrNull() ?: return null
        return renderDrawableToPng(icon, size)
    }

    private fun renderDrawableToPng(drawable: Drawable, size: Int): ByteArray? {
        val bitmap = Bitmap.createBitmap(size, size, Bitmap.Config.ARGB_8888)
        return try {
            val canvas = Canvas(bitmap)
            drawable.setBounds(0, 0, size, size)
            drawable.draw(canvas)
            val stream = ByteArrayOutputStream()
            bitmap.compress(Bitmap.CompressFormat.PNG, 90, stream)
            stream.toByteArray()
        } catch (error: Throwable) {
            MeowDiagnostics.log(TAG, "failed to render installed app icon", error)
            null
        } finally {
            bitmap.recycle()
        }
    }

    private fun isAndroidPackageName(value: String): Boolean =
        value.length <= 255 &&
            Regex("^[A-Za-z][A-Za-z0-9_]*(\\.[A-Za-z][A-Za-z0-9_]*)+$").matches(value)

    private fun setupSingboxHostApi(binaryMessenger: BinaryMessenger, startupTasks: StartupTaskRunner) {
        SingboxHostApi.setUp(
            binaryMessenger,
            object : SingboxHostApi {
                override fun prepareVpn(
                    requiresVpn: Boolean,
                    callback: (Result<Boolean>) -> Unit,
                ) {
                    if (!requiresVpn) {
                        callback(Result.success(true))
                        return
                    }
                    val intent = VpnService.prepare(this@MainActivity)
                    Log.i(TAG, "prepareVpn requiresVpn=$requiresVpn granted=${intent == null}")
                    if (intent == null) {
                        callback(Result.success(true))
                    } else {
                        launchVpnPermission(intent, boolResult(callback))
                    }
                }

                override fun vpnPermissionStatus(callback: (Result<Map<String?, Any?>>) -> Unit) {
                    callback(Result.success(mapOf("granted" to (VpnService.prepare(this@MainActivity) == null))))
                }

                override fun start(config: String, useVpn: Boolean, expectedExternalStopRevision: Long?, callback: (Result<Unit>) -> Unit) {
                    if (config.isBlank()) {
                        callback(errorResult("empty_config", "Config is empty"))
                        return
                    }
                    OfflineProbeLaunchLease.shared.invalidate()
                    val result = unitResult(callback)
                    val stopRevision = expectedExternalStopRevision ?: SingboxController.externalStopRevision
                    writeConfigAndDispatch(config, result) {
                        dispatchStartAfterConfigWrite(useVpn, result, stopRevision)
                    }
                }

                override fun startPrepared(useVpn: Boolean, expectedExternalStopRevision: Long?, callback: (Result<Unit>) -> Unit) {
                    OfflineProbeLaunchLease.shared.invalidate()
                    val result = unitResult(callback)
                    val stopRevision = expectedExternalStopRevision ?: SingboxController.externalStopRevision
                    withPreparedConfig(result) {
                        dispatchStartAfterConfigWrite(useVpn, result, stopRevision)
                    }
                }

                override fun startProbe(config: String, callback: (Result<Unit>) -> Unit) {
                    val generation = engineGeneration
                    val lease = OfflineProbeLaunchLease.shared.issue()
                    probeStartLease = lease
                    val stopRevision = SingboxController.externalStopRevision
                    val probe = OfflineProbeStart(
                        isCurrent = {
                            generation == engineGeneration &&
                                OfflineProbeLaunchLease.shared.isCurrent(lease) &&
                                stopRevision == SingboxController.externalStopRevision
                        },
                        runtimeBusy = {
                            SingboxController.running ||
                                MeowBoxService.hasActiveRuntimeOwner() ||
                                MeowBoxService.pendingRuntimeMode() != null
                        },
                    )
                    val result = unitResult(callback)
                    fun stage(action: () -> Unit) {
                        try {
                            action()
                        } catch (error: OfflineProbeStartFailure) {
                            throw PigeonFlutterError(error.code, error.message, null)
                        }
                    }
                    prepareConfigAndDispatch(
                        result = result,
                        prepareError = "probe_start_failed",
                        prepare = {
                            stage {
                                probe.prepare(
                                    config = config,
                                    validate = {
                                        val inboundCount = JSONObject(it).optJSONArray("inbounds")?.length() ?: 0
                                        require(inboundCount == 0) { "Probe must have no inbounds" }
                                    },
                                    writeConfig = { value ->
                                        writeConfigAtomically(value, probe::requireAvailableForCommit)
                                    },
                                )
                            }
                        },
                        dispatch = {
                            stage {
                                probe.launch {
                                    startForegroundService(
                                        runtimeStartIntent(MeowProbeService::class.java, stopRevision)
                                            .putExtra(OfflineProbeLaunchLease.EXTRA, lease),
                                    )
                                }
                            }
                            result.success(true)
                        },
                    )
                }

                override fun stopProbe(callback: (Result<Unit>) -> Unit) {
                    OfflineProbeLaunchLease.shared.invalidate()
                    val mode = currentRuntimeModeForStop()
                    if (mode != "probe" &&
                        (SingboxController.running || MeowBoxService.hasActiveRuntimeOwner())
                    ) {
                        callback(errorResult("probe_not_owner", "A different runtime is active"))
                        return
                    }
                    if (mode != "probe") {
                        callback(Result.success(Unit))
                        return
                    }
                    dispatchStopRuntime("probe_handoff") { stopped ->
                        if (stopped) callback(Result.success(Unit))
                        else callback(errorResult("probe_stop_timeout", "Probe runtime did not stop"))
                    }
                }

                override fun applyConfig(
                    config: String,
                    useVpn: Boolean,
                    restartCore: Boolean,
                    expectedExternalStopRevision: Long?,
                    callback: (Result<Unit>) -> Unit,
                ) {
                    if (config.isBlank()) {
                        callback(errorResult("empty_config", "Config is empty"))
                        return
                    }
                    OfflineProbeLaunchLease.shared.invalidate()
                    val result = unitResult(callback)
                    val stopRevision = expectedExternalStopRevision ?: SingboxController.externalStopRevision
                    writeConfigAndDispatch(config, result) {
                        dispatchApplyConfigAfterConfigWrite(useVpn, restartCore, result, stopRevision)
                    }
                }

                override fun applyPreparedConfig(
                    useVpn: Boolean,
                    restartCore: Boolean,
                    expectedExternalStopRevision: Long?,
                    callback: (Result<Unit>) -> Unit,
                ) {
                    OfflineProbeLaunchLease.shared.invalidate()
                    val result = unitResult(callback)
                    val stopRevision = expectedExternalStopRevision ?: SingboxController.externalStopRevision
                    withPreparedConfig(result) {
                        dispatchApplyConfigAfterConfigWrite(useVpn, restartCore, result, stopRevision)
                    }
                }

                override fun getConfigPath(callback: (Result<String>) -> Unit) {
                    callback(Result.success(MeowApplication.configFile.absolutePath))
                }

                override fun getRuntimeFlags(callback: (Result<Map<String?, Any?>>) -> Unit) {
                    callback(
                        Result.success(
                            mapOf(
                                "wakeLockEnabled" to MeowApplication.wakeLockEnabled,
                                "networkHeartbeatEnabled" to MeowApplication.networkHeartbeatEnabled,
                                "networkHeartbeatIntervalSeconds" to MeowApplication.networkHeartbeatIntervalSeconds,
                                "memoryLimitEnabled" to MeowApplication.memoryLimitEnabled,
                                "goMemoryLimitBytes" to MeowApplication.appliedGoMemoryLimitBytes,
                            ),
                        ),
                    )
                }

                override fun setRuntimeFlags(
                    flags: RuntimeFlagsMessage,
                    callback: (Result<Unit>) -> Unit,
                ) {
                    var heartbeatChanged = false
                    flags.wakeLockEnabled?.let { MeowApplication.wakeLockEnabled = it }
                    flags.networkHeartbeatEnabled?.let {
                        MeowApplication.networkHeartbeatEnabled = it
                        heartbeatChanged = true
                    }
                    flags.networkHeartbeatIntervalSeconds?.let {
                        MeowApplication.networkHeartbeatIntervalSeconds = it
                        heartbeatChanged = true
                    }
                    val memoryPolicyApplied = flags.memoryLimitEnabled?.let {
                        MeowApplication.updateMemoryLimitEnabled(it)
                    } ?: true
                    if (!memoryPolicyApplied) {
                        callback(Result.failure(IllegalStateException("Unable to apply Go memory limit")))
                        return
                    }
                    if (heartbeatChanged) {
                        MeowDefaultNetworkMonitor.refreshHeartbeat()
                    }
                    callback(Result.success(Unit))
                }

                override fun setRuntimeUiForeground(
                    foreground: Boolean,
                    callback: (Result<Unit>) -> Unit,
                ) {
                    SingboxController.setUiForeground(
                        foreground,
                        singboxEventSinkRegistration,
                    )
                    callback(Result.success(Unit))
                }

                override fun ensureNotificationPermission(
                    callback: (Result<Boolean>) -> Unit,
                ) {
                    ensureNotificationPermission(boolResult(callback))
                }

                override fun updateVpnNotificationPresentation(
                    presentation: VpnNotificationPresentationMessage,
                    callback: (Result<Unit>) -> Unit,
                ) {
                    MeowBoxService.updateNotificationPresentation(
                        notificationPresentationArguments(presentation),
                    )
                    callback(Result.success(Unit))
                }

                override fun reload(callback: (Result<Unit>) -> Unit) {
                    val serviceClass = when (SingboxController.serviceMode) {
                        "proxy" -> MeowProxyService::class.java
                        "probe" -> MeowProbeService::class.java
                        else -> MeowVpnService::class.java
                    }
                    startService(Intent(this@MainActivity, serviceClass).setAction(MeowBoxService.ACTION_RELOAD))
                    callback(Result.success(Unit))
                }

                override fun stop(reason: String, callback: (Result<Unit>) -> Unit) {
                    OfflineProbeLaunchLease.shared.invalidate()
                    dispatchStopRuntime(reason) { stopped ->
                        if (stopped) {
                            callback(Result.success(Unit))
                        } else {
                            callback(errorResult("stop_timeout", "Native service stop timed out"))
                        }
                    }
                }

                override fun selectOutbound(
                    groupTag: String,
                    outboundTag: String,
                    callback: (Result<Unit>) -> Unit,
                ) {
                    val normalizedTag = outboundTag.trim()
                    if (normalizedTag.isEmpty()) {
                        callback(errorResult("missing_outbound", "Outbound tag is empty"))
                        return
                    }
                    SingboxController.selectOutbound(groupTag.ifBlank { "select" }, normalizedTag) { selectionResult ->
                        selectionResult
                            .onSuccess { callback(Result.success(Unit)) }
                            .onFailure { callback(errorResult("select_failed", it.message)) }
                    }
                }

                override fun setUrlTestExcludedOutbounds(tags: List<String>, runtimeGeneration: Long, callback: (Result<Unit>) -> Unit) {
                    SingboxController.setUrlTestExcludedOutbounds(tags, runtimeGeneration) { result ->
                        result.onSuccess { callback(Result.success(Unit)) }
                            .onFailure { callback(errorResult("exclusions_apply_failed", it.cause?.message ?: it.message)) }
                    }
                }

                override fun urlTest(request: UrlTestRequestMessage, callback: (Result<Unit>) -> Unit) {
                    SingboxController.urlTest(
                        groupTag = request.groupTag.ifBlank { "select" },
                        targetOutboundTag = request.targetOutboundTag,
                        priorityOutboundTag = request.priorityOutboundTag,
                        excludeOutboundTag = request.excludeOutboundTag,
                        url = request.url,
                        timeoutMillis = request.timeoutMillis.toInt(),
                        concurrency = request.concurrency.toInt(),
                        deadlineMillis = request.deadlineMillis.toInt(),
                        force = request.force,
                        mode = request.mode,
                        includeOutboundTags = request.includeOutboundTags,
                        logicalSessionId = request.logicalSessionId,
                        physicalNetworkEpoch = request.physicalNetworkEpoch,
                        startupLeaseToken = request.startupLeaseToken,
                    ) { urlTestResult ->
                        urlTestResult
                            .onSuccess { callback(Result.success(Unit)) }
                            .onFailure { callback(errorResult(if (it is com.etonify.meow_client.singbox.StartupUrlTestLeaseExpiredException) "startup_lease_expired" else "urltest_failed", it.message)) }
                    }
                }

                override fun prepareStartupUrlTest(runtimeGeneration: Long, coveredTags: List<String>, callback: (Result<Map<String?, Any?>>) -> Unit) {
                    MeowBoxService.prepareStartupUrlTest(runtimeGeneration, coveredTags.toSet()) {
                        callback(Result.success(it))
                    }
                }

                override fun cancelUrlTest(
                    groupTag: String,
                    targetOutboundTag: String,
                    callback: (Result<Unit>) -> Unit,
                ) {
                    SingboxController.cancelUrlTest(
                        groupTag = groupTag.ifBlank { "select" },
                        targetOutboundTag = targetOutboundTag,
                    ) { result -> callback(result) }
                }

                override fun status(callback: (Result<Map<String?, Any?>>) -> Unit) {
                    statusTasks.execute(task = ::runtimeStatusMap, callback = callback)
                }

                override fun querySelectedOutbounds(callback: (Result<Map<String?, Any?>>) -> Unit) {
                    SingboxController.querySelectedOutbounds { result ->
                        callback(result.map { pigeonMap(it) })
                    }
                }

                override fun lookupOutboundExternalInfo(
                    outboundTag: String,
                    callback: (Result<Map<String?, Any?>>) -> Unit,
                ) {
                    val normalizedTag = outboundTag.trim()
                    if (normalizedTag.isEmpty()) {
                        callback(errorResult("lookup_outbound_external_info_failed", "Outbound tag is empty"))
                        return
                    }
                    SingboxController.lookupOutboundExternalInfo(normalizedTag) { lookupResult ->
                        lookupResult
                            .onSuccess { callback(Result.success(pigeonMap(it))) }
                            .onFailure { callback(errorResult("lookup_outbound_external_info_failed", it.message)) }
                    }
                }

                override fun getNetworkInterfaceState(
                    callback: (Result<NetworkInterfaceStateMessage>) -> Unit,
                ) {
                    val state = MeowDefaultNetworkMonitor.currentInterfaceState("host_api")
                    callback(
                        Result.success(
                            NetworkInterfaceStateMessage(
                                available = state.available,
                                interfaceName = state.interfaceName.ifBlank { null },
                                interfaceIndex = state.interfaceIndex.toLong(),
                                generation = state.generation,
                                reason = state.reason,
                                updatedAtMillis = state.updatedAtMillis,
                            ),
                        ),
                    )
                }

                override fun hasAcceptedLogExportPrivacy(callback: (Result<Boolean>) -> Unit) {
                    ioTasks.execute(task = this@MainActivity::hasAcceptedLogExportPrivacy, callback = callback)
                }

                override fun acceptLogExportPrivacy(callback: (Result<Unit>) -> Unit) {
                    ioTasks.execute(task = {
                        check(logExportPreferences().edit()
                            .putString(LOG_EXPORT_PRIVACY_REVISION_KEY, LOG_EXPORT_PRIVACY_REVISION)
                            .commit()) { "Could not save log export privacy consent." }
                    }, callback = callback)
                }

                override fun exportLogs(
                    content: String,
                    suggestedName: String,
                    callback: (Result<String?>) -> Unit,
                ) {
                    launchLogExport(
                        content,
                        suggestedName,
                        nullableStringResult(callback),
                    )
                }

                override fun canInstallApks(callback: (Result<Boolean>) -> Unit) {
                    callback(Result.success(canRequestApkInstalls()))
                }

                override fun openApkInstallSettings(callback: (Result<Boolean>) -> Unit) {
                    openApkInstallSettings(boolResult(callback))
                }

                override fun installDownloadedApk(callback: (Result<Unit>) -> Unit) {
                    runCatching { installDownloadedApk(unitResult(callback)) }
                        .onFailure {
                            callback(errorResult("install_apk_failed", it.message ?: it.toString()))
                        }
                }

                override fun inspectDownloadedApk(
                    path: String,
                    callback: (Result<ApkInspectionMessage>) -> Unit,
                ) {
                    val normalizedPath = path.trim()
                    if (normalizedPath.isEmpty()) {
                        callback(errorResult("missing_apk_path", "APK path is empty"))
                        return
                    }
                    ioExecutor.execute {
                        runCatching { apkInspectionMessage(inspectDownloadedApk(normalizedPath)) }
                            .onSuccess { inspection ->
                                mainHandler.post { callback(Result.success(inspection)) }
                            }
                            .onFailure { error ->
                                mainHandler.post {
                                    callback(errorResult("inspect_apk_failed", error.message ?: error.toString()))
                                }
                            }
                    }
                }

                override fun fetchUrlViaOutbound(
                    request: OutboundFetchRequestMessage,
                    callback: (Result<Map<String?, Any?>>) -> Unit,
                ) {
                    val outboundTag = request.outboundTag.trim()
                    val url = request.url.trim()
                    if (outboundTag.isEmpty() || url.isEmpty()) {
                        callback(errorResult("outbound_http_invalid", "Outbound tag or URL is empty"))
                        return
                    }
                    val headers = request.headers
                        .mapNotNull { header ->
                            val name = header?.name?.trim().orEmpty()
                            if (name.isEmpty()) null else name to header?.value.orEmpty()
                        }
                        .toMap()
                    val maxBytes = request.maxBytes.coerceIn(1L, 3L * 1024L * 1024L).toInt()
                    val timeoutMillis = request.timeoutMillis.coerceIn(1_000L, 60_000L).toInt()
                    SingboxController.fetchUrlViaOutbound(
                        outboundTag = outboundTag,
                        url = url,
                        headers = headers,
                        maxBytes = maxBytes,
                        timeoutMillis = timeoutMillis,
                    ) { fetchResult ->
                        fetchResult
                            .onSuccess { callback(Result.success(pigeonMap(it))) }
                            .onFailure { error ->
                                callback(errorResult("outbound_http_failed", error.message ?: error.toString()))
                            }
                    }
                }

                override fun fetchUrlOnUnderlyingNetwork(
                    request: UnderlyingNetworkFetchRequestMessage,
                    callback: (Result<UnderlyingNetworkFetchResponseMessage>) -> Unit,
                ) {
                    val url = request.url.trim()
                    if (url.isEmpty()) {
                        callback(errorResult("missing_url", "URL is empty"))
                        return
                    }
                    val headers = request.headers
                        .mapNotNull { header ->
                            val name = header?.name?.trim().orEmpty()
                            if (name.isEmpty()) null else name to header?.value.orEmpty()
                        }
                        .toMap()
                    val maxBytes = request.maxBytes.coerceIn(1L, 32L * 1024L * 1024L).toInt()
                    val timeoutMs = request.timeoutMillis.coerceIn(3_000L, 60_000L).toInt()
                    subscriptionNetworkExecutor.execute {
                        runCatching {
                            underlyingNetworkFetchResponse(
                                fetchUrlOnUnderlyingNetwork(url, headers, maxBytes, timeoutMs),
                            )
                        }.onSuccess { response ->
                            mainHandler.post { callback(Result.success(response)) }
                        }.onFailure { error ->
                            mainHandler.post {
                                callback(errorResult("underlying_http_failed", error.message ?: error.toString()))
                            }
                        }
                    }
                }

                override fun downloadUrlOnUnderlyingNetwork(
                    request: UnderlyingNetworkDownloadRequestMessage,
                    callback: (Result<UnderlyingNetworkDownloadResponseMessage>) -> Unit,
                ) {
                    val url = request.url.trim()
                    val destinationPath = request.destinationPath.trim()
                    if (url.isEmpty()) {
                        callback(errorResult("missing_url", "URL is empty"))
                        return
                    }
                    if (destinationPath.isEmpty()) {
                        callback(errorResult("missing_destination", "Destination path is empty"))
                        return
                    }
                    val headers = request.headers
                        .mapNotNull { header ->
                            val name = header?.name?.trim().orEmpty()
                            if (name.isEmpty()) null else name to header?.value.orEmpty()
                        }
                        .toMap()
                    val maxBytes = request.maxBytes.coerceIn(1L, 512L * 1024L * 1024L)
                    val responseStartTimeoutMs = request.responseStartTimeoutMillis
                        .coerceIn(1_000L, 30_000L)
                        .toInt()
                    val idleTimeoutMs = request.idleTimeoutMillis
                        .coerceIn(1_000L, 60_000L)
                        .toInt()
                    val generation = engineGeneration
                    val accepted = underlyingDownloads.submit(
                        destination = destinationPath,
                        task = { abort ->
                            underlyingNetworkDownloadResponse(
                                downloadUrlOnUnderlyingNetwork(
                                    url,
                                    headers,
                                    destinationPath,
                                    maxBytes,
                                    responseStartTimeoutMs,
                                    idleTimeoutMs,
                                    abort,
                                ),
                            )
                        },
                        cleanupCancelledResult = { response ->
                            if (response.statusCode in 200L..299L) {
                                val target = requirePrivateDownloadTarget(destinationPath)
                                check(!target.exists() || target.delete()) { "Could not remove cancelled download" }
                            }
                        },
                    ) { result ->
                        if (generation == engineGeneration) {
                            result.onSuccess { callback(Result.success(it)) }
                                .onFailure { error ->
                                    callback(errorResult("underlying_download_failed", error.message ?: error.toString()))
                                }
                        }
                    }
                    if (!accepted) {
                        callback(errorResult("download_in_progress", "The destination already has an active download"))
                    }
                }

                override fun cancelUnderlyingNetworkDownload(destinationPath: String) {
                    underlyingDownloads.cancel(destinationPath.trim())
                }

                override fun resolveHostOnUnderlyingNetwork(
                    host: String,
                    callback: (Result<List<String?>>) -> Unit,
                ) {
                    val normalizedHost = host.trim()
                    if (normalizedHost.isEmpty()) {
                        callback(errorResult("missing_host", "Host is empty"))
                        return
                    }
                    endpointDnsExecutor.execute {
                        runCatching { resolveHostOnUnderlyingNetwork(normalizedHost) }
                            .onSuccess { addresses ->
                                mainHandler.post { callback(Result.success(addresses)) }
                            }
                            .onFailure { error ->
                                mainHandler.post {
                                    callback(
                                        errorResult(
                                            "underlying_dns_failed",
                                            error.message ?: error.toString(),
                                        ),
                                    )
                                }
                            }
                    }
                }

                override fun getAndroidId(callback: (Result<String>) -> Unit) {
                    callback(
                        Result.success(
                            Settings.Secure.getString(contentResolver, Settings.Secure.ANDROID_ID) ?: "",
                        ),
                    )
                }

                override fun getSubscriptionRequestDeviceInfo(callback: (Result<Map<String?, Any?>>) -> Unit) {
                    val locale = resources.configuration.locales?.get(0)?.language
                        ?: java.util.Locale.getDefault().language
                    callback(
                        Result.success(
                            mapOf(
                                "locale" to locale,
                                "os" to "Android",
                                "osVersion" to Build.VERSION.RELEASE,
                                "model" to Build.MODEL,
                                "androidId" to (Settings.Secure.getString(
                                    contentResolver,
                                    Settings.Secure.ANDROID_ID,
                                ) ?: ""),
                            ),
                        ),
                    )
                }

                override fun getPlatformDeviceInfo(callback: (Result<Map<String?, Any?>>) -> Unit) {
                    callback(
                        Result.success(
                            mapOf(
                                "manufacturer" to Build.MANUFACTURER,
                                "brand" to Build.BRAND,
                                "model" to Build.MODEL,
                                "sdkInt" to Build.VERSION.SDK_INT,
                                "release" to Build.VERSION.RELEASE,
                                "abi" to Build.SUPPORTED_ABIS.firstOrNull().orEmpty(),
                                "supportedAbis" to Build.SUPPORTED_ABIS.toList(),
                            ),
                        ),
                    )
                }

                override fun getAppVersionInfo(callback: (Result<Map<String?, Any?>>) -> Unit) {
                    callback(Result.success(pigeonMap(getAppVersionInfo())))
                }

                override fun getCoreVersion(callback: (Result<String>) -> Unit) {
                    callback(Result.success(Libbox.version()))
                }

                override fun getCoreCapabilities(callback: (Result<String>) -> Unit) {
                    startupTasks.execute({ getEtonifyCoreCapabilities() }, callback)
                }

                override fun checkConfig(config: String, callback: (Result<Unit>) -> Unit) {
                    ioExecutor.execute {
                        runCatching { Libbox.checkConfig(NetworkServerProfile.coreConfig(config)) }
                            .onSuccess {
                                mainHandler.post { callback(Result.success(Unit)) }
                            }
                            .onFailure { error ->
                                mainHandler.post {
                                    callback(errorResult("config_check_failed", error.message ?: error.toString()))
                                }
                            }
                    }
                }

                override fun getPerformanceSnapshot(callback: (Result<Map<String?, Any?>>) -> Unit) {
                    callback(Result.success(pigeonMap(buildPerformanceSnapshot())))
                }

                override fun startRuntimeMeasurement(
                    durationSeconds: Long,
                    callback: (Result<Unit>) -> Unit,
                ) {
                    RuntimeMeasurement.start(applicationContext, durationSeconds)
                    callback(Result.success(Unit))
                }

                override fun stopRuntimeMeasurement(callback: (Result<Unit>) -> Unit) {
                    RuntimeMeasurement.stop()
                    callback(Result.success(Unit))
                }

                override fun getRuntimeMeasurement(
                    callback: (Result<Map<String?, Any?>>) -> Unit,
                ) {
                    callback(Result.success(pigeonMap(RuntimeMeasurement.snapshot())))
                }

                override fun getRuntimeMeasurementReport(callback: (Result<String>) -> Unit) {
                    callback(Result.success(RuntimeMeasurement.report()))
                }

                override fun getHappCrypt5Support(callback: (Result<Map<String?, Any?>>) -> Unit) {
                    callback(Result.success(pigeonMap(getHappCrypt5Support())))
                }

                override fun getInstalledApps(callback: (Result<List<InstalledAppMessage?>>) -> Unit) {
                    Thread {
                        runCatching { installedAppMessages() }
                            .onSuccess { apps ->
                                mainHandler.post {
                                    callback(Result.success(apps))
                                }
                            }
                            .onFailure { error ->
                                mainHandler.post {
                                    callback(errorResult("get_installed_apps_failed", error.message ?: error.toString()))
                                }
                            }
                    }.start()
                }

                override fun getInstalledAppIcon(
                    packageName: String,
                    sizePx: Long,
                    callback: (Result<ByteArray?>) -> Unit,
                ) {
                    appIconExecutor.execute {
                        val iconBytes = getInstalledAppIcon(packageName, sizePx.toInt())
                        mainHandler.post { callback(Result.success(iconBytes)) }
                    }
                }

                override fun setQuickSettingsTileLabel(label: String, callback: (Result<Unit>) -> Unit) {
                    writeQuickSettingsTileLabel(label)
                    callback(Result.success(Unit))
                }
            },
        )
    }

    override fun onStart() {
        super.onStart()
        UpdateRecentsReceiver.noteOpenedTask(taskId)
        SubscriptionRefreshJobs.setForeground(applicationContext, true)
    }

    override fun onResume() {
        super.onResume()
        apkInstallRequest.resume()
    }

    override fun onPause() {
        apkInstallRequest.pause()?.error(
            "install_apk_failed",
            "Keep Etonify open and try installing the update again.",
            null,
        )
        super.onPause()
    }

    override fun onStop() {
        SubscriptionRefreshJobs.setForeground(applicationContext, false)
        speedTestChannel?.interrupt()
        super.onStop()
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        OfflineProbeLaunchLease.shared.invalidateIfCurrent(probeStartLease)
        probeStartLease = null
        engineGeneration++
        val messenger = flutterEngine.dartExecutor.binaryMessenger
        startupTasks?.close()
        val startup = StartupTaskRunner { command -> mainHandler.post(command) }
        startupTasks = startup
        setupSingboxHostApi(messenger, startup)
        speedTestChannel?.close()
        speedTestChannel = SpeedTestChannel(messenger)
        subscriptionRefreshChannel = SubscriptionRefreshJobs.register(applicationContext, messenger)
        NetworkServerHostApi.setUp(messenger, NetworkServerChannel)
        MethodChannel(messenger, UpdateDownloadService.CHANNEL).setMethodCallHandler { call, result ->
            try {
                when (call.method) {
                    "start" -> UpdateDownloadService.begin(applicationContext)
                    "stop" -> UpdateDownloadService.end()
                    else -> return@setMethodCallHandler result.notImplemented()
                }
                result.success(null)
            } catch (error: RuntimeException) {
                result.error("download_service", error.javaClass.simpleName, null)
            }
        }

        MethodChannel(
            messenger,
            batteryOptimizationMethodChannelName,
        ).setMethodCallHandler { call, result ->
            when (call.method) {
                "getStatus" -> result.success(BatteryOptimizationSettings.getStatus(this))
                "openSettings" -> result.success(BatteryOptimizationSettings.openSettings(this))
                else -> result.notImplemented()
            }
        }

        MethodChannel(
            messenger,
            quickSettingsMethodChannelName,
        ).setMethodCallHandler { call, result ->
            if (call.method != "requestAddTile") {
                result.notImplemented()
            } else if (Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU) {
                result.success("manual")
            } else {
                val statusBarManager = getSystemService(StatusBarManager::class.java)
                if (statusBarManager == null) {
                    result.success("unavailable")
                } else {
                    try {
                        statusBarManager.requestAddTileService(
                            ComponentName(this, MeowQuickSettingsTileService::class.java),
                            "Etonify",
                            Icon.createWithResource(this, R.drawable.ic_meow_status),
                            mainExecutor,
                        ) { status ->
                            result.success(
                                when (status) {
                                    StatusBarManager.TILE_ADD_REQUEST_RESULT_TILE_ADDED -> "added"
                                    StatusBarManager.TILE_ADD_REQUEST_RESULT_TILE_ALREADY_ADDED -> "already_added"
                                    StatusBarManager.TILE_ADD_REQUEST_RESULT_TILE_NOT_ADDED -> "not_added"
                                    else -> "unavailable"
                                },
                            )
                        }
                    } catch (error: Exception) {
                        Log.w(TAG, "quick settings tile request failed", error)
                        result.success("unavailable")
                    }
                }
            }
        }

        MethodChannel(
            messenger,
            secureStorageMethodChannelName,
        ).setMethodCallHandler { call, result ->
            when (call.method) {
                "getOrCreateHiveDataKey" -> {
                    val appContext = applicationContext
                    startup.execute({ SecureHiveKeyProvider.getOrCreateDataKey(appContext) }) { key ->
                        key.onSuccess(result::success).onFailure { error ->
                            result.error("secure_storage_key_failed", error.message ?: error.toString(), null)
                        }
                    }
                }
                else -> result.notImplemented()
            }
        }

        EventChannel(
            messenger,
            eventChannelName,
        ).setStreamHandler(
            object : EventChannel.StreamHandler {
                override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
                    if (events == null) {
                        return
                    }
                    singboxEventSinkRegistration = SingboxController.registerEventSink(events)
                }

                override fun onCancel(arguments: Any?) {
                    clearSingboxEventSink()
                }
            },
        )

        EventChannel(
            messenger,
            deepLinkEventChannelName,
        ).setStreamHandler(
            object : EventChannel.StreamHandler {
                override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
                    deepLinkEventSink = events
                    pendingDeepLinkPayload?.let { payload ->
                        events?.success(payload)
                        pendingDeepLinkPayload = null
                    }
                }

                override fun onCancel(arguments: Any?) {
                    deepLinkEventSink = null
                }
            },
        )

        MethodChannel(
            messenger,
            deepLinkMethodChannelName,
        ).setMethodCallHandler { call, result ->
            when (call.method) {
                "getInitialImportRequest" -> {
                    val payload = pendingDeepLinkPayload ?: buildImportDeepLinkPayload(intent?.data)
                    pendingDeepLinkPayload = null
                    if (payload != null) {
                        intent?.data = null
                        setIntent(Intent(Intent.ACTION_MAIN).setClass(this@MainActivity, MainActivity::class.java))
                    }
                    result.success(payload)
                }
                else -> result.notImplemented()
            }
        }

    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        OfflineProbeLaunchLease.shared.invalidateIfCurrent(probeStartLease)
        probeStartLease = null
        cancelActivityFileOperations()
        underlyingDownloads.cancelAll()
        engineGeneration++
        val messenger = flutterEngine.dartExecutor.binaryMessenger
        subscriptionRefreshChannel?.let(SubscriptionRefreshJobs::unregister)
        speedTestChannel?.close()
        speedTestChannel = null
        subscriptionRefreshChannel = null
        UpdateDownloadService.end()
        listOf(
            UpdateDownloadService.CHANNEL,
            batteryOptimizationMethodChannelName,
            quickSettingsMethodChannelName,
            secureStorageMethodChannelName,
            deepLinkMethodChannelName,
        ).forEach { MethodChannel(messenger, it).setMethodCallHandler(null) }
        EventChannel(messenger, eventChannelName).setStreamHandler(null)
        EventChannel(messenger, deepLinkEventChannelName).setStreamHandler(null)
        clearSingboxEventSink()
        deepLinkEventSink = null
        startupTasks?.close()
        startupTasks = null
        SingboxHostApi.setUp(messenger, null)
        NetworkServerHostApi.setUp(messenger, null)
        super.cleanUpFlutterEngine(flutterEngine)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        dispatchImportDeepLink(intent)
    }

    private fun clearSingboxEventSink() {
        val registration = singboxEventSinkRegistration
        singboxEventSinkRegistration = 0L
        if (registration != 0L) {
            SingboxController.clearEventSink(registration)
        }
    }

    override fun onDestroy() {
        OfflineProbeLaunchLease.shared.invalidateIfCurrent(probeStartLease)
        probeStartLease = null
        cancelActivityFileOperations()
        underlyingDownloads.cancelAll()
        engineGeneration++
        downloadAbortExecutor.shutdown()
        startupTasks?.close()
        startupTasks = null
        clearSingboxEventSink()
        deepLinkEventSink = null
        pendingDeepLinkPayload = null
        mainHandler.removeCallbacksAndMessages(null)
        ioExecutor.shutdownNow()
        statusExecutor.shutdown()
        subscriptionNetworkExecutor.shutdownNow()
        endpointDnsExecutor.shutdownNow()
        appIconExecutor.shutdownNow()
        super.onDestroy()
    }

    private fun cancelActivityFileOperations() {
        val install = apkInstallRequest.cancel()
        val export = pendingExportResult
        pendingExportResult = null
        pendingExportContent = null
        install?.error("install_apk_failed", "The update screen has closed.", null)
        export?.error("export_logs_failed", "The log export screen has closed.", null)
        vpnPermissionRequest.cancelCaller()?.error("vpn_permission_cancelled", "The runtime screen has closed.", null)
        notificationPermissionRequest.cancelCaller()?.error("notification_permission_cancelled", "The runtime screen has closed.", null)
        installSettingsRequest.cancelCaller()?.error("install_settings_cancelled", "The update screen has closed.", null)
        val configDispatches = pendingConfigDispatches.toList()
        pendingConfigDispatches.clear()
        configDispatches.forEach { it.error("runtime_dispatch_cancelled", "The runtime screen has closed.", null) }
    }
}
