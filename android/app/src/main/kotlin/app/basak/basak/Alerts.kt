package app.basak.basak

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.media.AudioAttributes
import android.media.RingtoneManager
import android.os.Build

/** A loud, ongoing notification for the driver. */
object Alerts {
    private const val ID = 4101
    private const val CHANNEL = "basak_alerts"

    private fun manager(context: Context) =
        context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager

    fun clear(context: Context) = manager(context).cancel(ID)

    // The channel that bus push notifications arrive on: heads-up, with sound.
    fun busChannel(context: Context) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
        val channel = NotificationChannel("bus_updates", "وين الباص", NotificationManager.IMPORTANCE_HIGH)
        channel.enableVibration(true)
        manager(context).createNotificationChannel(channel)
    }

    // A bus push that arrived while the app was open.
    fun notice(context: Context, title: String, text: String) {
        busChannel(context)
        val builder = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            Notification.Builder(context, "bus_updates")
        } else {
            @Suppress("DEPRECATION")
            Notification.Builder(context)
                .setPriority(Notification.PRIORITY_HIGH)
                .setDefaults(Notification.DEFAULT_ALL)
        }
        val open = PendingIntent.getActivity(
            context, 0,
            Intent(context, MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP),
            PendingIntent.FLAG_IMMUTABLE,
        )
        val notification = builder
            .setSmallIcon(android.R.drawable.ic_dialog_info)
            .setContentTitle(title)
            .setContentText(text)
            .setContentIntent(open)
            .setAutoCancel(true)
            .build()
        manager(context).notify(title.hashCode(), notification)
    }

    fun show(context: Context, title: String, text: String) {
        val sound = RingtoneManager.getDefaultUri(RingtoneManager.TYPE_ALARM)
        val builder = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val channel = NotificationChannel(CHANNEL, "تنبيهات الرحلة", NotificationManager.IMPORTANCE_HIGH)
            val attributes = AudioAttributes.Builder().setUsage(AudioAttributes.USAGE_ALARM).build()
            channel.setSound(sound, attributes)
            channel.enableVibration(true)
            manager(context).createNotificationChannel(channel)
            Notification.Builder(context, CHANNEL)
        } else {
            @Suppress("DEPRECATION")
            Notification.Builder(context)
                .setPriority(Notification.PRIORITY_HIGH)
                .setSound(sound)
                .setVibrate(longArrayOf(0, 600, 300, 600))
        }
        val open = PendingIntent.getActivity(
            context, 0,
            Intent(context, MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP),
            PendingIntent.FLAG_IMMUTABLE,
        )
        val notification = builder
            .setSmallIcon(android.R.drawable.ic_dialog_alert)
            .setContentTitle(title)
            .setContentText(text)
            .setContentIntent(open)
            .setOngoing(true)
            .build()
        // Keeps ringing until the driver reacts.
        notification.flags = notification.flags or Notification.FLAG_INSISTENT
        manager(context).notify(ID, notification)
    }
}
