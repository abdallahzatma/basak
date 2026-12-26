package app.basak.basak

import android.content.Context
import android.content.Intent
import android.net.ConnectivityManager
import android.net.NetworkCapabilities
import android.net.Uri
import android.os.Build
import android.provider.Settings
import android.telephony.SubscriptionManager
import android.telephony.TelephonyManager
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val context = applicationContext
        Alerts.busChannel(context)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "basak/device").setMethodCallHandler { call, result ->
            try {
                when (call.method) {
                    "dataOn" -> result.success(dataOn(context))
                    "openDataSettings" -> {
                        openDataSettings(context)
                        result.success(null)
                    }
                    "alert" -> {
                        Alerts.show(context, call.argument<String>("title") ?: "", call.argument<String>("text") ?: "")
                        result.success(null)
                    }
                    "notice" -> {
                        Alerts.notice(context, call.argument<String>("title") ?: "", call.argument<String>("text") ?: "")
                        result.success(null)
                    }
                    "shiftAlarm" -> {
                        ShiftAlarm.save(
                            context,
                            call.argument<List<Int>>("times") ?: emptyList(),
                            call.argument<List<Int>>("days") ?: emptyList(),
                            call.argument<Int>("lead") ?: 30,
                        )
                        result.success(null)
                    }
                    "clearAlert" -> {
                        Alerts.clear(context)
                        result.success(null)
                    }
                    "tripRunning" -> {
                        val service = Intent(context, TripWatchService::class.java)
                        if (call.argument<Boolean>("running") == true) startService(service) else stopService(service)
                        result.success(null)
                    }
                    "sendSms" -> Sms.send(
                        context,
                        call.argument<String>("phone") ?: "",
                        call.argument<String>("text") ?: "",
                        call.argument<Int>("sim"),
                        result,
                    )
                    "sims" -> result.success(Sms.sims(context))
                    // Opens the dialer with the number; the user presses call, so no permission is needed.
                    "dial" -> {
                        startActivity(Intent(Intent.ACTION_DIAL, Uri.fromParts("tel", call.argument<String>("phone") ?: "", null)))
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            } catch (e: Exception) {
                result.error("device", e.message, null)
            }
        }
    }

    // The mobile data switch (not signal strength), or a connected Wi-Fi.
    private fun dataOn(context: Context): Boolean {
        val connectivity = context.getSystemService(Context.CONNECTIVITY_SERVICE) as ConnectivityManager
        val capabilities = connectivity.getNetworkCapabilities(connectivity.activeNetwork)
        if (capabilities?.hasTransport(NetworkCapabilities.TRANSPORT_WIFI) == true) return true
        val airplane = Settings.Global.getInt(context.contentResolver, Settings.Global.AIRPLANE_MODE_ON, 0) != 0
        if (airplane) return false
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return true
        var telephony = context.getSystemService(Context.TELEPHONY_SERVICE) as TelephonyManager
        val subscription = SubscriptionManager.getDefaultDataSubscriptionId()
        if (subscription != SubscriptionManager.INVALID_SUBSCRIPTION_ID) {
            telephony = telephony.createForSubscriptionId(subscription)
        }
        return telephony.isDataEnabled
    }

    private fun openDataSettings(context: Context) {
        val action = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            Settings.Panel.ACTION_INTERNET_CONNECTIVITY
        } else {
            Settings.ACTION_WIRELESS_SETTINGS
        }
        startActivity(Intent(action))
    }
}
