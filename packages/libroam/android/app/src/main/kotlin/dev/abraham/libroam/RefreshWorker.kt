package dev.abraham.libroam

import android.content.Context
import androidx.work.BackoffPolicy
import androidx.work.Constraints
import androidx.work.ExistingPeriodicWorkPolicy
import androidx.work.ExistingWorkPolicy
import androidx.work.ListenableWorker
import androidx.work.NetworkType
import androidx.work.OneTimeWorkRequestBuilder
import androidx.work.PeriodicWorkRequestBuilder
import androidx.work.WorkManager
import androidx.work.WorkerParameters
import com.google.common.util.concurrent.ListenableFuture
import com.google.common.util.concurrent.SettableFuture
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.util.concurrent.TimeUnit

/** Lets Dart ask for [RefreshWorker]s, and lets those ask Dart to refresh. */
class RefreshChannel(private val context: Context, messenger: BinaryMessenger) :
    MethodChannel.MethodCallHandler {
    private val channel = MethodChannel(messenger, "dev.abraham.libroam/refreshes")

    /** What to ask once Dart listens. */
    private val waiting = mutableListOf<(Boolean) -> Unit>()
    private var isAttached = false

    init {
        channel.setMethodCallHandler(this)
    }

    /** Calls [onDone] with whether to try again later. */
    fun refresh(onDone: (Boolean) -> Unit) {
        if (!isAttached) {
            waiting += onDone
            return
        }
        channel.invokeMethod(
            "refresh",
            null,
            object : MethodChannel.Result {
                override fun success(result: Any?) = onDone(result == true)

                override fun error(
                    code: String,
                    message: String?,
                    details: Any?,
                ) = onDone(true)

                override fun notImplemented() = onDone(false)
            },
        )
    }

    override fun onMethodCall(
        call: MethodCall,
        result: MethodChannel.Result,
    ) {
        when (call.method) {
            "attach" -> {
                isAttached = true
                waiting.toList().also { waiting.clear() }.forEach(::refresh)
            }
            "schedule" -> schedule()
            "retryLater" -> retryLater()
            "cancel" -> {
                val work = WorkManager.getInstance(context)
                work.cancelUniqueWork(REGULAR)
                work.cancelUniqueWork(RETRY)
            }
            else -> return result.notImplemented()
        }
        result.success(null)
    }

    private fun schedule() {
        val request =
            PeriodicWorkRequestBuilder<RefreshWorker>(12, TimeUnit.HOURS)
                // The app has just refreshed.
                .setInitialDelay(12, TimeUnit.HOURS)
                .setConstraints(
                    Constraints.Builder()
                        .setRequiredNetworkType(NetworkType.CONNECTED)
                        .setRequiresBatteryNotLow(true)
                        .build(),
                ).build()
        WorkManager.getInstance(context)
            .enqueueUniquePeriodicWork(REGULAR, ExistingPeriodicWorkPolicy.KEEP, request)
    }

    private fun retryLater() {
        val request =
            OneTimeWorkRequestBuilder<RefreshWorker>()
                .addTag(RETRY)
                .setInitialDelay(30, TimeUnit.SECONDS)
                .setBackoffCriteria(BackoffPolicy.EXPONENTIAL, 1, TimeUnit.MINUTES)
                .setConstraints(
                    Constraints.Builder().setRequiredNetworkType(NetworkType.CONNECTED).build(),
                ).build()
        WorkManager.getInstance(context)
            .enqueueUniqueWork(RETRY, ExistingWorkPolicy.KEEP, request)
    }

    companion object {
        const val REGULAR = "refresh"
        const val RETRY = "retry-refresh"
    }
}

/** Updates the library. Dart does the work, and is started if it isn't running. */
class RefreshWorker(context: Context, parameters: WorkerParameters) :
    ListenableWorker(context, parameters) {
    /** WorkManager calls this on the main thread, which [DartRuntime] needs. */
    override fun startWork(): ListenableFuture<Result> {
        val future = SettableFuture.create<Result>()
        DartRuntime.start(applicationContext)
        DartRuntime.refreshes.refresh { retry ->
            // When a regular one fails, Dart has asked for another that tries again.
            val canRetry = RefreshChannel.RETRY in tags
            future.set(if (retry && canRetry) Result.retry() else Result.success())
        }
        return future
    }
}
