package eu.twonly

import android.content.Context
import io.sentry.Breadcrumb
import io.sentry.Sentry
import io.sentry.SentryEvent
import io.sentry.SentryLevel
import io.sentry.SentryOptions
import io.sentry.android.core.SentryAndroid

/** Application startup also runs for FCM, WorkManager and location services. */
object NativeErrorReporting {
    private const val PREFERENCES = "error_reporting"
    private const val CONSENT = "enabled"
    private const val DSN = "https://6b24a012c85144c9b522440a1d17d01c@glitchtip.twonly.eu/4"

    fun isAllowed(context: Context): Boolean = try {
        context.getSharedPreferences(PREFERENCES, Context.MODE_PRIVATE).getBoolean(CONSENT, false)
    } catch (_: Exception) {
        false
    }

    @Synchronized
    fun setEnabled(context: Context, enabled: Boolean) {
        check(context.getSharedPreferences(PREFERENCES, Context.MODE_PRIVATE)
            .edit().putBoolean(CONSENT, enabled).commit()) { "Could not save error reporting preference" }
        startIfAllowed(context)
    }

    @Synchronized
    fun startIfAllowed(context: Context) {
        val app = context.applicationContext
        if (!isAllowed(app)) {
            if (Sentry.isEnabled()) Sentry.close()
            return
        }
        if (Sentry.isEnabled()) return
        SentryAndroid.init(app) { options ->
            options.dsn = DSN
            options.environment = BuildConfig.BUILD_TYPE
            @Suppress("DEPRECATION")
            val info = app.packageManager.getPackageInfo(app.packageName, 0)
            options.release = "${app.packageName}@${info.versionName}+${androidx.core.content.pm.PackageInfoCompat.getLongVersionCode(info)}"
            options.dist = androidx.core.content.pm.PackageInfoCompat.getLongVersionCode(info).toString()
            options.isSendDefaultPii = false
            options.isEnableAutoSessionTracking = false
            options.isEnableNdk = true
            options.isEnableScopeSync = true
            options.setTag("native_component", "application")
            options.beforeSend = SentryOptions.BeforeSendCallback { event, _ ->
                filterEvent(app, event)
            }
        }
    }

    internal fun filterEvent(context: Context, event: SentryEvent): SentryEvent? {
        if (!isAllowed(context)) return null
        // Run after the SDK has extracted the throwable's exception chain.
        // JSONObject/SQLite messages can embed decrypted user data.
        if (event.getTag("native_operation") != null) {
            event.exceptions?.forEach { it.value = null }
        }
        return event
    }

    fun breadcrumb(context: Context, operation: String) {
        if (!isAllowed(context)) return
        Sentry.addBreadcrumb(Breadcrumb().apply {
            category = "native.background"
            message = operation
            level = SentryLevel.INFO
        })
    }

    fun failure(context: Context, operation: String, error: Throwable? = null) {
        if (!isAllowed(context)) return
        Sentry.withScope { scope ->
            scope.setTag("native_operation", operation)
            if (error != null) Sentry.captureException(error)
            else Sentry.captureMessage("Native background operation failed: $operation", SentryLevel.ERROR)
        }
    }

    /** Rust responses may contain SQL, paths or user data. Report only a fixed
     * category, and keep lifecycle cancellation as an ordinary retry. */
    internal fun failureReason(error: String?): String = when (error) {
            "Database operation cancelled; retry when active",
            "Native database admission cancelled",
            "Foreground database admission is closed; defer native work",
            "Native notification work owns the databases; defer maintenance",
            "Native maintenance owns the databases; defer notification work",
            "Database operation deferred until foreground",
            "Notification run cancelled",
            "Notification run is closing" -> "cancelled"
            "Notification run is closed or unknown" -> "notification_run_closed"
            "attempted to acquire a connection on a closed pool" -> "database_pool_closed"
            "pool timed out while waiting for an open connection" -> "database_pool_timeout"
            "main_key could not be loaded from the key_chain",
            "Storage error: database exists but master key could not be loaded from secure storage" -> "secure_storage"
            "background maintenance panicked",
            "notification worker panicked",
            "notification finalization panicked" -> "panic"
            else -> if (error == null) "unknown" else when (sqlitePrimaryCode(error)) {
                5 -> "database_locked"
                9 -> "database_interrupted"
                13 -> "storage_full"
                26 -> "database_not_readable"
                else -> when {
                    error.startsWith("API error code ") -> "api_error"
                    error.startsWith("error sending request") || error == "Not connected" ||
                        error == "API request timed out" -> "network"
                    else -> "unknown"
                }
            }
    }

    private val sqliteCode = Regex("""error returned from database: \(code: (\d+)\)""")

    /** sqlx reports SQLite's extended result code (e.g. 517 for a busy
     * snapshot); its low byte is the primary code the categories are keyed on. */
    private fun sqlitePrimaryCode(error: String): Int? =
        sqliteCode.find(error)?.groupValues?.get(1)?.toIntOrNull()?.and(0xff)

    fun rustFailure(context: Context, operation: String, error: String?, diagnostics: Map<String, Any> = emptyMap()) {
        if (!isAllowed(context)) return
        val reason = failureReason(error)
        // SQLite is only interrupted by cancelling the operation it runs in.
        if (reason == "cancelled" || reason == "database_interrupted" ||
            (operation == "notification_finalize" && reason == "notification_run_closed")) {
            breadcrumb(context, "${operation}_cancelled")
            return
        }
        Sentry.withScope { scope ->
            scope.setTag("native_operation", operation)
            scope.setTag("native_failure_reason", reason)
            if (diagnostics.isNotEmpty()) scope.setContexts("native_worker", diagnostics)
            scope.setFingerprint(listOf("native-background", operation, reason))
            Sentry.captureMessage("Native background operation failed: $operation ($reason)", SentryLevel.ERROR)
        }
    }
}
