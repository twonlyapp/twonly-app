package eu.twonly

import android.app.Application
import android.content.Context
import eu.twonly.directmedia.MediaPrepareWorker
import io.sentry.Sentry
import io.sentry.SentryEvent
import io.sentry.SentryOptions
import io.sentry.transport.NoOpTransport
import org.junit.After
import org.junit.Assert.*
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.annotation.Config

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [28], application = Application::class)
class NativeErrorReportingTest {
    private val context: Context get() = RuntimeEnvironment.getApplication()
    private val events = mutableListOf<SentryEvent>()

    @Before
    fun setUp() {
        context.getSharedPreferences("error_reporting", Context.MODE_PRIVATE).edit().clear().commit()
        Sentry.close()
        // No network, files or native crash handlers: inspect events at the
        // SDK boundary before they go into the no-op transport.
        Sentry.init { options ->
            options.dsn = "https://public@example.com/1"
            options.setTransportFactory(io.sentry.ITransportFactory { _, _ -> NoOpTransport.getInstance() })
            options.beforeSend = SentryOptions.BeforeSendCallback { event, _ ->
                NativeErrorReporting.filterEvent(context, event)?.also(events::add)
            }
        }
    }

    @After
    fun tearDown() {
        Sentry.close()
        context.getSharedPreferences("error_reporting", Context.MODE_PRIVATE).edit().clear().commit()
    }

    @Test
    fun missingConsentDisablesEvenAnAlreadyRunningSdk() {
        assertFalse(NativeErrorReporting.isAllowed(context))
        NativeErrorReporting.startIfAllowed(context)
        assertFalse(Sentry.isEnabled())
    }

    @Test
    fun malformedConsentDoesNotStartCrashHandling() {
        context.getSharedPreferences("error_reporting", Context.MODE_PRIVATE)
            .edit().putString("enabled", "true").commit()
        NativeErrorReporting.startIfAllowed(context)
        assertFalse(NativeErrorReporting.isAllowed(context))
        assertFalse(Sentry.isEnabled())
    }

    @Test
    fun handledWorkerFailuresRequireConsentAndKeepTheirOperationAndStack() {
        val error = IllegalStateException("test failure")
        NativeErrorReporting.failure(context, "media_preparation", error)
        assertTrue(events.isEmpty())

        NativeErrorReporting.setEnabled(context, true)
        NativeErrorReporting.failure(context, "media_preparation", error)
        assertEquals(1, events.size)
        assertEquals("media_preparation", events.single().getTag("native_operation"))
        assertEquals("IllegalStateException", events.single().exceptions!!.last().type)
        assertNull(events.single().exceptions!!.last().value)
        assertFalse(events.single().exceptions!!.last().stacktrace!!.frames!!.isEmpty())

        NativeErrorReporting.setEnabled(context, false)
        assertFalse(Sentry.isEnabled())
        assertFalse(NativeErrorReporting.isAllowed(context))
        NativeErrorReporting.failure(context, "notification_processing", error)
        assertEquals(1, events.size)
    }

    @Test
    fun rustFailureReportsOnlyTheOperation() {
        NativeErrorReporting.setEnabled(context, true)
        NativeErrorReporting.failure(context, "notification_processing")
        assertEquals("Native background operation failed: notification_processing", events.single().message!!.formatted)
        assertEquals("notification_processing", events.single().getTag("native_operation"))
    }

    @Test
    fun rustLifecycleCancellationDoesNotOpenAnIssue() {
        NativeErrorReporting.setEnabled(context, true)
        for (reason in listOf(
            "Database operation cancelled; retry when active",
            "Native database admission cancelled",
            "Database operation deferred until foreground",
            "Notification run cancelled",
            "Notification run is closing",
        )) {
            NativeErrorReporting.rustFailure(context, "notification_processing", reason)
        }
        assertTrue(events.isEmpty())
    }

    @Test
    fun mediaPreparationRetriesDatabaseHandoffsAfterPendingPasses() {
        NativeErrorReporting.setEnabled(context, true)
        for (error in listOf(
            "Foreground database admission is closed; defer native work",
            "Native notification work owns the databases; defer maintenance",
            "Database operation cancelled; retry when active",
        )) {
            assertTrue(MediaPrepareWorker.shouldRetryPreparation(6, error))
            NativeErrorReporting.rustFailure(context, "media_preparation", error)
        }
        assertTrue(events.isEmpty())
        assertTrue(MediaPrepareWorker.shouldRetryPreparation(4, "unexpected"))
        assertFalse(MediaPrepareWorker.shouldRetryPreparation(5, "unexpected"))
    }

    @Test
    fun rustFailuresGroupByOperationAndSafeReasonWithoutSendingRawData() {
        NativeErrorReporting.setEnabled(context, true)
        for ((error, reason) in listOf(
            "attempted to acquire a connection on a closed pool" to "database_pool_closed",
            "pool timed out while waiting for an open connection" to "database_pool_timeout",
            "background maintenance panicked" to "panic",
            "main_key could not be loaded from the key_chain" to "secure_storage",
            "SELECT private-message FROM contacts WHERE user_id = 123" to "unknown",
            "private-message cancelled" to "unknown",
            "Notification run is closed or unknown" to "notification_run_closed",
            null to "unknown",
        )) {
            NativeErrorReporting.rustFailure(context, "media_preparation", error)
            val event = events.last()
            assertEquals(reason, event.getTag("native_failure_reason"))
            assertEquals(listOf("native-background", "media_preparation", reason), event.fingerprints)
            assertEquals("Native background operation failed: media_preparation ($reason)", event.message!!.formatted)
            assertFalse(event.message!!.formatted!!.contains("private-message"))
        }
        assertEquals(8, events.size)
    }

    @Test
    fun closedNotificationRunIsDeferredOnlyDuringFinalization() {
        NativeErrorReporting.setEnabled(context, true)
        NativeErrorReporting.rustFailure(context, "notification_finalize", "Notification run is closed or unknown")
        assertTrue(events.isEmpty())
        NativeErrorReporting.rustFailure(context, "notification_processing", "Notification run is closed or unknown")
        assertEquals(1, events.size)
        assertEquals("notification_run_closed", events.single().getTag("native_failure_reason"))
    }

    @Test
    fun interruptedDatabaseWorkIsDeferred() {
        NativeErrorReporting.setEnabled(context, true)
        NativeErrorReporting.rustFailure(context, "outbox_flush", "error returned from database: (code: 9) interrupted")
        assertTrue(events.isEmpty())
    }

    @Test
    fun rustFailuresStillRequireConsent() {
        NativeErrorReporting.rustFailure(context, "media_preparation", "background maintenance panicked")
        assertTrue(events.isEmpty())
    }

    @Test
    fun databaseAndTransportFailuresCarrySafeCategoriesAndWorkerState() {
        NativeErrorReporting.setEnabled(context, true)
        for ((error, reason) in listOf(
            "error returned from database: (code: 5) database is locked" to "database_locked",
            "error returned from database: (code: 517) database is locked" to "database_locked",
            "error returned from database: (code: 261) database is locked" to "database_locked",
            "error returned from database: (code: 3594) disk I/O error" to "unknown",
            "error returned from database: (code: 13) database or disk is full" to "storage_full",
            "error returned from database: (code: 26) file is not a database" to "database_not_readable",
            "API error code 500 private-response" to "api_error",
            "error sending request for url (https://private.example/secret)" to "network",
        )) {
            val diagnostics = mapOf("attempt" to 2, "elapsed_ms" to 900L, "batch_present" to false)
            NativeErrorReporting.rustFailure(context, "notification_processing", error, diagnostics)
            val event = events.last()
            assertEquals(reason, event.getTag("native_failure_reason"))
            assertEquals(diagnostics, event.contexts["native_worker"])
            assertFalse(event.message!!.formatted!!.contains("private"))
            assertFalse(event.message!!.formatted!!.contains("secret"))
        }
    }
}
