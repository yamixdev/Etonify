package com.etonify.meow_client

import java.io.IOException
import java.net.HttpURLConnection
import java.net.URI
import java.util.concurrent.CountDownLatch
import java.util.concurrent.Executor
import java.util.concurrent.Executors
import java.util.concurrent.RejectedExecutionException
import java.util.concurrent.TimeUnit
import org.junit.Assert.*
import org.junit.Test

class UnderlyingDownloadQueueTest {
    @Test
    fun `cancel queued request immediately despite two blocked workers`() {
        val worker = Executors.newFixedThreadPool(2)
        val entered = CountDownLatch(2)
        val release = CountDownLatch(1)
        val completed = CountDownLatch(2)
        val queue = UnderlyingDownloadQueue<Int>(worker, Executor(Runnable::run)) { fail("No connection should exist") }
        try {
            repeat(2) { index ->
                assertTrue(queue.submit("active-$index", {
                    entered.countDown()
                    assertTrue(release.await(5, TimeUnit.SECONDS))
                    index
                }, {}) { completed.countDown() })
            }
            assertTrue(entered.await(5, TimeUnit.SECONDS))
            val cancelled = mutableListOf<Result<Int>>()
            val replacement = CountDownLatch(1)
            assertTrue(queue.submit("queued", { fail("Cancelled queued work must not run"); 0 }, {
                fail("Queued cancellation must not touch the destination")
            }) { cancelled.add(it) })
            queue.cancel("queued")
            queue.cancel("queued")
            assertEquals(1, cancelled.size)
            assertEquals("download_cancelled", cancelled.single().exceptionOrNull()?.message)
            assertTrue(queue.submit("queued", { 42 }, {}) {
                assertEquals(42, it.getOrThrow())
                replacement.countDown()
            })
            release.countDown()
            assertTrue(completed.await(5, TimeUnit.SECONDS))
            assertTrue(replacement.await(5, TimeUnit.SECONDS))
            assertEquals(1, cancelled.size)
        } finally {
            release.countDown()
            worker.shutdownNow()
        }
    }

    @Test
    fun `cancelled runnable cannot steal replacement destination even if executor cannot remove it`() {
        val work = ArrayDeque<Runnable>()
        val queue = UnderlyingDownloadQueue<Int>(Executor { work.addLast(it) }, Executor(Runnable::run)) {}
        val results = mutableListOf<Result<Int>>()
        assertTrue(queue.submit("file", { fail("old task ran"); 0 }, {}) { results.add(it) })
        queue.cancel("file")
        assertTrue(queue.submit("file", { 99 }, {}) { results.add(it) })
        work.removeFirst().run()
        assertEquals(1, results.size)
        assertFalse(queue.submit("file", { 100 }, {}) { fail("duplicate path accepted") })
        work.removeFirst().run()
        assertEquals(2, results.size)
        assertEquals(99, results.last().getOrThrow())
    }

    @Test
    fun `active cancellation retains path through cleanup after last transfer check`() {
        val worker = Executors.newSingleThreadExecutor()
        val entered = CountDownLatch(1)
        val release = CountDownLatch(1)
        val cleanupEntered = CountDownLatch(1)
        val cleanupRelease = CountDownLatch(1)
        val finished = CountDownLatch(1)
        val aborts = mutableListOf<HttpURLConnection>()
        val connection = object : HttpURLConnection(URI("https://example.invalid").toURL()) {
            override fun disconnect() = Unit
            override fun usingProxy() = false
            override fun connect() = Unit
        }
        val queue = UnderlyingDownloadQueue<Int>(worker, Executor(Runnable::run)) { aborts.add(it) }
        try {
            assertTrue(queue.submit("file", { abort ->
                abort.connection.set(connection)
                abort.check()
                entered.countDown()
                assertTrue(release.await(5, TimeUnit.SECONDS))
                // Cancellation after the final check still requires cleanup.
                42
            }, {
                assertEquals(42, it)
                cleanupEntered.countDown()
                assertTrue(cleanupRelease.await(5, TimeUnit.SECONDS))
            }) {
                assertEquals("download_cancelled", it.exceptionOrNull()?.message)
                finished.countDown()
            })
            assertTrue(entered.await(5, TimeUnit.SECONDS))
            queue.cancel("file")
            queue.cancel("file")
            assertEquals(listOf(connection), aborts)
            assertFalse(queue.submit("file", { 1 }, {}) { fail("active reservation released") })
            release.countDown()
            assertTrue(cleanupEntered.await(5, TimeUnit.SECONDS))
            assertFalse(queue.submit("file", { 1 }, {}) { fail("cleanup reservation released") })
            assertEquals(1L, finished.count)
            cleanupRelease.countDown()
            assertTrue(finished.await(5, TimeUnit.SECONDS))
            val replacement = CountDownLatch(1)
            assertTrue(queue.submit("file", { 99 }, {}) {
                assertEquals(99, it.getOrThrow())
                replacement.countDown()
            })
            assertTrue(replacement.await(5, TimeUnit.SECONDS))
        } finally {
            release.countDown()
            cleanupRelease.countDown()
            worker.shutdownNow()
        }
    }

    @Test
    fun `failed submission releases reservation and completes once`() {
        val results = mutableListOf<Result<Int>>()
        val rejection = RejectedExecutionException("worker is closed")
        val queue = UnderlyingDownloadQueue<Int>(Executor { throw rejection }, Executor(Runnable::run)) {}
        repeat(2) {
            assertTrue(queue.submit("file", { 1 }, {}) { results.add(it) })
            queue.cancel("file")
        }
        assertEquals(2, results.size)
        assertTrue(results.all { it.exceptionOrNull() === rejection })
    }

    @Test
    fun `cancel all only cancels matching requests and can accept new generation`() {
        val work = ArrayDeque<Runnable>()
        val results = mutableListOf<Result<Int>>()
        val queue = UnderlyingDownloadQueue<Int>(Executor { work.addLast(it) }, Executor(Runnable::run)) {}
        assertTrue(queue.submit("file", { 1 }, {}) { results.add(it) })
        queue.cancelAll()
        assertTrue(queue.submit("file", { 2 }, {}) { results.add(it) })
        work.removeFirst().run()
        work.removeFirst().run()
        assertEquals(2, results.size)
        assertTrue(results.first().exceptionOrNull() is IOException)
        assertEquals(2, results.last().getOrThrow())
    }
}
