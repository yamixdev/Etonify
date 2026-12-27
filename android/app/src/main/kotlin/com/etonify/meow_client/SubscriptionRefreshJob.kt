package com.etonify.meow_client

import android.app.job.JobInfo
import android.app.job.JobParameters
import android.app.job.JobScheduler
import android.app.job.JobService
import android.content.ComponentName
import android.content.Context
import android.net.ConnectivityManager
import android.os.Handler
import android.os.Looper
import android.os.PersistableBundle
import android.util.AtomicFile
import android.util.Base64
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import org.json.JSONArray
import org.json.JSONObject
import java.io.File
import java.io.FileNotFoundException
import java.io.IOException
import java.net.HttpURLConnection
import java.net.SocketTimeoutException
import java.net.URL
import java.net.UnknownHostException
import java.security.MessageDigest
import java.util.concurrent.Executors
import java.util.concurrent.atomic.AtomicBoolean
import javax.crypto.Cipher
import javax.crypto.spec.GCMParameterSpec
import javax.crypto.spec.SecretKeySpec
import javax.net.ssl.SSLException

/** Download-only background work. Never opens Hive or starts/reloads the VPN.
 * The foreground client validates staged content before committing a profile.
 */
object SubscriptionRefreshJobs {
    private const val JOB_ID = 0x455452
    private const val EXTRA_DUE_AT = "subscriptionDueAt"
    private const val EXTRA_ELIGIBLE_AT = "subscriptionEligibleAt"
    private const val MAX_BODY = SubscriptionRefreshResultFormat.MAX_BODY
    @Volatile private var foreground = false
    private val io = Executors.newSingleThreadExecutor()
    @Volatile private var channel: MethodChannel? = null
    private fun root(context: Context) = File(context.noBackupFilesDir, "subscription_refresh").apply { mkdirs() }
    private fun key(context: Context) = SecretKeySpec(
        Base64.decode(SecureHiveKeyProvider.getOrCreateDataKey(context), Base64.NO_WRAP), "AES")
    private fun file(context: Context, name: String) = File(root(context), name)
    private val subscriptionResponseHeaders = setOf(
        "profile-title",
        "content-disposition",
        "subscription-userinfo",
        "happ-crypto-link",
        "support-url",
        "profile-web-page-url",
        "new-url",
        "profile-update-interval",
        "per-app-proxy-mode",
        "per-app-proxy-list",
    )
    private fun resultName(id: String) = MessageDigest.getInstance("SHA-256")
        .digest(id.toByteArray(Charsets.UTF_8))
        .joinToString("") { "%02x".format(it) } + ".result"

    // All control-plane operations are short and serialized with result commits.
    @Synchronized private fun read(context: Context, name: String): JSONObject? {
        val target = file(context, name)
        if (!target.exists()) return null
        val bytes = AtomicFile(target).readFully()
        val cipher = Cipher.getInstance("AES/GCM/NoPadding")
        cipher.init(Cipher.DECRYPT_MODE, key(context), GCMParameterSpec(128, bytes.copyOfRange(0, 12)))
        return JSONObject(String(cipher.doFinal(bytes.copyOfRange(12, bytes.size)), Charsets.UTF_8))
    }

    @Synchronized private fun write(context: Context, name: String, value: JSONObject) {
        val cipher = Cipher.getInstance("AES/GCM/NoPadding")
        cipher.init(Cipher.ENCRYPT_MODE, key(context))
        val bytes = cipher.iv + cipher.doFinal(value.toString().toByteArray(Charsets.UTF_8))
        val target = AtomicFile(file(context, name))
        val output = target.startWrite()
        try { output.write(bytes); target.finishWrite(output) }
        catch (e: Exception) { target.failWrite(output); throw e }
    }

    @Synchronized private fun readResult(
        context: Context,
        name: String,
        includeBody: Boolean = false,
    ): SubscriptionRefreshResultFormat.Result? {
        val target = file(context, name)
        val input = try {
            AtomicFile(target).openRead()
        } catch (error: FileNotFoundException) {
            if (!target.exists()) return null
            throw error
        }
        return input.use {
            SubscriptionRefreshResultFormat.read(it, key(context), includeBody)
        }
    }

    @Synchronized private fun readStagedBody(context: Context, name: String): SubscriptionRefreshResultFormat.Result? =
        try {
            readResult(context, name, includeBody = true)
        } catch (_: SubscriptionRefreshResultFormat.CorruptPayload) {
            // Still under the same lock as replacement and acknowledgement: a
            // newer valid result cannot be deleted between read and discard.
            AtomicFile(file(context, name)).delete()
            android.util.Log.w("SubscriptionRefresh", "Discarding unreadable staged body for a fresh download")
            requestSchedule(context)
            null
        }

    private fun writeResult(context: Context, name: String, data: SubscriptionRefreshResultFormat.Encoded) {
        val target = AtomicFile(file(context, name))
        val output = target.startWrite()
        try {
            data.write(output, key(context))
            target.finishWrite(output)
        } catch (e: Exception) {
            target.failWrite(output)
            throw e
        }
    }

    private fun previousAttempt(context: Context, id: String, name: String = resultName(id)): JSONObject? =
        runCatching { readResult(context, name)?.metadataFor(id) }
            .onFailure { android.util.Log.w("SubscriptionRefresh", "Unreadable staged metadata", it) }
            .getOrNull()

    private fun plans(context: Context): List<JSONObject> {
        val array = read(context, "plan")?.optJSONArray("profiles") ?: JSONArray()
        return (0 until array.length()).map { array.getJSONObject(it) }
    }

    @Synchronized private fun configure(context: Context, value: JSONObject) {
        val saved = runCatching { read(context, "plan") }.getOrNull()
        SubscriptionRefreshSchedule.inheritQuotaDelays(
            saved?.optJSONArray("profiles"), value.getJSONArray("profiles"), System.currentTimeMillis(),
        )
        if (saved?.toString() == value.toString()) {
            scheduleNext(context)
            return
        }
        write(context, "plan", value)
        val profiles = plans(context)
        val keep = profiles.map { resultName(it.getString("id")) }.toSet()
        root(context).listFiles()?.filter { it.name.endsWith(".result") && it.name !in keep }
            ?.forEach { AtomicFile(it).delete() }
        scheduleNext(context, profiles)
    }

    fun setForeground(context: Context, visible: Boolean) {
        if (foreground == visible) return
        foreground = visible
        if (!visible) requestSchedule(context)
    }

    fun requestSchedule(context: Context, afterRun: Boolean = false) {
        io.execute {
            runCatching { scheduleNext(context, afterRun = afterRun) }
                .onFailure { android.util.Log.w("SubscriptionRefresh", "Scheduling failed", it) }
        }
    }

    @Synchronized private fun scheduleNext(
        context: Context,
        profiles: List<JSONObject> = plans(context),
        afterRun: Boolean = false,
    ) {
        val scheduler = context.getSystemService(JobScheduler::class.java)
        val dueAt = profiles.minOfOrNull { profile ->
            SubscriptionRefreshSchedule.nextDueAt(profile, previousAttempt(context, profile.getString("id")))
        }
        if (dueAt == null) {
            scheduler.cancel(JOB_ID)
            return
        }
        val now = System.currentTimeMillis()
        val eligibleAt = SubscriptionRefreshSchedule.eligibleAt(dueAt, now, afterRun)
        val pending = scheduler.getPendingJob(JOB_ID)
        val pendingAt = pending?.extras?.getLong(EXTRA_ELIGIBLE_AT, -1) ?: -1
        if (pending?.extras?.getLong(EXTRA_DUE_AT, -1) == dueAt &&
            pendingAt <= eligibleAt && (!afterRun || pendingAt > now)) return

        val job = JobInfo.Builder(JOB_ID, ComponentName(context, SubscriptionRefreshJob::class.java))
            .setMinimumLatency(eligibleAt - now)
            .setRequiredNetworkType(JobInfo.NETWORK_TYPE_ANY)
            .setPersisted(true)
            .setExtras(PersistableBundle().apply {
                putLong(EXTRA_DUE_AT, dueAt)
                putLong(EXTRA_ELIGIBLE_AT, eligibleAt)
            })
            .build()
        check(scheduler.schedule(job) == JobScheduler.RESULT_SUCCESS) { "Background scheduling failed" }
    }

    fun register(context: Context, messenger: BinaryMessenger): MethodChannel {
        val registered = MethodChannel(messenger, "meow_client/subscription_refresh")
        channel = registered
        registered.setMethodCallHandler { call, result ->
            io.execute {
                runCatching {
                    when (call.method) {
                        "configure" -> { configure(context, JSONObject(call.arguments as String)); null }
                        "pending" -> JSONArray(plans(context).mapNotNull { p ->
                            previousAttempt(context, p.getString("id"))
                                ?.takeUnless { it.optBoolean("acknowledged") }
                                ?.let { r -> JSONObject().put("id", r.getString("id")).put("token", r.getString("token")) }
                        }).toString()
                        "read" -> readStagedBody(context, resultName(call.arguments as String))
                            ?.takeUnless { it.metadata.optBoolean("acknowledged") }
                            ?.let { listOf(it.metadata.toString(), it.body) }
                        "ack" -> {
                            val args = JSONObject(call.arguments as String)
                            synchronized(this) {
                                val name = resultName(args.getString("id"))
                                val pending = readResult(context, name)?.metadata
                                if (pending != null && pending.optString("token") == args.getString("token")) {
                                    if (!args.has("time")) {
                                        AtomicFile(file(context, name)).delete()
                                    } else if (pending.optLong("time") == args.getLong("time") &&
                                        !pending.optBoolean("acknowledged")
                                    ) {
                                        // Keep the cadence until Flutter publishes the updated plan.
                                        pending.remove("pendingSuccess")
                                        pending.remove("headers")
                                        pending.put("acknowledged", true)
                                        writeResult(context, name, SubscriptionRefreshResultFormat.encode(pending, null))
                                    }
                                }
                            }
                            null
                        }
                        else -> throw IllegalArgumentException("Unknown refresh operation")
                    }
                }.onSuccess { value -> Handler(Looper.getMainLooper()).post { result.success(value) } }
                 .onFailure { Handler(Looper.getMainLooper()).post {
                     result.error("subscription_background_failed", "Background update storage or scheduling failed", null)
                 } }
            }
        }
        return registered
    }

    fun unregister(registered: MethodChannel) {
        registered.setMethodCallHandler(null)
        if (channel === registered) channel = null
    }

    fun run(context: Context, cancelled: AtomicBoolean, setConnection: (HttpURLConnection?) -> Unit) {
        val deadline = android.os.SystemClock.elapsedRealtime() + 120_000L
        for (profile in plans(context).sortedBy { it.optLong("dueAt") }) {
            if (foreground || cancelled.get() || android.os.SystemClock.elapsedRealtime() >= deadline) return
            val id = profile.getString("id")
            val token = profile.getString("token")
            if (System.currentTimeMillis() < profile.getLong("dueAt")) continue
            val name = resultName(id)
            val previous = previousAttempt(context, id, name)
            if (SubscriptionRefreshSchedule.nextDueAt(profile, previous) > System.currentTimeMillis()) continue
            val result = JSONObject().put("id", id).put("token", token)
                .put("time", System.currentTimeMillis())
            var body: ByteArray? = null
            try {
                val cm = context.getSystemService(ConnectivityManager::class.java)
                if (cm.activeNetwork == null) {
                    result.put("failure", "offline")
                } else {
                    body = fetch(profile, result, cancelled, deadline, setConnection)
                }
            } catch (e: Exception) {
                if (cancelled.get() || foreground) return
                result.put("failure", when (e) {
                    is SocketTimeoutException -> "timeout"
                    is UnknownHostException -> "dns"
                    is SSLException -> "tls"
                    is IllegalArgumentException -> "unsafeRedirect"
                    else -> "connection"
                })
            } finally { setConnection(null) }
            if (body == null && !result.has("failure")) return
            synchronized(this) {
                // Keep a response that has already finished downloading when
                // the app opens. The foreground can consume it by revision.
                if (cancelled.get() || (foreground && body == null)) return
                val currentPlan = read(context, "plan") ?: return@synchronized
                val profiles = currentPlan.getJSONArray("profiles")
                val currentProfile = (0 until profiles.length()).asSequence().map { profiles.getJSONObject(it) }
                    .firstOrNull { it.optString("id") == id && it.optString("token") == token }
                if (currentProfile != null) {
                    if (result.has("failure")) {
                        // The old result may have been acknowledged during the download.
                        val current = previousAttempt(context, id, name)
                        val failures = if (current != null && current.optString("token") == token)
                            current.optInt("failures", 0) else 0
                        result.put("failures", (failures + 1).coerceAtMost(4))
                        SubscriptionRefreshSchedule.retainPendingSuccess(result, current)
                        if (result.has("pendingSuccess")) {
                            body = try {
                                readStagedBody(context, name)?.body
                            } catch (_: Exception) {
                                // Storage is temporarily unavailable. Preserve the staged
                                // success for retry without abandoning subsequent sources.
                                return@synchronized
                            }
                            if (body == null) result.remove("pendingSuccess")
                        }
                    }
                    val encoded = SubscriptionRefreshResultFormat.encode(result, body)
                    val used = root(context).listFiles()?.sumOf { it.length() } ?: 0L
                    SubscriptionRefreshSchedule.stageWithinQuota(
                        currentProfile, used, file(context, name).length(), encoded.size,
                        System.currentTimeMillis(), savePlan = {
                            try { write(context, "plan", currentPlan) }
                            catch (error: IOException) {
                                android.util.Log.w("SubscriptionRefresh", "Could not persist quota deferral", error)
                            }
                        },
                    ) {
                        writeResult(context, name, encoded)
                        Handler(Looper.getMainLooper()).post {
                            channel?.invokeMethod("downloadReady", null)
                        }
                    }
                }
            }
        }
    }

    private fun fetch(profile: JSONObject, result: JSONObject, cancelled: AtomicBoolean,
        deadline: Long, setConnection: (HttpURLConnection?) -> Unit): ByteArray? {
        var url = URL(profile.getString("url"))
        var headers = profile.getJSONObject("headers")
        for (redirect in 0..5) {
            require(url.protocol == "https") { "HTTPS required" }
            val connection = url.openConnection() as HttpURLConnection
            setConnection(connection)
            try {
                connection.instanceFollowRedirects = false
                connection.connectTimeout = 15_000
                connection.readTimeout = 15_000
                connection.useCaches = false
                headers.keys().forEach { name ->
                    val value = headers.getString(name)
                    require(!name.contains('\r') && !name.contains('\n') && !value.contains('\r') && !value.contains('\n'))
                    connection.setRequestProperty(name, value)
                }
                val status = connection.responseCode
                if (status in listOf(301, 302, 303, 307, 308)) {
                    require(redirect < 5)
                    val next = URL(url, connection.getHeaderField("Location") ?: throw IllegalArgumentException("Missing redirect"))
                    if (next.host != url.host || next.port != url.port || next.protocol != url.protocol) {
                        headers = JSONObject().apply {
                            if (headers.has("User-Agent")) put("User-Agent", headers.getString("User-Agent"))
                        }
                    }
                    url = next
                    continue
                }
                if (status != 200) { result.put("failure", "httpStatus").put("httpStatus", status); return null }
                if (connection.contentLengthLong > MAX_BODY) { result.put("failure", "responseTooLarge"); return null }
                val bytes = java.io.ByteArrayOutputStream()
                connection.inputStream.use { stream ->
                    val buffer = ByteArray(8192)
                    while (true) {
                        if (cancelled.get() || foreground) return null
                        if (android.os.SystemClock.elapsedRealtime() >= deadline) throw SocketTimeoutException()
                        val count = stream.read(buffer)
                        if (count < 0) break
                        if (bytes.size() + count > MAX_BODY) { result.put("failure", "responseTooLarge"); return null }
                        bytes.write(buffer, 0, count)
                    }
                }
                val responseHeaders = JSONObject()
                connection.headerFields.forEach { (name, values) ->
                    val normalized = name?.lowercase()
                    if (normalized != null && normalized in subscriptionResponseHeaders) {
                        responseHeaders.put(normalized, values.joinToString(", "))
                    }
                }
                result.put("headers", responseHeaders)
                return bytes.toByteArray()
            } finally { connection.disconnect(); setConnection(null) }
        }
        throw IllegalArgumentException("Too many redirects")
    }
}

class SubscriptionRefreshJob : JobService() {
    private class Run {
        val cancelled = AtomicBoolean(false)
        @Volatile var connection: HttpURLConnection? = null
    }

    private var active: Run? = null

    override fun onStartJob(params: JobParameters): Boolean {
        val run = Run()
        active = run
        Thread({
            try {
                SubscriptionRefreshJobs.run(applicationContext, run.cancelled) { connection ->
                    run.connection = connection
                    if (run.cancelled.get()) connection?.disconnect()
                }
            }
            catch (error: Exception) { android.util.Log.w("SubscriptionRefresh", "Background update could not finish", error) }
            finally {
                Handler(Looper.getMainLooper()).post {
                    if (active === run && !run.cancelled.get()) {
                        active = null
                        jobFinished(params, false)
                        SubscriptionRefreshJobs.requestSchedule(applicationContext, afterRun = true)
                    }
                }
            }
        }, "subscription-refresh").start()
        return true
    }
    override fun onStopJob(params: JobParameters): Boolean {
        val run = active ?: return false
        active = null
        run.cancelled.set(true)
        run.connection?.disconnect()
        return true
    }
}
