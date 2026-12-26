package app.basak.basak

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.ContentResolver
import android.content.Context
import android.content.Intent
import android.media.AudioAttributes
import android.media.AudioManager
import android.media.RingtoneManager
import android.net.Uri
import android.os.Build
import android.provider.Settings

/** The app's notification sounds: bus pushes for riders, a loud alarm for the driver. */
object Alerts {
    private const val ID = 4101
    private const val TEST_ID = 4102

    // Android never changes the sound of an existing channel, so a new sound needs a new id.
    private const val BUS = "bus_sound"
    private const val TRIP = "trip_alarm"

    private fun manager(context: Context) =
        context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager

    fun clear(context: Context) = manager(context).cancel(ID)

    /** Our own horn, so it is heard even when the phone's default tone is "none". */
    private fun horn(context: Context): Uri =
        Uri.parse("${ContentResolver.SCHEME_ANDROID_RESOURCE}://${context.packageName}/raw/bus_horn")

    /** The phone's alarm tone, or the horn when the owner set no alarm tone. */
    fun alarmSound(context: Context): Uri =
        if (RingtoneManager.getActualDefaultRingtoneUri(context, RingtoneManager.TYPE_ALARM) == null) horn(context)
        else RingtoneManager.getDefaultUri(RingtoneManager.TYPE_ALARM)

    private fun attributes(usage: Int) = AudioAttributes.Builder()
        .setUsage(usage)
        .setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION)
        .build()

    // The channel that bus push notifications arrive on: heads-up, with sound.
    fun busChannel(context: Context) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
        manager(context).deleteNotificationChannel("bus_updates")
        val channel = NotificationChannel(BUS, "وين الباص", NotificationManager.IMPORTANCE_HIGH)
        channel.setSound(horn(context), attributes(AudioAttributes.USAGE_NOTIFICATION))
        channel.enableVibration(true)
        channel.vibrationPattern = longArrayOf(0, 400, 200, 400)
        manager(context).createNotificationChannel(channel)
    }

    private fun tripChannel(context: Context) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
        manager(context).deleteNotificationChannel("basak_alerts")
        val channel = NotificationChannel(TRIP, "تنبيهات الرحلة", NotificationManager.IMPORTANCE_HIGH)
        channel.setSound(alarmSound(context), attributes(AudioAttributes.USAGE_ALARM))
        channel.enableVibration(true)
        manager(context).createNotificationChannel(channel)
    }

    private fun openApp(context: Context) = PendingIntent.getActivity(
        context, 0,
        Intent(context, MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP),
        PendingIntent.FLAG_IMMUTABLE,
    )

    // A bus push that arrived while the app was open.
    fun notice(context: Context, title: String, text: String) {
        busChannel(context)
        val builder = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            Notification.Builder(context, BUS)
        } else {
            @Suppress("DEPRECATION")
            Notification.Builder(context)
                .setPriority(Notification.PRIORITY_HIGH)
                .setSound(horn(context))
                .setVibrate(longArrayOf(0, 400, 200, 400))
        }
        val notification = builder
            .setSmallIcon(R.drawable.ic_stat_basak)
            .setContentTitle(title)
            .setContentText(text)
            .setContentIntent(openApp(context))
            .setAutoCancel(true)
            .build()
        manager(context).notify(title.hashCode(), notification)
    }

    fun show(context: Context, title: String, text: String) {
        tripChannel(context)
        val builder = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            Notification.Builder(context, TRIP)
        } else {
            @Suppress("DEPRECATION")
            Notification.Builder(context)
                .setPriority(Notification.PRIORITY_HIGH)
                .setSound(alarmSound(context))
                .setVibrate(longArrayOf(0, 600, 300, 600))
        }
        val notification = builder
            .setSmallIcon(android.R.drawable.ic_dialog_alert)
            .setContentTitle(title)
            .setContentText(text)
            .setContentIntent(openApp(context))
            .setOngoing(true)
            .build()
        // Keeps ringing until the driver reacts.
        notification.flags = notification.flags or Notification.FLAG_INSISTENT
        manager(context).notify(ID, notification)
    }

    /** One sample notification on the same channel the real alerts use. */
    fun test(context: Context, driver: Boolean) {
        manager(context).cancel(TEST_ID)
        if (driver) tripChannel(context) else busChannel(context)
        val builder = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            Notification.Builder(context, if (driver) TRIP else BUS).setTimeoutAfter(15_000L)
        } else {
            @Suppress("DEPRECATION")
            Notification.Builder(context)
                .setPriority(Notification.PRIORITY_HIGH)
                .setSound(if (driver) alarmSound(context) else horn(context))
        }
        val notification = builder
            .setSmallIcon(R.drawable.ic_stat_basak)
            .setContentTitle(if (driver) "هيك صوت إنذار الرحلة" else "هيك صوت تنبيه باصك")
            .setContentText("إذا سمعته، التنبيهات بتوصلك بصوت.")
            .setContentIntent(openApp(context))
            .setAutoCancel(true)
            .build()
        manager(context).notify(TEST_ID, notification)
    }

    /** Why an alert would make no sound on this phone, or "ok". */
    fun soundState(context: Context, driver: Boolean): String {
        val manager = manager(context)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.N && !manager.areNotificationsEnabled()) return "blocked"
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            if (driver) tripChannel(context) else busChannel(context)
            val channel = manager.getNotificationChannel(if (driver) TRIP else BUS)
            if (channel != null) {
                if (channel.importance == NotificationManager.IMPORTANCE_NONE) return "blocked"
                if (channel.importance < NotificationManager.IMPORTANCE_DEFAULT || channel.sound == null) return "muted"
            }
        }
        val audio = context.getSystemService(Context.AUDIO_SERVICE) as AudioManager
        // The driver's alarm rings on the alarm stream, which silent mode does not mute.
        if (driver) return if (audio.getStreamVolume(AudioManager.STREAM_ALARM) == 0) "volume" else "ok"
        if (audio.ringerMode != AudioManager.RINGER_MODE_NORMAL) return "silent"
        if (audio.getStreamVolume(AudioManager.STREAM_NOTIFICATION) == 0) return "volume"
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M &&
            manager.currentInterruptionFilter > NotificationManager.INTERRUPTION_FILTER_ALL
        ) return "dnd"
        return "ok"
    }

    /** The system page where the owner can allow this sound again. */
    fun settingsIntent(context: Context, driver: Boolean): Intent {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) {
            return Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, Uri.fromParts("package", context.packageName, null))
        }
        val intent = if (manager(context).areNotificationsEnabled()) {
            Intent(Settings.ACTION_CHANNEL_NOTIFICATION_SETTINGS)
                .putExtra(Settings.EXTRA_CHANNEL_ID, if (driver) TRIP else BUS)
        } else {
            Intent(Settings.ACTION_APP_NOTIFICATION_SETTINGS)
        }
        return intent.putExtra(Settings.EXTRA_APP_PACKAGE, context.packageName)
    }
}
