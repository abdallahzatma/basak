package app.basak.basak

import android.app.Service
import android.content.Intent
import android.os.IBinder

/** Runs only during a trip: warns the driver if the app is swiped away. */
class TripWatchService : Service() {
    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int) = START_NOT_STICKY

    override fun onTaskRemoved(rootIntent: Intent?) {
        Alerts.show(this, "وقف إرسال مكانك!", "سكّرت التطبيق والرحلة لسا شغالة. اكبس هون وافتحه")
        stopSelf()
    }
}
