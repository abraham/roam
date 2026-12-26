package dev.abraham.libroam

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.job.JobParameters
import android.app.job.JobService
import android.content.Intent

/**
 * Time from Android to download the books that wait, with a notification.
 *
 * Dart does the work. This starts it if it isn't running, and keeps the process alive.
 */
class DownloadJob : JobService() {
    private lateinit var parameters: JobParameters

    override fun onStartJob(params: JobParameters): Boolean {
        parameters = params
        getSystemService(NotificationManager::class.java).createNotificationChannel(
            NotificationChannel(
                CHANNEL,
                getString(R.string.downloads),
                NotificationManager.IMPORTANCE_LOW,
            ),
        )
        show(getString(R.string.downloads), percent = null)
        DartRuntime.start(this)
        DartRuntime.downloads.started(this)
        return true
    }

    /** Android tries again later, unless the listener stopped it. */
    override fun onStopJob(params: JobParameters): Boolean {
        DartRuntime.downloads.stopped()
        return params.stopReason != JobParameters.STOP_REASON_USER
    }

    fun showProgress(
        title: String,
        percent: Int,
    ) = show(title, percent)

    fun end(retry: Boolean) = jobFinished(parameters, retry)

    private fun show(
        title: String,
        percent: Int?,
    ) {
        val openApp =
            PendingIntent.getActivity(
                this,
                0,
                Intent(this, MainActivity::class.java),
                PendingIntent.FLAG_IMMUTABLE,
            )
        val notification =
            Notification.Builder(this, CHANNEL)
                .setSmallIcon(android.R.drawable.stat_sys_download)
                .setContentTitle(title)
                .setContentIntent(openApp)
                .setOnlyAlertOnce(true)
                .setProgress(100, percent ?: 0, percent == null)
                .build()
        setNotification(parameters, NOTIFICATION, notification, JOB_END_NOTIFICATION_POLICY_REMOVE)
    }

    private companion object {
        const val CHANNEL = "downloads"

        /** Different from the one of Media3. */
        const val NOTIFICATION = 1
    }
}
