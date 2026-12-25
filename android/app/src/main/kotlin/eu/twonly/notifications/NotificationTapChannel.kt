package eu.twonly.notifications

import android.app.NotificationChannel
import android.app.NotificationManager
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.provider.Settings
import android.os.Handler
import android.os.Looper
import androidx.core.app.NotificationCompat
import androidx.core.app.NotificationManagerCompat
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel

internal fun nativeNotificationId(value: String): Int = value.hashCode() and Int.MAX_VALUE

/** The single channel every twonly notification is posted on. */
internal const val NOTIFICATION_CHANNEL_ID = "twonly_messages_v2"
internal const val TEXT_MESSAGE_ID = "twonly_message_id"

internal fun suppressesConversationNotification(
    visibleConversationId: String?,
    addition: NativeNotificationAddition,
): Boolean = visibleConversationId != null && addition.conversationId == visibleConversationId &&
    addition.kind !in setOf("twonly", "image", "video", "audio", "story")

/** Retains unread entries when only part of a combined alert was opened. */
internal fun cancelNativeNotifications(context: Context, notificationIds: Collection<String>) {
    if (notificationIds.isEmpty()) return
    val ids = notificationIds.toSet()
    val manager = NotificationManagerCompat.from(context)
    val active = manager.activeNotifications
    ids.forEach { manager.cancel(nativeNotificationId(it)) }
    active.forEach { entry ->
        if (entry.notification.extras.getString(TEXT_MESSAGE_ID) in ids) {
            manager.cancel(entry.id)
            return@forEach
        }
        val style = NotificationCompat.MessagingStyle
            .extractMessagingStyleFromNotification(entry.notification) ?: return@forEach
        val remaining = style.messages.filter { it.extras.getString(TEXT_MESSAGE_ID) !in ids }
        if (remaining.size == style.messages.size) return@forEach
        if (remaining.isEmpty()) {
            manager.cancel(entry.id)
        } else {
            style.messages.clear()
            remaining.forEach(style::addMessage)
            val notification = NotificationCompat.Builder(context, entry.notification)
                .setStyle(style)
                .setNumber(remaining.size)
                .setOnlyAlertOnce(true)
                .build()
            manager.notify(entry.id, notification)
        }
    }
}

internal fun ensureNotificationChannel(context: Context) {
    if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
    val label = context.applicationInfo.loadLabel(context.packageManager).toString()
    val channel = NotificationChannel(
        NOTIFICATION_CHANNEL_ID,
        label,
        NotificationManager.IMPORTANCE_HIGH,
    )
    context.getSystemService(NotificationManager::class.java)
        .createNotificationChannel(channel)
}

/**
 * Opens the system page where the user picks sound and vibration for message
 * notifications. Android owns those once the channel exists, so twonly only
 * points there. Before channels (API < 26) the app's notification page is
 * the closest match.
 */
internal fun openNotificationChannelSettings(context: Context) {
    val intent = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
        // The page is empty for a channel that was never created.
        ensureNotificationChannel(context)
        Intent(Settings.ACTION_CHANNEL_NOTIFICATION_SETTINGS)
            .putExtra(Settings.EXTRA_APP_PACKAGE, context.packageName)
            .putExtra(Settings.EXTRA_CHANNEL_ID, NOTIFICATION_CHANNEL_ID)
    } else {
        Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS)
            .setData(Uri.fromParts("package", context.packageName, null))
    }
    context.startActivity(intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
}

/**
 * Forwards taps on natively rendered notifications into Flutter.
 *
 * Only opaque notification metadata travels across this channel; the route
 * itself is built in Dart so Kotlin never duplicates Flutter routing.
 */
object NotificationTapChannel {
    private const val CHANNEL = "eu.twonly/notificationTap"
    const val EXTRA_CONVERSATION_ID = "conversation_id"
    const val EXTRA_NOTIFICATION_KIND = "notification_kind"

    private var channel: MethodChannel? = null
    private var pendingConversationId: String? = null
    private var pendingNotificationKind: String? = null
    private var pendingLaunch = false
    @Volatile private var visibleConversationId: String? = null
    @Volatile private var applicationActive = false

    fun setApplicationActive(active: Boolean) {
        applicationActive = active
    }

    internal fun setVisibleConversation(conversationId: String?) {
        visibleConversationId = conversationId?.takeIf(String::isNotEmpty)
    }

    internal fun suppresses(addition: NativeNotificationAddition): Boolean =
        applicationActive && suppressesConversationNotification(visibleConversationId, addition)

    internal fun notificationArrived() {
        Handler(Looper.getMainLooper()).post {
            channel?.invokeMethod("onNotificationArrived", null)
        }
    }

    fun configure(flutterEngine: FlutterEngine, context: Context): () -> Unit =
        configure(flutterEngine.dartExecutor.binaryMessenger, context)

    internal fun configure(messenger: BinaryMessenger, context: Context): () -> Unit {
        val channel = MethodChannel(messenger, CHANNEL)
        channel.setMethodCallHandler { call, result ->
            when (call.method) {
                "setVisibleConversation" -> {
                    setVisibleConversation(call.argument<String>(EXTRA_CONVERSATION_ID))
                    result.success(null)
                }
                "consumeInitialNotification" -> {
                    val launched = pendingLaunch
                    val conversationId = pendingConversationId
                    val notificationKind = pendingNotificationKind
                    pendingLaunch = false
                    pendingConversationId = null
                    pendingNotificationKind = null
                    result.success(
                        if (launched) {
                            mapOf(
                                EXTRA_CONVERSATION_ID to conversationId,
                                EXTRA_NOTIFICATION_KIND to notificationKind,
                            )
                        } else {
                            null
                        },
                    )
                }
                "cancelNotifications" -> {
                    val notificationIds = call.argument<List<String>>("notification_ids").orEmpty()
                    cancelNativeNotifications(context.applicationContext, notificationIds)
                    result.success(null)
                }
                "openChannelSettings" -> {
                    openNotificationChannelSettings(context.applicationContext)
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }
        this.channel = channel
        return {
            // An old activity can detach after its replacement has configured
            // the channel, including on the same retained engine. It must not
            // unregister the replacement's method handler.
            if (this.channel === channel) {
                visibleConversationId = null
                channel.setMethodCallHandler(null)
                this.channel = null
            }
        }
    }

    /**
     * Records the launch intent before Flutter attaches. Called for both the
     * cold-start intent and every `onNewIntent`; a live channel is notified
     * immediately, otherwise the tap is buffered for `consumeInitialNotification`.
     */
    fun handleIntent(intent: Intent?) {
        if (intent?.hasExtra(EXTRA_CONVERSATION_ID) != true) return
        val conversationId =
            intent.getStringExtra(EXTRA_CONVERSATION_ID)?.takeIf(String::isNotEmpty)
        val notificationKind =
            intent.getStringExtra(EXTRA_NOTIFICATION_KIND)?.takeIf(String::isNotEmpty)
        // A tap must only route once, even if the activity is recreated with
        // the same intent after a configuration change.
        intent.removeExtra(EXTRA_CONVERSATION_ID)
        intent.removeExtra(EXTRA_NOTIFICATION_KIND)

        val channel = this.channel
        if (channel == null) {
            pendingLaunch = true
            pendingConversationId = conversationId
            pendingNotificationKind = notificationKind
            return
        }
        channel.invokeMethod(
            "onNotificationTapped",
            mapOf(
                EXTRA_CONVERSATION_ID to conversationId,
                EXTRA_NOTIFICATION_KIND to notificationKind,
            ),
        )
    }
}
