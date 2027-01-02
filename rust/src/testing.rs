use crate::api::{ApiRuntime, Server};
use crate::bridge::api::{ApiConnectionState, ServerResult};
use crate::context::Context;
use crate::services::notifications::{self, NotificationAddition, NotificationBatch};
use libsignal_protocol::IdentityKeyPair;
use rand::SeedableRng;
use sha2::{Digest, Sha256};
use std::sync::Arc;
use tempfile::TempDir;
use tokio::time::{sleep, Duration};

mod monitor;

pub(crate) use monitor::capture_native_transfer;
pub use monitor::{
    capture_native_transfers, encrypt_feedback_log, importer_bearer, importer_media_id,
    random_bytes, seal_imported_memory, seal_recovery_server_key, upload_presigned_post,
    webp_image, GroupKey, ImporterPage, Login, NativeTransfer,
};

/// Installs the tracing subscriber shared by every integration test.
///
/// Logging is entirely opt-in through the environment: without `RUST_LOG` no
/// subscriber is installed at all, so a plain `cargo test` run stays quiet.
/// `RUST_LOG` selects the filter, and `NO_COLOR` (or `TWONLY_LOG_ANSI=0`)
/// switches the formatter from ansi to plain for CI logs.
///
/// Calling it more than once is a no-op, so every test can call it.
pub fn init_tracing() {
    let Ok(filter) = tracing_subscriber::EnvFilter::try_from_default_env() else {
        return;
    };

    let ansi = match std::env::var("TWONLY_LOG_ANSI") {
        Ok(value) => !matches!(value.trim(), "" | "0" | "false" | "no"),
        Err(_) => std::env::var_os("NO_COLOR").is_none_or(|value| value.is_empty()),
    };

    let subscriber = tracing_subscriber::fmt()
        .with_env_filter(filter)
        .with_ansi(ansi);

    let _ = if ansi {
        subscriber
            .event_format(crate::log::ShortEventFormatter::ansi())
            .try_init()
    } else {
        subscriber
            .event_format(crate::log::ShortEventFormatter::plain())
            .try_init()
    };
}

pub struct Tester {
    pub context: Arc<Context>,
    pub username: String,
    pub lang_code: String,
    pub is_ios: bool,
    pub user_id: i64,
    // drop will auto delete the folder
    _temp_dir: TempDir,
}

/// How long a tester may take to close its databases when it is dropped.
const CLOSE_TIMEOUT: Duration = Duration::from_secs(10);

impl Drop for Tester {
    /// Closes the tester's databases before the test ends.
    ///
    /// A pool that is only dropped leaves its connections to close on sqlx's
    /// worker threads in the background. When that runs into the exit of the
    /// test process, SQLCipher's exit-time cleanup frees the state those
    /// threads are still using and the process dies with SIGSEGV, after every
    /// test passed. Closing the pools here waits until each connection is
    /// closed. It needs the runtime to keep running the tasks that still hold
    /// a connection, hence the multi-thread runtime for these tests.
    fn drop(&mut self) {
        let Ok(handle) = tokio::runtime::Handle::try_current() else {
            return;
        };

        if handle.runtime_flavor() != tokio::runtime::RuntimeFlavor::MultiThread {
            eprintln!(
                "Tester needs #[tokio::test(flavor = \"multi_thread\")] to close its databases"
            );

            return;
        }

        let context = self.context.clone();

        tokio::task::block_in_place(|| {
            handle.block_on(async move {
                let close = async {
                    // Stop taking in work first, so nothing reopens a
                    // connection while the pools close.
                    let _ = ApiRuntime::close(&context).await;

                    let app_db = context.app_db.read().await.clone();

                    let rust_db = context.rust_db.read().await.clone();

                    tokio::join!(app_db.close(), rust_db.pool.close());
                };

                if tokio::time::timeout(CLOSE_TIMEOUT, close).await.is_err() {
                    eprintln!("Tester could not close its databases in {CLOSE_TIMEOUT:?}");
                }
            });
        });
    }
}

#[allow(dead_code)]
impl Tester {
    pub async fn set_contact_verified(&self, user_id: i64, verified: bool) -> anyhow::Result<()> {
        let database = self.context.app_db.read().await.clone();

        if verified {
            sqlx::query!(
                "INSERT INTO key_verifications(contact_id, type) VALUES (?, 'manual')",
                user_id,
            )
            .execute(&database.pool)
            .await?;
        } else {
            sqlx::query!(
                "DELETE FROM key_verifications WHERE contact_id = ? AND type = 'manual'",
                user_id,
            )
            .execute(&database.pool)
            .await?;
        }

        Ok(())
    }

    pub async fn wait_for_additional_data_message(
        &self, message_id: &str, sender_id: i64, message_type: &str, expected_data: &[u8],
    ) -> anyhow::Result<()> {
        for _ in 0..100 {
            let database = self.context.app_db.read().await.clone();

            let message = sqlx::query!(
                "SELECT sender_id, type, additional_message_data FROM messages WHERE message_id = \
                 ?",
                message_id,
            )
            .fetch_optional(&database.pool)
            .await?;

            if message.is_some_and(|message| {
                message.sender_id == Some(sender_id)
                    && message.r#type == message_type
                    && message.additional_message_data.as_deref() == Some(expected_data)
            }) {
                return Ok(());
            }

            sleep(Duration::from_millis(100)).await;
        }

        Err(anyhow::anyhow!(
            "additional-data message {message_id} from {sender_id} did not arrive"
        ))
    }

    pub async fn wait_for_shared_contact_verification(
        &self, contact_id: i64, verified_by: i64,
    ) -> anyhow::Result<()> {
        for _ in 0..100 {
            let database = self.context.app_db.read().await.clone();

            let exists = sqlx::query_scalar!(
                "SELECT EXISTS(SELECT 1 FROM key_verifications WHERE contact_id = ? AND type = \
                 'contactSharedByVerified' AND verified_by = ?)",
                contact_id,
                verified_by,
            )
            .fetch_one(&database.pool)
            .await?;

            if exists != 0 {
                return Ok(());
            }

            sleep(Duration::from_millis(100)).await;
        }

        Err(anyhow::anyhow!(
            "contact {contact_id} was not verified through {verified_by}"
        ))
    }

    pub async fn is_contact_verified(&self, contact_id: i64) -> anyhow::Result<bool> {
        let database = self.context.app_db.read().await.clone();

        Ok(
            crate::database::app::key_verifications::queries::is_verified(
                &mut *database.pool.acquire().await?,
                contact_id,
            )
            .await?,
        )
    }

    pub async fn wait_for_contact_state(
        &self, user_id: i64, accepted: bool, requested: bool,
    ) -> anyhow::Result<()> {
        for _ in 0..100 {
            let database = self.context.app_db.read().await.clone();

            let state = sqlx::query!(
                "SELECT accepted, requested FROM contacts WHERE user_id = ?",
                user_id
            )
            .fetch_optional(&database.pool)
            .await?;

            if state.is_some_and(|contact| {
                contact.accepted == i64::from(accepted) && contact.requested == i64::from(requested)
            }) {
                return Ok(());
            }

            sleep(Duration::from_millis(100)).await;
        }

        Err(anyhow::anyhow!(
            "contact {user_id} did not reach accepted={accepted}, requested={requested}"
        ))
    }

    pub async fn wait_for_contact_username(
        &self, user_id: i64, expected_username: &str,
    ) -> anyhow::Result<()> {
        for _ in 0..100 {
            let database = self.context.app_db.read().await.clone();

            let username =
                sqlx::query_scalar!("SELECT username FROM contacts WHERE user_id = ?", user_id)
                    .fetch_optional(&database.pool)
                    .await?;

            if let Some(username) = username {
                if username == expected_username {
                    return Ok(());
                }
            } else {
                tracing::info!("username is None for user_id={}", user_id);
            }

            sleep(Duration::from_millis(100)).await;
        }

        Err(anyhow::anyhow!(
            "contact {user_id} did not reach username={expected_username}"
        ))
    }

    pub async fn wait_for_text_message(
        &self, message_id: &str, sender_id: i64, expected_text: &str,
    ) -> anyhow::Result<()> {
        for _ in 0..100 {
            let database = self.context.app_db.read().await.clone();

            let message = sqlx::query!(
                "SELECT sender_id, content, is_deleted_from_sender FROM messages WHERE message_id \
                 = ?",
                message_id
            )
            .fetch_optional(&database.pool)
            .await?;

            if message.is_some_and(|message| {
                message.sender_id == Some(sender_id)
                    && message.content.as_deref() == Some(expected_text)
                    && message.is_deleted_from_sender == 0
            }) {
                return Ok(());
            }

            sleep(Duration::from_millis(100)).await;
        }

        Err(anyhow::anyhow!(
            "message {message_id} from {sender_id} did not contain {expected_text:?}"
        ))
    }

    pub async fn wait_for_message_ack_by_server(&self, message_id: &str) -> anyhow::Result<()> {
        for _ in 0..100 {
            let database = self.context.app_db.read().await.clone();

            let acknowledged_at = sqlx::query_scalar::<_, Option<i64>>(
                "SELECT ack_by_server FROM messages WHERE message_id = ?",
            )
            .bind(message_id)
            .fetch_optional(&database.pool)
            .await?
            .flatten();

            if acknowledged_at.is_some() {
                return Ok(());
            }

            sleep(Duration::from_millis(100)).await;
        }

        Err(anyhow::anyhow!(
            "message {message_id} was not acknowledged by the server"
        ))
    }

    pub async fn wait_for_reaction(
        &self, message_id: &str, sender_id: i64, emoji: &str,
    ) -> anyhow::Result<()> {
        for _ in 0..100 {
            let database = self.context.app_db.read().await.clone();

            let exists = sqlx::query_scalar!(
                "SELECT EXISTS(SELECT 1 FROM reactions WHERE message_id = ? AND sender_id = ? AND \
                 emoji = ?)",
                message_id,
                sender_id,
                emoji,
            )
            .fetch_one(&database.pool)
            .await?;

            if exists != 0 {
                return Ok(());
            }

            sleep(Duration::from_millis(100)).await;
        }

        Err(anyhow::anyhow!(
            "reaction {emoji:?} from {sender_id} did not arrive for message {message_id}"
        ))
    }

    pub async fn wait_for_reaction_deleted(
        &self, message_id: &str, sender_id: i64, emoji: &str,
    ) -> anyhow::Result<()> {
        for _ in 0..100 {
            let database = self.context.app_db.read().await.clone();

            let exists = sqlx::query_scalar!(
                "SELECT EXISTS(SELECT 1 FROM reactions WHERE message_id = ? AND sender_id = ? AND \
                 emoji = ?)",
                message_id,
                sender_id,
                emoji,
            )
            .fetch_one(&database.pool)
            .await?;

            if exists == 0 {
                return Ok(());
            }

            sleep(Duration::from_millis(100)).await;
        }

        Err(anyhow::anyhow!(
            "reaction {emoji:?} from {sender_id} was not deleted for message {message_id}"
        ))
    }

    pub async fn wait_for_message_deleted(&self, message_id: &str) -> anyhow::Result<()> {
        for _ in 0..100 {
            let database = self.context.app_db.read().await.clone();

            let deleted = sqlx::query_scalar!(
                "SELECT is_deleted_from_sender FROM messages WHERE message_id = ?",
                message_id
            )
            .fetch_optional(&database.pool)
            .await?;

            if deleted == Some(1) {
                return Ok(());
            }

            sleep(Duration::from_millis(100)).await;
        }

        Err(anyhow::anyhow!(
            "message {message_id} was not deleted by its sender"
        ))
    }

    pub async fn wait_for_group_exists(
        &self, group_id: &str, group_name: &str,
    ) -> anyhow::Result<()> {
        for _ in 0..100 {
            let database = self.context.app_db.read().await.clone();

            let row = sqlx::query!("SELECT group_name FROM groups WHERE group_id = ?", group_id)
                .fetch_optional(&database.pool)
                .await?;

            if row.is_some_and(|r| r.group_name == group_name) {
                return Ok(());
            }

            sleep(Duration::from_millis(100)).await;
        }

        Err(anyhow::anyhow!(
            "group {group_id} with name {group_name:?} did not appear"
        ))
    }

    /// Waits until a member's group public key has landed here.
    ///
    /// The key travels on its own message -- announced when the member learns
    /// of the group, or answered on request -- so it arrives after the group
    /// itself and cannot be assumed present the moment the group is.
    pub async fn wait_for_group_public_key(
        &self, group_id: &str, contact_id: i64,
    ) -> anyhow::Result<()> {
        for _ in 0..100 {
            let database = self.context.app_db.read().await.clone();

            let key = sqlx::query_scalar!(
                "SELECT group_public_key FROM group_members WHERE group_id = ? AND contact_id = ?",
                group_id,
                contact_id,
            )
            .fetch_optional(&database.pool)
            .await?
            .flatten();

            if key.is_some() {
                return Ok(());
            }

            sleep(Duration::from_millis(100)).await;
        }

        Err(anyhow::anyhow!(
            "group public key of {contact_id} in group {group_id} did not arrive"
        ))
    }

    /// Waits until this client lists `contact_id` in the group, as the
    /// receiver's membership check (`Group::is_member`) does. A new member
    /// learns the others only from the group server's state, which a refresh
    /// applies after the invitation itself; until then their messages are
    /// refused and come back only after the sender's resend window.
    pub async fn wait_for_group_member(
        &self, group_id: &str, contact_id: i64,
    ) -> anyhow::Result<()> {
        for _ in 0..100 {
            let database = self.context.app_db.read().await.clone();

            let is_member = sqlx::query_scalar::<_, i64>(
                "SELECT EXISTS(SELECT 1 FROM group_members WHERE group_id = ? AND contact_id = ?)",
            )
            .bind(group_id)
            .bind(contact_id)
            .fetch_one(&database.pool)
            .await?
                != 0;

            if is_member {
                return Ok(());
            }

            sleep(Duration::from_millis(100)).await;
        }

        Err(anyhow::anyhow!(
            "{contact_id} did not become a member of group {group_id}"
        ))
    }

    pub async fn wait_for_group_member_removed(
        &self, group_id: &str, contact_id: i64,
    ) -> anyhow::Result<()> {
        for _ in 0..100 {
            let database = self.context.app_db.read().await.clone();

            let state = sqlx::query_scalar!(
                "SELECT member_state FROM group_members WHERE group_id = ? AND contact_id = ?",
                group_id,
                contact_id,
            )
            .fetch_optional(&database.pool)
            .await?;

            match state {
                None => return Ok(()),
                Some(s) if s.as_deref() == Some("leftGroup") => return Ok(()),
                _ => {}
            }

            sleep(Duration::from_millis(100)).await;
        }

        Err(anyhow::anyhow!(
            "member {contact_id} was not removed from group {group_id}"
        ))
    }

    pub async fn wait_for_group_name(
        &self, group_id: &str, expected_name: &str,
    ) -> anyhow::Result<()> {
        for _ in 0..100 {
            let database = self.context.app_db.read().await.clone();

            let name =
                sqlx::query_scalar!("SELECT group_name FROM groups WHERE group_id = ?", group_id)
                    .fetch_optional(&database.pool)
                    .await?;

            if name.as_deref() == Some(expected_name) {
                return Ok(());
            }

            sleep(Duration::from_millis(100)).await;
        }

        Err(anyhow::anyhow!(
            "group {group_id} name did not update to {expected_name:?}"
        ))
    }

    pub async fn wait_for_group_left(&self, group_id: &str) -> anyhow::Result<()> {
        for _ in 0..100 {
            let database = self.context.app_db.read().await.clone();

            let left =
                sqlx::query_scalar!("SELECT left_group FROM groups WHERE group_id = ?", group_id)
                    .fetch_optional(&database.pool)
                    .await?;

            if left == Some(1) {
                return Ok(());
            }

            sleep(Duration::from_millis(100)).await;
        }

        Err(anyhow::anyhow!("group {group_id} was not marked as left"))
    }

    pub async fn new() -> anyhow::Result<Self> {
        let temp_dir = tempfile::tempdir()?;

        let db_dir = temp_dir.path().join("db");

        let data_dir = temp_dir.path().join("data");

        // No user.json yet: like a fresh install, the account's configuration
        // is only written once registration succeeds (see
        // `register_and_authenticate`). Registration refuses a process that
        // already has one.
        std::fs::create_dir_all(data_dir.join("keyvalue"))?;

        let context = Context::init_for_testing(db_dir, data_dir).await?;

        {
            let mut csprng = rand::rngs::StdRng::from_os_rng();

            let identity_pair = IdentityKeyPair::generate(&mut csprng);

            let registration_id: u32 = rand::Rng::random::<u32>(&mut csprng) & 0x7FFFFFFF;

            context
                .inject_test_signal_identity(
                    identity_pair.serialize().to_vec(),
                    registration_id as i64,
                )
                .await?;
        }

        let username = format!(
            "usr_{}",
            &uuid::Uuid::new_v4().to_string().replace("-", "")[..8]
        );

        Ok(Self {
            context,
            username,
            lang_code: "en".to_string(),
            is_ios: false,
            user_id: 0,
            _temp_dir: temp_dir,
        })
    }

    pub fn update_username(&mut self, new_username: String) -> anyhow::Result<()> {
        self.username = new_username.clone();

        let path = self
            ._temp_dir
            .path()
            .join("data")
            .join("keyvalue")
            .join("user.json");

        let content = std::fs::read_to_string(&path)?;

        let mut config: crate::user_config::UserConfig = serde_json::from_str(&content)?;

        config.username = new_username;

        config.avatar_counter += 1;

        std::fs::write(&path, serde_json::to_string(&config)?)?;

        Ok(())
    }

    /// Flips the receiver-side story notification setting, as the settings
    /// switch does.
    pub fn set_story_notifications(&self, enabled: bool) -> anyhow::Result<()> {
        let path = self
            ._temp_dir
            .path()
            .join("data")
            .join("keyvalue")
            .join("user.json");

        let content = std::fs::read_to_string(&path)?;

        let mut config: crate::user_config::UserConfig = serde_json::from_str(&content)?;

        config.story_notifications = enabled;

        std::fs::write(&path, serde_json::to_string(&config)?)?;

        Ok(())
    }

    pub fn update_profile(
        &mut self, new_username: Option<String>, new_display_name: Option<String>,
        new_avatar_svg: Option<String>,
    ) -> anyhow::Result<()> {
        let path = self
            ._temp_dir
            .path()
            .join("data")
            .join("keyvalue")
            .join("user.json");

        let content = std::fs::read_to_string(&path)?;

        let mut config: crate::user_config::UserConfig = serde_json::from_str(&content)?;

        if let Some(u) = new_username {
            self.username = u.clone();

            config.username = u;
        }

        if let Some(d) = new_display_name {
            config.display_name = d;
        }

        if let Some(a) = new_avatar_svg {
            config.avatar_svg = Some(a);
        }

        config.avatar_counter += 1;

        std::fs::write(&path, serde_json::to_string(&config)?)?;

        Ok(())
    }

    pub async fn wait_for_contact_display_name(
        &self, user_id: i64, expected_display_name: &str,
    ) -> anyhow::Result<()> {
        for _ in 0..100 {
            let database = self.context.app_db.read().await.clone();

            let display_name = sqlx::query_scalar!(
                "SELECT display_name FROM contacts WHERE user_id = ?",
                user_id
            )
            .fetch_optional(&database.pool)
            .await?
            .flatten();

            if display_name.as_deref() == Some(expected_display_name) {
                return Ok(());
            }

            sleep(Duration::from_millis(100)).await;
        }

        Err(anyhow::anyhow!(
            "contact {user_id} did not reach display_name={expected_display_name}"
        ))
    }

    pub async fn wait_for_contact_avatar_exists(&self, user_id: i64) -> anyhow::Result<()> {
        for _ in 0..100 {
            let database = self.context.app_db.read().await.clone();

            let avatar = sqlx::query_scalar!(
                "SELECT avatar_svg_compressed FROM contacts WHERE user_id = ?",
                user_id
            )
            .fetch_optional(&database.pool)
            .await?
            .flatten();

            if avatar.is_some() {
                return Ok(());
            }

            sleep(Duration::from_millis(100)).await;
        }

        Err(anyhow::anyhow!("contact {user_id} did not receive avatar"))
    }

    /// Reads the receiver's notification outbox through the very API the iOS
    /// Notification Service Extension and the Android worker call.
    pub async fn notification_batch(&self, locale: &str) -> anyhow::Result<NotificationBatch> {
        Ok(notifications::pending_batch(&self.context, locale).await?)
    }

    /// Waits until an undelivered notification of `kind` from `sender_id` is
    /// pending, and returns it. Incoming messages are committed asynchronously,
    /// so every notification assertion has to poll.
    pub async fn wait_for_notification(
        &self, kind: &str, sender_id: i64,
    ) -> anyhow::Result<NotificationAddition> {
        for _ in 0..100 {
            let batch = self.notification_batch(&self.lang_code).await?;

            if let Some(addition) = batch
                .additions
                .into_iter()
                .find(|addition| addition.kind == kind && addition.sender_id == sender_id)
            {
                return Ok(addition);
            }

            sleep(Duration::from_millis(100)).await;
        }

        Err(anyhow::anyhow!(
            "no pending {kind} notification from {sender_id} arrived"
        ))
    }

    /// Marks pending notifications as delivered, mirroring what the native
    /// layer does once it has actually scheduled them.
    pub async fn acknowledge_notifications(&self, event_ids: &[String]) -> anyhow::Result<()> {
        Ok(notifications::acknowledge_batch(&self.context, event_ids).await?)
    }

    pub async fn clear_notification_conversation(
        &self, conversation_id: &str,
    ) -> anyhow::Result<Vec<String>> {
        Ok(notifications::clear_conversation(&self.context, conversation_id).await?)
    }

    pub async fn clear_contact_request_notifications(&self) -> anyhow::Result<Vec<String>> {
        Ok(notifications::clear_contact_requests(&self.context).await?)
    }

    /// The value the running app pushes into the iOS app icon badge.
    pub async fn notification_badge_count(&self) -> anyhow::Result<i64> {
        Ok(notifications::badge_count(&self.context).await?)
    }

    /// Opens every message `sender_id` sent in the chat that is still
    /// unopened, as reading the whole chat in the app does.
    pub async fn open_received_messages(
        &self, group_id: &str, sender_id: i64,
    ) -> anyhow::Result<()> {
        let database = self.context.app_db.read().await.clone();

        let message_ids: Vec<String> = sqlx::query_scalar(
            "SELECT message_id FROM messages
             WHERE group_id = ? AND sender_id = ? AND opened_at IS NULL",
        )
        .bind(group_id)
        .bind(sender_id)
        .fetch_all(&database.pool)
        .await?;

        drop(database);

        if !message_ids.is_empty() {
            crate::services::messages::MessageService::new(&self.context)
                .notify_opened(sender_id, message_ids)
                .await?;
        }

        Ok(())
    }

    /// Number of rows the outbox holds for one receipt, used to prove that a
    /// redelivered envelope cannot notify twice.
    pub async fn notification_rows_for_event(&self, event_id: &str) -> anyhow::Result<i64> {
        let database = self.context.app_db.read().await.clone();

        Ok(sqlx::query_scalar!(
            "SELECT COUNT(*) FROM notification_outbox WHERE event_id = ?",
            event_id
        )
        .fetch_one(&database.pool)
        .await?)
    }

    /// Whether any receipt still open for `message_id` would ask the server to
    /// push the recipient again. A receipt outlives its delivery, so this is
    /// what proves a retransmission cannot re-alert somebody.
    pub async fn receipts_still_waking(&self, message_id: &str) -> anyhow::Result<i64> {
        let database = self.context.app_db.read().await.clone();

        Ok(sqlx::query_scalar!(
            "SELECT COUNT(*) FROM receipts WHERE message_id = ? AND wake_receiver = 1",
            message_id
        )
        .fetch_one(&database.pool)
        .await?)
    }

    pub async fn notification_rows_for_message(&self, message_id: &str) -> anyhow::Result<i64> {
        let database = self.context.app_db.read().await.clone();

        Ok(sqlx::query_scalar!(
            "SELECT COUNT(*) FROM notification_outbox WHERE message_id = ?",
            message_id
        )
        .fetch_one(&database.pool)
        .await?)
    }

    pub async fn set_contact_blocked(&self, user_id: i64, blocked: bool) -> anyhow::Result<()> {
        let database = self.context.app_db.read().await.clone();

        let blocked = i64::from(blocked);

        sqlx::query!(
            "UPDATE contacts SET blocked = ? WHERE user_id = ?",
            blocked,
            user_id
        )
        .execute(&database.pool)
        .await?;

        Ok(())
    }

    pub async fn wait_for_quoted_text_message(
        &self, message_id: &str, sender_id: i64, expected_text: &str, expected_quote_id: &str,
    ) -> anyhow::Result<()> {
        for _ in 0..100 {
            let database = self.context.app_db.read().await.clone();

            let message = sqlx::query!(
                "SELECT sender_id, content, quotes_message_id, is_deleted_from_sender FROM \
                 messages WHERE message_id = ?",
                message_id
            )
            .fetch_optional(&database.pool)
            .await?;

            if message.is_some_and(|message| {
                message.sender_id == Some(sender_id)
                    && message.content.as_deref() == Some(expected_text)
                    && message.quotes_message_id.as_deref() == Some(expected_quote_id)
                    && message.is_deleted_from_sender == 0
            }) {
                return Ok(());
            }

            sleep(Duration::from_millis(100)).await;
        }

        Err(anyhow::anyhow!(
            "message {message_id} with quote {expected_quote_id} did not arrive"
        ))
    }

    pub async fn wait_for_typing_indicator(
        &self, group_id: &str, contact_id: i64, is_typing: bool,
    ) -> anyhow::Result<()> {
        for _ in 0..100 {
            let database = self.context.app_db.read().await.clone();

            let state = sqlx::query!(
                "SELECT last_type_indicator FROM group_members WHERE group_id = ? AND contact_id \
                 = ?",
                group_id,
                contact_id,
            )
            .fetch_optional(&database.pool)
            .await?;

            if state.is_some_and(|row| row.last_type_indicator.is_some() == is_typing) {
                return Ok(());
            }

            sleep(Duration::from_millis(100)).await;
        }

        Err(anyhow::anyhow!(
            "typing indicator for contact {contact_id} in {group_id} did not reach \
             is_typing={is_typing}"
        ))
    }

    /// When `contact_id`'s typing announcement in `group_id` counts from, in
    /// seconds, as stored here: this device's arrival time for an online-only
    /// announcement, the sender's own clock for a queued one. `None` while
    /// they are not typing.
    pub async fn typing_indicator_at(
        &self, group_id: &str, contact_id: i64,
    ) -> anyhow::Result<Option<i64>> {
        let database = self.context.app_db.read().await.clone();

        Ok(sqlx::query_scalar!(
            "SELECT last_type_indicator FROM group_members WHERE group_id = ? AND contact_id = ?",
            group_id,
            contact_id,
        )
        .fetch_optional(&database.pool)
        .await?
        .flatten())
    }

    /// Sends `contact_id` a typing announcement for `group_id` stamped with
    /// `created_at_ms` instead of now, as a sender whose clock is off would.
    /// Without `online_only` it goes out the way older apps send it: queued,
    /// and kept until the receiver's delivery receipt.
    pub async fn send_typing_indicator_at(
        &self, group_id: &str, contact_id: i64, created_at_ms: i64, online_only: bool,
    ) -> anyhow::Result<()> {
        use prost::Message as _;

        let content = crate::api::proto::client::EncryptedContent {
            group_id: Some(group_id.to_owned()),
            typing_indicator: Some(crate::api::proto::client::encrypted_content::TypingIndicator {
                is_typing: true,
                created_at: created_at_ms,
                chat_closed: false,
                is_recording_audio: false,
                open_webxdc_instance: None,
            }),
            ..Default::default()
        };

        crate::api::messages::outgoing::send_c2c_message_to_contact()
            .ctx(&self.context)
            .contact_id(contact_id)
            .encrypted_content(content.encode_to_vec())
            .online_only(online_only)
            .blocking(true)
            .call()
            .await?;

        Ok(())
    }

    /// How many receipts to `contact_id` are still open here: sent or queued,
    /// but not confirmed by them. Above ten, `send_typing` sends nothing.
    pub async fn open_receipts_to(&self, contact_id: i64) -> anyhow::Result<i64> {
        let database = self.context.app_db.read().await.clone();

        Ok(sqlx::query_scalar!(
            "SELECT COUNT(*) FROM receipts WHERE contact_id = ?",
            contact_id
        )
        .fetch_one(&database.pool)
        .await?)
    }

    /// How many typing announcements to `contact_id` are still queued here.
    pub async fn queued_typing_indicators_to(&self, contact_id: i64) -> anyhow::Result<usize> {
        use prost::Message as _;

        let database = self.context.app_db.read().await.clone();

        let messages = sqlx::query_scalar!(
            "SELECT message FROM receipts WHERE contact_id = ?",
            contact_id
        )
        .fetch_all(&database.pool)
        .await?;

        // Queued receipts hold the content before it is encrypted.
        Ok(messages
            .iter()
            .filter_map(|message| crate::api::proto::client::Message::decode(message.as_slice()).ok())
            .filter_map(|message| message.encrypted_content)
            .filter_map(|content| {
                crate::api::proto::client::EncryptedContent::decode(content.as_slice()).ok()
            })
            .filter(|content| content.typing_indicator.is_some())
            .count())
    }

    /// Waits until no typing announcement to `contact_id` is queued here any
    /// more: an online-only one is gone after its single send attempt, a
    /// queued one once the receiver's delivery receipt came back.
    pub async fn wait_for_no_queued_typing_indicators(
        &self, contact_id: i64,
    ) -> anyhow::Result<()> {
        let mut queued = 0;

        for _ in 0..100 {
            queued = self.queued_typing_indicators_to(contact_id).await?;

            if queued == 0 {
                return Ok(());
            }

            sleep(Duration::from_millis(100)).await;
        }

        Err(anyhow::anyhow!(
            "{queued} typing indicators to contact {contact_id} are still queued"
        ))
    }

    /// Waits until `contact_id` is shown with `instance_id` open, or with no
    /// app open for `None`.
    pub async fn wait_for_open_webxdc(
        &self, group_id: &str, contact_id: i64, instance_id: Option<&str>,
    ) -> anyhow::Result<()> {
        for _ in 0..100 {
            let database = self.context.app_db.read().await.clone();

            let open = sqlx::query_scalar!(
                "SELECT open_webxdc_instance FROM group_members WHERE group_id = ? AND contact_id \
                 = ?",
                group_id,
                contact_id,
            )
            .fetch_optional(&database.pool)
            .await?;

            if open.is_some_and(|open| open.as_deref() == instance_id) {
                return Ok(());
            }

            sleep(Duration::from_millis(100)).await;
        }

        Err(anyhow::anyhow!(
            "the open app of contact {contact_id} in {group_id} did not become {instance_id:?}"
        ))
    }

    pub async fn wait_for_recording_audio(
        &self, group_id: &str, contact_id: i64, recording: bool,
    ) -> anyhow::Result<()> {
        for _ in 0..100 {
            let database = self.context.app_db.read().await.clone();

            let state = sqlx::query!(
                r#"SELECT last_type_indicator, recording_audio AS "recording_audio: bool"
                 FROM group_members WHERE group_id = ? AND contact_id = ?"#,
                group_id,
                contact_id,
            )
            .fetch_optional(&database.pool)
            .await?;

            if state.is_some_and(|row| {
                row.last_type_indicator.is_some() && row.recording_audio == recording
            }) {
                return Ok(());
            }

            sleep(Duration::from_millis(100)).await;
        }

        Err(anyhow::anyhow!(
            "voice recording indicator for contact {contact_id} in {group_id} did not reach \
             recording={recording}"
        ))
    }

    pub async fn wait_for_chat_closed(
        &self, group_id: &str, contact_id: i64,
    ) -> anyhow::Result<()> {
        for _ in 0..100 {
            let database = self.context.app_db.read().await.clone();

            let state = sqlx::query!(
                "SELECT last_chat_opened, last_type_indicator FROM group_members WHERE group_id = \
                 ? AND contact_id = ?",
                group_id,
                contact_id,
            )
            .fetch_optional(&database.pool)
            .await?;

            if state.is_some_and(|row| {
                row.last_chat_opened.is_none() && row.last_type_indicator.is_none()
            }) {
                return Ok(());
            }

            sleep(Duration::from_millis(100)).await;
        }

        Err(anyhow::anyhow!(
            "chat of contact {contact_id} in {group_id} was not reported as closed"
        ))
    }

    pub async fn wait_for_message_opened(&self, message_id: &str) -> anyhow::Result<()> {
        for _ in 0..100 {
            let database = self.context.app_db.read().await.clone();

            let opened = sqlx::query_scalar!(
                "SELECT opened_at FROM messages WHERE message_id = ?",
                message_id
            )
            .fetch_optional(&database.pool)
            .await?
            .flatten();

            if opened.is_some() {
                return Ok(());
            }

            sleep(Duration::from_millis(100)).await;
        }

        Err(anyhow::anyhow!(
            "message {message_id} was not marked as opened"
        ))
    }

    pub async fn wait_for_group_chat_deletion_time(
        &self, group_id: &str, expected_ms: i64,
    ) -> anyhow::Result<()> {
        for _ in 0..100 {
            let database = self.context.app_db.read().await.clone();

            let ms = sqlx::query_scalar!(
                "SELECT delete_messages_after_milliseconds FROM groups WHERE group_id = ?",
                group_id
            )
            .fetch_optional(&database.pool)
            .await?;

            if ms == Some(expected_ms) {
                return Ok(());
            }

            sleep(Duration::from_millis(100)).await;
        }

        Err(anyhow::anyhow!(
            "group {group_id} delete_messages_after_milliseconds did not reach {expected_ms}"
        ))
    }

    pub async fn wait_for_flame_counter(
        &self, group_id: &str, min_flame: i64,
    ) -> anyhow::Result<()> {
        for _ in 0..100 {
            let database = self.context.app_db.read().await.clone();

            let flame = sqlx::query_scalar!(
                "SELECT flame_counter FROM groups WHERE group_id = ?",
                group_id
            )
            .fetch_optional(&database.pool)
            .await?;

            if flame.is_some_and(|f| f >= min_flame) {
                return Ok(());
            }

            sleep(Duration::from_millis(100)).await;
        }

        Err(anyhow::anyhow!(
            "group {group_id} flame_counter did not reach {min_flame}"
        ))
    }

    pub async fn wait_for_media_stored(&self, message_id: &str) -> anyhow::Result<()> {
        for _ in 0..100 {
            let database = self.context.app_db.read().await.clone();

            let stored = sqlx::query_scalar!(
                "SELECT media_stored FROM messages WHERE message_id = ?",
                message_id
            )
            .fetch_optional(&database.pool)
            .await?;

            if stored == Some(1) {
                return Ok(());
            }

            sleep(Duration::from_millis(100)).await;
        }

        Err(anyhow::anyhow!(
            "message {message_id} was not marked as media_stored"
        ))
    }

    pub async fn wait_for_media_reopened(&self, message_id: &str) -> anyhow::Result<()> {
        for _ in 0..100 {
            let database = self.context.app_db.read().await.clone();

            let reopened = sqlx::query_scalar!(
                "SELECT media_reopened FROM messages WHERE message_id = ?",
                message_id
            )
            .fetch_optional(&database.pool)
            .await?;

            if reopened == Some(1) {
                return Ok(());
            }

            sleep(Duration::from_millis(100)).await;
        }

        Err(anyhow::anyhow!(
            "message {message_id} was not marked as media_reopened"
        ))
    }

    pub async fn wait_for_media_upload_state(
        &self, media_id: &str, expected_state: &str,
    ) -> anyhow::Result<()> {
        for _ in 0..100 {
            let database = self.context.app_db.read().await.clone();

            let state = sqlx::query_scalar!(
                "SELECT upload_state FROM media_files WHERE media_id = ?",
                media_id
            )
            .fetch_optional(&database.pool)
            .await?
            .flatten();

            if state.as_deref() == Some(expected_state) {
                return Ok(());
            }

            sleep(Duration::from_millis(100)).await;
        }

        Err(anyhow::anyhow!(
            "media {media_id} upload_state did not reach {expected_state}"
        ))
    }

    /// Desktop has no native scheduler. A fully prepared transfer must remain
    /// durable, with its slot and every request file intact for a later retry.
    pub async fn wait_for_prepared_upload_job(&self, media_id: &str) -> anyhow::Result<()> {
        for _ in 0..100 {
            let database = self.context.app_db.read().await.clone();
            let job = sqlx::query_as::<_, (String, String, String, String, String)>(
                "SELECT j.attachment_id, j.multipart_path, j.manifest_path, j.complete_body_path, \
                 j.native_descriptor_json FROM direct_media_upload_jobs j JOIN \
                 direct_media_upload_slots s ON s.attachment_id = j.attachment_id WHERE \
                 j.media_id = ? AND j.state = 'prepared' AND s.state = 'reserved'",
            )
            .bind(media_id)
            .fetch_optional(&database.pool)
            .await?;
            if let Some((attachment, multipart, manifest, complete, descriptor)) = job {
                let descriptor: serde_json::Value = serde_json::from_str(&descriptor)?;
                assert_eq!(descriptor["attachment_id"], attachment);
                for (role, path) in [
                    ("media", multipart),
                    ("manifest", manifest),
                    ("complete", complete),
                ] {
                    assert!(
                        std::path::Path::new(&path).is_file(),
                        "missing prepared {role} request"
                    );
                    assert_eq!(descriptor[role]["body_path"], path);
                    if role != "complete" {
                        assert!(std::fs::metadata(&path)?.len() > 0);
                    }
                }
                let count: i64 = sqlx::query_scalar(
                    "SELECT COUNT(*) FROM direct_media_upload_jobs WHERE media_id = ?",
                )
                .bind(media_id)
                .fetch_one(&database.pool)
                .await?;
                assert_eq!(count, 1, "retries must reuse the same prepared upload");
                return Ok(());
            }

            sleep(Duration::from_millis(100)).await;
        }

        Err(anyhow::anyhow!(
            "media {media_id} did not retain a complete prepared upload for native retry"
        ))
    }

    /// Proves that upload preparation ran: the authentication tag only exists
    /// once Rust has encrypted the plaintext for this send.
    pub async fn wait_for_media_encryption_mac(&self, media_id: &str) -> anyhow::Result<()> {
        for _ in 0..100 {
            let database = self.context.app_db.read().await.clone();

            let mac = sqlx::query_scalar!(
                "SELECT encryption_mac FROM media_files WHERE media_id = ?",
                media_id
            )
            .fetch_optional(&database.pool)
            .await?
            .flatten();

            if mac.is_some_and(|mac| mac.len() == 16) {
                return Ok(());
            }

            sleep(Duration::from_millis(100)).await;
        }

        Err(anyhow::anyhow!(
            "media {media_id} was never encrypted for upload"
        ))
    }

    /// The download state cycles quickly once Rust starts a real transfer, so
    /// assert on the capability the message actually delivered.
    pub async fn wait_for_media_download_token(
        &self, media_id: &str, expected: &[u8],
    ) -> anyhow::Result<()> {
        for _ in 0..100 {
            let database = self.context.app_db.read().await.clone();

            let token = sqlx::query_scalar!(
                "SELECT download_token FROM media_files WHERE media_id = ?",
                media_id
            )
            .fetch_optional(&database.pool)
            .await?
            .flatten();

            if token.as_deref() == Some(expected) {
                return Ok(());
            }

            sleep(Duration::from_millis(100)).await;
        }

        Err(anyhow::anyhow!(
            "media {media_id} did not receive the expected download token"
        ))
    }

    pub async fn wait_for_media_reupload_requested(
        &self, media_id: &str, contact_id: i64,
    ) -> anyhow::Result<()> {
        let expected = format!("[{contact_id}]");

        for _ in 0..100 {
            let database = self.context.app_db.read().await.clone();

            let requested_by = sqlx::query_scalar!(
                "SELECT reupload_requested_by FROM media_files WHERE media_id = ?",
                media_id
            )
            .fetch_optional(&database.pool)
            .await?
            .flatten();

            if requested_by.as_deref() == Some(expected.as_str()) {
                return Ok(());
            }

            sleep(Duration::from_millis(100)).await;
        }

        Err(anyhow::anyhow!(
            "media {media_id} was not marked as reupload-requested by {contact_id}"
        ))
    }

    pub async fn wait_for_media_download_state(
        &self, media_id: &str, expected_state: &str,
    ) -> anyhow::Result<()> {
        for _ in 0..100 {
            let database = self.context.app_db.read().await.clone();

            let state = sqlx::query_scalar!(
                "SELECT download_state FROM media_files WHERE media_id = ?",
                media_id
            )
            .fetch_optional(&database.pool)
            .await?
            .flatten();

            if state.as_deref() == Some(expected_state) {
                return Ok(());
            }

            sleep(Duration::from_millis(100)).await;
        }

        Err(anyhow::anyhow!(
            "media {media_id} download_state did not reach {expected_state}"
        ))
    }

    pub async fn wait_for_recovery_contacts_share(&self, contact_id: i64) -> anyhow::Result<()> {
        for _ in 0..100 {
            let database = self.context.app_db.read().await.clone();

            let share = sqlx::query_scalar!(
                "SELECT recovery_contacts_secret_share FROM contacts WHERE user_id = ?",
                contact_id
            )
            .fetch_optional(&database.pool)
            .await?;

            if share.is_some_and(|s| s.is_some()) {
                return Ok(());
            }

            sleep(Duration::from_millis(100)).await;
        }

        Err(anyhow::anyhow!(
            "contact {contact_id} did not receive recovery share"
        ))
    }

    pub async fn wait_for_recovery_last_heartbeat(&self, contact_id: i64) -> anyhow::Result<()> {
        for _ in 0..100 {
            let database = self.context.app_db.read().await.clone();

            let heartbeat = sqlx::query_scalar!(
                "SELECT recovery_last_heartbeat FROM contacts WHERE user_id = ?",
                contact_id
            )
            .fetch_optional(&database.pool)
            .await?;

            if heartbeat.is_some_and(|h| h.is_some()) {
                return Ok(());
            }

            sleep(Duration::from_millis(100)).await;
        }

        Err(anyhow::anyhow!(
            "contact {contact_id} did not record recovery heartbeat"
        ))
    }

    pub async fn wait_for_recovery_share_deleted(&self, contact_id: i64) -> anyhow::Result<()> {
        for _ in 0..100 {
            let database = self.context.app_db.read().await.clone();

            let share = sqlx::query_scalar!(
                "SELECT recovery_contacts_secret_share FROM contacts WHERE user_id = ?",
                contact_id
            )
            .fetch_optional(&database.pool)
            .await?;

            if share == Some(None) {
                return Ok(());
            }

            sleep(Duration::from_millis(100)).await;
        }

        Err(anyhow::anyhow!(
            "recovery share for contact {contact_id} was not deleted"
        ))
    }

    pub async fn register_and_authenticate(&mut self) -> anyhow::Result<()> {
        let ServerResult::Ok(pow) = Server::get_proof_of_work(&self.context).await? else {
            return Err(anyhow::anyhow!("got no proof of work"));
        };

        let proof_of_work = Tester::calculate_pow(&pow.prefix, pow.difficulty as usize);

        let user_id = Server::register(
            &self.context,
            self.username.clone(),
            proof_of_work,
            self.lang_code.clone(),
            self.is_ios,
        )
        .await?;

        let ServerResult::Ok(user_id) = user_id else {
            return Err(anyhow::anyhow!("got no user_id"));
        };

        self.user_id = user_id;

        // The app saves the new account's configuration right after the
        // server accepted the registration, never before it.
        self.write_initial_user_config()?;

        self.context.inject_test_user_id(user_id).await?;

        // Reload the API configuration so the new login_token/user_id is picked up by
        // the API Client
        ApiRuntime::reload_configuration(&self.context).await?;

        self.wait_until(ApiConnectionState::Authenticated).await?;

        Server::generate_and_upload_pqc_pre_keys(&self.context).await?;

        Ok(())
    }

    fn write_initial_user_config(&self) -> anyhow::Result<()> {
        let config = crate::user_config::UserConfig {
            app_version: 119,
            device_id: 1,
            can_use_login_token_for_auth: true,
            is_user_discovery_enabled: true,
            user_discovery_threshold: 3,
            user_discovery_share_promotion: true,
            typing_indicators: true,
            // What a real account starts with; `Default` would mute stories.
            story_notifications: true,
            ..Default::default()
        };

        std::fs::write(
            self._temp_dir
                .path()
                .join("data")
                .join("keyvalue")
                .join("user.json"),
            serde_json::to_string(&config)?,
        )?;

        Ok(())
    }

    pub fn is_valid(difficulty: usize, digest: &[u8]) -> bool {
        let bits = digest
            .iter()
            .map(|b| format!("{:08b}", b))
            .collect::<String>();

        bits.starts_with(&"0".repeat(difficulty))
    }

    pub fn calculate_pow(prefix: &str, difficulty: usize) -> i64 {
        let mut i = 0;

        loop {
            i += 1;

            let s = format!("{}{}", prefix, i);

            let mut hasher = Sha256::new();

            hasher.update(s.as_bytes());

            let digest = hasher.finalize();

            if Self::is_valid(difficulty, &digest) {
                return i;
            }
        }
    }

    /// Waits for the API connection to reach `required`.
    ///
    /// The budget is generous because this is the one wait that includes a
    /// live handshake: a full suite run opens dozens of websockets against the
    /// same development server at once, and a connect that queues behind them
    /// is slow rather than broken. Reaching the state ends the loop, so the
    /// budget costs nothing when the server is idle.
    pub async fn wait_until(&self, required: ApiConnectionState) -> anyhow::Result<()> {
        let mut state = ApiRuntime::connection_state(&self.context).await?;

        for _ in 0..1_200 {
            state = ApiRuntime::connection_state(&self.context).await?;

            if state == required {
                break;
            }

            sleep(Duration::from_millis(25)).await;
        }

        // An error rather than a panic: the monitor has to get to deleting
        // its accounts after a step failed.
        if state != required {
            anyhow::bail!("API should be in {required:?} and not in {state:?}");
        }

        Ok(())
    }
}

/// An HTTP client set up like the app's own (TLS roots, crypto provider), for
/// requests the monitor sends itself: routes the app's Rust core does not
/// call, such as the importer page's or the server's metrics.
pub fn http_client() -> anyhow::Result<reqwest::Client> {
    Ok(crate::api::http::client_builder().build()?)
}

/// The user configuration version a fresh install starts with,
/// `AppState.latestAppVersionId` in `lib/globals.dart`. Keep the two in step.
const APP_VERSION_ID: i64 = 120;

/// What the monitor needs beyond the integration tests: a client that starts
/// and registers the way a fresh install of the app does, so a server change
/// that breaks the app also breaks the monitor.
impl Tester {
    /// A fresh install. Unlike [`Tester::new`] no identity is injected:
    /// registration creates it, as it does in the app.
    pub async fn new_like_app(username: String) -> anyhow::Result<Self> {
        let temp_dir = tempfile::tempdir()?;

        let data_dir = temp_dir.path().join("data");

        std::fs::create_dir_all(data_dir.join("keyvalue"))?;

        let context = Context::init_for_testing(temp_dir.path().join("db"), data_dir).await?;

        Ok(Self {
            context,
            username,
            lang_code: "en".to_string(),
            is_ios: false,
            user_id: 0,
            _temp_dir: temp_dir,
        })
    }

    /// Registers the way the onboarding screen does (`register.view.dart`):
    /// proof of work, registration, then the new account's configuration is
    /// saved and the connection reloaded, which logs in with the login token.
    pub async fn register_like_app(&mut self, invite_code: Option<String>) -> anyhow::Result<()> {
        let pow = match Server::get_proof_of_work(&self.context).await? {
            ServerResult::Ok(pow) => pow,
            ServerResult::ErrorCode(code) => {
                anyhow::bail!("the server refused a proof of work, error code {code}")
            }
        };

        let proof_of_work = Tester::calculate_pow(&pow.prefix, pow.difficulty as usize);

        let user_id = match Server::register_with_invite_code(
            &self.context,
            self.username.clone(),
            proof_of_work,
            self.lang_code.clone(),
            self.is_ios,
            invite_code,
        )
        .await?
        {
            ServerResult::Ok(user_id) => user_id,
            ServerResult::ErrorCode(code) => {
                anyhow::bail!("the server refused the registration, error code {code}")
            }
        };

        self.user_id = user_id;

        // `UserConfigApi.create` followed by `UserService.save`.
        let config = crate::bridge::user_config::UserConfigApi::create(
            user_id,
            self.username.clone(),
            self.username.clone(),
            Some("profile".to_string()),
            APP_VERSION_ID,
        )
        .await?;

        crate::user_config::UserConfig::save_json(&self.context, &serde_json::to_string(&config)?)?;

        ApiRuntime::reload_configuration(&self.context).await?;

        self.wait_until(ApiConnectionState::Authenticated).await?;

        Ok(())
    }

    /// Takes the network away or gives it back, as the app does when the
    /// phone loses or regains its connection.
    pub async fn set_online(&self, online: bool) -> anyhow::Result<()> {
        ApiRuntime::set_network_available(&self.context, online).await?;

        Ok(())
    }

    /// Deletes the account on the server, as the account settings do, then
    /// closes the connection: the app stops using the account at that point,
    /// and a client that kept going would only log failed logins.
    pub async fn delete_account(&self) -> anyhow::Result<()> {
        match Server::delete_account(&self.context).await? {
            ServerResult::Ok(()) => {
                ApiRuntime::close(&self.context).await?;

                Ok(())
            }
            ServerResult::ErrorCode(code) => {
                anyhow::bail!("the server refused to delete the account, error code {code}")
            }
        }
    }

    /// The newest group that is not a direct chat, which is the one
    /// [`crate::services::groups::GroupService::create_group`] just created.
    pub async fn newest_group_id(&self) -> anyhow::Result<String> {
        let database = self.context.app_db.read().await.clone();

        let group_id: String = sqlx::query_scalar(
            "SELECT group_id FROM groups WHERE is_direct_chat = 0 ORDER BY rowid DESC LIMIT 1",
        )
        .fetch_one(&database.pool)
        .await?;

        Ok(group_id)
    }
}
