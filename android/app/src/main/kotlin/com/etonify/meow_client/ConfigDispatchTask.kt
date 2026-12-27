package com.etonify.meow_client

import com.etonify.meow_client.singbox.CallbackTaskExecutor

/** Disk preparation and the later main-thread framework dispatch fail independently. */
internal fun CallbackTaskExecutor.prepareAndDispatch(
    checkCurrent: () -> Unit = {},
    prepare: () -> Unit,
    onPrepareFailure: (Throwable) -> Unit,
    onDispatchFailure: (Throwable) -> Unit,
    dispatch: () -> Unit,
) {
    execute({
        checkCurrent()
        prepare()
    }) { prepared ->
        val error = prepared.exceptionOrNull()
        if (error != null) {
            onPrepareFailure(error)
        } else {
            runCatching(dispatch).onFailure(onDispatchFailure)
        }
    }
}
