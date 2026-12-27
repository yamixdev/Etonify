package com.etonify.meow_client

import java.io.IOException
import java.net.HttpURLConnection
import java.util.concurrent.Executor
import java.util.concurrent.RejectedExecutionException
import java.util.concurrent.ThreadPoolExecutor
import java.util.concurrent.atomic.AtomicBoolean
import java.util.concurrent.atomic.AtomicReference

internal class UnderlyingDownloadAbort {
    val cancelled = AtomicBoolean()
    val connection = AtomicReference<HttpURLConnection>()

    fun check() {
        if (cancelled.get()) throw IOException("download_cancelled")
    }
}

/** A cancelled queued download must complete without waiting for unrelated transfers. */
internal class UnderlyingDownloadQueue<T>(
    private val worker: Executor,
    private val delivery: Executor,
    private val disconnect: (HttpURLConnection) -> Unit,
) {
    private class Request<T>(
        val callback: (Result<T>) -> Unit,
        val cleanupCancelledResult: (T) -> Unit,
    ) {
        val abort = UnderlyingDownloadAbort()
        var started = false
        lateinit var runnable: Runnable
    }

    private val requests = mutableMapOf<String, Request<T>>()

    fun submit(
        destination: String,
        task: (UnderlyingDownloadAbort) -> T,
        cleanupCancelledResult: (T) -> Unit,
        callback: (Result<T>) -> Unit,
    ): Boolean {
        val request = Request(callback, cleanupCancelledResult)
        request.runnable = Runnable {
            val accepted = synchronized(requests) {
                if (requests[destination] !== request) false else {
                    request.started = true
                    true
                }
            }
            if (accepted) {
                val result = runCatching {
                    request.abort.check()
                    task(request.abort)
                }
                complete(destination, request, result)
            }
        }
        synchronized(requests) {
            if (requests.containsKey(destination)) return false
            requests[destination] = request
        }
        try {
            worker.execute(request.runnable)
        } catch (error: RejectedExecutionException) {
            complete(destination, request, Result.failure(error))
        }
        return true
    }

    fun cancel(destination: String) {
        val request = synchronized(requests) { requests[destination] } ?: return
        cancel(destination, request)
    }

    fun cancelAll() {
        val pending = synchronized(requests) { requests.toMap() }
        pending.forEach { (destination, request) -> cancel(destination, request) }
    }

    private fun cancel(destination: String, request: Request<T>) {
        val queued = synchronized(requests) {
            if (requests[destination] !== request || !request.abort.cancelled.compareAndSet(false, true)) return
            if (request.started) false else {
                requests.remove(destination)
                true
            }
        }
        if (queued) {
            // Avoid accumulating cancelled entries on the production pool. An
            // already dequeued runnable also checks that it still owns the path.
            (worker as? ThreadPoolExecutor)?.remove(request.runnable)
            deliver(request, Result.failure(IOException("download_cancelled")))
        } else {
            // A running task retains its reservation until file cleanup and
            // disconnect finish, so a replacement cannot race the old writer.
            request.abort.connection.get()?.let(disconnect)
        }
    }

    private fun complete(destination: String, request: Request<T>, result: Result<T>) {
        val cleanup = synchronized(requests) {
            if (requests[destination] !== request) return
            if (result.isSuccess && request.abort.cancelled.get()) true else {
                requests.remove(destination)
                false
            }
        }
        if (cleanup) {
            // Cancellation can arrive just after the transfer's last check.
            // Keep path ownership while removing that cancelled output.
            val cancelled = runCatching<T> {
                request.cleanupCancelledResult(result.getOrThrow())
                throw IOException("download_cancelled")
            }
            synchronized(requests) { requests.remove(destination) }
            deliver(request, cancelled)
        } else {
            deliver(request, result)
        }
    }
    private fun deliver(request: Request<T>, result: Result<T>) {
        delivery.execute { request.callback(result) }
    }
}
