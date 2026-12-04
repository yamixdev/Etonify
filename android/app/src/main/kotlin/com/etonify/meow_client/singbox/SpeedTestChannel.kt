package com.etonify.meow_client.singbox

import android.os.Handler
import android.os.Looper
import com.etonify.meow_client.MeowApplication
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.EventChannel
import io.nekohasekai.libbox.Libbox
import io.nekohasekai.libbox.NetworkQualityProgress
import io.nekohasekai.libbox.NetworkQualityResult
import io.nekohasekai.libbox.NetworkQualityTestHandler
import io.nekohasekai.libbox.NetworkQualityTestSession
import java.util.concurrent.LinkedBlockingQueue
import java.util.concurrent.ThreadPoolExecutor
import java.util.concurrent.TimeUnit

internal class SpeedTestChannel(messenger: BinaryMessenger) : EventChannel.StreamHandler {
    private val channel = EventChannel(messenger, "meow_client/speed_test")
    private val main = Handler(Looper.getMainLooper())
    private val worker = ThreadPoolExecutor(0, 1, 5, TimeUnit.SECONDS, LinkedBlockingQueue())

    @Volatile private var active: Run? = null

    init {
        channel.setStreamHandler(this)
    }

    override fun onListen(arguments: Any?, events: EventChannel.EventSink) {
        onCancel(null)
        val run = Run(
            events,
            SingboxController.activeRuntimeGeneration,
            SingboxController.currentNetworkGeneration,
        )
        active = run
        worker.execute {
            if (active !== run) return@execute
            runCatching {
                check(isRuntimeCurrent(run))
                MeowApplication.ensureLibboxSetup()
                check(active === run && isRuntimeCurrent(run))
                // Use the live selector so provider routing and chains apply to the test.
                val client = Libbox.newStandaloneCommandClient()
                try {
                    run.session = client.startNetworkQualityTest(
                        Libbox.NetworkQualityDefaultConfigURL, "select", true,
                        Libbox.NetworkQualityDefaultMaxRuntimeSeconds, false, run,
                    )
                } catch (error: Exception) {
                    runCatching { client.disconnect() }
                    throw error
                }
            }.onFailure { run.onError(null) }
        }
    }

    override fun onCancel(arguments: Any?) {
        val run = active ?: return
        active = null
        worker.execute { runCatching { run.session?.close() } }
    }

    fun close() {
        channel.setStreamHandler(null)
        onCancel(null)
        worker.shutdown()
    }

    fun interrupt() {
        val run = active ?: return
        finish(run, "speed_test_cancelled")
    }

    private fun isRuntimeCurrent(run: Run): Boolean =
        run.generation > 0 && SingboxController.running &&
            run.generation == SingboxController.activeRuntimeGeneration &&
            run.networkGeneration == SingboxController.currentNetworkGeneration

    private fun finish(run: Run, error: String? = null) {
        if (error != null) run.events.error(error, null, null)
        run.events.endOfStream()
        onCancel(null)
    }

    private inner class Run(
        val events: EventChannel.EventSink,
        val generation: Long,
        val networkGeneration: Long,
    ) : NetworkQualityTestHandler {
        // Owned by the same worker that starts and cancels the RPC.
        var session: NetworkQualityTestSession? = null

        override fun onProgress(progress: NetworkQualityProgress?) {
            if (progress == null) return
            publish(
                mapOf(
                    "phase" to progress.phase,
                    "download" to progress.downloadCapacity,
                    "upload" to progress.uploadCapacity,
                    // Idle progress initially has no sample. From download onward,
                    // a measured latency rounded to zero is a valid result.
                    "ping" to progress.idleLatencyMs.takeIf {
                        it > 0 || progress.phase != Libbox.NetworkQualityPhaseIdle
                    },
                ),
            )
        }

        override fun onResult(result: NetworkQualityResult?) {
            if (result == null) {
                onError(null)
                return
            }
            publish(
                mapOf(
                    "phase" to Libbox.NetworkQualityPhaseDone,
                    "download" to result.downloadCapacity,
                    "upload" to result.uploadCapacity,
                    "ping" to result.idleLatencyMs,
                    "downloadRpm" to result.downloadRPM,
                    "uploadRpm" to result.uploadRPM,
                ),
                terminal = true,
            )
        }

        override fun onError(message: String?) = publish(null, terminal = true)

        private fun publish(event: Map<String, Number?>?, terminal: Boolean = false) {
            main.post {
                if (active !== this) return@post
                when {
                    !isRuntimeCurrent(this) -> finish(this, "speed_test_cancelled")
                    event == null -> finish(this, "speed_test_failed")
                    else -> {
                        events.success(event)
                        if (terminal) finish(this)
                    }
                }
            }
        }
    }
}
