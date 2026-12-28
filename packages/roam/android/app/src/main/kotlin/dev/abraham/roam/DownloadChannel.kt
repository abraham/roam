package dev.abraham.roam

import android.Manifest
import android.app.job.JobInfo
import android.app.job.JobScheduler
import android.content.ComponentName
import android.content.Context
import android.content.pm.PackageManager
import android.util.Log
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel

/** Lets Dart ask for a [DownloadJob], and tells it when it can download. */
class DownloadChannel(private val context: Context, messenger: BinaryMessenger) :
    MethodChannel.MethodCallHandler {
    private val channel = MethodChannel(messenger, "dev.abraham.roam/downloads")

    /** Only works while the app is on the screen, so [MainActivity] sets it then. */
    var askForNotifications: (() -> Unit)? = null

    private var running: DownloadJob? = null
    private var jobId = 0

    /** Before that, Dart would miss what it is told. */
    private var isAttached = false

    init {
        channel.setMethodCallHandler(this)
    }

    fun started(job: DownloadJob) {
        running = job
        jobId++
        if (isAttached) channel.invokeMethod("started", jobId)
    }

    fun stopped() {
        running = null
        if (isAttached) channel.invokeMethod("stopped", jobId)
    }

    override fun onMethodCall(
        call: MethodCall,
        result: MethodChannel.Result,
    ) {
        when (call.method) {
            "attach" -> {
                isAttached = true
                if (running != null) channel.invokeMethod("started", jobId)
            }
            "schedule" -> schedule()
            "shouldExplainNotifications" -> return result.success(shouldExplainNotifications())
            "askForNotifications" -> askForNotifications?.invoke()
            "progress" ->
                running?.showProgress(call.argument("title")!!, call.argument("percent")!!)
            "end" -> if (call.argument<Int>("jobId") == jobId) end(call.argument("retry")!!)
            "abandon" -> end(retry = true)
            else -> return result.notImplemented()
        }
        result.success(null)
    }

    private fun end(retry: Boolean) {
        running?.end(retry)
        running = null
    }

    /** Only once, whatever the answer is. */
    private fun shouldExplainNotifications(): Boolean {
        val permission = context.checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS)
        if (permission == PackageManager.PERMISSION_GRANTED) return false
        if (askForNotifications == null) return false
        val asked = context.getSharedPreferences("asked", Context.MODE_PRIVATE)
        if (asked.getBoolean("notifications", false)) return false
        asked.edit().putBoolean("notifications", true).apply()
        return true
    }

    private fun schedule() {
        // Scheduling it again would stop it.
        if (running != null) return
        val scheduler = context.getSystemService(JobScheduler::class.java)
        val job =
            JobInfo.Builder(JOB, ComponentName(context, DownloadJob::class.java))
                .setUserInitiated(true)
                .setRequiredNetworkType(JobInfo.NETWORK_TYPE_ANY)
                .build()
        // Android only allows it while the app is visible. Otherwise the book stays in the
        // queue until the app is opened.
        if (scheduler.schedule(job) != JobScheduler.RESULT_SUCCESS) {
            Log.w("roam", "DOWNLOAD_NOT_SCHEDULED")
        }
    }

    private companion object {
        const val JOB = 1
    }
}
