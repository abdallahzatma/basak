package app.basak.basak

import android.Manifest
import android.app.Activity
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.pm.PackageManager
import android.os.Build
import android.telephony.SmsManager
import android.telephony.SubscriptionManager
import io.flutter.plugin.common.MethodChannel

// One text from the driver's own SIM. Answers true once the radio accepted it.
object Sms {
    private const val SENT = "app.basak.basak.SMS_SENT"
    private val waiting = HashMap<Int, Pending>()
    private var nextId = 0
    private var registered = false

    // A long text goes as several parts; it counts as sent when all of them did.
    private class Pending(val result: MethodChannel.Result, var parts: Int, var ok: Boolean = true)

    private val receiver = object : BroadcastReceiver() {
        override fun onReceive(context: Context, intent: Intent) {
            val id = intent.getIntExtra("id", -1)
            val pending = waiting[id] ?: return
            if (resultCode != Activity.RESULT_OK) pending.ok = false
            if (--pending.parts > 0) return
            waiting.remove(id)
            pending.result.success(pending.ok)
        }
    }

    fun send(context: Context, phone: String, text: String, sim: Int?, result: MethodChannel.Result) {
        if (context.checkSelfPermission(Manifest.permission.SEND_SMS) != PackageManager.PERMISSION_GRANTED) {
            result.success(false)
            return
        }
        register(context)
        val id = ++nextId
        val manager = manager(context, sim)
        val parts = manager.divideMessage(text)
        val sent = ArrayList(
            parts.indices.map { i ->
                PendingIntent.getBroadcast(
                    context,
                    id * 10 + i,
                    Intent(SENT).setPackage(context.packageName).putExtra("id", id),
                    PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_ONE_SHOT,
                )
            },
        )
        waiting[id] = Pending(result, parts.size)
        try {
            if (parts.size == 1) {
                manager.sendTextMessage(phone, null, text, sent[0], null)
            } else {
                manager.sendMultipartTextMessage(phone, null, parts, sent, null)
            }
        } catch (e: Exception) {
            waiting.remove(id)
            throw e
        }
    }

    private fun register(context: Context) {
        if (registered) return
        val filter = IntentFilter(SENT)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            context.registerReceiver(receiver, filter, Context.RECEIVER_NOT_EXPORTED)
        } else {
            context.registerReceiver(receiver, filter)
        }
        registered = true
    }

    /** Active SIMs with their carrier names. Needs READ_PHONE_STATE. */
    fun sims(context: Context): List<Map<String, Any>> {
        if (context.checkSelfPermission(Manifest.permission.READ_PHONE_STATE) != PackageManager.PERMISSION_GRANTED) {
            return emptyList()
        }
        val subscriptions = context.getSystemService(SubscriptionManager::class.java)
        return (subscriptions.activeSubscriptionInfoList ?: emptyList()).map {
            val name = it.carrierName?.toString().orEmpty().ifBlank { it.displayName?.toString().orEmpty() }
            mapOf("id" to it.subscriptionId, "name" to "شريحة ${it.simSlotIndex + 1}: $name")
        }
    }

    // The SIM the driver chose, else the phone's SMS SIM, else (when the phone is set
    // to "ask every time") the first active one.
    @Suppress("DEPRECATION")
    private fun manager(context: Context, sim: Int?): SmsManager {
        var id = sim ?: SubscriptionManager.getDefaultSmsSubscriptionId()
        if (id == SubscriptionManager.INVALID_SUBSCRIPTION_ID) {
            id = sims(context).firstOrNull()?.get("id") as Int? ?: id
        }
        val chosen = id != SubscriptionManager.INVALID_SUBSCRIPTION_ID
        return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            val base = context.getSystemService(SmsManager::class.java)
            if (chosen) base.createForSubscriptionId(id) else base
        } else {
            if (chosen) SmsManager.getSmsManagerForSubscriptionId(id) else SmsManager.getDefault()
        }
    }
}
