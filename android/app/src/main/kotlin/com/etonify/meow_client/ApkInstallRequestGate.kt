package com.etonify.meow_client

/**
 * Main-thread-only lifecycle gate for an asynchronous APK installation request.
 * Pausing consumes the request instead of carrying it across a later resume.
 * Request identity prevents a stale callback from consuming a new retry.
 */
internal class ApkInstallRequestGate<T : Any> {
    var isResumed = false
        private set
    private var pending: T? = null

    fun resume() {
        isResumed = true
    }

    fun begin(request: T) {
        check(isResumed) { "Keep Etonify open and try installing the update again." }
        check(pending == null) { "The APK installer is already opening." }
        pending = request
    }

    fun isCurrent(request: T): Boolean = pending === request

    fun finish(request: T): Boolean {
        if (!isCurrent(request)) return false
        pending = null
        return true
    }

    fun pause(): T? {
        isResumed = false
        return cancel()
    }

    fun cancel(): T? = pending.also { pending = null }
}
