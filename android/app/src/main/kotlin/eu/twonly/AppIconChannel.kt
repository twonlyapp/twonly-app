package eu.twonly

import android.app.Activity
import android.app.ActivityManager
import android.content.ComponentName
import android.content.Context
import android.content.pm.PackageManager
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel

/// Switches the launcher icon. Each icon is an activity alias in the manifest,
/// and exactly one of them is enabled. Android keeps that choice across
/// updates, so it is not stored anywhere else.
///
/// Disabling the alias the app was started with closes its activity. So a new
/// icon waits in [pending] until the user leaves the app, which is also the
/// first time they could see it.
class AppIconChannel : FlutterPlugin, MethodChannel.MethodCallHandler {
    private var channel: MethodChannel? = null
    private lateinit var context: Context

    override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        context = binding.applicationContext
        channel = MethodChannel(binding.binaryMessenger, "eu.twonly/app_icon").also {
            it.setMethodCallHandler(this)
        }
    }

    override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        channel?.setMethodCallHandler(null)
        channel = null
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "get" -> result.success(pending ?: current(context))
            "set" -> {
                val icon = call.argument<String>("icon")
                if (icon !in ALIASES) {
                    result.error("unknown_icon", "Unknown app icon: $icon", null)
                    return
                }
                pending = icon
                result.success(null)
            }
            else -> result.notImplemented()
        }
    }

    companion object {
        private const val DEFAULT_ICON = "green"
        private val ALIASES = mapOf(
            DEFAULT_ICON to "MainActivity",
            "dark" to "AppIconDark",
            "white" to "AppIconWhite",
            "mint" to "AppIconMint",
        )
        private var pending: String? = null

        /// Call when [activity] stops. It also stops below a photo picker or
        /// another app's screen in its task; closing it then would lose the
        /// result, so the icon waits for the next time.
        fun applyPending(activity: Activity) {
            val icon = pending ?: return
            if (activity.isChangingConfigurations) return
            val manager = activity.getSystemService(ActivityManager::class.java)
            val covered = manager.appTasks.mapNotNull { it.taskInfo }.any {
                it.taskId == activity.taskId && it.numActivities > 1
            }
            if (covered) return
            pending = null
            try {
                // The new one first, so the app is never without a launcher entry.
                setEnabled(activity, icon, true)
                ALIASES.keys.filter { it != icon }.forEach { setEnabled(activity, it, false) }
            } catch (error: Exception) {
                android.util.Log.e("twonly", "Could not change the app icon", error)
            }
        }

        private fun component(context: Context, icon: String) =
            ComponentName(context.packageName, "eu.twonly.${ALIASES.getValue(icon)}")

        private fun isEnabled(context: Context, icon: String): Boolean =
            when (context.packageManager.getComponentEnabledSetting(component(context, icon))) {
                PackageManager.COMPONENT_ENABLED_STATE_DEFAULT -> icon == DEFAULT_ICON
                PackageManager.COMPONENT_ENABLED_STATE_ENABLED -> true
                else -> false
            }

        private fun current(context: Context): String =
            ALIASES.keys.firstOrNull { isEnabled(context, it) } ?: DEFAULT_ICON

        private fun setEnabled(context: Context, icon: String, enabled: Boolean) {
            if (isEnabled(context, icon) == enabled) return
            context.packageManager.setComponentEnabledSetting(
                component(context, icon),
                if (enabled) {
                    PackageManager.COMPONENT_ENABLED_STATE_ENABLED
                } else {
                    PackageManager.COMPONENT_ENABLED_STATE_DISABLED
                },
                PackageManager.DONT_KILL_APP,
            )
        }
    }
}
