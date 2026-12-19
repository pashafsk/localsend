package org.localsend.localsend_app

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.os.Build

/// Heads-up notifications for new Offgrid messages.
/// Kept native (no plugin) so the app has no extra dependency for it.
object ChatNotifications {
    private const val CHANNEL_ID = "familychat_messages"

    private fun ensureChannel(context: Context) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
        val manager = context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        if (manager.getNotificationChannel(CHANNEL_ID) != null) return
        val channel = NotificationChannel(CHANNEL_ID, "Messages", NotificationManager.IMPORTANCE_HIGH)
        channel.description = "New Offgrid messages"
        channel.enableVibration(true)
        manager.createNotificationChannel(channel)
    }

    /// [tag] identifies the chat, so each chat has one notification that is replaced by newer messages.
    fun show(context: Context, tag: String, title: String, body: String) {
        ensureChannel(context)
        val manager = context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager

        val launch = context.packageManager.getLaunchIntentForPackage(context.packageName)
        val flags = PendingIntent.FLAG_UPDATE_CURRENT or (if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) PendingIntent.FLAG_IMMUTABLE else 0)
        val pending = launch?.let { PendingIntent.getActivity(context, tag.hashCode(), it, flags) }

        @Suppress("DEPRECATION")
        val builder = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            Notification.Builder(context, CHANNEL_ID)
        } else {
            Notification.Builder(context).setPriority(Notification.PRIORITY_HIGH).setDefaults(Notification.DEFAULT_ALL)
        }
        builder
            .setSmallIcon(R.drawable.ic_stat_offgrid)
            .setColor(0xFF00A884.toInt())
            .setContentTitle(title)
            .setContentText(body)
            .setStyle(Notification.BigTextStyle().bigText(body))
            .setAutoCancel(true)
            .setCategory(Notification.CATEGORY_MESSAGE)
        if (pending != null) builder.setContentIntent(pending)

        try {
            manager.notify(tag, 1, builder.build())
        } catch (e: SecurityException) {
            // Notification permission not granted.
        }
    }

    fun cancel(context: Context, tag: String) {
        val manager = context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        manager.cancel(tag, 1)
    }
}
