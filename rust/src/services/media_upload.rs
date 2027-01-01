/*
 * Copyright (c) 2026, Tobias Müller git@tsmr.eu
 *
 */

//! Rust-owned media upload lifecycle.
//!
//! Everything that decides *what* happens to an outgoing media file lives here:
//! key generation, message fan-out rows, upload-state transitions, retry and
//! reupload policy, orphan cleanup, and handing the prepared transfer to the
//! platform background uploader.

use crate::api::proto::client::EncryptedContent;
use crate::context::Context;
use crate::database::app::groups::native::Group;
use crate::database::app::mediafiles::native::MediaFile;
use crate::error::{Result, TwonlyError};
use crate::native::{gallery, prepare, video};
use crate::services::direct_media_upload::{DirectMediaUploadService, MAX_ATTACHMENT_DISPATCHES};
use crate::services::mediafiles::MediaFileService;
use crate::services::messages::MessageService;
use crate::services::stories::{self, StoryAudience};
use crate::services::temp_media_cleanup::TempOwner;
use crate::services::{media_codec, media_exif, temp_media_cleanup};
use crate::user_config::UserConfig;
use crate::utils::new_uuid_v7;
use prost::Message as _;
use rand::RngCore;
use sqlx::FromRow;
use std::collections::HashMap;
use std::io::Read;
use std::path::Path;
use std::sync::{Arc, LazyLock, Mutex as SyncMutex};
use tokio::sync::{Mutex, Semaphore};

/// A media file with no source bytes and no referencing message is only deleted
/// once it is old enough that no in-flight editor can still be holding it.
const ORPHAN_GRACE_SECONDS: i64 = 60 * 60;

/// Matches the Dart retransmission window: a media file that already failed
/// twice is not retried more than once every six hours.
const RETRANSMISSION_BACKOFF_SECONDS: i64 = 6 * 60 * 60;

/// The server needs a moment to hand queued messages to the recipient before a
/// marked receipt is worth retrying.
const RETRY_MARK_GRACE_SECONDS: i64 = 20;

/// How long the server keeps an upload before deleting it (`UPLOAD_LIFETIME` in
/// twonly-server, the same as its mailbox retention). Media nobody received by
/// then can no longer be delivered.
pub(crate) const SERVER_UPLOAD_LIFETIME_SECONDS: i64 = 60 * 24 * 60 * 60;

static MEDIA_LOCKS: LazyLock<SyncMutex<HashMap<String, Arc<Mutex<()>>>>> =
    LazyLock::new(|| SyncMutex::new(HashMap::new()));

/// Backfilling a missing preview decodes a full-resolution photo, so only one
/// runs at a time: a gallery screen asking for every tile it shows would
/// otherwise decode that many photos in parallel. Re-checking the file after
/// the wait also keeps two tiles from writing the same thumbnail. The send path
/// does not take this permit — a capture must not queue behind a backfill.
static THUMBNAIL_BACKFILL: Semaphore = Semaphore::const_new(1);

/// One media file is only ever prepared by one task. Preparation reserves a
/// slot, encrypts, and writes request files, so a second concurrent run would
/// burn a slot and leave orphaned jobs behind.
pub(crate) fn media_lock(media_id: &str) -> Arc<Mutex<()>> {
    let mut locks = MEDIA_LOCKS
        .lock()
        .unwrap_or_else(|error| error.into_inner());

    locks.entry(media_id.to_owned()).or_default().clone()
}

#[derive(FromRow, Clone)]

struct MediaRow {
    media_id: String,
    media_type: String,
    upload_state: Option<String>,
    requires_authentication: i64,
    is_draft_media: i64,
    is_widget_media: i64,
    display_limit_in_milliseconds: Option<i64>,
    reupload_requested_by: Option<String>,
    reupload_targets: Option<String>,
    remove_audio: Option<i64>,
    trim_start_ms: Option<i64>,
    trim_end_ms: Option<i64>,
    created_at: i64,
}

#[derive(serde::Serialize, serde::Deserialize, PartialEq, Eq)]

pub(crate) struct MediaReuploadTarget {
    pub contact_id: i64,
    pub message_id: String,
}

#[derive(FromRow)]

struct GalleryLocationRow {
    location_status: Option<String>,
    location_deadline_at: Option<i64>,
    location_latitude: Option<f64>,
    location_longitude: Option<f64>,
    location_accuracy: Option<f64>,
    gallery_export_pending: i64,
}

/// Why a media send stopped at `fileLimitReached`, for the chat entry to show.
pub struct MediaSizeReport {
    /// The encoded media as it sits on disk, while it is still there.
    pub media_bytes: Option<i64>,
    /// The largest single object the user's plan accepts.
    pub limit_bytes: Option<i64>,
}

/// The download token a stored media envelope carries. A queued receipt keeps
/// its content in plaintext until it is sent; older receipts stored the content
/// itself rather than the message around it.
pub(crate) fn stored_download_token(message: &[u8]) -> Option<Vec<u8>> {
    fn token(content: EncryptedContent) -> Option<Vec<u8>> {
        content
            .media
            .or_else(|| content.story.and_then(|story| story.media))?
            .download_token
    }

    crate::api::proto::client::Message::decode(message)
        .ok()
        .and_then(|message| message.encrypted_content)
        .and_then(|content| EncryptedContent::decode(content.as_slice()).ok())
        .and_then(token)
        .or_else(|| EncryptedContent::decode(message).ok().and_then(token))
}

#[derive(FromRow)]

struct RetransmissionReceipt {
    receipt_id: String,
    contact_id: i64,
    message_id: Option<String>,
    message: Vec<u8>,
    mark_for_retry_after_accepted: Option<i64>,
    ack_by_server_at: Option<i64>,
    retry_count: i64,
    last_retry: Option<i64>,
}

pub struct MediaUploadService {
    ctx: Arc<Context>,
}

impl MediaUploadService {
    pub fn new(ctx: &Arc<Context>) -> Self {
        Self { ctx: ctx.clone() }
    }

    /// Creates the media row and its content-encryption material. The row is
    /// the only durable handle the UI needs; every later step is addressed by
    /// its media id.
    pub async fn initialize(
        &self, media_type: String, display_limit_in_milliseconds: Option<i64>, is_draft_media: bool,
    ) -> Result<String> {
        // The UI historically passed seconds in some places and milliseconds in
        // others; anything below a second can only have meant seconds.
        let display_limit =
            display_limit_in_milliseconds.map(
                |limit| {
                    if limit < 1_000 {
                        limit * 1_000
                    } else {
                        limit
                    }
                },
            );

        let mut encryption_key = vec![0_u8; 32];

        rand::rng().fill_bytes(&mut encryption_key);

        let mut encryption_nonce = vec![0_u8; 12];

        rand::rng().fill_bytes(&mut encryption_nonce);

        let media_id = new_uuid_v7();

        // Share intents can arrive while the activity is suspended. Keep the
        // identity/key material stable across retired foreground epochs and
        // retry only this atomic database step, never a committed initializer.
        self.ctx
            .foreground_database_call(|| async {
                let database = self.ctx.app_db.read().await.clone();

                let mut transaction = database.pool.begin().await?;

                sqlx::query!("UPDATE media_files SET is_draft_media = 0 WHERE is_draft_media = 1")
                    .execute(&mut *transaction)
                    .await?;

                sqlx::query!(
                    r#"INSERT INTO media_files
               (media_id, type, upload_state, display_limit_in_milliseconds,
                encryption_key, encryption_nonce, is_draft_media)
               VALUES (?, ?, 'initialized', ?, ?, ?, ?)"#,
                    &media_id,
                    &media_type,
                    display_limit,
                    &encryption_key,
                    &encryption_nonce,
                    i64::from(is_draft_media)
                )
                .execute(&mut *transaction)
                .await?;

                transaction.commit().await?;

                Ok(())
            })
            .await?;

        // Location initialization is idempotent and has its own admission, so
        // a pause here cannot replay the media row creation above.
        self.ctx
            .foreground_database_call(|| {
                crate::services::location_metadata::initialize_for_media(&self.ctx, &media_id)
            })
            .await?;

        Ok(media_id)
    }

    /// Turns an edited media file into one outgoing message per selected group,
    /// plus one hidden story row per contact `story` reaches, and hands the
    /// send to the background uploader. Everything shares one upload.
    pub async fn insert_into_messages(
        &self, media_id: String, group_ids: Vec<String>, additional_message_data: Option<Vec<u8>>,
        widget_only: bool, story: Option<StoryAudience>,
    ) -> Result<()> {
        let database = self.ctx.app_db.read().await.clone();

        let now = chrono::Utc::now().timestamp();

        let mut transaction = database.pool.begin().await?;

        let story_recipients = match &story {
            Some(audience) => {
                if let Some(bytes) = additional_message_data.as_deref() {
                    let metadata = crate::api::proto::client::AdditionalMessageData::decode(bytes)?;
                    if let Some(deadline) = metadata.story_expires_at_ms {
                        if deadline <= now.saturating_mul(1_000)
                            || deadline
                                > now
                                    .saturating_add(stories::MAX_STORY_LIFETIME_SECONDS)
                                    .saturating_mul(1_000)
                        {
                            return Err(TwonlyError::Generic(
                                "story deadline must be within the next 30 days".into(),
                            ));
                        }
                    }
                }
                let (media_type, requires_authentication) = sqlx::query!(
                    "SELECT type AS media_type, requires_authentication FROM media_files WHERE \
                     media_id = ?",
                    &media_id
                )
                .map(|row| (row.media_type, row.requires_authentication))
                .fetch_optional(&mut *transaction)
                .await?
                .ok_or_else(|| TwonlyError::Generic(format!("media {media_id} does not exist")))?;

                // A story replays for everybody until it expires, which is the
                // opposite of what a twonly-protected send promises.
                if widget_only
                    || requires_authentication != 0
                    || !matches!(media_type.as_str(), "image" | "video")
                {
                    return Err(TwonlyError::Generic(
                        "stories take an unprotected image or video".into(),
                    ));
                }

                stories::resolve_audience(&mut transaction, audience, now).await?
            }
            None => Vec::new(),
        };

        // The server takes a bounded number of recipients per upload. Refusing
        // here keeps the media from being retried against that limit forever.
        let mut dispatches = story_recipients.len();

        for group_id in &group_ids {
            dispatches += sqlx::query_scalar!(
                r#"SELECT COUNT(*) FROM group_members gm
                   JOIN contacts c ON c.user_id = gm.contact_id
                   WHERE gm.group_id = ? AND c.account_deleted = 0
                     AND (gm.member_state IS NULL OR gm.member_state != 'leftGroup')"#,
                group_id
            )
            .fetch_one(&mut *transaction)
            .await? as usize;
        }

        if dispatches == 0 {
            return Err(TwonlyError::Generic("media send has no recipients".into()));
        }

        if dispatches > MAX_ATTACHMENT_DISPATCHES {
            return Err(TwonlyError::TooManyRecipients {
                count: dispatches,
                limit: MAX_ATTACHMENT_DISPATCHES,
            });
        }

        if widget_only {
            let media = sqlx::query!(
                "SELECT type AS media_type, display_limit_in_milliseconds FROM media_files WHERE \
                 media_id = ?",
                &media_id
            )
            .map(|row| (row.media_type, row.display_limit_in_milliseconds))
            .fetch_optional(&mut *transaction)
            .await?
            .ok_or_else(|| TwonlyError::Generic(format!("media {media_id} does not exist")))?;

            if media.0 != "image" || media.1.is_some() {
                return Err(TwonlyError::Generic(
                    "widget sends require an unlimited image".into(),
                ));
            }

            sqlx::query!(
                "UPDATE media_files SET is_widget_media = 1 WHERE media_id = ?",
                &media_id
            )
            .execute(&mut *transaction)
            .await?;
        }

        sqlx::query!("UPDATE media_files SET is_draft_media = 0 WHERE is_draft_media = 1")
            .execute(&mut *transaction)
            .await?;

        for group_id in &group_ids {
            let members = sqlx::query!(
                r#"SELECT gm.contact_id, c.account_deleted
                   FROM group_members gm
                   JOIN contacts c ON c.user_id = gm.contact_id
                   WHERE gm.group_id = ?"#,
                group_id
            )
            .map(|row| (row.contact_id, row.account_deleted))
            .fetch_all(&mut *transaction)
            .await?;

            if widget_only
                && (members.len() != 1
                    || sqlx::query_scalar!(
                        "SELECT widget_sharing_allowed FROM contacts WHERE user_id = ?",
                        members.first().map(|member| member.0).unwrap_or_default()
                    )
                    .fetch_optional(&mut *transaction)
                    .await?
                    .unwrap_or(0)
                        == 0)
            {
                return Err(TwonlyError::Generic(
                    "recipient has not granted widget sharing".into(),
                ));
            }

            // A direct chat whose only peer deleted their account has nobody
            // left to receive the media.
            if members.len() == 1 && members[0].1 != 0 {
                tracing::warn!(group_id, "skipping media send to a deleted account");

                continue;
            }

            let message_id = new_uuid_v7();

            sqlx::query!(
                r#"INSERT INTO messages
                   (group_id, message_id, type, media_id, additional_message_data,
                    is_widget_media, created_at)
                   VALUES (?, ?, 'media', ?, ?, ?, ?)"#,
                group_id,
                &message_id,
                &media_id,
                additional_message_data.as_deref(),
                widget_only,
                now
            )
            .execute(&mut *transaction)
            .await?;

            Group::increase_last_message_exchange(&mut transaction, group_id, now).await?;

            Group::record_media_exchange(&mut transaction, group_id, false, now).await?;

            Group::record_text_or_media(&mut transaction, group_id, now).await?;
        }

        // A story row neither lifts its chat nor feeds its flames: it is not
        // part of the conversation until somebody saves it.
        for contact_id in story_recipients {
            let group_id = stories::direct_chat(&self.ctx, &mut transaction, contact_id).await?;

            sqlx::query!(
                r#"INSERT INTO messages
                   (group_id, message_id, type, media_id, additional_message_data,
                    is_story, created_at)
                   VALUES (?, ?, 'media', ?, ?, 1, ?)"#,
                &group_id,
                new_uuid_v7(),
                &media_id,
                additional_message_data.as_deref(),
                now
            )
            .execute(&mut *transaction)
            .await?;
        }

        transaction.commit().await?;

        drop(database);

        // Preparation compresses and encrypts, which is far too slow to keep the
        // send button blocked; the media row is already durable at this point.
        // It is also the only part of a send that no OS transfer is carrying
        // yet, so it is handed to the platform rather than left in a bare task
        // that dies with the process.
        self.spawn_preparation(media_id);

        Ok(())
    }

    /// Runs `start_upload` under whatever protection the platform offers. On
    /// Android the work itself moves into a `WorkManager` job and nothing is
    /// started here.
    pub(crate) fn spawn_preparation(&self, media_id: String) {
        match prepare::begin(&media_id) {
            prepare::Preparation::Scheduled => {
                tracing::info!(media_id, "handed media preparation to the OS");
            }
            prepare::Preparation::InProcess => {
                if crate::database::lifecycle::Operation::inherited().is_none() {
                    tracing::info!(
                        media_id,
                        "deferring media preparation until execution is admitted"
                    );

                    return;
                }

                let ctx = self.ctx.clone();

                crate::database::lifecycle::spawn(async move {
                    match MediaUploadService::new(&ctx).start_upload(&media_id).await {
                        Ok(()) => {
                            // This branch runs on the application's long-lived
                            // runtime (iOS and desktop). Android preparation is
                            // scheduled through WorkManager and reconciles
                            // durably there instead.
                            crate::services::direct_media_upload::watch_pending_uploads(&ctx);
                        }
                        Err(error) => {
                            tracing::warn!(media_id, %error, "starting the media upload failed");
                        }
                    }
                });
            }
        }
    }

    /// Transcodes a captured video before the user has chosen recipients.
    ///
    /// A hardware transcode is by far the longest thing between the send button
    /// and the point where the OS owns the transfer, and it does not depend on
    /// anything the editor produces. Doing it up front leaves the send with
    /// nothing but an encryption pass, which is short enough to finish inside
    /// the grace period a closing app gets.
    ///
    /// The result is only used when the editor's final state agrees with it,
    /// so a user who does draw on the clip pays for a wasted render rather than
    /// getting a second encoding pass over an already encoded file.
    pub async fn prerender(&self, media_id: &str) -> Result<()> {
        crate::performance::measure("media.prerender", "media.render", async {
            let lock = media_lock(media_id);

            let _guard = lock.lock().await;

            let Some(media) = self.load(media_id).await? else {
                return Ok(());
            };

            // Anything past `initialized` is either being sent or already sent, and
            // a pre-render would race the send for the same output file.
            if media.media_type != "video" || media.upload_state.as_deref() != Some("initialized") {
                return Ok(());
            }

            let files = MediaFileService::new(&self.ctx);

            let fingerprint = render_fingerprint(&media);

            if files.prerender_matches(media_id, &fingerprint) {
                return Ok(());
            }

            let original = files.original_path(media_id, &media.media_type);

            if !original.exists() {
                return Ok(());
            }

            files.discard_interrupted_renders(media_id)?;
            // A marker from earlier settings would otherwise outlive its clip.
            files.discard_prerender(media_id);

            let output = files.prerendered_path(media_id);

            MediaFileService::ensure_parent(&output)?;

            let (trim_start_ms, trim_end_ms) = trim_bounds(&media);

            let request = video::RenderRequest {
                media_id: media_id.to_owned(),
                input: original,
                overlay: None,
                output: output.clone(),
                remove_audio: media.remove_audio.unwrap_or(0) != 0,
                trim_start_ms,
                trim_end_ms,
            };

            if let Err(error) = blocking(move || video::render(&request)).await {
                // The send path renders from the original, so this costs nothing
                // beyond the time already spent.
                tracing::info!(media_id, %error, "pre-rendering the video failed");

                remove_file(&output);

                return Ok(());
            }

            files.write_prerender_marker(media_id, &fingerprint)?;

            tracing::info!(media_id, "pre-rendered the captured video");

            Ok(())
        })
        .await
    }

    /// Advances one media file as far towards "scheduled" as it can get right
    /// now. Safe to call repeatedly and from maintenance passes.
    pub async fn start_upload(&self, media_id: &str) -> Result<()> {
        crate::performance::measure("media.upload", "http.client", async {
            let lock = media_lock(media_id);

            let _guard = lock.lock().await;

            self.start_upload_locked(media_id).await
        })
        .await
    }

    pub(crate) async fn start_upload_locked(&self, media_id: &str) -> Result<()> {
        // The iOS notification extension has no Runner upload callback. Keep
        // the durable request pending; the foreground startup sweep resumes
        // it once Runner can schedule the native transfer.
        if cfg!(target_os = "ios") && self.ctx.is_notification_runtime() {
            tracing::debug!(
                media_id,
                "deferring media upload until the application resumes"
            );
            return Ok(());
        }

        // Developer mock media goes to a made-up contact; it keeps the upload
        // state it was seeded with, such as `uploadLimitReached`.
        if media_id.starts_with("mock_gen_") {
            return Ok(());
        }

        let Some(media) = self.load(media_id).await? else {
            return Ok(());
        };

        // `uploading` and `uploadLimitReached` are legacy states from the
        // Dart-driven upload; both simply restart preparation now.
        if !matches!(
            media.upload_state.as_deref(),
            Some("initialized" | "preprocessing" | "uploading" | "uploadLimitReached")
        ) {
            return Ok(());
        }

        self.set_upload_state(media_id, "preprocessing").await?;

        let files = MediaFileService::new(&self.ctx);

        let temp_path = files.temp_path(media_id, &media.media_type);

        let stored_path = files.stored_path(media_id, &media.media_type);
        if media.media_type == "video" {
            files.discard_interrupted_renders(media_id)?;
        }
        // Older renderers wrote directly to this path. An interrupted export
        // must be rebuilt, even when it left a nonempty partial container.
        if temp_path.exists() && !delivery_file_is_ready(&temp_path, &media.media_type) {
            tracing::warn!(media_id, "discarding incomplete media preparation");
            remove_file(&temp_path);
        }

        let rebuilding_video = media.media_type == "video" && !temp_path.exists();
        if !temp_path.exists() {
            if delivery_file_is_ready(&stored_path, &media.media_type) {
                MediaFileService::ensure_parent(&temp_path)?;

                let (source, destination) = (stored_path.clone(), temp_path.clone());

                if media.media_type == "image" {
                    // A Memory may be an original JPEG/PNG or lossless WebP.
                    // Prepare its separate delivery copy without changing it.
                    blocking(move || media_codec::compress_for_send(&source, &destination)).await?;
                } else if media.media_type == "video" {
                    blocking(move || {
                        video::publish_output(&destination, |staging| {
                            std::fs::copy(source, staging)?;
                            Ok(())
                        })
                    })
                    .await?;
                } else {
                    blocking(move || {
                        std::fs::copy(source, destination)?;
                        Ok(())
                    })
                    .await?;
                }
            } else {
                if let Err(error) = self.compress(&media).await {
                    if let Some(operation) = crate::database::lifecycle::Operation::current() {
                        operation.check()?;
                    }
                    if media.media_type == "video"
                        && !delivery_file_is_ready(&files.original_path(media_id, "video"), "video")
                    {
                        tracing::warn!(media_id, %error, "video preparation has no usable source");
                        return self.fail_preparation(media_id).await;
                    }
                    return Err(error);
                }
            }
        }

        if !temp_path.exists() {
            return self.retire_media(&media).await;
        }

        if !delivery_file_is_ready(&temp_path, &media.media_type) {
            return self.fail_preparation(media_id).await;
        }

        if rebuilding_video {
            let database = self.ctx.app_db.read().await.clone();
            renew_encryption_material(&mut *database.pool.acquire().await?, media_id).await?;
        }

        // What the recipient ends up with is this plaintext, so its size is
        // recorded while the file is still here: the temporary copy is dropped
        // once the upload is scheduled, and the message info still shows it.
        if let Err(error) = self.record_plaintext_size(media_id, &temp_path).await {
            tracing::warn!(media_id, %error, "could not record the media size");
        }

        if let Err(error) = self.create_story_thumbnail(media_id).await {
            tracing::warn!(media_id, %error, "could not create the story thumbnail");
        }

        // Auto-storing has to happen before the plaintext is consumed, and only
        // for media the recipient could have kept anyway.
        let config = UserConfig::load_required_from(&self.ctx)?;

        if config.auto_store_all_send_unlimited_media_files
            && media.requires_authentication == 0
            && media.display_limit_in_milliseconds.is_none()
            && !stored_path.exists()
        {
            self.store(media_id).await?;
        }

        // The stored copy is device-local and may later gain EXIF metadata.
        // The upload copy is a separate file and is always scrubbed before
        // encryption, including when it originated from an imported Memory.
        if media.media_type == "image" {
            let path = temp_path.clone();

            blocking(move || media_exif::remove_exif_from_file(&path)).await?;
        }

        match DirectMediaUploadService::new(&self.ctx)
            .prepare_and_schedule(media_id)
            .await
        {
            Ok(attachment_id) => {
                self.set_upload_state(media_id, "backgroundUploadTaskStarted")
                    .await?;

                // Retain the original until the server accepts the media:
                // a refused manifest may require rebuilding the render.
                tracing::info!(media_id, attachment_id, "scheduled native media upload");

                Ok(())
            }
            // No amount of retrying shrinks the file, so this is where the
            // send stops. `fileLimitReached` is outside the set this method
            // restarts from, which is what keeps the maintenance pass from
            // picking it up again, and the chat entry renders it as a warning.
            Err(TwonlyError::MediaTooLarge { bytes, limit }) => {
                tracing::warn!(
                    media_id,
                    bytes,
                    limit,
                    "media exceeds the plan's single-object limit"
                );

                self.set_upload_state(media_id, "fileLimitReached").await
            }
            Err(TwonlyError::MediaHasNoRecipients) => {
                let database = self.ctx.app_db.read().await.clone();

                let mut transaction = database.pool.begin().await?;

                sqlx::query!(
                    "UPDATE media_files SET upload_state = 'storedOnly', reupload_requested_by = \
                     NULL, reupload_targets = NULL WHERE media_id = ?",
                    media_id
                )
                .execute(&mut *transaction)
                .await?;

                stories::release_media(
                    &self.ctx,
                    &mut transaction,
                    std::collections::BTreeSet::from([media_id.to_owned()]),
                )
                .await?;

                transaction.commit().await?;

                Ok(())
            }
            Err(error) => {
                // Staying in `preprocessing` lets the next maintenance pass or
                // reconnect retry without any extra bookkeeping.
                tracing::warn!(media_id, %error, "direct media upload scheduling failed");

                Ok(())
            }
        }
    }

    /// Recovers every upload that a terminated process left mid-flight, and
    /// settles the transfers the server has meanwhile accepted or rejected.
    pub async fn finish_started_uploads(&self) -> Result<()> {
        let _guard = self.ctx.media_preprocessing.lock().await;

        crate::services::location_metadata::resume(&self.ctx).await?;

        let direct = DirectMediaUploadService::new(&self.ctx);

        if let Err(error) = direct.reconcile().await {
            tracing::warn!(%error, "direct media reconciliation failed");
        }

        self.recover_legacy_story_preparations().await?;

        // Transfers the OS is still carrying settle without notifying this
        // process, so keep asking while the app is up.
        if direct.pending_job_count().await.unwrap_or(0) > 0 {
            crate::services::direct_media_upload::watch_pending_uploads(&self.ctx);
        }

        let database = self.ctx.app_db.read().await.clone();

        let pending = sqlx::query_as!(
            MediaRow,
            r#"SELECT media_id, type AS media_type, upload_state, requires_authentication,
                      is_draft_media, is_widget_media, display_limit_in_milliseconds, reupload_requested_by, reupload_targets,
                      remove_audio, trim_start_ms, trim_end_ms, created_at
               FROM media_files
               WHERE upload_state IN
                     ('initialized', 'preprocessing', 'uploading', 'uploadLimitReached')"#,
        )
        .fetch_all(&database.pool)
        .await?;

        drop(database);

        for media in pending {
            if media.is_draft_media != 0 {
                continue;
            }

            if self.message_count(&media.media_id).await? == 0 {
                self.retire_media(&media).await?;

                continue;
            }

            if let Err(error) = self.start_upload(&media.media_id).await {
                tracing::warn!(media_id = media.media_id, %error, "could not resume media upload");
            }
        }

        Ok(())
    }

    /// A recipient could not decrypt the media, so it has to be encrypted and
    /// uploaded again — but only for the contacts that asked for it.
    pub async fn reupload(&self, contact_id: i64, media_id: &str, message_id: &str) -> Result<()> {
        let lock = media_lock(media_id);

        let _guard = lock.lock().await;

        if !self
            .record_reupload_request(contact_id, media_id, message_id)
            .await?
        {
            return Ok(());
        }

        self.start_reupload_locked(media_id).await
    }

    /// Sends a reupload whose request is already recorded.
    pub async fn start_reupload(&self, media_id: &str) -> Result<()> {
        let lock = media_lock(media_id);

        let _guard = lock.lock().await;

        self.start_reupload_locked(media_id).await
    }

    async fn start_reupload_locked(&self, media_id: &str) -> Result<()> {
        let Some(media) = self.load(media_id).await? else {
            return Ok(());
        };

        // The legacy pre-built upload request would pin the old recipient set.
        remove_file(
            &MediaFileService::new(&self.ctx).upload_request_path(media_id, &media.media_type),
        );

        self.start_upload_locked(media_id).await
    }

    /// The caller holds `media_lock` while recording and preparing the request.
    pub(crate) async fn record_reupload_request(
        &self, contact_id: i64, media_id: &str, message_id: &str,
    ) -> Result<bool> {
        let database = self.ctx.app_db.read().await.clone();

        let mut transaction = database.pool.begin().await?;

        let recorded =
            Self::record_reupload_request_in(&mut transaction, contact_id, media_id, message_id)
                .await?;

        transaction.commit().await?;

        Ok(recorded)
    }

    /// Records the request inside the caller's transaction, so it commits with
    /// the message that asked for it. A pending request leaves the media in
    /// `preprocessing`, which `finish_started_uploads` resumes.
    pub(crate) async fn record_reupload_request_in(
        transaction: &mut sqlx::Transaction<'_, sqlx::Sqlite>, contact_id: i64, media_id: &str,
        message_id: &str,
    ) -> Result<bool> {
        let Some(reupload_targets) = sqlx::query_scalar!(
            "SELECT reupload_targets FROM media_files WHERE media_id = ?",
            media_id
        )
        .fetch_optional(&mut **transaction)
        .await?
        else {
            return Ok(false);
        };

        let allowed = sqlx::query_scalar!(
            r#"SELECT EXISTS(SELECT 1 FROM messages m
               JOIN group_members gm ON gm.group_id = m.group_id
               WHERE m.message_id = ? AND m.media_id = ? AND m.sender_id IS NULL
                 AND gm.contact_id = ?
                 AND (gm.member_state IS NULL OR gm.member_state != 'leftGroup')
                 AND NOT EXISTS (
                     SELECT 1 FROM message_actions a
                     WHERE a.message_id = m.message_id AND a.contact_id = gm.contact_id
                       AND a.type = 'sendFailed'
                 ))"#,
            message_id,
            media_id,
            contact_id
        )
        .fetch_one(&mut **transaction)
        .await?;

        if allowed == 0 {
            return Ok(false);
        }

        sqlx::query!(
            r#"UPDATE receipts SET mark_for_retry = NULL
               WHERE contact_id = ? AND message_id = ?"#,
            contact_id,
            message_id
        )
        .execute(&mut **transaction)
        .await?;

        let mut targets: Vec<MediaReuploadTarget> = reupload_targets
            .as_deref()
            .map(serde_json::from_str)
            .transpose()?
            .unwrap_or_default();

        let target = MediaReuploadTarget {
            contact_id,
            message_id: message_id.to_owned(),
        };

        if !targets.contains(&target) {
            targets.push(target);
        }

        let mut requested_by = Vec::new();

        for target in &targets {
            if !requested_by.contains(&target.contact_id) {
                requested_by.push(target.contact_id);
            }
        }

        sqlx::query!(
            r#"UPDATE media_files SET upload_state = 'preprocessing', reupload_requested_by = ?, reupload_targets = ?
               WHERE media_id = ?"#,
            serde_json::to_string(&requested_by)?,
            serde_json::to_string(&targets)?,
            media_id
        )
        .execute(&mut **transaction)
        .await?;

        Ok(true)
    }

    /// Periodic maintenance over receipts whose media send never completed.
    pub async fn reupload_pending(&self) -> Result<()> {
        let _guard = self.ctx.media_retransmission.lock().await;

        let now = chrono::Utc::now().timestamp();

        let database = self.ctx.app_db.read().await.clone();

        let receipts = sqlx::query_as!(
            RetransmissionReceipt,
            r#"SELECT receipt_id, contact_id, message_id, message,
                      mark_for_retry_after_accepted, ack_by_server_at, retry_count, last_retry
               FROM receipts
               WHERE will_be_retried_by_media_upload = 1
                 AND mark_for_retry_after_accepted IS NULL
                 AND mark_for_retry < ?"#,
            now - RETRY_MARK_GRACE_SECONDS,
        )
        .fetch_all(&database.pool)
        .await?;

        drop(database);

        if receipts.is_empty() {
            return Ok(());
        }

        tracing::info!(count = receipts.len(), "reuploading media files");

        for receipt in receipts {
            if let Err(error) = self.retransmit_receipt(receipt, now).await {
                tracing::warn!(%error, "media retransmission failed");
            }
        }

        Ok(())
    }

    async fn retransmit_receipt(&self, receipt: RetransmissionReceipt, now: i64) -> Result<()> {
        if receipt.retry_count > 1
            && receipt
                .last_retry
                .is_some_and(|last| last > now - RETRANSMISSION_BACKOFF_SECONDS)
        {
            return Ok(());
        }

        let database = self.ctx.app_db.read().await.clone();

        let message_id = match receipt.message_id.clone() {
            Some(message_id) => message_id,
            // Older receipts stored the message only inside their ciphertext.
            None => {
                let Some(message_id) = EncryptedContent::decode(receipt.message.as_slice())
                    .ok()
                    .and_then(|content| content.media)
                    .map(|media| media.sender_message_id)
                else {
                    tracing::warn!(receipt.receipt_id, "receipt has no recoverable message id");

                    return Ok(());
                };

                let exists = sqlx::query_scalar!(
                    "SELECT EXISTS(SELECT 1 FROM messages WHERE message_id = ?)",
                    &message_id
                )
                .fetch_one(&database.pool)
                .await?
                    != 0;

                if !exists {
                    sqlx::query!(
                        "DELETE FROM receipts WHERE receipt_id = ?",
                        &receipt.receipt_id
                    )
                    .execute(&database.pool)
                    .await?;

                    return Ok(());
                }

                sqlx::query!(
                    "UPDATE receipts SET message_id = ? WHERE receipt_id = ?",
                    &message_id,
                    &receipt.receipt_id
                )
                .execute(&database.pool)
                .await?;

                message_id
            }
        };

        // The recipient ignores a story once it expired, so resending one only
        // costs traffic until the story purge takes the receipt away.
        let expired_story = stories::message_is_expired(&database.pool, &message_id, now).await?;

        if expired_story {
            return Ok(());
        }

        // The peer's refusal is stronger than our local friendship flag.
        if receipt.mark_for_retry_after_accepted.is_some() {
            return Ok(());
        }

        if receipt.ack_by_server_at.is_some() {
            // The socket sender checks download availability too, including
            // retries moved off the upload path after a decryption failure.

            drop(database);

            return MessageService::new(&self.ctx)
                .send_receipt(receipt.receipt_id)
                .await;
        }

        let media_id = sqlx::query_scalar!(
            "SELECT media_id FROM messages WHERE message_id = ?",
            &message_id
        )
        .fetch_optional(&database.pool)
        .await?
        .flatten();

        let Some(media_id) = media_id else {
            // Neither the message nor its media exist any more.
            sqlx::query!("DELETE FROM messages WHERE message_id = ?", &message_id)
                .execute(&database.pool)
                .await?;

            sqlx::query!(
                "DELETE FROM receipts WHERE receipt_id = ?",
                &receipt.receipt_id
            )
            .execute(&database.pool)
            .await?;

            return Ok(());
        };

        drop(database);

        self.reupload(receipt.contact_id, &media_id, &message_id)
            .await
    }

    /// Keeps the local copy of a media file and derives everything the gallery
    /// and chat list need from it.
    pub async fn store(&self, media_id: &str) -> Result<()> {
        let Some(media) = self.load(media_id).await? else {
            return Ok(());
        };

        let files = MediaFileService::new(&self.ctx);

        let temp_path = files.temp_path(media_id, &media.media_type);

        let stored_path = files.stored_path(media_id, &media.media_type);

        let original_path = files.original_path(media_id, &media.media_type);

        let mut keep_original = media.media_type == "image";

        if media.media_type == "video"
            && original_path.exists()
            && media.remove_audio.unwrap_or(0) == 0
            && trim_bounds(&media) == (None, None)
        {
            let overlay = files.overlay_image_path(media_id);

            keep_original = !overlay.exists()
                || !blocking(move || media_codec::has_visible_content(&overlay)).await?;
        }

        if !keep_original && !temp_path.exists() && original_path.exists() {
            self.compress(&media).await?;
        }

        // An outgoing still may already have a lossy delivery copy. The
        // original editor capture is the source of the full-quality Memory.
        let source = if keep_original && original_path.exists() {
            original_path
        } else {
            temp_path
        };

        if !source.exists() {
            tracing::warn!(media_id, "cannot store media without its plaintext");

            return Ok(());
        }

        MediaFileService::ensure_parent(&stored_path)?;

        let destination = stored_path.clone();

        let is_image = media.media_type == "image";

        blocking(move || {
            if is_image {
                media_codec::store_image_losslessly(&source, &destination)
            } else {
                std::fs::copy(source, destination)?;

                Ok(())
            }
        })
        .await?;

        self.create_thumbnail(&media).await?;

        self.refresh_stored_metadata(media_id, &stored_path).await?;

        // Trust the filesystem rather than what the encoder reported: a
        // thumbnail that was not written must not be advertised to the UI.
        let has_thumbnail = i64::from(files.thumbnail_path(media_id).exists());

        self.update_media(sqlx::query!(
            "UPDATE media_files SET stored = 1, has_thumbnail = ? WHERE media_id = ?",
            has_thumbnail,
            media_id
        ))
        .await?;

        // Publish the Memory before waiting for Photos/MediaStore. Gallery
        // authorisation or insertion must not delay its preview in the app.
        let config = UserConfig::load_required_from(&self.ctx)?;

        if config.store_media_files_in_gallery {
            if !gallery::available() {
                // The iOS notification extension stores a Memory when a chat
                // member saves it, but cannot reach Photos. Without this the
                // export was dropped for good; the app finishes it instead.
                self.update_media(sqlx::query!(
                    "UPDATE media_files SET gallery_export_pending = 1 WHERE media_id = ?",
                    media_id
                ))
                .await?;
            } else if let Err(error) = self.save_to_gallery(media_id).await {
                tracing::warn!(media_id, %error, "could not export the media to the gallery");
            }
        }

        Ok(())
    }

    /// Finishes saves that a chat member asked for but this device never
    /// completed: the media was not downloaded yet when the request arrived,
    /// or the background session ended and aborted the store halfway. The
    /// message already shows it as saved, so without this it stays an empty
    /// placeholder for good.
    ///
    /// Received media that was not opened yet is left alone: keeping it would
    /// reveal it in the Memories before the user looked at it.
    pub async fn store_pending_saves(&self, media_id: Option<&str>) -> Result<()> {
        let database = self.ctx.app_db.read().await.clone();

        let pending = sqlx::query!(
            r#"SELECT DISTINCT f.media_id AS "media_id!", f.type AS media_type
               FROM media_files f
               JOIN messages m ON m.media_id = f.media_id
               WHERE m.media_stored = 1 AND f.stored = 0
                 AND (m.sender_id IS NULL OR m.opened_at IS NOT NULL)
                 AND (? IS NULL OR f.media_id = ?)"#,
            media_id,
            media_id,
        )
        .fetch_all(&database.pool)
        .await?;

        drop(database);

        let files = MediaFileService::new(&self.ctx);

        for row in pending {
            // Media that never arrived, or whose bytes are gone, cannot be
            // kept. Skip it quietly instead of warning on every sweep.
            if !files.temp_path(&row.media_id, &row.media_type).exists()
                && !files.original_path(&row.media_id, &row.media_type).exists()
            {
                continue;
            }

            if let Err(error) = self.store(&row.media_id).await {
                tracing::warn!(media_id = row.media_id, %error, "could not finish a pending save");
            }
        }

        Ok(())
    }

    /// Size and content hash are read back from the file that was actually
    /// written, never from the value the caller believed it wrote. Videos can
    /// be tens of megabytes, so the hash streams instead of buffering.
    ///
    /// Only for a file this device has just written. For one that was already
    /// there, use [`Self::complete_stored_metadata`].
    async fn refresh_stored_metadata(&self, media_id: &str, stored_path: &Path) -> Result<()> {
        let (size, hash) = size_and_hash(stored_path).await?;

        let database = self.ctx.app_db.read().await.clone();

        sqlx::query!(
            "UPDATE media_files SET size_in_bytes = ?, stored_file_hash = ? WHERE media_id = ?",
            size,
            hash,
            media_id
        )
        .execute(&database.pool)
        .await?;

        Ok(())
    }

    /// Fills in the size and hash of a stored file that has none yet. A hash
    /// that is already recorded is the only evidence of what was saved, so a
    /// file that does not match it never replaces it: the temporary copy may
    /// then be the last good one, and its cleanup relies on that hash. Returns
    /// whether the file is the recorded one.
    async fn complete_stored_metadata(&self, media_id: &str, stored_path: &Path) -> Result<bool> {
        let (size, hash) = size_and_hash(stored_path).await?;

        let database = self.ctx.app_db.read().await.clone();

        sqlx::query!(
            "UPDATE media_files SET size_in_bytes = ?, stored_file_hash = COALESCE(stored_file_hash, ?)
             WHERE media_id = ?",
            size,
            hash,
            media_id
        )
        .execute(&database.pool)
        .await?;

        let recorded = sqlx::query_scalar!(
            "SELECT stored_file_hash FROM media_files WHERE media_id = ?",
            media_id
        )
        .fetch_optional(&database.pool)
        .await?
        .flatten();

        let matches = recorded.as_deref() == Some(hash.as_slice());

        if !matches {
            tracing::warn!(media_id, "the stored file is not the one that was saved");
        }

        Ok(matches)
    }

    /// The size the user is shown for a media file is the plaintext one, not
    /// what the encrypted upload weighs, and it is kept even after the file
    /// itself is gone.
    async fn record_plaintext_size(&self, media_id: &str, path: &Path) -> Result<()> {
        let size = std::fs::metadata(path)?.len() as i64;

        self.update_media(sqlx::query!(
            "UPDATE media_files SET size_in_bytes = ? WHERE media_id = ?",
            size,
            media_id
        ))
        .await
    }

    /// Called by Flutter after a plugin step rewrote a media file on disk, so
    /// the derived state Rust owns is recomputed from what was actually
    /// written.
    pub async fn media_step_finished(&self, media_id: &str, kind: &str) -> Result<()> {
        let files = MediaFileService::new(&self.ctx);

        match kind {
            "thumbnail" => {
                // The caller asks for a thumbnail, not just for the flag to be
                // refreshed: a UI that only ever recorded "still missing" would
                // ask again on every rebuild and never get a preview.
                let thumbnail = files.thumbnail_path(media_id);

                let needs_thumbnail = || {
                    std::fs::metadata(&thumbnail).map_or(true, |metadata| {
                        metadata.len() == 0
                            || metadata.len() > media_codec::THUMBNAIL_MAX_BYTES as u64
                    })
                };

                // Older versions wrote previews without a size limit. Replace
                // those atomically too, so queued cloud backups can recover.
                if needs_thumbnail() {
                    let permit = THUMBNAIL_BACKFILL.acquire().await;

                    if needs_thumbnail() {
                        let Some(media) = self.load(media_id).await? else {
                            return Ok(());
                        };

                        self.create_thumbnail(&media).await?;
                    }

                    drop(permit);
                }

                self.update_media(sqlx::query!(
                    "UPDATE media_files SET has_thumbnail = ? WHERE media_id = ?",
                    i64::from(files.thumbnail_path(media_id).exists()),
                    media_id
                ))
                .await?;

                self.backfill_blurhash(media_id).await
            }
            "stored" => {
                let Some(media) = self.load(media_id).await? else {
                    return Ok(());
                };

                let stored_path = files.stored_path(media_id, &media.media_type);

                if stored_path.exists() {
                    self.complete_stored_metadata(media_id, &stored_path)
                        .await?;

                    return Ok(());
                }

                self.delete_lost_memory(&media).await
            }
            _ => Ok(()),
        }
    }

    /// Drops every file of a media item while keeping its row, so a message
    /// that still references it keeps rendering as an expired media message.
    pub async fn remove_files(&self, media_id: &str) -> Result<()> {
        let Some(media) = self.load(media_id).await? else {
            return Ok(());
        };

        MediaFileService::new(&self.ctx).remove_files(media_id, &media.media_type)
    }

    /// Deletes the row of a file the user chose to keep, that no cloud copy
    /// backs, and that has been gone long enough to not be a transient state.
    /// Media that was not opened yet, or whose plaintext is still in the
    /// temporary folder, is not lost and stays.
    async fn delete_lost_memory(&self, media: &MediaRow) -> Result<()> {
        let files = MediaFileService::new(&self.ctx);

        let database = self.ctx.app_db.read().await.clone();

        // The write lock keeps a download, a save or a reopened message from
        // arriving between the check and the deletion.
        let mut transaction = database.pool.begin_with("BEGIN IMMEDIATE").await?;

        for path in [
            files.stored_path(&media.media_id, &media.media_type),
            files.temp_path(&media.media_id, &media.media_type),
            files.original_path(&media.media_id, &media.media_type),
        ] {
            if path.try_exists()? {
                return Ok(());
            }
        }

        let deleted = sqlx::query!(
            r#"DELETE FROM media_files
               WHERE media_id = ? AND stored = 1 AND cloud_state = 'none' AND created_at < ?
                 AND (download_state IS NULL OR download_state = 'ready')
                 AND NOT EXISTS (
                   SELECT 1 FROM messages m
                   WHERE m.media_id = media_files.media_id AND m.opened_at IS NULL
                 )"#,
            media.media_id,
            chrono::Utc::now().timestamp() - 30 * 24 * 60 * 60
        )
        .execute(&mut *transaction)
        .await?
        .rows_affected();

        transaction.commit().await?;

        if deleted > 0 {
            files.remove_files(&media.media_id, &media.media_type)?;
        }

        Ok(())
    }

    /// The media can never be sent — its source could not be produced at all.
    /// The recipients' messages become "deleted by the sender" and the upload
    /// loop stops instead of retrying something that cannot succeed.
    pub async fn abandon(&self, media_id: &str) -> Result<()> {
        let Some(media) = self.load(media_id).await? else {
            return Ok(());
        };

        let database = self.ctx.app_db.read().await.clone();

        sqlx::query!(
            "UPDATE messages SET is_deleted_from_sender = 1 WHERE media_id = ?",
            media_id
        )
        .execute(&database.pool)
        .await?;

        sqlx::query!(
            "UPDATE media_files SET upload_state = 'uploaded' WHERE media_id = ?",
            media_id
        )
        .execute(&database.pool)
        .await?;

        MediaFileService::new(&self.ctx).remove_files(media_id, &media.media_type)?;

        tracing::warn!(
            media_id,
            "abandoned a media file that could not be prepared"
        );

        Ok(())
    }

    /// Deletes temporary media whose message is finished with it. Everything
    /// that decides "finished" is a policy question, so it lives here rather
    /// than in the view layer that happens to trigger the sweep.
    pub async fn purge_temp_folder(&self) -> Result<()> {
        let temp_directory = std::path::PathBuf::from(&self.ctx.config.data_dir)
            .join("mediafiles")
            .join("tmp");

        let Ok(entries) = std::fs::read_dir(&temp_directory) else {
            return Ok(());
        };

        let mut files_by_media: HashMap<String, Vec<std::path::PathBuf>> = HashMap::new();

        for entry in entries.flatten() {
            let path = entry.path();

            let Some(media_id) = path
                .file_name()
                .and_then(|name| name.to_str())
                .and_then(|name| name.split('.').next())
            else {
                continue;
            };

            files_by_media
                .entry(media_id.to_owned())
                .or_default()
                .push(path);
        }

        for (media_id, paths) in files_by_media {
            let owner = temp_media_cleanup::owner(&self.ctx, &media_id).await?;

            if owner != TempOwner::Send {
                let purged =
                    temp_media_cleanup::purge_temp_files(&self.ctx, &media_id, owner, &paths).await;

                // One unreadable file must not stop the cleanup of the others.
                match purged {
                    Ok(true) => tracing::info!(media_id, ?owner, "purged temporary media files"),
                    Ok(false) => {}
                    Err(error) => {
                        tracing::warn!(media_id, %error, "could not purge temporary media files");
                    }
                }

                continue;
            }

            if !self.temp_files_are_purgeable(&media_id).await?
                || !temp_media_cleanup::saved_copy_is_safe(&self.ctx, &media_id).await?
            {
                continue;
            }

            tracing::info!(media_id, "purging temporary media files");

            for path in paths {
                remove_file(&path);
            }
        }

        let rows = temp_media_cleanup::remove_leftover_rows(&self.ctx).await?;

        if rows > 0 {
            tracing::info!(count = rows, "removed leftover received media rows");
        }

        Ok(())
    }

    /// What the chat entry needs to explain a `fileLimitReached` send: how big
    /// the media turned out and the largest single object the plan accepts.
    ///
    /// The limit is read back from the most recent upload slot rather than
    /// tracked separately, because the slot is where the server states it. The
    /// size is whatever is still on disk, so it goes missing once the temporary
    /// files are purged — the limit alone is what the user can act on.
    pub async fn size_limit_report(&self, media_id: &str) -> Result<MediaSizeReport> {
        let database = self.ctx.app_db.read().await.clone();

        let limit_bytes = sqlx::query_scalar!(
            "SELECT maximum_object_bytes FROM direct_media_upload_slots ORDER BY created_at DESC \
             LIMIT 1",
        )
        .fetch_optional(&database.pool)
        .await?;

        let media_bytes = match self.load(media_id).await? {
            Some(media) => {
                let files = MediaFileService::new(&self.ctx);

                [
                    files.temp_path(media_id, &media.media_type),
                    files.stored_path(media_id, &media.media_type),
                ]
                .iter()
                .find_map(|path| std::fs::metadata(path).ok())
                .map(|metadata| metadata.len() as i64)
            }
            None => None,
        };

        Ok(MediaSizeReport {
            media_bytes,
            limit_bytes,
        })
    }

    async fn temp_files_are_purgeable(&self, media_id: &str) -> Result<bool> {
        let database = self.ctx.app_db.read().await.clone();

        let Some(media) = self.load(media_id).await? else {
            // Nothing in the database refers to these bytes any more.
            return Ok(true);
        };

        if media.is_draft_media != 0 || media.is_widget_media != 0 {
            return Ok(false);
        }

        // The plaintext is the upload's input, so it must outlive the transfer.
        if !matches!(
            media.upload_state.as_deref(),
            Some("uploaded" | "fileLimitReached")
        ) {
            return Ok(false);
        }

        // Voice messages stay playable.
        if media.media_type == "audio" {
            let has_message = sqlx::query_scalar!(
                "SELECT EXISTS(SELECT 1 FROM messages WHERE media_id = ?)",
                media_id
            )
            .fetch_one(&database.pool)
            .await?
                != 0;

            if has_message {
                return Ok(false);
            }
        }

        let now = chrono::Utc::now().timestamp();

        let keepers = sqlx::query_scalar!(
            r#"SELECT COUNT(*) FROM messages m
               JOIN media_files f ON f.media_id = m.media_id
               JOIN groups g ON g.group_id = m.group_id
               WHERE m.media_id = ?
                 AND (
                   m.opened_at IS NULL
                   -- opened_at is the first member's. Until everyone opened
                   -- it, somebody may still need it sent again.
                   OR (m.sender_id IS NULL AND m.is_story = 0 AND m.opened_by_all IS NULL)
                   -- Opening a message races this sweep; give the viewer a
                   -- moment before its source disappears underneath it.
                   OR m.opened_at > ?
                   OR (
                     f.requires_authentication = 0
                     AND f.display_limit_in_milliseconds IS NULL
                     AND m.opened_at > ?
                     -- A group member may still store it, and the sender may
                     -- still reopen their own copy.
                     AND (m.sender_id IS NULL OR g.is_direct_chat = 0)
                   )
                   -- A story replays until it expires, and a viewer saving it
                   -- makes the sender store its own copy from these bytes.
                   OR (m.is_story = 1 AND m.created_at > ?)
                   -- A save whose store has not finished yet needs these bytes.
                   OR (m.media_stored = 1 AND f.stored = 0)
                 )"#,
            media_id,
            now - 3 * 60,
            now - 2 * 24 * 60 * 60,
            now - stories::MAX_STORY_LIFETIME_SECONDS
        )
        .fetch_one(&database.pool)
        .await?;

        Ok(keepers == 0)
    }

    pub async fn set_display_limit(
        &self, media_id: &str, display_limit_in_milliseconds: Option<i64>,
    ) -> Result<()> {
        self.update_media(sqlx::query!(
            "UPDATE media_files SET display_limit_in_milliseconds = ? WHERE media_id = ?",
            display_limit_in_milliseconds,
            media_id
        ))
        .await
    }

    pub async fn set_requires_authentication(
        &self, media_id: &str, requires_authentication: bool,
    ) -> Result<()> {
        let database = self.ctx.app_db.read().await.clone();

        // Authenticated media is always time limited; the UI has no control
        // that could set both independently.
        if requires_authentication {
            sqlx::query!(
                r#"UPDATE media_files
                   SET requires_authentication = 1, display_limit_in_milliseconds = 12000
                   WHERE media_id = ?"#,
                media_id
            )
            .execute(&database.pool)
            .await?;
        } else {
            sqlx::query!(
                "UPDATE media_files SET requires_authentication = 0 WHERE media_id = ?",
                media_id
            )
            .execute(&database.pool)
            .await?;
        }

        Ok(())
    }

    /// Stores where the editor's cutter placed the two ends of a video.
    ///
    /// Both bounds are milliseconds into the recording; `None` means the clip
    /// keeps that end. The recording itself is never rewritten - the transcode
    /// every send performs applies the cut - so this stays reversible for as
    /// long as the editor is open.
    pub async fn set_trim(
        &self, media_id: &str, trim_start_ms: Option<i64>, trim_end_ms: Option<i64>,
    ) -> Result<()> {
        let database = self.ctx.app_db.read().await.clone();

        sqlx::query!(
            "UPDATE media_files SET trim_start_ms = ?, trim_end_ms = ? WHERE media_id = ?",
            trim_start_ms,
            trim_end_ms,
            media_id
        )
        .execute(&database.pool)
        .await?;

        Ok(())
    }

    pub async fn toggle_remove_audio(&self, media_id: &str) -> Result<()> {
        let database = self.ctx.app_db.read().await.clone();

        sqlx::query!(
            "UPDATE media_files SET remove_audio = 1 - COALESCE(remove_audio, 0) WHERE media_id = \
             ?",
            media_id
        )
        .execute(&database.pool)
        .await?;

        drop(database);

        // The pre-rendered clip carries the old audio decision, and
        // `prerender_matches` would reject it anyway; dropping it now frees the
        // space and lets a fresh pre-render start.
        MediaFileService::new(&self.ctx).discard_prerender(media_id);

        Ok(())
    }

    async fn update_media(
        &self, query: sqlx::query::Query<'_, sqlx::Sqlite, sqlx::sqlite::SqliteArguments>,
    ) -> Result<()> {
        let database = self.ctx.app_db.read().await.clone();

        query.execute(&database.pool).await?;

        Ok(())
    }

    async fn set_upload_state(&self, media_id: &str, state: &str) -> Result<()> {
        self.update_media(sqlx::query!(
            "UPDATE media_files SET upload_state = ? WHERE media_id = ?",
            state,
            media_id
        ))
        .await
    }

    pub(crate) async fn fail_preparation(&self, media_id: &str) -> Result<()> {
        let database = self.ctx.app_db.read().await.clone();
        let mut tx = database.pool.begin().await?;
        sqlx::query(
            "INSERT INTO message_actions(message_id, contact_id, type)
             SELECT m.message_id, gm.contact_id, 'sendFailed'
             FROM messages m JOIN group_members gm ON gm.group_id = m.group_id
             WHERE m.media_id = ? AND m.sender_id IS NULL AND m.ack_by_server IS NULL
               AND m.ack_by_user IS NULL AND m.opened_at IS NULL
             ON CONFLICT(message_id, contact_id, type) DO NOTHING",
        )
        .bind(media_id)
        .execute(&mut *tx)
        .await?;
        sqlx::query(
            "DELETE FROM receipts WHERE ack_by_server_at IS NULL AND message_id IN
             (SELECT message_id FROM messages WHERE media_id = ? AND sender_id IS NULL
                AND ack_by_server IS NULL AND ack_by_user IS NULL AND opened_at IS NULL)",
        )
        .bind(media_id)
        .execute(&mut *tx)
        .await?;
        sqlx::query("UPDATE media_files SET upload_state = 'preparationFailed' WHERE media_id = ?")
            .bind(media_id)
            .execute(&mut *tx)
            .await?;
        tx.commit().await?;
        Ok(())
    }

    /// The old manifest-refusal handler left some empty stories as storedOnly
    /// and failed all their recipients. Repair those with a retained source;
    /// otherwise expose a terminal failure instead of an endless pending item.
    async fn recover_legacy_story_preparations(&self) -> Result<()> {
        let database = self.ctx.app_db.read().await.clone();
        let media: Vec<String> = sqlx::query_scalar(
            "SELECT media_id FROM media_files WHERE type = 'video' AND upload_state = 'storedOnly'
             AND EXISTS (SELECT 1 FROM messages m WHERE m.media_id = media_files.media_id
                 AND m.is_story = 1 AND m.sender_id IS NULL AND m.ack_by_server IS NULL
                 AND m.ack_by_user IS NULL AND m.opened_at IS NULL)
             AND NOT EXISTS (SELECT 1 FROM direct_media_upload_jobs j WHERE j.media_id = \
             media_files.media_id)",
        )
        .fetch_all(&database.pool)
        .await?;
        let files = MediaFileService::new(&self.ctx);
        for media_id in media {
            let temp = files.temp_path(&media_id, "video");
            if delivery_file_is_ready(&temp, "video") {
                continue;
            }
            let prerender = self.load(&media_id).await?.is_some_and(|media| {
                files.prerender_matches(&media_id, &render_fingerprint(&media))
            });
            if !delivery_file_is_ready(&files.original_path(&media_id, "video"), "video")
                && !delivery_file_is_ready(&files.stored_path(&media_id, "video"), "video")
                && !prerender
            {
                self.fail_preparation(&media_id).await?;
                continue;
            }
            let mut tx = database.pool.begin().await?;
            sqlx::query(
                "DELETE FROM message_actions WHERE type = 'sendFailed' AND message_id IN
                (SELECT message_id FROM messages WHERE media_id = ? AND sender_id IS NULL
                 AND ack_by_server IS NULL AND ack_by_user IS NULL AND opened_at IS NULL)",
            )
            .bind(&media_id)
            .execute(&mut *tx)
            .await?;
            sqlx::query("UPDATE media_files SET upload_state = 'preprocessing' WHERE media_id = ?")
                .bind(&media_id)
                .execute(&mut *tx)
                .await?;
            tx.commit().await?;
        }
        Ok(())
    }

    /// The media cannot be sent as it stands: either its plaintext is gone or
    /// nothing references it any more. What that means depends entirely on who
    /// is still waiting for it.
    async fn retire_media(&self, media: &MediaRow) -> Result<()> {
        let media_id = &media.media_id;

        let database = self.ctx.app_db.read().await.clone();

        if media.reupload_requested_by.is_some() || media.reupload_targets.is_some() {
            tracing::warn!(media_id, "reupload requested but the source is gone");

            let mut transaction = database.pool.begin().await?;

            let mut targets: Vec<MediaReuploadTarget> = media
                .reupload_targets
                .as_deref()
                .map(serde_json::from_str)
                .transpose()?
                .unwrap_or_default();

            // Legacy requests only recorded contacts. Resolve their own media
            // messages, without failing another recipient of the same file.
            if targets.is_empty() {
                for contact in parse_reupload_requested_by(media.reupload_requested_by.as_deref()) {
                    let messages: Vec<String> = sqlx::query_scalar!(
                        "SELECT m.message_id FROM messages m JOIN group_members gm ON gm.group_id \
                         = m.group_id WHERE m.media_id = ? AND m.sender_id IS NULL AND \
                         gm.contact_id = ?",
                        media_id,
                        contact
                    )
                    .fetch_all(&mut *transaction)
                    .await?;

                    targets.extend(messages.into_iter().map(|message_id| MediaReuploadTarget {
                        contact_id: contact,
                        message_id,
                    }));
                }
            }

            for target in targets {
                sqlx::query!(
                    "INSERT INTO message_actions(message_id, contact_id, type) SELECT message_id, \
                     ?, 'sendFailed' FROM messages WHERE message_id = ? AND media_id = ? ON \
                     CONFLICT(message_id, contact_id, type) DO NOTHING",
                    target.contact_id,
                    &target.message_id,
                    media_id
                )
                .execute(&mut *transaction)
                .await?;

                sqlx::query!(
                    "DELETE FROM receipts WHERE message_id = ? AND contact_id = ?",
                    &target.message_id,
                    target.contact_id
                )
                .execute(&mut *transaction)
                .await?;
            }

            sqlx::query!(
                r#"UPDATE media_files SET upload_state = 'uploaded', reupload_requested_by = NULL, reupload_targets = NULL
                   WHERE media_id = ?"#,
                media_id
            )
            .execute(&mut *transaction)
            .await?;

            transaction.commit().await?;

            return Ok(());
        }

        if self.message_count(media_id).await? > 0 {
            // Deleting the row would break the chat history, so only stop the
            // retry loop.
            tracing::warn!(
                media_id,
                "media source is gone but messages still reference it"
            );

            return self.fail_preparation(media_id).await;
        }

        let is_kept = sqlx::query_scalar!(
            r#"SELECT stored = 1 OR cloud_state = 'uploaded' AS "is_kept!: bool"
               FROM media_files WHERE media_id = ?"#,
            media_id
        )
        .fetch_optional(&database.pool)
        .await?
        .unwrap_or(false);

        if is_kept {
            // The chat is gone, but the Memory owns the file. Only the upload
            // has nobody left to go to.
            return self.set_upload_state(media_id, "storedOnly").await;
        }

        if media.created_at > chrono::Utc::now().timestamp() - ORPHAN_GRACE_SECONDS {
            // Still inside the editing window: the user may not have picked
            // recipients yet.
            return Ok(());
        }

        tracing::info!(media_id, "deleting orphaned media file");

        MediaFileService::new(&self.ctx).remove_files(media_id, &media.media_type)?;

        sqlx::query!("DELETE FROM media_files WHERE media_id = ?", media_id)
            .execute(&database.pool)
            .await?;

        Ok(())
    }

    /// Marks an upload as delivered when a receiver's response proves the media
    /// arrived, even though the transfer callback never reached this device.
    pub async fn mark_uploaded(&self, media_id: &str) -> Result<()> {
        let database = self.ctx.app_db.read().await.clone();

        let mut transaction = database.pool.begin().await?;

        MediaFile::mark_uploaded(&mut transaction, media_id).await?;

        transaction.commit().await?;

        Ok(())
    }

    async fn load(&self, media_id: &str) -> Result<Option<MediaRow>> {
        let database = self.ctx.app_db.read().await.clone();

        Ok(sqlx::query_as!(
            MediaRow,
            r#"SELECT media_id, type AS media_type, upload_state, requires_authentication,
                      is_draft_media, is_widget_media, display_limit_in_milliseconds, reupload_requested_by, reupload_targets,
                      remove_audio, trim_start_ms, trim_end_ms, created_at
               FROM media_files WHERE media_id = ?"#,
            media_id
        )
        .fetch_optional(&database.pool)
        .await?)
    }

    async fn message_count(&self, media_id: &str) -> Result<i64> {
        let database = self.ctx.app_db.read().await.clone();

        Ok(
            sqlx::query_scalar!("SELECT COUNT(*) FROM messages WHERE media_id = ?", media_id)
                .fetch_one(&database.pool)
                .await?,
        )
    }

    /// Produces the plaintext that actually gets encrypted and sent. Stills are
    /// encoded here with libwebp; only video still needs the Flutter editor,
    /// and GIF and audio are sent in their original container.
    async fn compress(&self, media: &MediaRow) -> Result<()> {
        let files = MediaFileService::new(&self.ctx);

        let original = files.original_path(&media.media_id, &media.media_type);

        let temp = files.temp_path(&media.media_id, &media.media_type);

        if media.media_type == "video"
            && files.prerender_matches(&media.media_id, &render_fingerprint(media))
        {
            return self.render_video(media, &original, &temp).await;
        }

        if !original.exists() {
            tracing::warn!(media_id = media.media_id, "no original media to compress");

            return Ok(());
        }

        match media.media_type.as_str() {
            "video" => self.render_video(media, &original, &temp).await,
            "image" => {
                let (source, destination) = (original.clone(), temp.clone());

                let started = std::time::Instant::now();

                let mut used_uncompressed_fallback = false;

                match blocking(move || media_codec::compress_for_send(&source, &destination)).await
                {
                    Ok(()) => {}
                    Err(error) => {
                        // Sending the original beats not sending at all, which is
                        // what the Flutter implementation did on a codec failure.
                        tracing::warn!(media_id = media.media_id, %error, "sending the uncompressed image");

                        MediaFileService::ensure_parent(&temp)?;

                        std::fs::copy(&original, &temp)?;

                        used_uncompressed_fallback = true;
                    }
                }

                tracing::info!(
                    media_id = media.media_id,
                    source_bytes = file_size_or_zero(&original),
                    output_bytes = file_size_or_zero(&temp),
                    used_uncompressed_fallback,
                    total_ms = started.elapsed().as_millis() as u64,
                    "image compression phase finished"
                );

                Ok(())
            }
            // GIF keeps its animation and audio is already in its delivery
            // container, so both are sent byte for byte.
            _ => {
                MediaFileService::ensure_parent(&temp)?;

                std::fs::copy(&original, &temp)?;

                Ok(())
            }
        }
    }

    /// Composites the editor's overlay and transcodes, in one hardware pass on
    /// the platform's own encoder. Flutter is not involved, so this also works
    /// from a background task.
    async fn render_video(&self, media: &MediaRow, original: &Path, temp: &Path) -> Result<()> {
        let files = MediaFileService::new(&self.ctx);

        let overlay = files.overlay_image_path(&media.media_id);

        // The editor writes an overlay for every video, including one nobody
        // drew on. Compositing a fully transparent layer produces the same
        // frames, and recognising that is what lets a pre-rendered clip be sent
        // without touching an encoder. A file that cannot be read is treated as
        // meaningful, so an unreadable overlay never silently drops artwork.
        let overlay = if overlay.exists() {
            let path = overlay.clone();

            let visible = blocking(move || media_codec::has_visible_content(&path))
                .await
                .unwrap_or_else(|error| {
                    tracing::warn!(media_id = media.media_id, %error, "could not inspect the overlay");
                    true
                });

            visible.then_some(overlay)
        } else {
            None
        };

        let remove_audio = media.remove_audio.unwrap_or(0) != 0;

        if overlay.is_none() && files.prerender_matches(&media.media_id, &render_fingerprint(media))
        {
            // The clip the editor was opened on is the clip that gets sent.
            MediaFileService::ensure_parent(temp)?;

            match std::fs::rename(files.prerendered_path(&media.media_id), temp) {
                Ok(()) => {
                    tracing::info!(media_id = media.media_id, "sending the pre-rendered video");

                    files.discard_prerender(&media.media_id);

                    return Ok(());
                }
                Err(error) => {
                    tracing::warn!(media_id = media.media_id, %error, "could not use the pre-rendered video");
                }
            }
        }

        files.discard_prerender(&media.media_id);

        // Every clip is rendered, including small ones with no overlay. What a
        // camera produces varies by device and is not guaranteed to play on the
        // other platform; the render is what makes the output predictable.
        let (trim_start_ms, trim_end_ms) = trim_bounds(media);

        let request = video::RenderRequest {
            media_id: media.media_id.clone(),
            input: original.to_path_buf(),
            overlay,
            output: temp.to_path_buf(),
            remove_audio,
            trim_start_ms,
            trim_end_ms,
        };

        let media_id = media.media_id.clone();

        if let Err(error) = blocking(move || video::render(&request)).await {
            if let Some(operation) = crate::database::lifecycle::Operation::current() {
                operation.check()?;
            }
            // Last resort: the camera file is the only remaining way to deliver
            // the moment, but it carries no overlay and the recipient's platform
            // may not decode it, so this is worth seeing in the logs.
            tracing::error!(media_id, %error, "sending the unrendered camera file");

            MediaFileService::ensure_parent(temp)?;

            video::publish_output(temp, |staging| {
                std::fs::copy(original, staging)?;
                Ok(())
            })?;
        }

        Ok(())
    }

    /// Renders the preview shown in chat lists and the gallery.
    async fn create_thumbnail(&self, media: &MediaRow) -> Result<()> {
        let files = MediaFileService::new(&self.ctx);

        let stored = files.stored_path(&media.media_id, &media.media_type);

        if media.media_type == "audio" || !stored.exists() {
            return Ok(());
        }

        // Without the platform's video decoder, as in the iOS notification
        // extension, there is no frame to render. The app recreates missing
        // Memory thumbnails when it shows them, so this is not a failure.
        if media.media_type == "video" && !video::frame_extraction_available() {
            tracing::debug!(
                media_id = media.media_id,
                "video thumbnail left to the app: no frame decoder in this process"
            );

            return Ok(());
        }

        let rendered = render_thumbnail(
            &media.media_id,
            stored,
            files.thumbnail_path(&media.media_id),
            media.media_type == "video",
        )
        .await;

        // A new render may show different pixels, after a crop for example,
        // so the hash is derived again rather than only filled in.
        if rendered {
            self.refresh_blurhash(&media.media_id).await?;
        }

        Ok(())
    }

    /// Stores the blurhash of the thumbnail on disk. Only the database travels
    /// in a backup, not the previews, so this hash is the only thing a restored
    /// gallery can show until each preview is downloaded again. It was once
    /// derived only while the Memories view was open, which left every memory
    /// saved in between without one, in the backup too.
    async fn refresh_blurhash(&self, media_id: &str) -> Result<()> {
        let thumbnail = MediaFileService::new(&self.ctx).thumbnail_path(media_id);

        if !thumbnail.exists() {
            return Ok(());
        }

        let blurhash = match blocking(move || media_codec::thumbnail_blurhash(&thumbnail)).await {
            Ok(blurhash) => blurhash,
            Err(error) => {
                tracing::warn!(media_id, %error, "could not compute the blurhash");

                return Ok(());
            }
        };

        self.update_media(sqlx::query!(
            "UPDATE media_files SET blurhash = ? WHERE media_id = ?",
            blurhash,
            media_id
        ))
        .await
    }

    /// Fills in the blurhash for a thumbnail that exists but was never hashed,
    /// such as one downloaded from the cloud backup.
    async fn backfill_blurhash(&self, media_id: &str) -> Result<()> {
        let database = self.ctx.app_db.read().await.clone();

        let missing = sqlx::query_scalar!(
            r#"SELECT EXISTS(
                   SELECT 1 FROM media_files
                   WHERE media_id = ? AND blurhash IS NULL AND type != 'audio'
               ) AS "missing!: bool""#,
            media_id
        )
        .fetch_one(&database.pool)
        .await?;

        drop(database);

        if missing {
            self.refresh_blurhash(media_id).await?;
        }

        Ok(())
    }

    /// Renders the frame a reply to a video story is shown with. Stored media
    /// gets its thumbnail from the stored file, but a story is replied to long
    /// before anybody stores it, so this one comes from the plaintext.
    pub(crate) async fn create_story_thumbnail(&self, media_id: &str) -> Result<()> {
        let Some(media) = self.load(media_id).await? else {
            return Ok(());
        };

        if media.media_type != "video" {
            return Ok(());
        }

        let database = self.ctx.app_db.read().await.clone();

        let is_story = sqlx::query_scalar!(
            "SELECT EXISTS(SELECT 1 FROM messages WHERE media_id = ? AND is_story = 1)",
            media_id
        )
        .fetch_one(&database.pool)
        .await?
            != 0;

        let files = MediaFileService::new(&self.ctx);

        let source = files.temp_path(media_id, &media.media_type);

        let thumbnail = files.thumbnail_path(media_id);

        if !is_story || !source.exists() || thumbnail.exists() {
            return Ok(());
        }

        if render_thumbnail(media_id, source, thumbnail, true).await {
            sqlx::query!(
                "UPDATE media_files SET has_thumbnail = 1 WHERE media_id = ?",
                media_id
            )
            .execute(&database.pool)
            .await?;
        }

        Ok(())
    }

    /// Exports a stored media file, or durably queues it while its optional
    /// location is still being resolved.
    pub async fn save_to_gallery(&self, media_id: &str) -> Result<()> {
        let database = self.ctx.app_db.read().await.clone();

        let location = sqlx::query_as!(
            GalleryLocationRow,
            r#"SELECT location_status, location_deadline_at, location_latitude,
                      location_longitude, location_accuracy, gallery_export_pending
               FROM media_files WHERE media_id = ?"#,
            media_id
        )
        .fetch_optional(&database.pool)
        .await?;

        let Some(location) = location else {
            return Ok(());
        };

        if location.location_status.as_deref() == Some("pending")
            && location.location_deadline_at.unwrap_or_default() > chrono::Utc::now().timestamp()
        {
            sqlx::query!(
                "UPDATE media_files SET gallery_export_pending = 1 WHERE media_id = ?",
                media_id
            )
            .execute(&database.pool)
            .await?;

            drop(database);

            if let Some(deadline) = location.location_deadline_at {
                crate::services::location_metadata::schedule(
                    &self.ctx,
                    media_id.to_owned(),
                    deadline,
                );
            }

            return Ok(());
        }

        if location.location_status.as_deref() == Some("pending") {
            sqlx::query!(
                "UPDATE media_files SET location_status = 'timedOut' WHERE media_id = ?",
                media_id
            )
            .execute(&database.pool)
            .await?;
        }

        drop(database);

        self.export_to_gallery_now(media_id, location).await
    }

    /// Exports the Memories the iOS notification extension stored: it keeps a
    /// Memory when a chat member saves it, but cannot reach Photos. Exports
    /// still waiting for their location are `location_metadata::resume`'s.
    pub async fn finish_deferred_gallery_exports(&self) -> Result<()> {
        if !gallery::available() {
            return Ok(());
        }

        let database = self.ctx.app_db.read().await.clone();

        let pending = sqlx::query_scalar!(
            r#"SELECT media_id AS "media_id!" FROM media_files
               WHERE gallery_export_pending = 1 AND stored = 1
                 AND location_status IS NOT 'pending'"#,
        )
        .fetch_all(&database.pool)
        .await?;

        drop(database);

        for media_id in pending {
            if let Err(error) = self.finish_pending_gallery_export(&media_id).await {
                tracing::warn!(media_id, %error, "could not finish a deferred gallery export");
            }
        }

        Ok(())
    }

    pub(crate) async fn finish_pending_gallery_export(&self, media_id: &str) -> Result<()> {
        let database = self.ctx.app_db.read().await.clone();

        let location = sqlx::query_as!(
            GalleryLocationRow,
            r#"SELECT location_status, location_deadline_at, location_latitude,
                      location_longitude, location_accuracy, gallery_export_pending
               FROM media_files WHERE media_id = ?"#,
            media_id
        )
        .fetch_optional(&database.pool)
        .await?;

        let Some(location) = location else {
            return Ok(());
        };

        if location.gallery_export_pending == 0
            || location.location_status.as_deref() == Some("pending")
        {
            return Ok(());
        }

        // The flag marks an export that had to wait, for the location or for
        // the app, not a general retry queue. Clear it before handing the
        // export to the platform, so a failed export is not repeated forever.
        sqlx::query!(
            "UPDATE media_files SET gallery_export_pending = 0 WHERE media_id = ?",
            media_id
        )
        .execute(&database.pool)
        .await?;

        drop(database);

        self.export_to_gallery_now(media_id, location).await
    }

    /// Stamps capture time and the locally stored location into a temporary
    /// export. The Memory itself remains untouched.
    async fn export_to_gallery_now(
        &self, media_id: &str, location: GalleryLocationRow,
    ) -> Result<()> {
        let Some(media) = self.load(media_id).await? else {
            return Ok(());
        };

        let files = MediaFileService::new(&self.ctx);

        let stored = files.stored_path(media_id, &media.media_type);

        if !stored.exists() {
            return Err(TwonlyError::Generic(format!(
                "media {media_id} has no stored file to export"
            )));
        }

        let created_at_millis = media.created_at.saturating_mul(1_000);

        let is_video = media.media_type == "video";

        let media_id = media_id.to_owned();

        blocking(move || {
            let metadata = media_exif::ExifMetadata {
                created_at: chrono::DateTime::from_timestamp_millis(created_at_millis),
                latitude: location.location_latitude,
                longitude: location.location_longitude,
                accuracy: location.location_accuracy,
            };

            let exported = prepare_gallery_export(&stored, &media.media_type, &metadata)?;

            let fix = metadata
                .latitude
                .zip(metadata.longitude)
                .filter(|(latitude, longitude)| {
                    latitude.is_finite()
                        && longitude.is_finite()
                        && (-90.0..=90.0).contains(latitude)
                        && (-180.0..=180.0).contains(longitude)
                })
                .map(
                    |(latitude, longitude)| crate::native::location::LocationFix {
                        latitude,
                        longitude,
                        accuracy: metadata.accuracy.unwrap_or(-1.0),
                    },
                );

            gallery::save(&exported.path, is_video, &media_id, created_at_millis, fix)
        })
        .await
    }

    /// Trims fully transparent borders the editor left around a stored image.
    pub async fn crop_transparent_borders(&self, media_id: &str) -> Result<()> {
        let Some(media) = self.load(media_id).await? else {
            return Ok(());
        };

        let files = MediaFileService::new(&self.ctx);

        let stored = files.stored_path(media_id, &media.media_type);

        // Cropping rewrites the file, so it must be the one that was saved.
        if stored.exists()
            && self.complete_stored_metadata(media_id, &stored).await?
            && media.media_type == "image"
        {
            let path = stored.clone();

            match blocking(move || media_codec::crop_transparent_borders(&path)).await {
                Ok(true) => {
                    self.refresh_stored_metadata(media_id, &stored).await?;

                    // The pixels changed, so the preview derived from them is
                    // stale.
                    remove_file(&files.thumbnail_path(media_id));

                    self.create_thumbnail(&media).await?;
                }
                Ok(false) => {}
                Err(error) => {
                    tracing::warn!(media_id, %error, "could not crop transparent borders");
                }
            }
        }

        self.update_media(sqlx::query!(
            "UPDATE media_files SET has_crop_analyzed = 1 WHERE media_id = ?",
            media_id
        ))
        .await
    }
}

/// Reads the whole file. Videos can be tens of megabytes, so it is hashed in
/// pieces.
async fn size_and_hash(path: &Path) -> Result<(i64, Vec<u8>)> {
    let path = path.to_owned();

    blocking(move || {
        let mut file = std::fs::File::open(path)?;

        let mut hasher = <sha2::Sha256 as sha2::Digest>::new();

        let mut size = 0_i64;
        let mut buffer = [0_u8; 64 * 1024];

        loop {
            let read = match file.read(&mut buffer) {
                Ok(read) => read,
                Err(error) if error.kind() == std::io::ErrorKind::Interrupted => continue,
                Err(error) => return Err(error.into()),
            };

            if read == 0 {
                break;
            }

            sha2::Digest::update(&mut hasher, &buffer[..read]);
            size += read as i64;
        }

        Ok((
            size,
            <sha2::Sha256 as sha2::Digest>::finalize(hasher).to_vec(),
        ))
    })
    .await
}

struct GalleryExport {
    path: std::path::PathBuf,
    temporary_directory: Option<std::path::PathBuf>,
}

impl Drop for GalleryExport {
    fn drop(&mut self) {
        if let Some(directory) = &self.temporary_directory {
            let _ = std::fs::remove_dir_all(directory);
        }
    }
}

fn prepare_gallery_export(
    stored: &Path, media_type: &str, metadata: &media_exif::ExifMetadata,
) -> Result<GalleryExport> {
    // Videos, animated GIFs, and audio never pass through a still-image codec.
    if media_type != "image" {
        return Ok(GalleryExport {
            path: stored.to_owned(),
            temporary_directory: None,
        });
    }

    // Guess from bytes, not the historical .webp suffix. HEIF containers are
    // decoded by the platform and are not recognised by image's Rust decoders.
    use std::io::Read;

    let mut header = [0_u8; 64];

    let read = std::fs::File::open(stored)?.read(&mut header)?;

    let header = &header[..read];

    let format = image::guess_format(header).ok();

    let extension = match format {
        Some(image::ImageFormat::WebP) => "webp",
        Some(image::ImageFormat::Png) => "png",
        Some(image::ImageFormat::Jpeg) => "jpg",
        Some(image::ImageFormat::Gif) => "gif",
        Some(image::ImageFormat::Bmp) => "bmp",
        Some(image::ImageFormat::Avif) => "avif",
        _ if header.len() >= 16 && &header[4..8] == b"ftyp" => {
            let brands = header[8..]
                .first_chunk::<4>()
                .into_iter()
                .chain(header[16..].as_chunks::<4>().0);

            if brands
                .clone()
                .any(|brand| matches!(brand, b"avif" | b"avis"))
            {
                "avif"
            } else if brands.clone().any(|brand| {
                matches!(
                    brand,
                    b"heic" | b"heix" | b"hevc" | b"hevx" | b"mif1" | b"msf1"
                )
            }) {
                "heic"
            } else {
                return Ok(GalleryExport {
                    path: stored.to_owned(),
                    temporary_directory: None,
                });
            }
        }
        _ => {
            return Ok(GalleryExport {
                path: stored.to_owned(),
                temporary_directory: None,
            })
        }
    };

    // Isolate simultaneous exports and keep the original media ID as the asset
    // filename so a later import can recognise its existing Memory row.
    let directory = stored
        .parent()
        .unwrap()
        .join(format!(".gallery-{}", new_uuid_v7()));

    std::fs::create_dir_all(&directory)?;

    let exported = GalleryExport {
        path: directory
            .join(stored.file_name().unwrap())
            .with_extension(extension),
        temporary_directory: Some(directory),
    };

    if extension == "webp" {
        if let Err(error) = media_exif::write_with_exif(stored, &exported.path, metadata) {
            tracing::warn!(%error, "exporting without EXIF metadata");

            std::fs::copy(stored, &exported.path)?;
        }
    } else {
        // Some originals live under a historical .webp path. Give Photos and
        // MediaStore the actual format without rewriting its pixels/metadata.
        // A hard link costs no extra file-sized read/write when supported.
        // Android writes GPS EXIF into PNG/JPEG exports. They must have their
        // own bytes rather than sharing an inode with the immutable Memory.
        let needs_location_write = matches!(extension, "png" | "jpg")
            && metadata.latitude.is_some()
            && metadata.longitude.is_some();

        if needs_location_write || std::fs::hard_link(stored, &exported.path).is_err() {
            std::fs::copy(stored, &exported.path)?;
        }
    }

    Ok(exported)
}

/// Everything the video transcode reads off the media row.
///
/// A clip pre-rendered while the user was still editing may only be sent when
/// the editor's final state asks for exactly the same render, so this is the
/// one description both sides compare. **Any new input the render starts to
/// honour — a trim, a speed change, a filter — has to be added here in the same
/// change, or a pre-rendered clip will be sent ignoring it.**
fn render_fingerprint(media: &MediaRow) -> String {
    // A plain string rather than a struct: it is only ever compared, never
    // read back, and a stable textual form makes a stale marker obvious in a
    // temp directory listing.
    let (start, end) = trim_bounds(media);

    format!(
        "v3;remove_audio={};trim={}..{}",
        media.remove_audio.unwrap_or(0) != 0,
        start.map_or_else(|| "-".to_owned(), |value| value.to_string()),
        end.map_or_else(|| "-".to_owned(), |value| value.to_string()),
    )
}

/// The cut the editor asked for, as milliseconds into the recording.
///
/// A bound is dropped when it cannot describe a cut: a negative offset, or an
/// end at or before the start. The renderers are handed the raw numbers, so a
/// nonsensical pair here would produce an empty clip rather than a whole one.
fn trim_bounds(media: &MediaRow) -> (Option<i64>, Option<i64>) {
    let start = media.trim_start_ms.filter(|value| *value > 0);

    let end = media
        .trim_end_ms
        .filter(|value| *value > start.unwrap_or(0));

    (start, end)
}

/// Image codecs are CPU-bound: a full-resolution photo takes long enough to
/// encode that it must not run on an async worker.
async fn blocking<F, T>(task: F) -> Result<T>
where
    F: FnOnce() -> Result<T> + Send + 'static,
    T: Send + 'static,
{
    crate::database::lifecycle::spawn_blocking(task)
        .await
        .map_err(|error| TwonlyError::Generic(error.to_string()))?
}

/// Writes a webp thumbnail of `source` to `thumbnail`. A failure only costs
/// the preview, so it is logged and reported rather than returned.
async fn render_thumbnail(
    media_id: &str, source: std::path::PathBuf, thumbnail: std::path::PathBuf, is_video: bool,
) -> bool {
    let result = blocking(move || {
        if is_video {
            // Only the frame grab needs the platform's video decoder; the
            // scaling and encoding is the same code stills use.
            let frame = thumbnail.with_extension("frame.png");

            video::extract_frame(&source, &frame)?;

            let result = media_codec::create_image_thumbnail(&frame, &thumbnail);

            let _ = std::fs::remove_file(&frame);

            result
        } else {
            media_codec::create_image_thumbnail(&source, &thumbnail)
        }
    })
    .await;

    if let Err(error) = &result {
        tracing::warn!(media_id, %error, "could not create a thumbnail");
    }

    result.is_ok()
}

fn remove_file(path: &Path) {
    match std::fs::remove_file(path) {
        Ok(()) => {}
        Err(error) if error.kind() == std::io::ErrorKind::NotFound => {}
        Err(error) => tracing::warn!(path = %path.display(), %error, "could not remove file"),
    }
}

/// A rebuilt render can differ from a previously encrypted partial file.
/// Never encrypt different bytes with its old AEAD key/nonce pair. Existing
/// native requests already carry their own immutable encrypted envelopes.
pub(crate) async fn renew_encryption_material(
    connection: &mut sqlx::SqliteConnection, media_id: &str,
) -> Result<()> {
    let mut key = [0_u8; 32];
    let mut nonce = [0_u8; 12];
    rand::rng().fill_bytes(&mut key);
    rand::rng().fill_bytes(&mut nonce);
    sqlx::query(
        "UPDATE media_files SET encryption_key = ?, encryption_nonce = ?, encryption_mac = NULL
        WHERE media_id = ? AND encryption_mac IS NOT NULL",
    )
    .bind(key.as_slice())
    .bind(nonce.as_slice())
    .bind(media_id)
    .execute(connection)
    .await?;
    Ok(())
}

fn delivery_file_is_ready(path: &Path, media_type: &str) -> bool {
    file_size_or_zero(path) > 0 && (media_type != "video" || video::validate_file(path).is_ok())
}

fn file_size_or_zero(path: &Path) -> u64 {
    std::fs::metadata(path)
        .map(|metadata| metadata.len())
        .unwrap_or(0)
}

/// Drift persists this column as a JSON array of contact ids. Tolerate the
/// single-scalar form that an earlier Rust write produced.
pub(crate) fn parse_reupload_requested_by(value: Option<&str>) -> Vec<i64> {
    let Some(value) = value else {
        return Vec::new();
    };

    if let Ok(ids) = serde_json::from_str::<Vec<i64>>(value) {
        return ids;
    }

    value.parse::<i64>().map(|id| vec![id]).unwrap_or_default()
}

#[cfg(test)]
mod tests {

    use super::*;

    #[tokio::test]
    async fn interrupted_video_preparation_rebuilds_from_a_retained_source() -> Result<()> {
        let directory = tempfile::tempdir()?;
        let ctx =
            Context::init_for_testing(directory.path().join("db"), directory.path().join("data"))
                .await?;
        crate::api::ApiRuntime::close(&ctx).await?;
        UserConfig::save_json(&ctx, r#"{"userId":42,"username":"me","displayName":"Me"}"#)?;
        let service = MediaUploadService::new(&ctx);
        // Keep this local: exercise preparation without an external transfer.
        let id = service.initialize("video".into(), None, true).await?;
        let files = MediaFileService::new(&ctx);
        let original = files.original_path(&id, "video");
        let temp = files.temp_path(&id, "video");
        MediaFileService::ensure_parent(&original)?;
        let complete = video::test_video_bytes();
        std::fs::write(&original, &complete)?;
        for partial in [Vec::new(), complete[..complete.len() - 1].to_vec()] {
            std::fs::write(&temp, partial)?;
            let database = ctx.app_db.read().await.clone();
            sqlx::query("UPDATE media_files SET upload_state = 'preprocessing' WHERE media_id = ?")
                .bind(&id)
                .execute(&database.pool)
                .await?;
            let old_key: Vec<u8> =
                sqlx::query_scalar("SELECT encryption_key FROM media_files WHERE media_id = ?")
                    .bind(&id)
                    .fetch_one(&database.pool)
                    .await?;
            sqlx::query("UPDATE media_files SET encryption_mac = X'01' WHERE media_id = ?")
                .bind(&id)
                .execute(&database.pool)
                .await?;
            service.start_upload(&id).await?;
            let new_key: Vec<u8> =
                sqlx::query_scalar("SELECT encryption_key FROM media_files WHERE media_id = ?")
                    .bind(&id)
                    .fetch_one(&database.pool)
                    .await?;
            assert_ne!(new_key, old_key);
            assert_eq!(std::fs::read(&original)?, complete);
            assert_eq!(std::fs::read(&temp)?, complete);
            video::validate_file(&temp)?;
        }
        Ok(())
    }

    #[tokio::test]
    async fn an_upload_without_messages_keeps_its_memory() -> Result<()> {
        let directory = tempfile::tempdir()?;
        let ctx =
            Context::init_for_testing(directory.path().join("db"), directory.path().join("data"))
                .await?;
        crate::api::ApiRuntime::close(&ctx).await?;
        let database = ctx.app_db.read().await.clone();
        sqlx::raw_sql(
            "INSERT INTO media_files(media_id, type, upload_state, stored, cloud_state, \
             created_at) VALUES ('memory', 'image', 'uploading', 1, 'none', 1), ('cloud', \
             'image', 'preprocessing', 0, 'uploaded', 1), ('orphan', 'image', 'uploading', 0, \
             'none', 1);",
        )
        .execute(&database.pool)
        .await?;
        let files = MediaFileService::new(&ctx);
        for id in ["memory", "orphan"] {
            let stored = files.stored_path(id, "image");
            MediaFileService::ensure_parent(&stored)?;
            std::fs::write(&stored, b"image")?;
        }

        MediaUploadService::new(&ctx)
            .finish_started_uploads()
            .await?;

        let rows: Vec<(String, String)> =
            sqlx::query_as("SELECT media_id, upload_state FROM media_files ORDER BY media_id")
                .fetch_all(&database.pool)
                .await?;
        assert_eq!(
            rows,
            [
                ("cloud".into(), "storedOnly".into()),
                ("memory".into(), "storedOnly".into()),
            ]
        );
        assert!(files.stored_path("memory", "image").exists());
        assert!(!files.stored_path("orphan", "image").exists());
        Ok(())
    }

    #[tokio::test]
    async fn developer_mock_media_keeps_its_seeded_upload_state() -> Result<()> {
        let directory = tempfile::tempdir()?;
        let ctx =
            Context::init_for_testing(directory.path().join("db"), directory.path().join("data"))
                .await?;
        crate::api::ApiRuntime::close(&ctx).await?;
        let database = ctx.app_db.read().await.clone();
        sqlx::raw_sql(
            "INSERT INTO contacts(user_id, username) VALUES (7, 'mock_media_sender');
            INSERT INTO groups(group_id, group_name) VALUES ('g', 'g');
            INSERT INTO group_members(group_id, contact_id) VALUES ('g', 7);
            INSERT INTO media_files(media_id, type, upload_state) VALUES ('mock_gen_limited', \
             'image', 'uploadLimitReached');
            INSERT INTO messages(message_id, group_id, type, media_id) VALUES ('m', 'g', 'media', \
             'mock_gen_limited');",
        )
        .execute(&database.pool)
        .await?;

        // Neither a direct start nor the startup sweep prepares it for upload.
        let service = MediaUploadService::new(&ctx);
        service.start_upload("mock_gen_limited").await?;
        service.finish_started_uploads().await?;

        let state = sqlx::query_scalar!(
            "SELECT upload_state FROM media_files WHERE media_id = 'mock_gen_limited'"
        )
        .fetch_one(&database.pool)
        .await?;
        assert_eq!(state.as_deref(), Some("uploadLimitReached"));
        Ok(())
    }

    #[tokio::test]
    async fn unusable_video_stories_fail_instead_of_appearing_uploaded() -> Result<()> {
        let directory = tempfile::tempdir()?;
        let ctx =
            Context::init_for_testing(directory.path().join("db"), directory.path().join("data"))
                .await?;
        crate::api::ApiRuntime::close(&ctx).await?;
        let database = ctx.app_db.read().await.clone();
        sqlx::raw_sql(
            "INSERT INTO contacts(user_id, username) VALUES (7, 'peer');
            INSERT INTO groups(group_id, group_name) VALUES ('g', 'g');
            INSERT INTO group_members(group_id, contact_id) VALUES ('g', 7);
            INSERT INTO media_files(media_id, type, upload_state) VALUES ('broken', 'video', \
             'preprocessing');
            INSERT INTO messages(message_id, group_id, type, media_id, is_story) VALUES ('s', 'g', \
             'media', 'broken', 1);
            INSERT INTO receipts(receipt_id, contact_id, message_id, message) VALUES ('r', 7, 's', \
             X'00');",
        )
        .execute(&database.pool)
        .await?;
        let temp = MediaFileService::new(&ctx).temp_path("broken", "video");
        MediaFileService::ensure_parent(&temp)?;
        std::fs::write(&temp, [])?;
        MediaUploadService::new(&ctx).start_upload("broken").await?;
        assert_eq!(
            sqlx::query_scalar::<_, String>(
                "SELECT upload_state FROM media_files WHERE media_id = 'broken'"
            )
            .fetch_one(&database.pool)
            .await?,
            "preparationFailed"
        );
        assert_eq!(
            sqlx::query_scalar::<_, i64>(
                "SELECT COUNT(*) FROM message_actions WHERE message_id = 's' AND type = \
                 'sendFailed'"
            )
            .fetch_one(&database.pool)
            .await?,
            1
        );
        assert_eq!(
            sqlx::query_scalar::<_, i64>("SELECT COUNT(*) FROM receipts")
                .fetch_one(&database.pool)
                .await?,
            0
        );
        Ok(())
    }

    #[tokio::test]
    async fn legacy_failed_story_preparations_recover_only_with_a_usable_source() -> Result<()> {
        let directory = tempfile::tempdir()?;
        let ctx =
            Context::init_for_testing(directory.path().join("db"), directory.path().join("data"))
                .await?;
        crate::api::ApiRuntime::close(&ctx).await?;
        let database = ctx.app_db.read().await.clone();
        sqlx::raw_sql(
            "INSERT INTO contacts(user_id, username) VALUES (7, 'peer');
            INSERT INTO groups(group_id, group_name) VALUES ('g', 'g');
            INSERT INTO group_members(group_id, contact_id) VALUES ('g', 7);",
        )
        .execute(&database.pool)
        .await?;
        let files = MediaFileService::new(&ctx);
        for id in ["recoverable", "lost"] {
            sqlx::query(
                "INSERT INTO media_files(media_id, type, upload_state) VALUES (?, 'video', \
                 'storedOnly')",
            )
            .bind(id)
            .execute(&database.pool)
            .await?;
            sqlx::query(
                "INSERT INTO messages(message_id, group_id, type, media_id, is_story) VALUES (?, \
                 'g', 'media', ?, 1)",
            )
            .bind(id)
            .bind(id)
            .execute(&database.pool)
            .await?;
            sqlx::query(
                "INSERT INTO message_actions(message_id, contact_id, type) VALUES (?, 7, \
                 'sendFailed')",
            )
            .bind(id)
            .execute(&database.pool)
            .await?;
            let temp = files.temp_path(id, "video");
            MediaFileService::ensure_parent(&temp)?;
            std::fs::write(temp, [])?;
        }
        std::fs::write(
            files.original_path("recoverable", "video"),
            video::test_video_bytes(),
        )?;
        MediaUploadService::new(&ctx)
            .recover_legacy_story_preparations()
            .await?;
        let states: Vec<(String, String)> =
            sqlx::query_as("SELECT media_id, upload_state FROM media_files ORDER BY media_id")
                .fetch_all(&database.pool)
                .await?;
        assert_eq!(
            states,
            vec![
                ("lost".into(), "preparationFailed".into()),
                ("recoverable".into(), "preprocessing".into())
            ]
        );
        assert_eq!(
            sqlx::query_scalar::<_, i64>(
                "SELECT COUNT(*) FROM message_actions WHERE message_id = 'recoverable'"
            )
            .fetch_one(&database.pool)
            .await?,
            0
        );
        Ok(())
    }

    #[test]

    fn the_download_token_is_read_from_every_stored_envelope_format() {
        use crate::api::proto::client::{encrypted_content, Message};

        let media = |token: &[u8]| encrypted_content::Media {
            download_token: Some(token.to_vec()),
            ..Default::default()
        };

        let queued = |content: EncryptedContent| {
            Message {
                encrypted_content: Some(content.encode_to_vec()),
                ..Default::default()
            }
            .encode_to_vec()
        };

        let chat = EncryptedContent {
            media: Some(media(b"chat")),
            ..Default::default()
        };

        let story = EncryptedContent {
            story: Some(encrypted_content::Story {
                media: Some(media(b"story")),
                notify: false,
            }),
            ..Default::default()
        };

        assert_eq!(
            stored_download_token(&queued(chat.clone())),
            Some(b"chat".to_vec())
        );

        assert_eq!(
            stored_download_token(&queued(story)),
            Some(b"story".to_vec())
        );

        assert_eq!(
            stored_download_token(&chat.encode_to_vec()),
            Some(b"chat".to_vec())
        );

        assert_eq!(
            stored_download_token(&queued(EncryptedContent {
                text_message: Some(encrypted_content::TextMessage {
                    text: "no media".into(),
                    ..Default::default()
                }),
                ..Default::default()
            })),
            None
        );
    }

    #[tokio::test]
    async fn missing_reupload_source_fails_only_the_requesting_message_and_stops_retries(
    ) -> anyhow::Result<()> {
        let temp = tempfile::tempdir()?;
        let ctx = Context::init_for_testing(temp.path().join("database"), temp.path().join("data"))
            .await?;
        let database = ctx.app_db.read().await.clone();
        sqlx::query("INSERT INTO contacts(user_id, username) VALUES (7, 'alice'), (8, 'bob')")
            .execute(&database.pool)
            .await?;
        sqlx::query("INSERT INTO groups(group_id, group_name) VALUES ('g', 'Group')")
            .execute(&database.pool)
            .await?;
        sqlx::query("INSERT INTO group_members(group_id, contact_id) VALUES ('g', 7), ('g', 8)")
            .execute(&database.pool)
            .await?;
        sqlx::query(
            "INSERT INTO media_files(media_id, type, upload_state) VALUES ('gone', 'image', \
             'uploaded')",
        )
        .execute(&database.pool)
        .await?;
        sqlx::query(
            "INSERT INTO messages(message_id, group_id, type, media_id) VALUES ('first', 'g', \
             'media', 'gone'), ('second', 'g', 'media', 'gone')",
        )
        .execute(&database.pool)
        .await?;
        sqlx::query(
            "INSERT INTO receipts(receipt_id, contact_id, message_id, message) VALUES ('failed', \
             7, 'first', x'00'), ('other-member', 8, 'first', x'00'), ('other-message', 7, \
             'second', x'00')",
        )
        .execute(&database.pool)
        .await?;

        let service = MediaUploadService::new(&ctx);
        service.reupload(7, "gone", "first").await?;

        let failed: Vec<(String, i64)> = sqlx::query_as(
            "SELECT message_id, contact_id FROM message_actions WHERE type = 'sendFailed'",
        )
        .fetch_all(&database.pool)
        .await?;
        assert_eq!(failed, vec![("first".into(), 7)]);
        let remaining: Vec<String> =
            sqlx::query_scalar("SELECT receipt_id FROM receipts ORDER BY receipt_id")
                .fetch_all(&database.pool)
                .await?;
        assert_eq!(remaining, vec!["other-member", "other-message"]);
        assert_eq!(
            sqlx::query_scalar::<_, i64>("SELECT COUNT(*) FROM messages")
                .fetch_one(&database.pool)
                .await?,
            2
        );

        // Another peer error cannot enqueue an impossible compression again.
        assert!(!service.record_reupload_request(7, "gone", "first").await?);
        let state: (String, Option<String>, Option<String>) = sqlx::query_as(
            "SELECT upload_state, reupload_requested_by, reupload_targets FROM media_files WHERE \
             media_id = 'gone'",
        )
        .fetch_one(&database.pool)
        .await?;
        assert_eq!(state, ("uploaded".into(), None, None));
        database.close().await;
        Ok(())
    }

    #[tokio::test]
    async fn stored_metadata_hashes_empty_and_multiple_buffer_files() -> anyhow::Result<()> {
        let temp = tempfile::tempdir()?;
        let ctx = Context::init_for_testing(temp.path().join("database"), temp.path().join("data"))
            .await?;
        let database = ctx.app_db.read().await.clone();

        sqlx::query("INSERT INTO media_files(media_id, type) VALUES ('hash-fixture', 'video')")
            .execute(&database.pool)
            .await?;

        let path = temp.path().join("stored.bin");
        let service = MediaUploadService::new(&ctx);

        for (bytes, expected_hash) in [
            (
                Vec::new(),
                "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855",
            ),
            (
                (0..(2 * 65536 + 17)).map(|i| (i % 251) as u8).collect(),
                "1ec3437cee3cccf3647e130524ade52848571960a3340ae33573beef17d330b3",
            ),
        ] {
            std::fs::write(&path, &bytes)?;
            service
                .refresh_stored_metadata("hash-fixture", &path)
                .await?;

            let (size, hash): (i64, Vec<u8>) = sqlx::query_as(
                "SELECT size_in_bytes, stored_file_hash FROM media_files WHERE media_id = \
                 'hash-fixture'",
            )
            .fetch_one(&database.pool)
            .await?;

            assert_eq!(size as usize, bytes.len());
            assert_eq!(hex::encode(hash), expected_hash);
        }

        Ok(())
    }

    #[tokio::test]

    async fn sending_widget_media_moves_the_chat_first_and_counts_towards_flames(
    ) -> anyhow::Result<()> {
        let temp = tempfile::tempdir()?;

        let ctx = Context::init_for_testing(temp.path().join("database"), temp.path().join("data"))
            .await?;

        UserConfig::save_json(&ctx, r#"{"userId":42,"username":"me","displayName":"Me"}"#)?;

        let db = ctx.app_db.read().await.clone();

        let today = crate::utils::start_of_local_day()?;

        let now = chrono::Utc::now().timestamp();

        sqlx::query(
            "INSERT INTO contacts(user_id, username, widget_sharing_allowed) VALUES (7, 'peer', 1)",
        )
        .execute(&db.pool)
        .await?;

        sqlx::query(
            "INSERT INTO groups(group_id, group_name, last_message_exchange, flame_counter,
                                last_message_send, last_message_received, \
             last_flame_counter_change)
             VALUES ('widget-chat', 'Peer', 1, 4, ?, ?, ?), ('other-chat', 'Other', ?, 0, NULL, \
             NULL, NULL)",
        )
        .bind(today - 1)
        .bind(now)
        .bind(today - 1)
        .bind(now - 1)
        .execute(&db.pool)
        .await?;

        sqlx::query("INSERT INTO group_members(group_id, contact_id) VALUES ('widget-chat', 7)")
            .execute(&db.pool)
            .await?;

        let service = MediaUploadService::new(&ctx);

        for expected_media_count in 1..=2 {
            let media_id = service.initialize("image".into(), None, false).await?;

            service
                .insert_into_messages(media_id, vec!["widget-chat".into()], None, true, None)
                .await?;

            let first_chat: String = sqlx::query_scalar(
                "SELECT group_id FROM groups ORDER BY last_message_exchange DESC LIMIT 1",
            )
            .fetch_one(&db.pool)
            .await?;

            assert_eq!(first_chat, "widget-chat");

            let state = Group::flame_state(&db.pool, "widget-chat").await?;

            assert_eq!((state.counter, state.is_expiring), (5, false));

            let (total, sent_at, active_at): (i64, i64, i64) = sqlx::query_as(
                "SELECT total_media_counter, last_message_send, last_text_or_media_at FROM groups \
                 WHERE group_id = 'widget-chat'",
            )
            .fetch_one(&db.pool)
            .await?;

            assert_eq!(total, expected_media_count);

            assert!(sent_at >= now);

            assert!(active_at >= now);

            let sent: i64 =
                sqlx::query_scalar("SELECT media_send_counter FROM contacts WHERE user_id = 7")
                    .fetch_one(&db.pool)
                    .await?;

            assert_eq!(sent, expected_media_count);
        }

        Ok(())
    }

    #[tokio::test]

    async fn sending_media_unarchives_chats() -> anyhow::Result<()> {
        let temp = tempfile::tempdir()?;

        let ctx = Context::init_for_testing(temp.path().join("database"), temp.path().join("data"))
            .await?;

        UserConfig::save_json(&ctx, r#"{"userId":42,"username":"me","displayName":"Me"}"#)?;

        let database = ctx.app_db.read().await.clone();

        sqlx::query("INSERT INTO contacts(user_id, username, accepted) VALUES (7, 'sender', 1)")
            .execute(&database.pool)
            .await?;

        for (group_id, archived) in [("archived", 1_i64), ("active", 0)] {
            sqlx::query(
                "INSERT INTO groups(group_id, group_name, archived, deleted_content) VALUES (?, \
                 ?, ?, 1)",
            )
            .bind(group_id)
            .bind(group_id)
            .bind(archived)
            .execute(&database.pool)
            .await?;

            sqlx::query("INSERT INTO group_members(group_id, contact_id) VALUES (?, 7)")
                .bind(group_id)
                .execute(&database.pool)
                .await?;
        }

        let service = MediaUploadService::new(&ctx);

        let media_id = service.initialize("image".into(), None, false).await?;

        service
            .insert_into_messages(
                media_id,
                vec!["archived".into(), "active".into()],
                None,
                false,
                None,
            )
            .await?;

        let groups: Vec<(String, i64, i64)> = sqlx::query_as(
            "SELECT group_id, archived, deleted_content FROM groups ORDER BY group_id",
        )
        .fetch_all(&database.pool)
        .await?;

        assert_eq!(
            groups,
            vec![("active".into(), 0, 0), ("archived".into(), 0, 0)]
        );

        let count: i64 =
            sqlx::query_scalar("SELECT COUNT(*) FROM messages WHERE sender_id IS NULL")
                .fetch_one(&database.pool)
                .await?;

        assert_eq!(count, 2);

        Ok(())
    }

    #[tokio::test]

    /// A story to all contacts reaches every contact, also those without a
    /// chat or a recent exchange, and leaves the chat list exactly as it was.
    async fn all_contacts_story_leaves_the_chat_list_alone() -> anyhow::Result<()> {
        let temp = tempfile::tempdir()?;

        let ctx = Context::init_for_testing(temp.path().join("database"), temp.path().join("data"))
            .await?;

        UserConfig::save_json(&ctx, r#"{"userId":42,"username":"me","displayName":"Me"}"#)?;

        ctx.inject_test_user_id(42).await?;

        let database = ctx.app_db.read().await.clone();

        let now = chrono::Utc::now().timestamp();

        let recent = now - 21 * 24 * 60 * 60;

        let mut t = database.pool.begin().await?;

        for contact_id in 7..=10 {
            sqlx::query("INSERT INTO contacts(user_id, username, accepted) VALUES (?, ?, 1)")
                .bind(contact_id)
                .bind(format!("contact-{contact_id}"))
                .execute(&mut *t)
                .await?;
        }

        for (contact_id, last_exchange) in [
            (7, Some(recent)),
            (8, Some(now - 31 * 24 * 60 * 60)),
            (9, None),
        ] {
            let group_id = stories::direct_chat(&ctx, &mut t, contact_id).await?;

            sqlx::query(
                "UPDATE groups SET last_text_or_media_at = ?, archived = 1, deleted_content = 1, \
                 last_message_exchange = 123 WHERE group_id = ?",
            )
            .bind(last_exchange)
            .bind(group_id)
            .execute(&mut *t)
            .await?;
        }

        // A recent story in an otherwise empty chat is not an exchange.
        sqlx::query(
            "INSERT INTO messages(message_id, group_id, type, is_story, created_at) VALUES \
             ('previous-story', ?, 'media', 1, ?)",
        )
        .bind(Group::direct_chat_id(42, 9))
        .bind(now)
        .execute(&mut *t)
        .await?;

        t.commit().await?;

        let service = MediaUploadService::new(&ctx);

        let media_id = service.initialize("image".into(), None, false).await?;

        service
            .insert_into_messages(
                media_id.clone(),
                vec![],
                None,
                false,
                Some(StoryAudience {
                    all: true,
                    contact_group_ids: vec![],
                }),
            )
            .await?;

        let recipients: Vec<String> =
            sqlx::query_scalar("SELECT group_id FROM messages WHERE media_id = ? AND is_story = 1")
                .bind(&media_id)
                .fetch_all(&database.pool)
                .await?;

        let mut recipients = recipients;

        recipients.sort();

        let mut expected: Vec<String> = (7..=10)
            .map(|contact_id| Group::direct_chat_id(42, contact_id))
            .collect();

        expected.sort();

        assert_eq!(recipients, expected);

        let chat_states: Vec<(i64, i64, i64)> = sqlx::query_as(
            "SELECT archived, deleted_content, last_message_exchange FROM groups WHERE group_id \
             != ?",
        )
        .bind(Group::direct_chat_id(42, 10))
        .fetch_all(&database.pool)
        .await?;

        assert_eq!(
            chat_states,
            vec![(1, 1, 123); 3],
            "broadcasting a story must not unarchive, restore or reorder chats"
        );

        // The chat made for the contact who had none stays out of the list.
        let hidden: (i64, i64) =
            sqlx::query_as("SELECT archived, deleted_content FROM groups WHERE group_id = ?")
                .bind(Group::direct_chat_id(42, 10))
                .fetch_one(&database.pool)
                .await?;

        assert_eq!(hidden, (0, 1), "a chat made for a story must stay hidden");

        let last_exchange: i64 =
            sqlx::query_scalar("SELECT last_text_or_media_at FROM groups WHERE group_id = ?")
                .bind(Group::direct_chat_id(42, 7))
                .fetch_one(&database.pool)
                .await?;

        assert_eq!(last_exchange, recent, "stories must not renew eligibility");

        Ok(())
    }

    #[tokio::test]

    async fn refuses_a_story_send_with_no_resolved_recipients() -> anyhow::Result<()> {
        let temp = tempfile::tempdir()?;

        let data_dir = temp.path().join("data");

        std::fs::create_dir_all(data_dir.join("keyvalue"))?;

        std::fs::write(
            data_dir.join("keyvalue/user.json"),
            serde_json::to_vec(&UserConfig::default())?,
        )?;

        let ctx = Context::init_for_testing(temp.path().join("database"), data_dir).await?;

        let service = MediaUploadService::new(&ctx);

        let media_id = service.initialize("image".into(), None, false).await?;

        let error = service
            .insert_into_messages(
                media_id,
                vec![],
                None,
                false,
                Some(StoryAudience {
                    all: true,
                    contact_group_ids: vec![],
                }),
            )
            .await
            .unwrap_err();

        assert!(error.to_string().contains("no recipients"));

        let database = ctx.app_db.read().await.clone();

        let messages = sqlx::query_scalar::<_, i64>("SELECT COUNT(*) FROM messages")
            .fetch_one(&database.pool)
            .await?;

        assert_eq!(messages, 0);

        Ok(())
    }

    #[test]

    fn parses_both_reupload_requested_by_encodings() {
        assert!(parse_reupload_requested_by(None).is_empty());

        assert_eq!(parse_reupload_requested_by(Some("[3,7]")), vec![3, 7]);

        assert_eq!(parse_reupload_requested_by(Some("5")), vec![5]);

        assert!(parse_reupload_requested_by(Some("nonsense")).is_empty());
    }

    /// The gallery asks for a preview through this call and shows a blurhash
    /// until the file appears. When it only recorded that the file was still
    /// missing, every tile without a preview asked again forever.
    #[tokio::test]

    async fn a_missing_thumbnail_is_rendered_rather_than_only_recorded() -> anyhow::Result<()> {
        let temp = tempfile::tempdir()?;

        let data_dir = temp.path().join("data");

        std::fs::create_dir_all(data_dir.join("keyvalue"))?;

        std::fs::write(
            data_dir.join("keyvalue/user.json"),
            serde_json::to_vec(&UserConfig::default())?,
        )?;

        let ctx = Context::init_for_testing(temp.path().join("database"), data_dir).await?;

        let media_id = "media-thumbnail";

        let database = ctx.app_db.read().await.clone();

        sqlx::query("INSERT INTO media_files(media_id, type, stored) VALUES (?, 'image', 1)")
            .bind(media_id)
            .execute(&database.pool)
            .await?;

        drop(database);

        let files = MediaFileService::new(&ctx);

        let stored = files.stored_path(media_id, "image");

        MediaFileService::ensure_parent(&stored)?;

        image::DynamicImage::ImageRgb8(image::RgbImage::new(900, 1600)).save(&stored)?;

        let service = MediaUploadService::new(&ctx);

        service.media_step_finished(media_id, "thumbnail").await?;

        assert!(files.thumbnail_path(media_id).exists());

        let database = ctx.app_db.read().await.clone();

        let has_thumbnail: i64 =
            sqlx::query_scalar("SELECT has_thumbnail FROM media_files WHERE media_id = ?")
                .bind(media_id)
                .fetch_one(&database.pool)
                .await?;

        assert_eq!(has_thumbnail, 1);

        // A failed cloud backup may already have an oversized preview from an
        // older version. Refresh it without deleting the original media.
        let original = std::fs::read(&stored)?;

        std::fs::write(
            files.thumbnail_path(media_id),
            vec![0; media_codec::THUMBNAIL_MAX_BYTES + 1],
        )?;

        service.media_step_finished(media_id, "thumbnail").await?;

        let thumbnail = files.thumbnail_path(media_id);

        assert!(std::fs::metadata(&thumbnail)?.len() <= media_codec::THUMBNAIL_MAX_BYTES as u64);

        assert!(media_codec::decode(&thumbnail).is_ok());

        assert_eq!(std::fs::read(&stored)?, original);

        Ok(())
    }

    /// A restored backup brings back the database but none of the previews.
    /// Memories that were saved without a blurhash showed the "no image"
    /// placeholder there, so rendering a preview has to hash it, and a preview
    /// downloaded from the cloud without its stored file has to be hashed too.
    #[tokio::test]

    async fn every_thumbnail_leaves_a_blurhash_behind() -> anyhow::Result<()> {
        let temp = tempfile::tempdir()?;

        let data_dir = temp.path().join("data");

        std::fs::create_dir_all(data_dir.join("keyvalue"))?;

        std::fs::write(
            data_dir.join("keyvalue/user.json"),
            serde_json::to_vec(&UserConfig::default())?,
        )?;

        let ctx = Context::init_for_testing(temp.path().join("database"), data_dir).await?;

        let database = ctx.app_db.read().await.clone();

        sqlx::query(
            "INSERT INTO media_files(media_id, type, stored, cloud_state) VALUES ('rendered', \
             'image', 1, 'none'), ('cloud-only', 'image', 1, 'uploaded')",
        )
        .execute(&database.pool)
        .await?;

        drop(database);

        let files = MediaFileService::new(&ctx);

        let service = MediaUploadService::new(&ctx);

        let blurhash = |media_id: &'static str| {
            let ctx = &ctx;

            async move {
                let database = ctx.app_db.read().await.clone();

                sqlx::query_scalar::<_, Option<String>>(
                    "SELECT blurhash FROM media_files WHERE media_id = ?",
                )
                .bind(media_id)
                .fetch_one(&database.pool)
                .await
            }
        };

        // Rendered from the stored file.
        let stored = files.stored_path("rendered", "image");

        MediaFileService::ensure_parent(&stored)?;

        image::DynamicImage::ImageRgb8(image::RgbImage::from_pixel(
            900,
            1600,
            image::Rgb([20, 20, 200]),
        ))
        .save(&stored)?;

        service.media_step_finished("rendered", "thumbnail").await?;

        assert!(blurhash("rendered").await?.is_some());

        // Downloaded from the cloud: the preview exists, the stored file not.
        std::fs::copy(
            files.thumbnail_path("rendered"),
            files.thumbnail_path("cloud-only"),
        )?;

        assert!(blurhash("cloud-only").await?.is_none());

        service
            .media_step_finished("cloud-only", "thumbnail")
            .await?;

        assert_eq!(blurhash("cloud-only").await?, blurhash("rendered").await?);

        assert!(!files.stored_path("cloud-only", "image").exists());

        Ok(())
    }

    /// A freshly saved Memory used to become visible to Flutter before its
    /// source file existed. The one-shot repair added for the Memories viewer
    /// then consumed its attempt too early and left the row without a preview.
    #[tokio::test]

    async fn storing_a_memory_publishes_it_with_its_thumbnail() -> anyhow::Result<()> {
        let temp = tempfile::tempdir()?;

        let data_dir = temp.path().join("data");

        std::fs::create_dir_all(data_dir.join("keyvalue"))?;

        std::fs::write(
            data_dir.join("keyvalue/user.json"),
            serde_json::to_vec(&UserConfig::default())?,
        )?;

        let ctx = Context::init_for_testing(temp.path().join("database"), data_dir).await?;

        let media_id = "new-memory";

        let database = ctx.app_db.read().await.clone();

        sqlx::query("INSERT INTO media_files(media_id, type, stored) VALUES (?, 'image', 0)")
            .bind(media_id)
            .execute(&database.pool)
            .await?;

        drop(database);

        let files = MediaFileService::new(&ctx);

        let source = files.original_path(media_id, "image");

        MediaFileService::ensure_parent(&source)?;

        let original =
            image::DynamicImage::ImageRgb8(image::RgbImage::from_fn(256, 192, |x, y| {
                image::Rgb([(x % 16) as u8 * 13, (y % 16) as u8 * 11, 153])
            }));

        original.save_with_format(&source, image::ImageFormat::Png)?;

        // The delivery copy deliberately contains different pixels. It must
        // never replace the original capture in Memories.
        std::fs::write(
            files.temp_path(media_id, "image"),
            media_codec::encode_webp(
                &image::DynamicImage::ImageRgb8(image::RgbImage::new(256, 192)),
                60.0,
            )?,
        )?;

        MediaUploadService::new(&ctx).store(media_id).await?;

        assert!(files.thumbnail_path(media_id).exists());

        let database = ctx.app_db.read().await.clone();

        let state: (i64, i64) =
            sqlx::query_as("SELECT stored, has_thumbnail FROM media_files WHERE media_id = ?")
                .bind(media_id)
                .fetch_one(&database.pool)
                .await?;

        assert_eq!(state, (1, 1));

        let stored = files.stored_path(media_id, "image");

        assert_eq!(
            media_codec::decode(&stored)?.to_rgba8(),
            original.to_rgba8()
        );

        let (size, hash): (i64, Vec<u8>) = sqlx::query_as(
            "SELECT size_in_bytes, stored_file_hash FROM media_files WHERE media_id = ?",
        )
        .bind(media_id)
        .fetch_one(&database.pool)
        .await?;

        use sha2::Digest;

        assert_eq!(size as u64, std::fs::metadata(&stored)?.len());

        assert_eq!(hash, sha2::Sha256::digest(std::fs::read(&stored)?).to_vec());

        Ok(())
    }

    #[tokio::test]

    async fn unedited_video_memory_keeps_the_original_without_transcoding() -> anyhow::Result<()> {
        let temp = tempfile::tempdir()?;

        let data_dir = temp.path().join("data");

        std::fs::create_dir_all(data_dir.join("keyvalue"))?;

        std::fs::write(
            data_dir.join("keyvalue/user.json"),
            serde_json::to_vec(&UserConfig::default())?,
        )?;

        let ctx = Context::init_for_testing(temp.path().join("database"), data_dir).await?;

        let database = ctx.app_db.read().await.clone();

        sqlx::query("INSERT INTO media_files(media_id, type) VALUES ('original-video', 'video')")
            .execute(&database.pool)
            .await?;

        let files = MediaFileService::new(&ctx);

        let original = files.original_path("original-video", "video");

        MediaFileService::ensure_parent(&original)?;

        std::fs::write(&original, b"original camera video bytes")?;

        std::fs::write(
            files.temp_path("original-video", "video"),
            b"lossy delivery video bytes",
        )?;

        // The editor writes a transparent overlay even when nothing was drawn.
        image::DynamicImage::ImageRgba8(image::RgbaImage::new(8, 8))
            .save(files.overlay_image_path("original-video"))?;

        MediaUploadService::new(&ctx)
            .store("original-video")
            .await?;

        assert_eq!(
            std::fs::read(files.stored_path("original-video", "video"))?,
            b"original camera video bytes"
        );

        Ok(())
    }

    #[test]

    fn gallery_export_uses_real_format_and_cleans_its_temporary_file() -> anyhow::Result<()> {
        let temp = tempfile::tempdir()?;

        let stored = temp.path().join("memory-id.webp");

        image::DynamicImage::ImageRgb16(image::ImageBuffer::from_pixel(
            16,
            12,
            image::Rgb([12345_u16, 32123, 54321]),
        ))
        .save_with_format(&stored, image::ImageFormat::Png)?;

        let original_bytes = std::fs::read(&stored)?;

        let exported =
            prepare_gallery_export(&stored, "image", &media_exif::ExifMetadata::default())?;

        let path = exported.path.clone();

        assert_eq!(path.file_name().unwrap(), "memory-id.png");

        assert_eq!(std::fs::read(&path)?, original_bytes);

        drop(exported);

        assert!(!path.exists());

        assert_eq!(std::fs::read(&stored)?, original_bytes);

        // A HEIC original must retain its native format when exported, even
        // though its Memory path uses the historical .webp suffix.
        let heic_header = b"\x00\x00\x00\x18ftypheic\x00\x00\x00\x00mif1heic";

        std::fs::write(&stored, heic_header)?;

        let exported =
            prepare_gallery_export(&stored, "image", &media_exif::ExifMetadata::default())?;

        assert_eq!(exported.path.extension().unwrap(), "heic");

        assert_eq!(std::fs::read(&exported.path)?, heic_header);

        drop(exported);

        let gif = temp.path().join("animation.gif");

        std::fs::write(&gif, b"animated bytes")?;

        let exported = prepare_gallery_export(&gif, "gif", &media_exif::ExifMetadata::default())?;

        assert_eq!(exported.path, gif);

        drop(exported);

        assert!(gif.exists());

        Ok(())
    }

    #[test]

    fn media_lock_is_shared_per_media_id() {
        let first = media_lock("media-a");

        let second = media_lock("media-a");

        let other = media_lock("media-b");

        assert!(Arc::ptr_eq(&first, &second));

        assert!(!Arc::ptr_eq(&first, &other));
    }

    #[test]

    fn gps_export_writes_cannot_mutate_the_original_png_or_jpeg() -> anyhow::Result<()> {
        let temp = tempfile::tempdir()?;

        let image = image::DynamicImage::ImageRgb8(image::ImageBuffer::from_pixel(
            16,
            12,
            image::Rgb([1, 2, 3]),
        ));

        let metadata = media_exif::ExifMetadata {
            latitude: Some(52.52),
            longitude: Some(13.405),
            accuracy: Some(8.5),
            ..Default::default()
        };

        for format in [image::ImageFormat::Png, image::ImageFormat::Jpeg] {
            let stored = temp.path().join("captured-memory.webp");

            image.save_with_format(&stored, format)?;

            let original = std::fs::read(&stored)?;

            let export = prepare_gallery_export(&stored, "image", &metadata)?;

            assert_eq!(std::fs::read(&export.path)?, original);

            // ExifInterface rewrites only this copy on Android.
            std::fs::write(&export.path, b"export with native EXIF")?;

            assert_eq!(std::fs::read(&stored)?, original);
        }

        Ok(())
    }
}
