package app.basak.basak

import android.content.ContentValues
import android.content.Context
import android.media.RingtoneManager
import android.net.Uri
import android.os.Build
import android.os.Environment
import android.provider.MediaStore
import android.provider.OpenableColumns

/**
 * The shift alarm tone the driver chose: a phone alarm tone, the app's horn,
 * the app's own default tone, or an audio file of theirs.
 */
object Tone {
    private const val PREFS = "basak_shift"

    // res/raw/wake_up: the app's default tone. Used once a file with that name is bundled.
    private const val BUNDLED = "wake_up"

    private fun prefs(context: Context) = context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)

    private fun hasBundled(context: Context) =
        context.resources.getIdentifier(BUNDLED, "raw", context.packageName) != 0

    private fun raw(context: Context, name: String): Uri =
        Uri.parse("android.resource://${context.packageName}/raw/$name")

    /** "wake_up", "horn", "phone", or the content URI of the chosen tone. */
    private fun chosen(context: Context): String =
        prefs(context).getString("tone", null) ?: if (hasBundled(context)) BUNDLED else "phone"

    private fun readable(context: Context, uri: Uri): Boolean = try {
        context.contentResolver.openAssetFileDescriptor(uri, "r")?.use { true } ?: false
    } catch (e: Exception) {
        // A deleted file, or a tone that is no longer there. Ringtone settings URIs cannot be
        // opened like files on some phones, so those are kept.
        uri.authority == "settings"
    }

    fun uri(context: Context): Uri = when (val tone = chosen(context)) {
        "horn" -> raw(context, "bus_horn")
        BUNDLED -> if (hasBundled(context)) raw(context, BUNDLED) else Alerts.alarmSound(context)
        "phone" -> Alerts.alarmSound(context)
        else -> Uri.parse(tone).let { if (readable(context, it)) it else Alerts.alarmSound(context) }
    }

    fun info(context: Context): Map<String, Any> {
        val tone = chosen(context)
        val name = when (tone) {
            "horn" -> "زمور باصك"
            BUNDLED -> "قم يا عبد"
            "phone" -> "منبّه الموبايل"
            else -> prefs(context).getString("tone_name", null) ?: "من موبايلك"
        }
        return mapOf("name" to name, "bundled" to hasBundled(context))
    }

    fun choose(context: Context, id: String, name: String? = null) {
        prefs(context).edit().putString("tone", id).putString("tone_name", name).apply()
    }

    fun title(context: Context, uri: Uri): String =
        RingtoneManager.getRingtone(context, uri)?.getTitle(context) ?: "من موبايلك"

    /**
     * Copies a picked audio file to the phone's Alarms folder, so that the system can play it
     * for a notification. Returns its name, or null when this Android is too old for that.
     */
    fun saveFile(context: Context, source: Uri): String? {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q) return null
        val resolver = context.contentResolver
        var name = "نغمة"
        resolver.query(source, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)?.use {
            if (it.moveToFirst()) name = it.getString(0) ?: name
        }
        val values = ContentValues().apply {
            put(MediaStore.Audio.Media.DISPLAY_NAME, "basak-$name")
            put(MediaStore.Audio.Media.MIME_TYPE, resolver.getType(source) ?: "audio/mpeg")
            put(MediaStore.Audio.Media.RELATIVE_PATH, Environment.DIRECTORY_ALARMS)
            put(MediaStore.Audio.Media.IS_ALARM, 1)
            put(MediaStore.Audio.Media.IS_PENDING, 1)
        }
        val collection = MediaStore.Audio.Media.getContentUri(MediaStore.VOLUME_EXTERNAL_PRIMARY)
        val target = resolver.insert(collection, values) ?: return null
        resolver.openInputStream(source)!!.use { input ->
            resolver.openOutputStream(target)!!.use { output -> input.copyTo(output) }
        }
        resolver.update(target, ContentValues().apply { put(MediaStore.Audio.Media.IS_PENDING, 0) }, null, null)
        choose(context, target.toString(), name)
        return name
    }
}
