package app.basak.basak

import android.content.Context
import android.app.Activity
import android.content.Intent
import android.media.RingtoneManager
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
    // The Dart call waiting for a tone picker to close.
    private var tonePick: MethodChannel.Result? = null

    private companion object {
        const val PICK_RINGTONE = 5101
        const val PICK_FILE = 5102
    }

    private fun startPick(result: MethodChannel.Result, intent: Intent, request: Int) {
        tonePick?.success(null)
        tonePick = result
        startActivityForResult(intent, request)
    }

    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        if (requestCode != PICK_RINGTONE && requestCode != PICK_FILE) {
            super.onActivityResult(requestCode, resultCode, data)
            return
        }
        val result = tonePick ?: return
        tonePick = null
        if (resultCode != Activity.RESULT_OK || data == null) return result.success(null)
        val context = applicationContext
        if (requestCode == PICK_RINGTONE) {
            @Suppress("DEPRECATION")
            val uri = data.getParcelableExtra<Uri>(RingtoneManager.EXTRA_RINGTONE_PICKED_URI)
                ?: return result.success(null)
            val name = Tone.title(context, uri)
            Tone.choose(context, uri.toString(), name)
            return result.success(name)
        }
        val source = data.data ?: return result.success(null)
        // Copying can take a moment, so not on the main thread.
        Thread {
            val name = try {
                Tone.saveFile(context, source)
            } catch (e: Exception) {
                null
            }
            runOnUiThread { result.success(name ?: "") }
        }.start()
    }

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
                    "testSound" -> {
                        Alerts.test(context, call.argument<Boolean>("driver") == true)
                        result.success(null)
                    }
                    "soundState" -> result.success(Alerts.soundState(context, call.argument<Boolean>("driver") == true))
                    "soundSettings" -> {
                        startActivity(Alerts.settingsIntent(context, call.argument<Boolean>("driver") == true))
                        result.success(null)
                    }
                    "maker" -> result.success(Build.MANUFACTURER)
                    "toneInfo" -> result.success(Tone.info(context))
                    "setTone" -> {
                        Tone.choose(context, call.argument<String>("id") ?: "phone")
                        result.success(null)
                    }
                    "pickRingtone" -> startPick(
                        result,
                        Intent(RingtoneManager.ACTION_RINGTONE_PICKER)
                            .putExtra(RingtoneManager.EXTRA_RINGTONE_TYPE, RingtoneManager.TYPE_ALARM)
                            .putExtra(RingtoneManager.EXTRA_RINGTONE_SHOW_SILENT, false),
                        PICK_RINGTONE,
                    )
                    // Null when cancelled, "" when the file could not be used.
                    "pickToneFile" -> startPick(
                        result,
                        Intent(Intent.ACTION_OPEN_DOCUMENT).addCategory(Intent.CATEGORY_OPENABLE).setType("audio/*"),
                        PICK_FILE,
                    )
                    "previewAlarm" -> {
                        ShiftAlarm.preview(context)
                        result.success(null)
                    }
                    "testAlarm" -> {
                        ShiftAlarm.testSoon(context)
                        result.success(null)
                    }
                    "shiftAlarm" -> {
                        ShiftAlarm.save(
                            context,
                            call.argument<List<Int>>("times") ?: emptyList(),
                            call.argument<List<Int>>("days") ?: emptyList(),
                            call.argument<Int>("lead") ?: 30,
                            call.argument<String>("kind") ?: "driver",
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
