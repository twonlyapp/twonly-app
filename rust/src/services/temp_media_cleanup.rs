//! Deletes the temporary files of received media, and of Memories that were
//! saved without being sent, once nothing needs them.
//!
//! Two rules outrank freeing space: a saved file and media that was not opened
//! yet are never deleted. This module therefore only removes files inside
//! `mediafiles/tmp`, never through `MediaFileService::remove_files`, which also
//! deletes the stored copy, and it keeps the files whenever it is not certain.

use crate::context::Context;
use crate::error::{Result, TwonlyError};
use crate::native::video;
use crate::services::mediafiles::MediaFileService;
use crate::services::{media_codec, stories};
use sha2::{Digest, Sha256};
use sqlx::SqliteConnection;
use std::path::{Path, PathBuf};
use std::sync::Arc;
use std::time::Duration;

/// The viewer may still show opened media, or be about to save it. The chat
/// timer waits this long as well: without its message, media counts as done.
pub(crate) const OPENED_GRACE_SECONDS: i64 = 60 * 60;

/// The editor may still be open on media that was just saved.
const SAVED_GRACE: Duration = Duration::from_secs(60 * 60);

/// Keeps other writers waiting only briefly while many rows are removed.
const ROWS_PER_TRANSACTION: usize = 100;

/// Who the files of one media item in the temporary folder belong to.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub(crate) enum TempOwner {
    /// Someone else sent it. Only received media has a download state.
    Received,
    /// A Memory without a send. Saving in the editor creates one that never
    /// had an upload state; `storedOnly` is one whose send went away.
    UnsentMemory,
    /// Anything else, above all media this device sends.
    Send,
}

pub(crate) async fn owner(ctx: &Arc<Context>, media_id: &str) -> Result<TempOwner> {
    let database = ctx.app_db.read().await.clone();

    let Some(media) = sqlx::query!(
        r#"SELECT upload_state, download_state, stored AS "stored: bool"
           FROM media_files WHERE media_id = ?"#,
        media_id,
    )
    .fetch_optional(&database.pool)
    .await?
    else {
        return Ok(TempOwner::Send);
    };

    Ok(
        match (media.upload_state.as_deref(), media.download_state) {
            (None, Some(_)) => TempOwner::Received,
            (None | Some("storedOnly"), None) if media.stored => TempOwner::UnsentMemory,
            _ => TempOwner::Send,
        },
    )
}

/// False when the media is marked as saved but its stored file is missing, is
/// not exactly what was recorded when it was saved, or cannot be read. The
/// last check matters for a hash that was recorded after the damage. The
/// temporary file may then be the only good copy. Also false for a stored file
/// without the mark, which is a save that has not finished.
pub(crate) async fn saved_copy_is_safe(ctx: &Arc<Context>, media_id: &str) -> Result<bool> {
    let database = ctx.app_db.read().await.clone();

    let Some(media) = sqlx::query!(
        r#"SELECT type AS media_type, stored AS "stored: bool", size_in_bytes, stored_file_hash
           FROM media_files WHERE media_id = ?"#,
        media_id,
    )
    .fetch_optional(&database.pool)
    .await?
    else {
        return Ok(true);
    };

    drop(database);

    let path = MediaFileService::new(ctx).stored_path(media_id, &media.media_type);

    if !media.stored {
        return Ok(!path.try_exists()?);
    }

    let (Some(size), Some(hash)) = (media.size_in_bytes, media.stored_file_hash) else {
        return Ok(false);
    };

    crate::database::lifecycle::spawn_blocking(move || {
        Ok(matches_record(&path, size, &hash)? && is_readable(&path, &media.media_type))
    })
    .await
    .map_err(|error| TwonlyError::Generic(error.to_string()))?
}

fn is_readable(path: &Path, media_type: &str) -> bool {
    match media_type {
        "image" | "gif" => media_codec::decode(path).is_ok(),
        "video" => video::validate_file(path).is_ok(),
        // Nothing here can tell whether it is intact.
        _ => false,
    }
}

fn matches_record(path: &Path, size: i64, hash: &[u8]) -> Result<bool> {
    if !has_size(path, size)? {
        return Ok(false);
    }

    let mut hasher = Sha256::new();
    let mut file = std::fs::File::open(path)?;
    let mut buffer = vec![0_u8; 64 * 1024];

    loop {
        let read = match std::io::Read::read(&mut file, &mut buffer) {
            Ok(0) => break,
            Ok(read) => read,
            Err(error) if error.kind() == std::io::ErrorKind::Interrupted => continue,
            Err(error) => return Err(error.into()),
        };
        hasher.update(&buffer[..read]);
    }

    Ok(hasher.finalize().as_slice() == hash)
}

fn has_size(path: &Path, size: i64) -> Result<bool> {
    match std::fs::metadata(path) {
        Ok(metadata) => Ok(size > 0 && metadata.is_file() && metadata.len() as i64 == size),
        Err(error) if error.kind() == std::io::ErrorKind::NotFound => Ok(false),
        Err(error) => Err(error.into()),
    }
}

struct Purgeable {
    media_type: String,
    stored: bool,
    size_in_bytes: Option<i64>,
}

/// Deletes `temp_files`, the files of one media item in the temporary folder,
/// unless something still needs them. Returns whether it did.
pub(crate) async fn purge_temp_files(
    ctx: &Arc<Context>, media_id: &str, owner: TempOwner, temp_files: &[PathBuf],
) -> Result<bool> {
    if owner == TempOwner::UnsentMemory && !all_unchanged_for(temp_files, SAVED_GRACE)? {
        return Ok(false);
    }

    // Hashing a video takes a while, so it happens before the write lock.
    if !saved_copy_is_safe(ctx, media_id).await? {
        return Ok(false);
    }

    let database = ctx.app_db.read().await.clone();

    // Reopening media marks it as unopened again. Holding the write lock until
    // the files are gone keeps that, a save, a send and a new download from
    // happening between the check and the deletion.
    let mut transaction = database.pool.begin_with("BEGIN IMMEDIATE").await?;

    let media = match owner {
        TempOwner::Received => purgeable_received(&mut transaction, media_id).await?,
        TempOwner::UnsentMemory => purgeable_memory(&mut transaction, media_id).await?,
        TempOwner::Send => None,
    };

    let Some(media) = media else {
        return Ok(false);
    };

    // The state can have changed since the hash was compared.
    let stored_path = MediaFileService::new(ctx).stored_path(media_id, &media.media_type);
    let still_safe = if media.stored {
        has_size(&stored_path, media.size_in_bytes.unwrap_or(0))?
    } else {
        !stored_path.try_exists()?
    };

    if !still_safe {
        return Ok(false);
    }

    for path in temp_files {
        match std::fs::remove_file(path) {
            Ok(()) => {}
            Err(error) if error.kind() == std::io::ErrorKind::NotFound => {}
            Err(error) => return Err(error.into()),
        }
    }

    transaction.commit().await?;

    Ok(true)
}

/// Whether none of the files was written to within `grace`. A file dated in
/// the future counts as just written.
fn all_unchanged_for(paths: &[PathBuf], grace: Duration) -> Result<bool> {
    for path in paths {
        let modified = match std::fs::metadata(path) {
            Ok(metadata) => metadata.modified()?,
            Err(error) if error.kind() == std::io::ErrorKind::NotFound => continue,
            Err(error) => return Err(error.into()),
        };

        if modified.elapsed().unwrap_or_default() < grace {
            return Ok(false);
        }
    }

    Ok(true)
}

/// The Memory if its temporary files are only leftovers of saving it.
async fn purgeable_memory(
    connection: &mut SqliteConnection, media_id: &str,
) -> Result<Option<Purgeable>> {
    Ok(sqlx::query!(
        r#"SELECT f.type AS media_type, f.size_in_bytes
           FROM media_files f
           WHERE f.media_id = ?
             AND f.stored = 1
             AND (f.upload_state IS NULL OR f.upload_state = 'storedOnly')
             AND f.download_state IS NULL
             AND f.is_draft_media = 0
             AND f.is_widget_media = 0
             AND f.gallery_export_pending = 0
             AND f.reupload_requested_by IS NULL
             AND f.reupload_targets IS NULL
             AND NOT EXISTS (
               SELECT 1 FROM direct_media_upload_jobs j WHERE j.media_id = f.media_id
             )
             -- Any message at all keeps the files. An old story in particular
             -- would be sent again once its temporary video is missing.
             AND NOT EXISTS (SELECT 1 FROM messages m WHERE m.media_id = f.media_id)"#,
        media_id,
    )
    .fetch_optional(connection)
    .await?
    .map(|row| Purgeable {
        media_type: row.media_type,
        stored: true,
        size_in_bytes: row.size_in_bytes,
    }))
}

/// The received media if nothing needs its temporary files any more.
async fn purgeable_received(
    connection: &mut SqliteConnection, media_id: &str,
) -> Result<Option<Purgeable>> {
    let now = chrono::Utc::now().timestamp();

    Ok(sqlx::query!(
        r#"SELECT f.type AS media_type, f.stored AS "stored: bool", f.size_in_bytes
           FROM media_files f
           WHERE f.media_id = ?
             AND f.upload_state IS NULL
             -- Any other state is a download that is running or still to come.
             AND f.download_state = 'ready'
             AND f.is_draft_media = 0
             AND f.is_widget_media = 0
             AND NOT EXISTS (
               SELECT 1 FROM messages m
               WHERE m.media_id = f.media_id
                 AND (
                   m.opened_at IS NULL
                   OR m.opened_at > ?
                   OR m.is_widget_media = 1
                   -- Voice messages stay playable while they are in the chat.
                   OR f.type = 'audio'
                   -- A story plays from the temporary file until it expires.
                   OR (m.is_story = 1 AND m.created_at > ?)
                   -- A save that has not finished yet needs these bytes.
                   OR (m.media_stored = 1 AND f.stored = 0)
                   -- Can be reopened for as long as the message is in the chat.
                   OR (
                     m.media_stored = 0
                     AND (
                       m.is_story = 1
                       OR (
                         f.requires_authentication = 0
                         AND f.display_limit_in_milliseconds IS NULL
                       )
                     )
                   )
                 )
             )"#,
        media_id,
        now - OPENED_GRACE_SECONDS,
        now - stories::MAX_STORY_LIFETIME_SECONDS,
    )
    .fetch_optional(connection)
    .await?
    .map(|row| Purgeable {
        media_type: row.media_type,
        stored: row.stored,
        size_in_bytes: row.size_in_bytes,
    }))
}

/// Removes the rows of received media whose message is gone and that has no
/// file left on this device. A Memory, also one that is only in the cloud,
/// always keeps its row. Never deletes a file.
pub(crate) async fn remove_leftover_rows(ctx: &Arc<Context>) -> Result<u64> {
    let database = ctx.app_db.read().await.clone();

    let candidates = sqlx::query!(
        r#"SELECT f.media_id, f.type AS media_type FROM media_files f
           WHERE f.upload_state IS NULL AND f.download_state = 'ready' AND f.stored = 0
             AND f.cloud_state = 'none'
             AND NOT EXISTS (SELECT 1 FROM messages m WHERE m.media_id = f.media_id)"#,
    )
    .fetch_all(&database.pool)
    .await?;

    let files = MediaFileService::new(ctx);
    let mut removed = 0;

    for chunk in candidates.chunks(ROWS_PER_TRANSACTION) {
        let mut transaction = database.pool.begin_with("BEGIN IMMEDIATE").await?;

        for media in chunk {
            if files.has_files(&media.media_id, &media.media_type)? {
                continue;
            }

            removed += sqlx::query!(
                r#"DELETE FROM media_files
                   WHERE media_id = ?
                     AND upload_state IS NULL AND download_state = 'ready' AND stored = 0
                     AND cloud_state = 'none'
                     AND is_draft_media = 0 AND is_widget_media = 0
                     AND gallery_export_pending = 0
                     AND NOT EXISTS (
                       SELECT 1 FROM messages m WHERE m.media_id = media_files.media_id
                     )
                     AND NOT EXISTS (
                       SELECT 1 FROM imported_memories i WHERE i.media_id = media_files.media_id
                     )"#,
                media.media_id,
            )
            .execute(&mut *transaction)
            .await?
            .rows_affected();
        }

        transaction.commit().await?;
    }

    Ok(removed)
}

#[cfg(test)]
mod tests;
