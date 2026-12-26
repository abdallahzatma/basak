package app.basak.basak

import android.app.AlarmManager
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.media.AudioAttributes
import android.os.Build
import java.util.Calendar

/**
 * The driver's shift alarm. The plan is kept in native preferences so that it can be
 * rescheduled after a reboot without starting the app.
 */
object ShiftAlarm {
    private const val PREFS = "basak_shift"
    private const val ID = 4201
    private const val PREVIEW_ID = 4202
    const val RING = "app.basak.basak.RING"
    const val STOP = "app.basak.basak.STOP"
    const val TEST = "app.basak.basak.TEST"

    private fun prefs(context: Context) = context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)

    private fun ints(context: Context, key: String) =
        (prefs(context).getString(key, "") ?: "").split(",").mapNotNull { it.toIntOrNull() }

    /** Times are minutes after midnight; days use Monday = 1 .. Sunday = 7. */
    /** [kind] is "driver" (duty) or "rider" (the employee's bus reminder). */
    fun save(context: Context, times: List<Int>, days: List<Int>, lead: Int, kind: String) {
        prefs(context).edit()
            .putString("kind", kind)
            .putString("times", times.joinToString(","))
            .putString("days", days.joinToString(","))
            .putInt("lead", lead)
            .apply()
        schedule(context)
    }

    private fun ringIntent(context: Context, shift: Int) = PendingIntent.getBroadcast(
        context, 0,
        Intent(context, ShiftReceiver::class.java).setAction(RING).putExtra("shift", shift),
        PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
    )

    private fun openApp(context: Context) = PendingIntent.getActivity(
        context, 1,
        Intent(context, MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP),
        PendingIntent.FLAG_IMMUTABLE,
    )

    /** [after]: only alarms later than this. A just-rung one is skipped by the caller. */
    fun schedule(context: Context, after: Long = System.currentTimeMillis() + 1_000) {
        val alarms = context.getSystemService(Context.ALARM_SERVICE) as AlarmManager
        alarms.cancel(ringIntent(context, 0))
        val times = ints(context, "times")
        val days = ints(context, "days")
        val lead = prefs(context).getInt("lead", 30)

        var best: Long? = null
        var bestShift = 0
        for (offset in 0..8) {
            for (time in times) {
                val c = Calendar.getInstance()
                c.add(Calendar.DAY_OF_YEAR, offset)
                c.set(Calendar.HOUR_OF_DAY, time / 60)
                c.set(Calendar.MINUTE, time % 60)
                c.set(Calendar.SECOND, 0)
                c.set(Calendar.MILLISECOND, 0)
                val weekday = c.get(Calendar.DAY_OF_WEEK)
                if ((if (weekday == Calendar.SUNDAY) 7 else weekday - 1) !in days) continue
                val ring = c.timeInMillis - lead * 60_000L
                if (ring > after && (best == null || ring < best)) {
                    best = ring
                    bestShift = time
                }
            }
        }
        val at = best ?: return
        val ring = ringIntent(context, bestShift)
        try {
            alarms.setAlarmClock(AlarmManager.AlarmClockInfo(at, openApp(context)), ring)
        } catch (e: SecurityException) {
            // Exact alarms were turned off in settings: a few minutes late is better than none.
            alarms.setAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, at, ring)
        }
    }

    fun stop(context: Context) =
        (context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager).cancel(ID)

    /** A channel keeps its first sound, so each tone gets its own channel. */
    private fun channel(context: Context): String {
        val manager = context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        val sound = Tone.uri(context)
        val id = "shift_tone_${sound.toString().hashCode()}"
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            for (old in manager.notificationChannels) {
                if (old.id.startsWith("shift_") && old.id != id) manager.deleteNotificationChannel(old.id)
            }
            val channel = NotificationChannel(id, "منبّه الدوام", NotificationManager.IMPORTANCE_HIGH)
            channel.setSound(sound, AudioAttributes.Builder().setUsage(AudioAttributes.USAGE_ALARM).build())
            channel.enableVibration(true)
            channel.vibrationPattern = longArrayOf(0, 800, 500, 800)
            manager.createNotificationChannel(channel)
        }
        return id
    }

    private fun builder(context: Context): Notification.Builder =
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            Notification.Builder(context, channel(context))
        } else {
            @Suppress("DEPRECATION")
            Notification.Builder(context)
                .setPriority(Notification.PRIORITY_MAX)
                .setSound(Tone.uri(context), AudioAttributes.Builder().setUsage(AudioAttributes.USAGE_ALARM).build())
                .setVibrate(longArrayOf(0, 800, 500, 800))
        }

    /** [shift] is in minutes after midnight, or -1 for a test. */
    fun ring(context: Context, shift: Int) {
        val manager = context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        val hour = if (shift / 60 % 12 == 0) 12 else shift / 60 % 12
        val time = "$hour:${(shift % 60).toString().padStart(2, '0')} ${if (shift < 720) "ص" else "م"}"
        val stop = PendingIntent.getBroadcast(
            context, 2,
            Intent(context, ShiftReceiver::class.java).setAction(STOP),
            PendingIntent.FLAG_IMMUTABLE,
        )
        val rider = prefs(context).getString("kind", "driver") == "rider"
        val builder = builder(context)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) builder.setTimeoutAfter(10 * 60_000L)
        @Suppress("DEPRECATION")
        val notification = builder
            .setSmallIcon(android.R.drawable.ic_lock_idle_alarm)
            .setContentTitle(if (shift < 0) "تجربة المنبّه" else if (rider) "قرّب وقت الباص" else "قرّب وقت الدوام")
            .setContentText(
                if (shift < 0) "المنبّه شغّال. هيك رح يرن."
                else if (rider) "الباص الساعة $time. جهّز حالك."
                else "دوامك الساعة $time. جهّز حالك.",
            )
            .setCategory(Notification.CATEGORY_ALARM)
            .setContentIntent(openApp(context))
            .setFullScreenIntent(openApp(context), true)
            .addAction(Notification.Action.Builder(0, "وقّف المنبّه", stop).build())
            .setAutoCancel(true)
            .build()
        // Keeps ringing until the driver reacts, for ten minutes at most.
        notification.flags = notification.flags or Notification.FLAG_INSISTENT
        manager.notify(ID, notification)
    }

    /** Plays the chosen tone once. */
    fun preview(context: Context) {
        val manager = context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        manager.cancel(PREVIEW_ID)
        val builder = builder(context)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) builder.setTimeoutAfter(15_000L)
        manager.notify(
            PREVIEW_ID,
            builder.setSmallIcon(R.drawable.ic_stat_basak)
                .setContentTitle("نغمة المنبّه")
                .setContentText(Tone.info(context)["name"] as String)
                .setContentIntent(openApp(context))
                .setAutoCancel(true)
                .build(),
        )
    }

    /** A real alarm a minute from now, to check that the phone lets it ring. */
    fun testSoon(context: Context) {
        val alarms = context.getSystemService(Context.ALARM_SERVICE) as AlarmManager
        val test = PendingIntent.getBroadcast(
            context, 3,
            Intent(context, ShiftReceiver::class.java).setAction(TEST),
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
        )
        val at = System.currentTimeMillis() + 60_000
        try {
            alarms.setAlarmClock(AlarmManager.AlarmClockInfo(at, openApp(context)), test)
        } catch (e: SecurityException) {
            alarms.setAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, at, test)
        }
    }
}

class ShiftReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        when (intent.action) {
            ShiftAlarm.STOP -> ShiftAlarm.stop(context)
            ShiftAlarm.TEST -> ShiftAlarm.ring(context, -1)
            ShiftAlarm.RING -> {
                ShiftAlarm.ring(context, intent.getIntExtra("shift", 0))
                // Not the same one again.
                ShiftAlarm.schedule(context, System.currentTimeMillis() + 60_000)
            }
            // Reboot, app update or a clock change: alarms have to be set again.
            else -> ShiftAlarm.schedule(context)
        }
    }
}
