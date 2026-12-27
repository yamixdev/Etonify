package com.etonify.meow_client.singbox

import com.etonify.meow_client.prepareAndDispatch
import org.junit.Assert.*
import org.junit.Test
import java.util.ArrayDeque
import java.util.concurrent.Executor
import java.util.concurrent.RejectedExecutionException

class OfflineProbeStartTest {
    private class Lane : Executor {
        private val queued = ArrayDeque<Runnable>()
        override fun execute(command: Runnable) { queued.add(command) }
        fun runNext() { queued.removeFirst().run() }
    }

    private class Fixture {
        val worker = Lane()
        val delivery = Lane()
        val events = mutableListOf<String>()
        val replies = mutableListOf<Result<Unit>>()
        var busy = false
        var current = true
        var validation: (String) -> Unit = {}
        var beforeCommit: () -> Unit = {}
        var launch: () -> Unit = {}
        private val probe = OfflineProbeStart({ current }, { busy })
        private val tasks = CallbackTaskExecutor(worker, delivery)

        fun start(config: String = """{"inbounds":[]}""") {
            tasks.prepareAndDispatch(
                prepare = {
                    probe.prepare(
                        config = config,
                        validate = { events += "validate"; validation(it) },
                        writeConfig = {
                            assertEquals(config, it)
                            events += "write"
                            beforeCommit()
                            probe.requireAvailableForCommit()
                        },
                    )
                },
                onPrepareFailure = { replies += Result.failure(it) },
                onDispatchFailure = { replies += Result.failure(it) },
                dispatch = {
                    probe.launch { events += "launch"; launch() }
                    replies += Result.success(Unit)
                },
            )
        }

        fun assertError(code: String) {
            assertEquals(1, replies.size)
            assertEquals(code, (replies.single().exceptionOrNull() as OfflineProbeStartFailure).code)
        }
    }

    @Test
    fun validationAndWriteAreDeferredAndLaunchUsesDeliveryLane() {
        val f = Fixture()
        f.start()
        assertTrue(f.events.isEmpty())
        f.worker.runNext()
        assertEquals(listOf("validate", "write"), f.events)
        assertTrue(f.replies.isEmpty())
        f.delivery.runNext()
        assertEquals(listOf("validate", "write", "launch"), f.events)
        assertTrue(f.replies.single().isSuccess)
    }

    @Test
    fun invalidConfigNeverWritesOrLaunches() {
        val f = Fixture()
        f.validation = { throw IllegalArgumentException("Invalid JSON") }
        f.start()
        f.worker.runNext()
        f.delivery.runNext()
        assertEquals(listOf("validate"), f.events)
        f.assertError("invalid_probe_config")
        val empty = Fixture()
        empty.start(" ")
        empty.worker.runNext()
        empty.delivery.runNext()
        assertTrue(empty.events.isEmpty())
        empty.assertError("empty_config")
    }

    @Test
    fun activeOwnerAppearingDuringValidationOrBeforeLaunchCannotBeOverridden() {
        val early = Fixture()
        early.validation = { early.busy = true }
        early.start()
        early.worker.runNext()
        early.delivery.runNext()
        assertEquals(listOf("validate"), early.events)
        early.assertError("runtime_busy")

        val late = Fixture()
        late.start()
        late.worker.runNext()
        late.busy = true
        late.delivery.runNext()
        assertEquals(listOf("validate", "write"), late.events)
        late.assertError("runtime_busy")
    }

    @Test
    fun deniedServiceLaunchAndRejectedExecutorCompleteOnce() {
        val f = Fixture()
        f.launch = { throw IllegalStateException("Start disallowed") }
        f.start()
        f.worker.runNext()
        f.delivery.runNext()
        f.assertError("probe_start_failed")

        val replies = mutableListOf<Result<Unit>>()
        val probe = OfflineProbeStart({ true }, { false })
        CallbackTaskExecutor(
            Executor { throw RejectedExecutionException("closed") },
            Executor { it.run() },
        ).prepareAndDispatch(
            prepare = { probe.prepare("{}", {}, {}) },
            onPrepareFailure = { replies += Result.failure(it) },
            onDispatchFailure = { replies += Result.failure(it) },
            dispatch = { fail("Unexpected launch") },
        )
        assertEquals(1, replies.size)
        assertTrue(replies.single().exceptionOrNull() is RejectedExecutionException)
    }

    @Test
    fun cancelledOrDetachedPreparationCannotWriteOrLaunch() {
        val beforeWrite = Fixture()
        beforeWrite.validation = { beforeWrite.current = false }
        beforeWrite.start()
        beforeWrite.worker.runNext()
        beforeWrite.delivery.runNext()
        assertEquals(listOf("validate"), beforeWrite.events)
        beforeWrite.assertError("probe_start_cancelled")

        val duringWrite = Fixture()
        duringWrite.beforeCommit = { duringWrite.current = false }
        duringWrite.start()
        duringWrite.worker.runNext()
        duringWrite.delivery.runNext()
        assertEquals(listOf("validate", "write"), duringWrite.events)
        duringWrite.assertError("probe_start_cancelled")

        val beforeLaunch = Fixture()
        beforeLaunch.start()
        beforeLaunch.worker.runNext()
        beforeLaunch.current = false
        beforeLaunch.delivery.runNext()
        assertEquals(listOf("validate", "write"), beforeLaunch.events)
        beforeLaunch.assertError("probe_start_cancelled")
    }

    @Test
    fun lateFrameworkIntentCannotResurrectCancelledProbe() {
        val lease = OfflineProbeLaunchLease()
        val cancelled = lease.issue()
        lease.invalidate()
        assertFalse(lease.isCurrent(cancelled))
        val replacement = lease.issue()
        lease.invalidateIfCurrent(cancelled)
        assertTrue(lease.isCurrent(replacement))
        assertFalse(lease.isCurrent(cancelled))
        lease.invalidateIfCurrent(replacement)
        assertFalse(lease.isCurrent(replacement))
    }
}
