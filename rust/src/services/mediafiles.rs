/*
 * Copyright (c) 2026, Tobias Müller git@tsmr.eu
 *
 */

use crate::api::messages::outgoing::send_c2c_message_to_contact;
use crate::api::proto::client::{encrypted_content, EncryptedContent};
use crate::api::runtime::API_EVENTS;
use crate::bridge::api::{ApiEvent, ApiEventKind, RustApi};
use crate::context::Context;
use crate::error::{Result, TwonlyError};
use crate::services::media_upload::MediaUploadService;
use chacha20poly1305::aead::{AeadInOut, KeyInit};
use chacha20poly1305::{ChaCha20Poly1305, Nonce, Tag};
use prost::Message as _;
use sha2::{Digest, Sha256};
use sqlx::{Sqlite, Transaction};
use std::collections::HashMap;
use std::path::{Path, PathBuf};
use std::sync::{Arc, LazyLock, Mutex as StdMutex};
use std::time::Duration;
use tokio::sync::Mutex;

static DOWNLOAD_LOCKS: LazyLock<StdMutex<HashMap<String, Arc<Mutex<()>>>>> =
    LazyLock::new(|| StdMutex::new(HashMap::new()));

/// One media file is only ever downloaded by one task. Two of them share the
/// ciphertext and plaintext paths, so a second concurrent run reads what the
/// first is still writing and fails the authentication tag on whole bytes.
fn download_lock(media_id: &str) -> Arc<Mutex<()>> {
    let mut locks = DOWNLOAD_LOCKS
        .lock()
        .unwrap_or_else(|error| error.into_inner());

    locks.entry(media_id.to_owned()).or_default().clone()
}

/// How long a download may go without receiving anything.
const DOWNLOAD_STALL_TIMEOUT: Duration = Duration::from_secs(30);

fn download_url(token: &[u8]) -> String {
    format!(
        "{}download/{}",
        RustApi::api_base_url("https".into()),
        hex::encode(token)
    )
}

/// What the server says about a download token without transferring its
/// object.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]

pub(crate) enum DownloadAvailability {
    Available,
    /// The server does not know the token, or its object is gone, so the
    /// download can only end in a reupload request.
    Gone,
    /// No answer either way: a network failure, a storage outage, or a server
    /// that predates the check and refuses the method.
    Unknown,
}

impl DownloadAvailability {
    fn from_status(status: reqwest::StatusCode) -> Self {
        match status.as_u16() {
            200..=299 => Self::Available,
            403 | 410 => Self::Gone,
            _ => Self::Unknown,
        }
    }
}

struct DownloadMedia {
    media_id: String,
    media_type: String,
    download_token: Option<Vec<u8>>,
    encryption_key: Option<Vec<u8>>,
    encryption_mac: Option<Vec<u8>>,
    encryption_nonce: Option<Vec<u8>>,
}

struct ReuploadTarget {
    message_id: String,
    sender_id: i64,
}

/// Filesystem and download operations for media files. Upload preparation and
/// platform-specific media processing intentionally remain in Flutter.
pub struct MediaFileService {
    ctx: Arc<Context>,
}

impl MediaFileService {
    pub fn new(ctx: &Arc<Context>) -> Self {
        Self { ctx: ctx.clone() }
    }

    /// A terminated process leaves its transfer claimed, so `downloading` is
    /// picked up here as well. The reset happens per media file under its
    /// download lock rather than as one table-wide sweep: a sweep also
    /// un-claims the transfers that are still running, and the second
    /// downloader it lets in then races the first over the same files.
    pub async fn download_pending(&self) -> Result<()> {
        let database = self.ctx.app_db.read().await.clone();

        // The background wake-up runs this on a budget of a few seconds, so the
        // order decides what actually gets through: widget media is the whole
        // reason that wake-up happened, and newer media is what the user is
        // about to look at.
        let media_ids = sqlx::query_scalar!(
            r#"SELECT media_id FROM media_files
               WHERE download_state IN ('pending', 'downloading')
               ORDER BY is_widget_media DESC, created_at DESC"#
        )
        .fetch_all(&database.pool)
        .await?;

        drop(database);

        for media_id in media_ids {
            if let Err(error) = self.download(&media_id).await {
                tracing::warn!(media_id, %error, "media download failed");
            }
        }

        Ok(())
    }

    pub async fn download(&self, media_id: &str) -> Result<()> {
        self.download_with(media_id, || self.download_claimed(media_id))
            .await
    }

    async fn download_with<F, Fut>(&self, media_id: &str, transfer: F) -> Result<()>
    where
        F: FnOnce() -> Fut,
        Fut: std::future::Future<Output = Result<()>>,
    {
        let lock = download_lock(media_id);

        let _guard = lock.lock().await;

        let database = self.ctx.app_db.read().await.clone();

        // Nothing in this process holds the transfer any more, so a claim left
        // over from a process the OS reclaimed mid-download is recoverable.
        sqlx::query!(
            r#"UPDATE media_files SET download_state = 'pending'
               WHERE media_id = ? AND download_state = 'downloading'"#,
            media_id,
        )
        .execute(&database.pool)
        .await?;

        let claimed = sqlx::query!(
            r#"UPDATE media_files SET download_state = 'downloading'
               WHERE media_id = ? AND download_state = 'pending'"#,
            media_id,
        )
        .execute(&database.pool)
        .await?
        .rows_affected();

        if claimed == 0 {
            return Ok(());
        }

        let result = transfer().await;

        if result.is_err() {
            sqlx::query!(
                r#"UPDATE media_files SET download_state = 'pending'
                   WHERE media_id = ? AND download_state = 'downloading'"#,
                media_id,
            )
            .execute(&database.pool)
            .await?;
        }

        match result {
            Err(TwonlyError::MediaDownloadUnavailable(error)) => {
                tracing::warn!(media_id, %error, "media download deferred until a retry");
                Ok(())
            }
            Ok(()) => {
                // A chat member may have saved this before it arrived here.
                if let Err(error) = MediaUploadService::new(&self.ctx)
                    .store_pending_saves(Some(media_id))
                    .await
                {
                    tracing::warn!(media_id, %error, "could not keep media saved before download");
                }
                Ok(())
            }
            result => result,
        }
    }

    /// Asks the server, with an `OPTIONS` request, whether a download token
    /// still leads to an object. Cheap enough for the notification path, which
    /// must not download whole files before it shows anything.
    pub(crate) async fn download_availability(token: &[u8]) -> DownloadAvailability {
        let Ok(client) = crate::api::http::client_builder().build() else {
            return DownloadAvailability::Unknown;
        };

        match client
            .request(reqwest::Method::OPTIONS, download_url(token))
            .timeout(Duration::from_secs(3))
            .send()
            .await
        {
            Ok(response) => DownloadAvailability::from_status(response.status()),
            Err(_) => DownloadAvailability::Unknown,
        }
    }

    /// Incoming media is inserted inside a transaction owned by the message
    /// handler. Wait until that transaction becomes visible before claiming it.
    pub async fn download_when_available(&self, media_id: &str) -> Result<()> {
        crate::performance::measure("media.download", "http.client", async {
            for _ in 0..40 {
                let database = self.ctx.app_db.read().await.clone();

                let state = sqlx::query_scalar!(
                    "SELECT download_state FROM media_files WHERE media_id = ?",
                    media_id,
                )
                .fetch_optional(&database.pool)
                .await?
                .flatten();

                match state.as_deref() {
                    Some("pending") => return self.download(media_id).await,
                    Some(_) => return Ok(()),
                    None => tokio::time::sleep(Duration::from_millis(50)).await,
                }
            }

            Err(TwonlyError::Generic(format!(
                "media {media_id} was not committed in time"
            )))
        })
        .await
    }

    async fn download_claimed(&self, media_id: &str) -> Result<()> {
        let database = self.ctx.app_db.read().await.clone();

        let messages = sqlx::query!(
            r#"SELECT m.message_id, m.sender_id, c.account_deleted
               FROM messages m
               LEFT JOIN contacts c ON c.user_id = m.sender_id
               WHERE m.media_id = ?"#,
            media_id,
        )
        .fetch_all(&database.pool)
        .await?;

        if messages.is_empty() {
            let media_type =
                sqlx::query_scalar!("SELECT type FROM media_files WHERE media_id = ?", media_id,)
                    .fetch_optional(&database.pool)
                    .await?;

            sqlx::query!("DELETE FROM media_files WHERE media_id = ?", media_id)
                .execute(&database.pool)
                .await?;

            if let Some(media_type) = media_type {
                self.remove_files(media_id, &media_type)?;
            }

            return Ok(());
        }

        if messages.len() != 1 {
            return Err(TwonlyError::Generic(format!(
                "media {media_id} has {} original messages",
                messages.len()
            )));
        }

        let message = &messages[0];

        if message.sender_id.is_none() {
            return Err(TwonlyError::Generic(format!(
                "media {media_id} has no sender"
            )));
        }

        if message.account_deleted.unwrap_or(1) != 0 {
            let media_type =
                sqlx::query_scalar!("SELECT type FROM media_files WHERE media_id = ?", media_id,)
                    .fetch_optional(&database.pool)
                    .await?;

            sqlx::query!("DELETE FROM media_files WHERE media_id = ?", media_id)
                .execute(&database.pool)
                .await?;

            sqlx::query!(
                "DELETE FROM messages WHERE message_id = ?",
                message.message_id
            )
            .execute(&database.pool)
            .await?;

            if let Some(media_type) = media_type {
                self.remove_files(media_id, &media_type)?;
            }

            return Ok(());
        }

        let media = sqlx::query_as!(
            DownloadMedia,
            r#"SELECT media_id, type AS media_type, download_token,
                      encryption_key, encryption_mac, encryption_nonce
               FROM media_files WHERE media_id = ?"#,
            media_id,
        )
        .fetch_optional(&database.pool)
        .await?
        .ok_or_else(|| TwonlyError::Generic(format!("media {media_id} not found")))?;

        let encrypted_path = self.encrypted_path(&media.media_id, &media.media_type);

        let started = std::time::Instant::now();

        if !encrypted_path.exists() && !self.fetch_encrypted(&media, &encrypted_path).await? {
            return Ok(());
        }

        if let Err(error) = self.decrypt(&media, &encrypted_path).await {
            // The ciphertext on disk cannot be authenticated. Dropping it and
            // fetching it again is what separates a transfer that was cut short
            // from a key that genuinely does not match: without this, one
            // truncated download poisons every later attempt at the same file.
            tracing::warn!(media_id, %error, "media decryption failed; downloading it again");

            let _ = std::fs::remove_file(&encrypted_path);

            if !self.fetch_encrypted(&media, &encrypted_path).await? {
                return Ok(());
            }

            if let Err(error) = self.decrypt(&media, &encrypted_path).await {
                tracing::warn!(media_id, %error, "media decryption failed; requesting reupload");

                let _ = std::fs::remove_file(&encrypted_path);

                self.request_reupload(media_id).await?;

                return Ok(());
            }
        }

        tracing::info!(
            media_id,
            media_type = media.media_type,
            elapsed_ms = started.elapsed().as_millis() as u64,
            "media download finished"
        );

        if let Err(error) = MediaUploadService::new(&self.ctx)
            .create_story_thumbnail(media_id)
            .await
        {
            tracing::warn!(media_id, %error, "could not create the story thumbnail");
        }

        if media.media_type == "audio" {
            if let Err(error) = self.audio_waveform(media_id).await {
                // The chat extracts it again when it shows the message.
                tracing::warn!(media_id, %error, "could not extract the voice message waveform");
            }
        }

        let is_widget = sqlx::query_scalar!(
            "SELECT is_widget_media FROM media_files WHERE media_id = ?",
            media_id
        )
        .fetch_optional(&database.pool)
        .await?
        .unwrap_or(0)
            != 0;

        if is_widget {
            crate::services::home_widget::refresh_manifest(&self.ctx).await?;

            // Rewriting the manifest changes nothing on the home screen by
            // itself: both platforms keep drawing what they built earlier. The
            // widgets are native, so only Flutter can ask them to redraw, and
            // the notification worker refreshes them on its own path.
            let _ = API_EVENTS.send(ApiEvent {
                kind: ApiEventKind::WidgetMediaReceived,
                state: None,
                message: None,
            });
        }

        Ok(())
    }

    /// Fetches the ciphertext and puts it in place as one step.
    ///
    /// The bytes land under a partial name and are renamed once the whole body
    /// is on disk, because the presence of `encrypted_path` is what every later
    /// attempt reads as "already downloaded". A process the OS reclaims
    /// mid-transfer must therefore leave nothing behind under that name.
    ///
    /// Returns `false` when the object is gone from the server and a reupload
    /// has been requested instead.
    async fn fetch_encrypted(&self, media: &DownloadMedia, encrypted_path: &Path) -> Result<bool> {
        let token = media
            .download_token
            .as_deref()
            .ok_or_else(|| TwonlyError::Generic("media has no download token".into()))?;

        self.fetch_from(
            &download_url(token),
            DOWNLOAD_STALL_TIMEOUT,
            media,
            encrypted_path,
        )
        .await
    }

    /// Gives up once nothing arrived for `stall`. There is no limit for the
    /// whole transfer: each attempt starts from zero, so on a slow connection
    /// a large video would never get through.
    async fn fetch_from(
        &self, url: &str, stall: Duration, media: &DownloadMedia, encrypted_path: &Path,
    ) -> Result<bool> {
        let media_id = &media.media_id;

        // The server answers with a redirect to the object storage, which the
        // client follows on its own.
        let response = crate::api::http::client_builder()
            .connect_timeout(stall)
            .read_timeout(stall)
            .build()
            .map_err(|error| TwonlyError::Generic(error.to_string()))?
            .get(url)
            .send()
            .await
            // reqwest includes the URL in Display, including the secret token.
            .map_err(|error| {
                TwonlyError::MediaDownloadUnavailable(error.without_url().to_string())
            })?;

        let status = response.status();

        if status == reqwest::StatusCode::NOT_FOUND || status == reqwest::StatusCode::FORBIDDEN {
            // 403 is a token the server does not know, 404 an object that is
            // gone. Which one it was is the first question about a reupload.
            tracing::warn!(
                media_id,
                status = status.as_u16(),
                "media download was refused; requesting a reupload"
            );

            self.request_reupload(media_id).await?;

            return Ok(false);
        }

        if !status.is_success() {
            let reason = format!("media download returned HTTP {status}");
            return Err(
                if status.is_server_error() || status == reqwest::StatusCode::TOO_MANY_REQUESTS {
                    TwonlyError::MediaDownloadUnavailable(reason)
                } else {
                    TwonlyError::Generic(reason)
                },
            );
        }

        let bytes = response.bytes().await.map_err(|error| {
            TwonlyError::MediaDownloadUnavailable(error.without_url().to_string())
        })?;

        let partial_path = self.partial_download_path(media_id, &media.media_type);

        Self::ensure_parent(&partial_path)?;

        std::fs::write(&partial_path, bytes)?;

        std::fs::rename(&partial_path, encrypted_path)?;

        Ok(true)
    }

    async fn decrypt(&self, media: &DownloadMedia, encrypted_path: &Path) -> Result<()> {
        let key = media.encryption_key.as_deref().ok_or_else(|| {
            TwonlyError::Generic(format!("media {} has no encryption key", media.media_id))
        })?;

        let nonce = media.encryption_nonce.as_deref().ok_or_else(|| {
            TwonlyError::Generic(format!("media {} has no encryption nonce", media.media_id))
        })?;

        let mac = media.encryption_mac.as_deref().ok_or_else(|| {
            TwonlyError::Generic(format!("media {} has no encryption MAC", media.media_id))
        })?;

        let cipher = ChaCha20Poly1305::new_from_slice(key)?;

        if nonce.len() != 12 {
            return Err(TwonlyError::Generic(
                "invalid media encryption nonce".into(),
            ));
        }

        if mac.len() != 16 {
            return Err(TwonlyError::Generic("invalid media encryption MAC".into()));
        }

        let nonce = Nonce::try_from(nonce).expect("nonce length was checked");

        let tag = Tag::try_from(mac).expect("tag length was checked");

        let mut bytes = std::fs::read(encrypted_path)?;

        cipher.decrypt_inout_detached(&nonce, b"", bytes.as_mut_slice().into(), &tag)?;

        let temp_path = self.temp_path(&media.media_id, &media.media_type);

        Self::ensure_parent(&temp_path)?;

        std::fs::write(&temp_path, &bytes)?;

        let hash = Sha256::digest(&bytes).to_vec();

        let size = bytes.len() as i64;

        // Keep the file update and state transition ordered: ready is only
        // visible after the plaintext has been written successfully.
        let database = self.ctx.app_db.read().await.clone();

        sqlx::query!(
            r#"UPDATE media_files SET download_state = 'ready', stored_file_hash = ?,
                      size_in_bytes = ?
               WHERE media_id = ?"#,
            hash,
            size,
            media.media_id,
        )
        .execute(&database.pool)
        .await?;

        std::fs::remove_file(encrypted_path)?;

        Ok(())
    }

    /// The received messages whose sender can still be asked for this media.
    async fn reupload_targets(
        pool: &sqlx::SqlitePool, media_id: &str,
    ) -> Result<Vec<ReuploadTarget>> {
        // Widget media is marked opened the moment it arrives, since nobody
        // ever opens it in a chat. Asking only for what has not been opened
        // would therefore never ask for it at all, and the state set by a
        // request hides the message for good. A story replays after it was
        // opened, so the same holds for it.
        Ok(sqlx::query_as!(
            ReuploadTarget,
            r#"SELECT message_id, sender_id AS "sender_id!: i64" FROM messages
               WHERE media_id = ? AND sender_id IS NOT NULL
                 AND (opened_at IS NULL OR is_widget_media = 1 OR is_story = 1)"#,
            media_id,
        )
        .fetch_all(pool)
        .await?)
    }

    /// Moves a `ready` media file whose plaintext is gone, as after a backup
    /// restore, which brings back the rows but not the files, back to
    /// `reuploadRequested`. Only that state lets the copy the sender sends
    /// again replace the dead download token. Returns whether it did.
    ///
    /// A download writes the plaintext before it sets `ready` and does both
    /// under the download lock, so under that lock a `ready` row without its
    /// file has really lost it.
    async fn mark_missing_plaintext(&self, media_id: &str) -> Result<bool> {
        let lock = download_lock(media_id);

        let _guard = lock.lock().await;

        let database = self.ctx.app_db.read().await.clone();

        let media_type = sqlx::query_scalar!(
            "SELECT type FROM media_files WHERE media_id = ? AND download_state = 'ready'",
            media_id,
        )
        .fetch_optional(&database.pool)
        .await?;

        let Some(media_type) = media_type else {
            return Ok(false);
        };

        if self.temp_path(media_id, &media_type).try_exists()? {
            return Ok(false);
        }

        // With nobody to ask, the new state would only show a loader that
        // never ends.
        if Self::reupload_targets(&database.pool, media_id)
            .await?
            .is_empty()
        {
            return Ok(false);
        }

        let changed = sqlx::query!(
            r#"UPDATE media_files SET download_state = 'reuploadRequested'
               WHERE media_id = ? AND download_state = 'ready'"#,
            media_id,
        )
        .execute(&database.pool)
        .await?
        .rows_affected();

        Ok(changed > 0)
    }

    /// Asks the sender again for media marked `ready` whose plaintext the
    /// viewer could not find. Sends nothing when the file is there after all
    /// or a request is already pending, so opening the media again does not
    /// make the sender upload it again.
    pub async fn request_reupload_of_missing_file(&self, media_id: &str) -> Result<()> {
        if !self.mark_missing_plaintext(media_id).await? {
            return Ok(());
        }

        tracing::warn!(
            media_id,
            "media plaintext is missing; requesting a reupload"
        );

        self.request_reupload(media_id).await
    }

    pub async fn request_reupload(&self, media_id: &str) -> Result<()> {
        let database = self.ctx.app_db.read().await.clone();

        let targets = Self::reupload_targets(&database.pool, media_id).await?;

        // A concurrent attempt that already produced the plaintext outranks
        // this one; overwriting `ready` would hide a message that is fine.
        sqlx::query!(
            r#"UPDATE media_files SET download_state = 'reuploadRequested'
               WHERE media_id = ? AND download_state IS NOT 'ready'"#,
            media_id,
        )
        .execute(&database.pool)
        .await?;

        drop(database);

        tracing::info!(
            media_id,
            senders = targets.len(),
            "requesting a media reupload"
        );

        for target in targets {
            let content = EncryptedContent {
                media_update: Some(encrypted_content::MediaUpdate {
                    r#type: encrypted_content::media_update::Type::DecryptionError.into(),
                    target_message_id: target.message_id,
                }),
                ..Default::default()
            };

            send_c2c_message_to_contact()
                .ctx(&self.ctx)
                .contact_id(target.sender_id)
                .encrypted_content(content.encode_to_vec())
                .call()
                .await?;
        }

        Ok(())
    }

    /// Sends every pending reupload request again. Received media that is
    /// marked `ready` but lost its plaintext, as after a backup restore, is
    /// asked for as well.
    pub async fn retry_pending_reuploads(&self) -> Result<()> {
        let database = self.ctx.app_db.read().await.clone();

        // Saved media plays from its stored copy, so a missing temp file does
        // not make it unavailable.
        let ready_ids = sqlx::query_scalar!(
            r#"SELECT f.media_id FROM media_files f
               WHERE f.download_state = 'ready' AND f.stored = 0
                 AND EXISTS (
                     SELECT 1 FROM messages m
                     WHERE m.media_id = f.media_id AND m.sender_id IS NOT NULL
                       AND (m.opened_at IS NULL OR m.is_widget_media = 1 OR m.is_story = 1)
                 )"#
        )
        .fetch_all(&database.pool)
        .await?;

        drop(database);

        // One media file that cannot be handled must not keep the others
        // waiting.
        for media_id in ready_ids {
            match self.mark_missing_plaintext(&media_id).await {
                Ok(true) => {
                    tracing::warn!(
                        media_id,
                        "media plaintext is missing; requesting a reupload"
                    );
                }
                Ok(false) => {}
                Err(error) => {
                    tracing::warn!(media_id, %error, "could not check the media plaintext");
                }
            }
        }

        let database = self.ctx.app_db.read().await.clone();

        let media_ids = sqlx::query_scalar!(
            "SELECT media_id FROM media_files WHERE download_state = 'reuploadRequested'"
        )
        .fetch_all(&database.pool)
        .await?;

        drop(database);

        for media_id in media_ids {
            if let Err(error) = self.request_reupload(&media_id).await {
                tracing::warn!(media_id, %error, "could not request a media reupload");
            }
        }

        Ok(())
    }

    pub fn remove_files(&self, media_id: &str, media_type: &str) -> Result<()> {
        if media_type == "video" {
            self.discard_interrupted_renders(media_id)?;
        }
        for path in self.paths(media_id, media_type) {
            match std::fs::remove_file(path) {
                Ok(()) => {}
                Err(error) if error.kind() == std::io::ErrorKind::NotFound => {}
                Err(error) => return Err(error.into()),
            }
        }

        Ok(())
    }

    pub async fn remove_files_if_deleted(
        &self, t: &mut Transaction<'_, Sqlite>, media_id: &str, media_type: &str,
    ) -> Result<()> {
        let still_exists = sqlx::query_scalar!(
            "SELECT EXISTS(SELECT 1 FROM media_files WHERE media_id = ?)",
            media_id,
        )
        .fetch_one(&mut **t)
        .await?
            != 0;

        if !still_exists {
            self.remove_files(media_id, media_type)?;
        }

        Ok(())
    }

    /// Whether any file of this media, temporary or stored, is on the device.
    pub(crate) fn has_files(&self, media_id: &str, media_type: &str) -> Result<bool> {
        for path in self.paths(media_id, media_type) {
            if path.try_exists()? {
                return Ok(true);
            }
        }

        Ok(false)
    }

    fn paths(&self, media_id: &str, media_type: &str) -> Vec<PathBuf> {
        let extension = Self::extension(media_type);

        let base = PathBuf::from(&self.ctx.config.data_dir).join("mediafiles");

        vec![
            base.join("tmp").join(format!("{media_id}.{extension}")),
            base.join("tmp")
                .join(format!("{media_id}.encrypted.{extension}")),
            base.join("tmp")
                .join(format!("{media_id}.download.{extension}")),
            base.join("tmp")
                .join(format!("{media_id}.original.{extension}")),
            base.join("tmp")
                .join(format!("{media_id}.upload.{extension}")),
            base.join("tmp")
                .join(format!("{media_id}.ffmpeg.{extension}")),
            base.join("tmp").join(format!("{media_id}.overlay.png")),
            base.join("tmp").join(format!("{media_id}.prerendered.mp4")),
            base.join("tmp")
                .join(format!("{media_id}.prerendered.json")),
            base.join("stored").join(format!("{media_id}.{extension}")),
            base.join("stored")
                .join(format!("{media_id}.thumbnail.webp")),
            base.join("tmp").join(format!("{media_id}.waveform.bin")),
            base.join("tmp")
                .join(format!("{media_id}.waveform.partial")),
            base.join("tmp").join(format!("{media_id}.levels.bin")),
        ]
    }

    /// Media lives under one directory per lifecycle stage. Both Rust and the
    /// Flutter view layer derive these names from the media id, so they must
    /// stay in sync with `MediaFileService` on the Dart side.
    fn media_path(
        &self, directory: &str, media_id: &str, suffix: &str, extension: &str,
    ) -> PathBuf {
        PathBuf::from(&self.ctx.config.data_dir)
            .join("mediafiles")
            .join(directory)
            .join(format!("{media_id}{suffix}.{extension}"))
    }

    pub(crate) fn stored_path(&self, media_id: &str, media_type: &str) -> PathBuf {
        self.media_path("stored", media_id, "", Self::extension(media_type))
    }

    pub(crate) fn thumbnail_path(&self, media_id: &str) -> PathBuf {
        self.media_path("stored", media_id, ".thumbnail", "webp")
    }

    /// The bars of a voice message, see [`crate::native::audio`].
    pub(crate) fn waveform_path(&self, media_id: &str) -> PathBuf {
        self.media_path("tmp", media_id, ".waveform", "bin")
    }

    /// Returns the waveform of a voice message, extracting it on first use.
    /// `None` while the audio file is not on disk yet.
    ///
    /// Downloads extract it right away, so a message received in the
    /// background can be played without waiting for the decoder. Sent and
    /// older messages extract it here the first time a chat shows them.
    pub(crate) async fn audio_waveform(&self, media_id: &str) -> Result<Option<Vec<u8>>> {
        let path = self.waveform_path(media_id);

        match std::fs::read(&path) {
            Ok(waveform) if !waveform.is_empty() => return Ok(Some(waveform)),
            Ok(_) => {}
            Err(error) if error.kind() == std::io::ErrorKind::NotFound => {}
            Err(error) => return Err(error.into()),
        }

        let source = self.temp_path(media_id, "audio");

        if !source.exists() {
            return Ok(None);
        }

        let scratch = self.media_path("tmp", media_id, ".levels", "bin");

        let started = std::time::Instant::now();

        let waveform = crate::database::lifecycle::spawn_blocking(move || {
            crate::native::audio::extract_waveform(&source, &scratch)
        })
        .await
        .map_err(|error| TwonlyError::Generic(error.to_string()))??;

        // The download and an open chat may extract the same message at once;
        // renaming keeps a reader from ever seeing half a file.
        let partial = self.media_path("tmp", media_id, ".waveform", "partial");

        Self::ensure_parent(&partial)?;

        std::fs::write(&partial, &waveform)?;

        std::fs::rename(&partial, &path)?;

        tracing::info!(
            media_id,
            elapsed_ms = started.elapsed().as_millis() as u64,
            "voice message waveform extracted"
        );

        Ok(Some(waveform))
    }

    pub(crate) fn original_path(&self, media_id: &str, media_type: &str) -> PathBuf {
        self.media_path("tmp", media_id, ".original", Self::extension(media_type))
    }

    pub(crate) fn overlay_image_path(&self, media_id: &str) -> PathBuf {
        self.media_path("tmp", media_id, ".overlay", "png")
    }

    pub(crate) fn upload_request_path(&self, media_id: &str, media_type: &str) -> PathBuf {
        self.media_path("tmp", media_id, ".upload", Self::extension(media_type))
    }

    /// The transcode produced before the user picked recipients. It is only a
    /// candidate: `prerender_matches` decides whether the editor's final
    /// settings are still the ones it was produced with.
    pub(crate) fn prerendered_path(&self, media_id: &str) -> PathBuf {
        self.media_path("tmp", media_id, ".prerendered", "mp4")
    }

    fn prerender_marker_path(&self, media_id: &str) -> PathBuf {
        self.media_path("tmp", media_id, ".prerendered", "json")
    }

    /// Records the render inputs the pre-rendered clip was produced with.
    /// Written only after the render finished, so a marker on disk also proves
    /// the clip is whole.
    pub(crate) fn write_prerender_marker(&self, media_id: &str, fingerprint: &str) -> Result<()> {
        let marker = self.prerender_marker_path(media_id);

        Self::ensure_parent(&marker)?;

        std::fs::write(&marker, fingerprint.as_bytes())?;

        Ok(())
    }

    /// Whether the pre-rendered clip can be sent as it stands, which is true
    /// only while the editor still asks for exactly what it was produced with.
    pub(crate) fn prerender_matches(&self, media_id: &str, fingerprint: &str) -> bool {
        if crate::native::video::validate_file(&self.prerendered_path(media_id)).is_err() {
            return false;
        }

        std::fs::read_to_string(self.prerender_marker_path(media_id))
            .is_ok_and(|marker| marker == fingerprint)
    }

    pub(crate) fn discard_interrupted_renders(&self, media_id: &str) -> Result<()> {
        let directory = PathBuf::from(&self.ctx.config.data_dir).join("mediafiles/tmp");
        let entries = match std::fs::read_dir(directory) {
            Ok(entries) => entries,
            Err(error) if error.kind() == std::io::ErrorKind::NotFound => return Ok(()),
            Err(error) => return Err(error.into()),
        };
        let prefix = format!("{media_id}.");
        for entry in entries {
            let entry = entry?;
            let name = entry.file_name();
            let name = name.to_string_lossy();
            if name.starts_with(&prefix) && name.contains(".rendering-") {
                match std::fs::remove_file(entry.path()) {
                    Ok(()) => {}
                    Err(error) if error.kind() == std::io::ErrorKind::NotFound => {}
                    Err(error) => return Err(error.into()),
                }
            }
        }
        Ok(())
    }

    pub(crate) fn discard_prerender(&self, media_id: &str) {
        let _ = std::fs::remove_file(self.prerendered_path(media_id));

        let _ = std::fs::remove_file(self.prerender_marker_path(media_id));
    }

    pub(crate) fn temp_path(&self, media_id: &str, media_type: &str) -> PathBuf {
        PathBuf::from(&self.ctx.config.data_dir)
            .join("mediafiles/tmp")
            .join(format!("{media_id}.{}", Self::extension(media_type)))
    }

    pub(crate) fn encrypted_path(&self, media_id: &str, media_type: &str) -> PathBuf {
        PathBuf::from(&self.ctx.config.data_dir)
            .join("mediafiles/tmp")
            .join(format!(
                "{media_id}.encrypted.{}",
                Self::extension(media_type)
            ))
    }

    /// Where an in-flight download accumulates before it is renamed onto
    /// [`Self::encrypted_path`].
    fn partial_download_path(&self, media_id: &str, media_type: &str) -> PathBuf {
        PathBuf::from(&self.ctx.config.data_dir)
            .join("mediafiles/tmp")
            .join(format!(
                "{media_id}.download.{}",
                Self::extension(media_type)
            ))
    }

    pub(crate) fn extension(media_type: &str) -> &'static str {
        match media_type {
            "video" => "mp4",
            "gif" => "gif",
            "audio" => "m4a",
            _ => "webp",
        }
    }

    pub(crate) fn ensure_parent(path: &Path) -> Result<()> {
        if let Some(parent) = path.parent() {
            std::fs::create_dir_all(parent)?;
        }

        Ok(())
    }
}

/// Retry committed removals without deleting files for rolled-back commands.
/// Deletes a chat's messages through `delete`, then the files nothing needs
/// any more. A save that is still being written finds its media through the
/// message, so it is finished first or the Memory would be lost.
pub(crate) async fn with_chat_media_cleanup<T>(
    ctx: &Arc<Context>, delete: impl std::future::Future<Output = Result<T>>,
) -> Result<T> {
    if let Err(error) = MediaUploadService::new(ctx).store_pending_saves(None).await {
        tracing::warn!(%error, "could not finish pending saves before deleting a chat");
    }

    let result = delete.await?;

    if let Err(error) = cleanup_pending_file_removals(ctx).await {
        tracing::warn!(%error, "pending media file cleanup will be retried");
    }

    Ok(result)
}

pub(crate) async fn cleanup_pending_file_removals(ctx: &Arc<Context>) -> Result<()> {
    let database = ctx.app_db.read().await.clone();

    let service = MediaFileService::new(ctx);

    crate::database::app::messages::writes::drain_file_removals(&database, |id, kind| {
        service.remove_files(id, kind)
    })
    .await
}

#[cfg(test)]
mod tests {
    use super::*;

    #[tokio::test]
    async fn a_ready_media_file_without_its_plaintext_awaits_a_reupload() -> Result<()> {
        let directory = tempfile::tempdir()?;
        let ctx =
            Context::init_for_testing(directory.path().join("db"), directory.path().join("data"))
                .await?;
        let database = ctx.app_db.read().await.clone();
        for statement in [
            "INSERT INTO contacts(user_id, username, accepted) VALUES (7, 'sender', 1)",
            "INSERT INTO groups(group_id, group_name) VALUES ('group', 'Group')",
            "INSERT INTO media_files(media_id, type, download_state) VALUES ('lost', 'image', \
             'ready'), ('kept', 'image', 'ready'), ('own', 'image', 'ready')",
            "INSERT INTO messages(message_id, group_id, sender_id, type, media_id, is_story, \
             opened_at, created_at) VALUES ('lost-story', 'group', 7, 'media', 'lost', 1, 1, 1), \
             ('kept-story', 'group', 7, 'media', 'kept', 1, 1, 1)",
            "INSERT INTO messages(message_id, group_id, sender_id, type, media_id, created_at) \
             VALUES ('own-media', 'group', NULL, 'media', 'own', 1)",
        ] {
            sqlx::query(statement).execute(&database.pool).await?;
        }
        let service = MediaFileService::new(&ctx);
        let kept = service.temp_path("kept", "image");
        MediaFileService::ensure_parent(&kept)?;
        std::fs::write(&kept, b"plaintext")?;

        // An opened story is still asked for, as it replays until it expires.
        assert!(service.mark_missing_plaintext("lost").await?);
        // Asking twice must not send the sender a second request.
        assert!(!service.mark_missing_plaintext("lost").await?);
        assert!(!service.mark_missing_plaintext("kept").await?);
        // Nobody could send the user's own media again.
        assert!(!service.mark_missing_plaintext("own").await?);

        let states: Vec<(String, String)> =
            sqlx::query_as("SELECT media_id, download_state FROM media_files ORDER BY media_id")
                .fetch_all(&database.pool)
                .await?;
        assert_eq!(
            states,
            [
                ("kept".into(), "ready".into()),
                ("lost".into(), "reuploadRequested".into()),
                ("own".into(), "ready".into()),
            ]
        );
        Ok(())
    }

    #[tokio::test]
    async fn a_transport_failure_keeps_the_download_pending_and_a_later_retry_completes(
    ) -> Result<()> {
        let directory = tempfile::tempdir()?;
        let ctx =
            Context::init_for_testing(directory.path().join("db"), directory.path().join("data"))
                .await?;
        let database = ctx.app_db.read().await.clone();
        sqlx::query(
            "INSERT INTO media_files(media_id, type, download_state) VALUES ('retry', 'image', \
             'pending')",
        )
        .execute(&database.pool)
        .await?;
        let service = MediaFileService::new(&ctx);

        service
            .download_with("retry", || async {
                Err(TwonlyError::MediaDownloadUnavailable(
                    "connection reset by peer".into(),
                ))
            })
            .await?;
        let state: String =
            sqlx::query_scalar("SELECT download_state FROM media_files WHERE media_id = 'retry'")
                .fetch_one(&database.pool)
                .await?;
        assert_eq!(state, "pending");

        service
            .download_with("retry", || async {
                sqlx::query(
                    "UPDATE media_files SET download_state = 'ready' WHERE media_id = 'retry'",
                )
                .execute(&database.pool)
                .await?;
                Ok(())
            })
            .await?;
        let state: String =
            sqlx::query_scalar("SELECT download_state FROM media_files WHERE media_id = 'retry'")
                .fetch_one(&database.pool)
                .await?;
        assert_eq!(state, "ready");
        service
            .download_with("retry", || async {
                panic!("a ready download must not be transferred twice")
            })
            .await?;
        Ok(())
    }

    #[tokio::test]
    async fn a_non_transport_failure_remains_an_error_and_does_not_strand_the_claim() -> Result<()>
    {
        let directory = tempfile::tempdir()?;
        let ctx =
            Context::init_for_testing(directory.path().join("db"), directory.path().join("data"))
                .await?;
        let database = ctx.app_db.read().await.clone();
        sqlx::query(
            "INSERT INTO media_files(media_id, type, download_state) VALUES ('broken', 'image', \
             'pending')",
        )
        .execute(&database.pool)
        .await?;
        let error = MediaFileService::new(&ctx)
            .download_with("broken", || async {
                Err(TwonlyError::Generic(
                    "invalid media encryption nonce".into(),
                ))
            })
            .await
            .unwrap_err();
        assert!(matches!(error, TwonlyError::Generic(_)));
        let state: String =
            sqlx::query_scalar("SELECT download_state FROM media_files WHERE media_id = 'broken'")
                .fetch_one(&database.pool)
                .await?;
        assert_eq!(state, "pending");
        Ok(())
    }

    const STALL: Duration = Duration::from_millis(500);

    /// Answers one request with `head` and then each of `chunks`, `pause`
    /// apart. Keeps the connection open for a while after the last one.
    fn serve_once(
        head: String, chunks: Vec<&'static [u8]>, pause: Duration,
    ) -> (String, std::thread::JoinHandle<()>) {
        use std::io::{BufRead, BufReader, Write};
        let listener = std::net::TcpListener::bind("127.0.0.1:0").unwrap();
        let url = format!("http://{}/file", listener.local_addr().unwrap());
        let server = std::thread::spawn(move || {
            let (socket, _) = listener.accept().unwrap();
            let mut stream = BufReader::new(socket);
            let mut line = String::new();
            while line != "\r\n" {
                line.clear();
                assert_ne!(stream.read_line(&mut line).unwrap(), 0);
            }
            // The client may be gone by now.
            let _ = stream.get_mut().write_all(head.as_bytes());
            for chunk in chunks {
                std::thread::sleep(pause);
                let _ = stream.get_mut().write_all(chunk);
            }
            std::thread::sleep(STALL * 3);
        });
        (url, server)
    }

    /// The outcome of a download from `url`, and the file it left behind.
    async fn fetch(url: &str) -> (Result<bool>, Option<Vec<u8>>) {
        let directory = tempfile::tempdir().unwrap();
        let ctx =
            Context::init_for_testing(directory.path().join("db"), directory.path().join("data"))
                .await
                .unwrap();
        let media = DownloadMedia {
            media_id: "media".into(),
            media_type: "video".into(),
            download_token: None,
            encryption_key: None,
            encryption_mac: None,
            encryption_nonce: None,
        };
        let service = MediaFileService::new(&ctx);
        let path = service.encrypted_path(&media.media_id, &media.media_type);
        let result = service.fetch_from(url, STALL, &media, &path).await;
        (result, std::fs::read(path).ok())
    }

    #[tokio::test]
    async fn a_slow_download_may_take_longer_than_the_timeout() {
        let head = "HTTP/1.1 200 OK\r\nContent-Length: 20\r\n\r\n".to_owned();
        let (url, server) = serve_once(head, vec![b"ab"; 10], STALL / 4);
        let started = std::time::Instant::now();
        let (result, file) = fetch(&url).await;
        assert!(result.unwrap());
        assert!(started.elapsed() > STALL * 2);
        assert_eq!(file.unwrap(), b"ab".repeat(10));
        server.join().unwrap();
    }

    #[tokio::test]
    async fn a_download_that_stops_halfway_is_tried_again_later() {
        let head = "HTTP/1.1 200 OK\r\nContent-Length: 20\r\n\r\n".to_owned();
        let (url, server) = serve_once(head, vec![b"ab"; 3], Duration::ZERO);
        let result = tokio::time::timeout(Duration::from_secs(10), fetch(&url));
        let (result, file) = result.await.expect("still waiting");
        assert!(matches!(
            result,
            Err(TwonlyError::MediaDownloadUnavailable(_))
        ));
        assert_eq!(file, None, "half a file was kept");
        server.join().unwrap();
    }

    #[tokio::test]
    async fn a_download_follows_the_redirect_to_the_storage() {
        for (status, outcome, content) in [
            ("200 OK", Some(true), Some(b"ab".to_vec())),
            // Gone from the storage, so the sender is asked for it again.
            ("404 Not Found", Some(false), None),
            ("503 Service Unavailable", None, None),
        ] {
            let head = format!("HTTP/1.1 {status}\r\nContent-Length: 2\r\n\r\n");
            let (storage, stored) = serve_once(head, vec![b"ab"], Duration::ZERO);
            let head =
                format!("HTTP/1.1 302 Found\r\nLocation: {storage}\r\nContent-Length: 0\r\n\r\n");
            let (url, server) = serve_once(head, vec![], Duration::ZERO);
            let (result, file) = fetch(&url).await;
            match outcome {
                Some(outcome) => assert_eq!(result.unwrap(), outcome),
                None => assert!(matches!(
                    result,
                    Err(TwonlyError::MediaDownloadUnavailable(_))
                )),
            }
            assert_eq!(file, content);
            server.join().unwrap();
            stored.join().unwrap();
        }
    }
}
