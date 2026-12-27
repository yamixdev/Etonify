package com.etonify.meow_client

/** Owns one platform launcher until its result arrives, even after its caller detaches. */
internal class ActivityResultRequest<T : Any> {
    private var open = false
    private var pending: T? = null

    fun begin(request: T): Boolean {
        if (open) return false
        open = true
        pending = request
        return true
    }

    fun complete(): T? {
        open = false
        return cancelCaller()
    }

    // Keep the launcher reserved until Android reports its actual result. An
    // old result must never complete a replacement engine's pending request.
    fun cancelCaller(): T? = pending.also { pending = null }
}
