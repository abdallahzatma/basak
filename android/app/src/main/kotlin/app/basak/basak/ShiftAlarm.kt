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
import android.media.RingtoneManager
import android.os.Build
import java.util.Calendar

/**
 * The driver's shift alarm. The plan is kept in native preferences so that it can be
 * rescheduled after a reboot without starting the app.
 */
object ShiftAlarm {
    private const val PREFS = "basak_shift"
    private const val CHANNEL = "shift_alarm"
    private const val ID = 4201
    const val RING = "app.basak.basak.RING"
    const val STOP = "app.basak.basak.STOP"

    private fun prefs(context: Context) = context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)

    private fun ints(context: Context, key: String) =
        (prefs(context).getString(key, "") ?: "").split(",").mapNotNull { it.toIntOrNull() }

    /** Times are minutes after midnight; days use Monday = 1 .. Sunday = 7. */
    fun save(context: Context, times: List<Int>, days: List<Int>, lead: Int) {
        prefs(context).edit()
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

    fun schedule(context: Context) {
        val alarms = context.getSystemService(Context.ALARM_SERVICE) as AlarmManager
        alarms.cancel(ringIntent(context, 0))
        val times = ints(context, "times")
        val days = ints(context, "days")
        val lead = prefs(context).getInt("lead", 30)

        var best: Long? = null
        var bestShift = 0
        // Skip the next minute so that an alarm that has just rung is not picked again.
        val after = System.currentTimeMillis() + 60_000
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

    fun ring(context: Context, shift: Int) {
        val manager = context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        val sound = RingtoneManager.getDefaultUri(RingtoneManager.TYPE_ALARM)
        val builder = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val channel = NotificationChannel(CHANNEL, "منبّه الدوام", NotificationManager.IMPORTANCE_HIGH)
            channel.setSound(sound, AudioAttributes.Builder().setUsage(AudioAttributes.USAGE_ALARM).build())
            channel.enableVibration(true)
            channel.vibrationPattern = longArrayOf(0, 800, 500, 800)
            manager.createNotificationChannel(channel)
            Notification.Builder(context, CHANNEL).setTimeoutAfter(10 * 60_000L)
        } else {
            @Suppress("DEPRECATION")
            Notification.Builder(context)
                .setPriority(Notification.PRIORITY_MAX)
                .setSound(sound, AudioAttributes.Builder().setUsage(AudioAttributes.USAGE_ALARM).build())
                .setVibrate(longArrayOf(0, 800, 500, 800))
        }
        val hour = if (shift / 60 % 12 == 0) 12 else shift / 60 % 12
        val time = "$hour:${(shift % 60).toString().padStart(2, '0')} ${if (shift < 720) "ص" else "م"}"
        val stop = PendingIntent.getBroadcast(
            context, 2,
            Intent(context, ShiftReceiver::class.java).setAction(STOP),
            PendingIntent.FLAG_IMMUTABLE,
        )
        @Suppress("DEPRECATION")
        val notification = builder
            .setSmallIcon(android.R.drawable.ic_lock_idle_alarm)
            .setContentTitle("قرّب وقت الدوام")
            .setContentText("دوامك الساعة $time. جهّز حالك.")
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
}

class ShiftReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        when (intent.action) {
            ShiftAlarm.STOP -> ShiftAlarm.stop(context)
            ShiftAlarm.RING -> {
                ShiftAlarm.ring(context, intent.getIntExtra("shift", 0))
                ShiftAlarm.schedule(context)
            }
            // Reboot, app update or a clock change: alarms have to be set again.
            else -> ShiftAlarm.schedule(context)
        }
    }
}
