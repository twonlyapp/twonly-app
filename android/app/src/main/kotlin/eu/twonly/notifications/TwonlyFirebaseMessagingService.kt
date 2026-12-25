package eu.twonly.notifications

import android.app.PendingIntent
import android.content.Intent
import android.util.Log
import androidx.core.app.NotificationCompat
import androidx.core.app.NotificationManagerCompat
import androidx.work.Data
import androidx.work.ExistingWorkPolicy
import androidx.work.OneTimeWorkRequestBuilder
import androidx.work.OutOfQuotaPolicy
import androidx.work.WorkManager
import com.google.firebase.messaging.FirebaseMessagingService
import com.google.firebase.messaging.RemoteMessage
import eu.twonly.TwonlyActivity
import eu.twonly.NativeErrorReporting
import eu.twonly.R
import eu.twonly.directmedia.DirectMediaPrepare
import io.flutter.plugins.firebase.messaging.FlutterFirebaseRegisteredLiveData
import java.util.UUID
import org.json.JSONObject

class TwonlyFirebaseMessagingService : FirebaseMessagingService() {
    override fun onMessageReceived(message: RemoteMessage) {
        Log.i(TAG, "Native push received: messageId=${message.messageId}, sentAtMs=${message.sentTime}")
        try {
            NativeNotificationBridge.logPushReceived(
                applicationContext.filesDir.absolutePath,
                message.messageId.orEmpty(),
                message.sentTime,
            )
        } catch (error: Throwable) {
            Log.w(TAG, "Could not persist native push arrival", error)
        }

        // Server side alerts (plan changes, passwordless recovery) carry a ready
        // made notification instead of the opaque wake-up envelope. Android only
        // presents those by itself while twonly is backgrounded, so dropping them
        // here loses every alert that arrives with the app open.
        message.notification?.let { notification ->
            showServerNotification(notification.title, notification.body)
            return
        }

        if (message.data["kind"] != "message_wakeup" || message.data["version"] != "1") {
            Log.w(TAG, "Ignoring unsupported opaque FCM payload")
            return
        }

        val request = OneTimeWorkRequestBuilder<TwonlyNotificationWorker>()
            .setInputData(Data.Builder().putString(INPUT_MESSAGE_ID, message.messageId).build())
            .setExpedited(OutOfQuotaPolicy.RUN_AS_NON_EXPEDITED_WORK_REQUEST)
            .build()
        WorkManager.getInstance(applicationContext).enqueueUniqueWork(
            // A previous push in retry backoff must not block a fresh wake-up.
            // Rust serializes database ownership and deduplicates alert rows.
            "$UNIQUE_WORK:${message.messageId ?: UUID.randomUUID()}",
            ExistingWorkPolicy.KEEP,
            request,
        )
    }

    override fun onRegistered(installationId: String) {
        var persisted = false
        try {
            val directory = applicationContext.filesDir.absolutePath
            val response = JSONObject(NativeNotificationBridge.storeFcmToken(directory, directory, installationId))
            check(response.optBoolean("ok")) { response.optString("error", "Token storage failed") }
            persisted = true
        } catch (error: Throwable) {
            NativeErrorReporting.failure(applicationContext, "fcm_token_storage", error)
            Log.e(TAG, "Could not persist the FCM registration in Rust", error)
        }
        if (!DirectMediaPrepare.registerFcmToken(applicationContext, refreshFromSdk = !persisted)) {
            Log.e(TAG, "Could not schedule FCM token registration")
        }
        // The manifest removes the plugin's own messaging service, which would
        // otherwise pass the ID on to Dart.
        FlutterFirebaseRegisteredLiveData.getInstance().postFid(installationId)
    }

    private fun showServerNotification(title: String?, body: String?) {
        if (title.isNullOrEmpty() && body.isNullOrEmpty()) return
        ensureNotificationChannel(applicationContext)
        val intent = Intent(applicationContext, TwonlyActivity::class.java).apply {
            flags = Intent.FLAG_ACTIVITY_CLEAR_TOP or Intent.FLAG_ACTIVITY_SINGLE_TOP
        }
        val pendingIntent = PendingIntent.getActivity(
            applicationContext,
            SERVER_ALERT_ID,
            intent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
        val notification = NotificationCompat.Builder(applicationContext, NOTIFICATION_CHANNEL_ID)
            .setSmallIcon(R.drawable.ic_launcher_foreground)
            .setContentTitle(title)
            .setContentText(body)
            .setStyle(NotificationCompat.BigTextStyle().bigText(body))
            .setPriority(NotificationCompat.PRIORITY_HIGH)
            .setAutoCancel(true)
            .setContentIntent(pendingIntent)
            .build()
        try {
            NotificationManagerCompat.from(applicationContext)
                .notify(SERVER_ALERT_ID, notification)
        } catch (error: SecurityException) {
            Log.w(TAG, "Notification permission is unavailable", error)
        }
    }

    private companion object {
        const val TAG = "TwonlyFCM"
        const val UNIQUE_WORK = "twonly-native-notification-drain"
        const val INPUT_MESSAGE_ID = "fcm_message_id"
        const val SERVER_ALERT_ID = 0x74776F01
    }
}
