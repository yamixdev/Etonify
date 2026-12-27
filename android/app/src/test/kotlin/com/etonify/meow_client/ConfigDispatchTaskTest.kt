package com.etonify.meow_client

import com.etonify.meow_client.singbox.CallbackTaskExecutor
import java.io.IOException
import java.util.concurrent.Executor
import java.util.concurrent.RejectedExecutionException
import org.junit.Assert.*
import org.junit.Test

class ConfigDispatchTaskTest {
    @Test
    fun `framework rejection after preparation is delivered instead of escaping main callback`() {
        val worker = ArrayDeque<Runnable>()
        val main = ArrayDeque<Runnable>()
        val executor = CallbackTaskExecutor(Executor { worker.addLast(it) }, Executor { main.addLast(it) })
        val errors = mutableListOf<Throwable>()
        val rejection = IllegalStateException("Framework declined service start")
        var prepared = false
        executor.prepareAndDispatch(
            prepare = { prepared = true },
            onPrepareFailure = { fail("Preparation unexpectedly failed") },
            onDispatchFailure = { errors.add(it) },
        ) {
            assertTrue(prepared)
            throw rejection
        }
        worker.removeFirst().run()
        assertTrue(errors.isEmpty())
        main.removeFirst().run()
        assertEquals(listOf(rejection), errors)
    }

    @Test
    fun `failed preparation or rejected worker never dispatches`() {
        val rejection = RejectedExecutionException("IO executor stopped")
        val diskFailure = IOException("Configuration write failed")
        for (worker in listOf(Executor(Runnable::run), Executor { throw rejection })) {
            val executor = CallbackTaskExecutor(worker, Executor(Runnable::run))
            val errors = mutableListOf<Throwable>()
            executor.prepareAndDispatch(
                prepare = { throw diskFailure },
                onPrepareFailure = { errors.add(it) },
                onDispatchFailure = { fail("Dispatch failure should not occur") },
            ) { fail("Dispatch must not occur") }
            assertEquals(1, errors.size)
            assertTrue(errors.single() === diskFailure || errors.single() === rejection)
        }
    }

    @Test
    fun `detached caller is rejected before queued worker can write config`() {
        val worker = ArrayDeque<Runnable>()
        val main = ArrayDeque<Runnable>()
        val executor = CallbackTaskExecutor(Executor { worker.addLast(it) }, Executor { main.addLast(it) })
        val errors = mutableListOf<Throwable>()
        val cancellation = IllegalStateException("Detached engine")
        var current = true
        var wrote = false
        executor.prepareAndDispatch(
            checkCurrent = { if (!current) throw cancellation },
            prepare = { wrote = true },
            onPrepareFailure = { errors.add(it) },
            onDispatchFailure = { fail("Dispatch failure should not occur") },
        ) { fail("Detached caller must not dispatch") }
        current = false
        worker.removeFirst().run()
        main.removeFirst().run()
        assertFalse(wrote)
        assertEquals(listOf(cancellation), errors)
    }
}
