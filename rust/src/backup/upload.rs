//! Backup policy and uploads shared by the settings action and OS schedulers.

use super::backup_archive::BackupArchive;
use super::backup_identity::BackupIdentity;
use super::progress::{self, BackupStage};
use crate::bridge::api::RustApi;
use crate::context::Context;
use crate::database::lifecycle::Operation;
use crate::error::{Result, TwonlyError};
use crate::keys::BackupPasswordKeys;
use crate::user_config::UserConfig;
use chrono::{DateTime, Utc};
use serde::{Deserialize, Serialize};
use std::io::{Cursor, Read};
use std::path::Path;
use std::sync::Arc;
use std::time::Duration;

/// How long a whole request may take that carries little or no data.
const REQUEST_TIMEOUT: Duration = Duration::from_secs(60);

/// How long an archive upload may make no progress. There is no limit for the
/// whole upload, since a large archive takes long on a slow connection. The
/// server reads nothing while it stores a part, which takes up to two minutes.
const UPLOAD_STALL_TIMEOUT: Duration = Duration::from_secs(3 * 60);

const UPLOAD_CHUNK_BYTES: u64 = 64 * 1024;

static UPLOADS: tokio::sync::Mutex<()> = tokio::sync::Mutex::const_new(());

/// Held while an identity backup goes online or the password changes, so a
/// run that read the previous keys cannot upload them after their deletion.
static IDENTITY: tokio::sync::Mutex<()> = tokio::sync::Mutex::const_new(());

#[derive(Clone, Copy, Default, PartialEq, Debug, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
enum UploadState {
    #[default]
    None,
    Pending,
    Failed,
    Success,
}

/// Keep the historical Dart JSON format so existing backups/settings migrate
/// without resetting their last successful upload timestamps.
#[derive(Default, Debug, Serialize, Deserialize)]
#[serde(default, rename_all = "camelCase")]
struct Status {
    identity_state: UploadState,
    #[serde(deserialize_with = "read_timestamp")]
    identity_last_success_full: Option<DateTime<Utc>>,
    identity_size: Option<u64>,
    archive_state: UploadState,
    #[serde(deserialize_with = "read_timestamp")]
    archive_last_success_full: Option<DateTime<Utc>>,
    archive_size: Option<u64>,
}

fn read_timestamp<'de, D: serde::Deserializer<'de>>(
    deserializer: D,
) -> std::result::Result<Option<DateTime<Utc>>, D::Error> {
    use chrono::TimeZone;
    let value = Option::<String>::deserialize(deserializer)?;
    value
        .map(|value| {
            DateTime::parse_from_rfc3339(&value)
                .map(|date| date.with_timezone(&Utc))
                .or_else(|_| {
                    chrono::NaiveDateTime::parse_from_str(&value, "%Y-%m-%dT%H:%M:%S%.f").map(
                        |date| {
                            chrono::Local
                                .from_local_datetime(&date)
                                .earliest()
                                .map(|date| date.with_timezone(&Utc))
                                .unwrap_or_else(|| date.and_utc())
                        },
                    )
                })
                .map_err(serde::de::Error::custom)
        })
        .transpose()
}

fn due(state: UploadState, last: Option<DateTime<Utc>>, days: i64, now: DateTime<Utc>) -> bool {
    state != UploadState::Success
        || last.is_none_or(|last| last < now - chrono::Duration::days(days))
}

fn status_path(ctx: &Context) -> std::path::PathBuf {
    Path::new(&ctx.config.data_dir).join("keyvalue/current_backup_state.json")
}

fn load_status(ctx: &Context) -> Result<Status> {
    match std::fs::read(status_path(ctx)) {
        Ok(bytes) => match serde_json::from_slice(&bytes) {
            Ok(status) => Ok(status),
            Err(error) => {
                tracing::warn!(%error, "invalid backup status; retrying both uploads");
                Ok(Status::default())
            }
        },
        Err(error) if error.kind() == std::io::ErrorKind::NotFound => Ok(Status::default()),
        Err(error) => Err(error.into()),
    }
}

fn save_status(ctx: &Context, status: &Status) -> Result<()> {
    save_json(&status_path(ctx), status)
}

fn save_json(path: &Path, value: &impl Serialize) -> Result<()> {
    std::fs::create_dir_all(path.parent().unwrap())?;
    let pending = path.with_extension("json.pending");
    let mut file = std::fs::File::create(&pending)?;
    serde_json::to_writer(&mut file, value)?;
    file.sync_all()?;
    std::fs::rename(pending, path)?;
    Ok(())
}

/// Identity backups of previous passwords that are still to be deleted.
fn retired_path(ctx: &Context) -> std::path::PathBuf {
    Path::new(&ctx.config.data_dir).join("keyvalue/retired_identity_backups.json")
}

fn load_retired(ctx: &Context) -> Result<Vec<String>> {
    match std::fs::read(retired_path(ctx)) {
        Ok(bytes) => Ok(serde_json::from_slice(&bytes)?),
        Err(error) if error.kind() == std::io::ErrorKind::NotFound => Ok(Vec::new()),
        Err(error) => Err(error.into()),
    }
}

/// Deletes the identity backups of previous passwords, so those passwords
/// stop restoring the account. False while one is still online.
async fn delete_retired(ctx: &Context, client: &reqwest::Client, base_url: &str) -> Result<bool> {
    let retired = load_retired(ctx)?;
    if retired.is_empty() {
        return Ok(true);
    }
    let current = ctx
        .key_manager
        .lock()
        .await
        .backup_password
        .as_ref()
        .map(|keys| hex::encode(keys.backup_id));
    let mut remaining = Vec::new();
    for id in retired {
        // Changing back to a previous password made its backup current again.
        if current.as_ref() == Some(&id) || remaining.contains(&id) {
            continue;
        }
        match client
            .delete(format!("{base_url}backup/identity/{id}"))
            .timeout(REQUEST_TIMEOUT)
            .send()
            .await
        {
            Ok(response)
                if response.status().is_success()
                    || response.status() == reqwest::StatusCode::NOT_FOUND =>
            {
                tracing::info!("deleted the identity backup of a previous password");
            }
            Ok(response) => {
                tracing::warn!(status = %response.status(), "previous identity backup not deleted");
                remaining.push(id);
            }
            Err(error) => {
                tracing::warn!(
                    error = %crate::api::http::describe_error(error),
                    "previous identity backup not deleted; will retry"
                );
                remaining.push(id);
            }
        }
    }
    if remaining.is_empty() {
        std::fs::remove_file(retired_path(ctx))?;
    } else {
        save_json(&retired_path(ctx), &remaining)?;
    }
    Ok(remaining.is_empty())
}

/// Switches the identity backup to a new password. A change only takes effect
/// once the backup is online under the new password, so a failed one leaves
/// the previous password working; the previous backup is deleted afterwards.
pub(crate) async fn change_password(
    ctx: &Arc<Context>, user_id: i64, password: &str, operation: &Operation,
) -> Result<()> {
    let client = crate::api::http::client_builder()
        .timeout(REQUEST_TIMEOUT)
        .build()
        .map_err(|error| TwonlyError::Generic(error.to_string()))?;
    change_password_with_client(
        ctx,
        user_id,
        password,
        operation,
        &client,
        &RustApi::api_base_url("https".into()),
    )
    .await
}

async fn change_password_with_client(
    ctx: &Arc<Context>, user_id: i64, password: &str, operation: &Operation,
    client: &reqwest::Client, base_url: &str,
) -> Result<()> {
    let keys = BackupPasswordKeys::from_password(password, user_id)?;
    tokio::select! {
        biased;
        _ = operation.until_cancelled() => operation.check(),
        result = change(ctx, keys, client, base_url) => result,
    }
}

async fn change(
    ctx: &Arc<Context>, keys: BackupPasswordKeys, client: &reqwest::Client, base_url: &str,
) -> Result<()> {
    let _identity = IDENTITY.lock().await;
    let previous = ctx.key_manager.lock().await.backup_password.clone();
    let Some(previous) = previous.filter(|previous| *previous != keys) else {
        // Nothing is online under another password; the next run uploads it.
        return store_password(ctx, keys).await;
    };

    let _progress = progress::UploadGuard::new();

    // The restored identity must carry the new keys, so a recovered device
    // keeps backing up under the password it was recovered with.
    let bytes = {
        let mut key_manager = ctx.key_manager.lock().await;
        let active = key_manager.backup_password.replace(keys.clone());
        let bytes = BackupIdentity::encrypt_key_manager(&key_manager);
        key_manager.backup_password = active;
        bytes?
    };
    let id = hex::encode(keys.backup_id);
    let size = bytes.len() as u64;
    let result = client
        .put(format!("{base_url}backup/identity/{id}"))
        .header("Content-Type", "application/octet-stream")
        .header(reqwest::header::CONTENT_LENGTH, bytes.len())
        .body(upload_body(bytes, BackupStage::UploadingIdentity))
        .send()
        .await;
    if !accepted(result, "identity") {
        return Err(TwonlyError::Generic(
            "Could not upload the identity backup under the new password".into(),
        ));
    }
    if let Err(error) = store_password(ctx, keys).await {
        // Keep no backup online under a password that never took effect.
        let _ = client
            .delete(format!("{base_url}backup/identity/{id}"))
            .send()
            .await;
        return Err(error);
    }
    tracing::info!(bytes = size, "identity backup moved to a new password");

    // The password has changed; failing to clean up must not report otherwise.
    let cleanup = async {
        let mut status = load_status(ctx)?;
        status.identity_state = UploadState::Success;
        status.identity_last_success_full = Some(Utc::now());
        status.identity_size = Some(size);
        save_status(ctx, &status)?;

        let mut retired = load_retired(ctx)?;
        retired.push(hex::encode(previous.backup_id));
        save_json(&retired_path(ctx), &retired)?;
        delete_retired(ctx, client, base_url).await
    };
    match cleanup.await {
        Ok(true) => {}
        Ok(false) => tracing::warn!("previous identity backup is still online; will retry"),
        Err(error) => tracing::warn!(%error, "could not retire the previous identity backup"),
    }
    Ok(())
}

/// Memory and keychain hold the same keys, also when the keychain write fails.
async fn store_password(ctx: &Context, keys: BackupPasswordKeys) -> Result<()> {
    let mut key_manager = ctx.key_manager.lock().await;
    let previous = key_manager.backup_password.replace(keys);
    if let Err(error) = key_manager.store_to_keychain(&ctx.secure_storage) {
        key_manager.backup_password = previous;
        return Err(error);
    }
    Ok(())
}

pub(crate) async fn run(ctx: &Arc<Context>, force: bool, operation: &Operation) -> Result<bool> {
    // Every request sets its own limit; the archive has none in total.
    let client = crate::api::http::client_builder()
        .build()
        .map_err(|error| TwonlyError::Generic(error.to_string()))?;
    run_with_client(
        ctx,
        force,
        operation,
        &client,
        &RustApi::api_base_url("https".into()),
        UPLOAD_STALL_TIMEOUT,
    )
    .await
}

async fn run_with_client(
    ctx: &Arc<Context>, force: bool, operation: &Operation, client: &reqwest::Client,
    base_url: &str, stall: Duration,
) -> Result<bool> {
    tokio::select! {
        biased;
        _ = operation.until_cancelled() => operation.check().map(|_| false),
        result = upload(ctx, force, operation, client, base_url, stall) => result,
    }
}

async fn upload(
    ctx: &Arc<Context>, force: bool, operation: &Operation, client: &reqwest::Client,
    base_url: &str, stall: Duration,
) -> Result<bool> {
    let _uploads = UPLOADS.lock().await;
    operation.check()?;
    let Some(user) = UserConfig::load_from(ctx)? else {
        return Ok(true);
    };
    if !user.is_backup_enabled {
        return Ok(true);
    }
    if Path::new(&ctx.config.data_dir)
        .join("keyvalue/backup_recovery_state.json")
        .try_exists()?
    {
        return Ok(false);
    }
    let mut status = load_status(ctx)?;
    let now = Utc::now();
    let mut successful = true;

    let identity_due = force
        || due(
            status.identity_state,
            status.identity_last_success_full,
            7,
            now,
        );

    let archive_due = force
        || due(
            status.archive_state,
            status.archive_last_success_full,
            1,
            now,
        );

    let _progress = (identity_due || archive_due).then(progress::UploadGuard::new);

    let identity_guard = IDENTITY.lock().await;
    match delete_retired(ctx, client, base_url).await {
        Ok(deleted) => successful &= deleted,
        Err(error) => {
            tracing::warn!(%error, "could not delete previous identity backups");
            successful = false;
        }
    }

    if identity_due {
        let identity = {
            let keys = ctx.key_manager.lock().await;
            keys.backup_password
                .as_ref()
                .map(|password| {
                    Ok::<_, TwonlyError>((
                        hex::encode(password.backup_id),
                        BackupIdentity::encrypt_key_manager(&keys)?,
                    ))
                })
                .transpose()
        };
        match identity {
            Ok(Some((id, bytes))) => {
                status.identity_state = UploadState::Pending;
                status.identity_size = Some(bytes.len() as u64);
                save_status(ctx, &status)?;
                let started = std::time::Instant::now();
                let result = client
                    .put(format!("{base_url}backup/identity/{id}"))
                    .timeout(REQUEST_TIMEOUT)
                    .header("Content-Type", "application/octet-stream")
                    .header(reqwest::header::CONTENT_LENGTH, bytes.len())
                    .body(upload_body(bytes, BackupStage::UploadingIdentity))
                    .send()
                    .await;
                if accepted(result, "identity") {
                    tracing::info!(
                        bytes = status.identity_size,
                        upload_ms = started.elapsed().as_millis() as u64,
                        "identity backup uploaded"
                    );
                    status.identity_state = UploadState::Success;
                    status.identity_last_success_full = Some(Utc::now());
                } else {
                    status.identity_state = UploadState::Failed;
                    successful = false;
                }
            }
            Ok(None) => {
                tracing::warn!("backup password is unavailable; retaining backup for retry");
                status.identity_state = UploadState::Failed;
                successful = false;
            }
            Err(error) => {
                tracing::warn!(%error, "could not encrypt identity backup");
                status.identity_state = UploadState::Failed;
                successful = false;
            }
        }
        save_status(ctx, &status)?;
    }
    drop(identity_guard);

    if archive_due {
        operation.check()?;
        let started = std::time::Instant::now();
        let mut create_ms = 0_u64;
        let result = async {
            let headers = crate::api::http::authentication_headers(ctx).await?;
            let (token, archive) =
                BackupArchive::create_backup_with_operation(ctx, operation.clone()).await?;
            create_ms = started.elapsed().as_millis() as u64;
            let file = std::fs::File::open(archive)?;
            let size = file.metadata()?.len();
            status.archive_state = UploadState::Pending;
            status.archive_size = Some(size);
            save_status(ctx, &status)?;
            let mut request = client.post(format!("{base_url}backup/archive/{token}"));
            for (name, value) in headers {
                request = request.header(name, value);
            }
            Ok::<_, TwonlyError>(send_archive(request, file, size, stall).await)
        }
        .await;
        match result {
            Ok(true) => {
                tracing::info!(
                    bytes = status.archive_size,
                    create_ms,
                    upload_ms = (started.elapsed().as_millis() as u64).saturating_sub(create_ms),
                    "archive backup uploaded"
                );
                status.archive_state = UploadState::Success;
                status.archive_last_success_full = Some(Utc::now());
            }
            Ok(false) => {
                status.archive_state = UploadState::Failed;
                successful = false;
            }
            Err(error) => {
                tracing::warn!(%error, "could not create/upload archive backup");
                status.archive_state = UploadState::Failed;
                successful = false;
            }
        }
        save_status(ctx, &status)?;
    }
    // One line per run, so a log shows that a backup ran even when nothing was
    // due, which a log of failures alone cannot tell apart from no run at all.
    tracing::info!(identity_due, archive_due, successful, "backup run finished");
    Ok(successful)
}

/// Sends the archive from disk, as it can be too large to hold in memory. Gives
/// up once the connection took nothing for `stall`, or no answer followed.
async fn send_archive(
    request: reqwest::RequestBuilder, file: std::fs::File, size: u64, stall: Duration,
) -> bool {
    // Preserve the server's multipart `file` contract without adding a
    // second HTTP stack or requiring a Flutter engine for the upload.
    let boundary = format!("twonly-{}", uuid::Uuid::new_v4());
    let prefix = format!(
        "--{boundary}\r\nContent-Disposition: form-data; name=\"file\"; \
         filename=\"archive.bin\"\r\nContent-Type: application/octet-stream\r\n\r\n"
    )
    .into_bytes();
    let suffix = format!("\r\n--{boundary}--\r\n").into_bytes();
    let total = prefix.len() as u64 + size + suffix.len() as u64;
    let body = Cursor::new(prefix)
        .chain(file.take(size))
        .chain(Cursor::new(suffix));

    let active = Arc::new(tokio::sync::Notify::new());
    let progressed = active.clone();
    let sending = request
        .header(
            "Content-Type",
            format!("multipart/form-data; boundary={boundary}"),
        )
        .header(reqwest::header::CONTENT_LENGTH, total)
        .body(reqwest::Body::wrap_stream(read_chunks(
            body,
            total,
            move |sent| {
                progress::bytes(BackupStage::UploadingArchive, sent, total);
                progressed.notify_one();
            },
        )))
        .send();
    tokio::pin!(sending);
    loop {
        tokio::select! {
            biased;
            result = &mut sending => return accepted(result, "archive"),
            _ = active.notified() => {}
            _ = tokio::time::sleep(stall) => {
                tracing::warn!(kind = "archive", "backup upload stalled; will retry");
                return false;
            }
        }
    }
}

fn upload_body(bytes: Vec<u8>, stage: BackupStage) -> reqwest::Body {
    let total = bytes.len() as u64;
    reqwest::Body::wrap_stream(read_chunks(Cursor::new(bytes), total, move |sent| {
        progress::bytes(stage, sent, total)
    }))
}

/// Reads each chunk only once the connection asks for it, and reports how many
/// bytes it took so far. A source shorter than `total` fails the request.
fn read_chunks(
    source: impl Read + Send + 'static, total: u64, report: impl Fn(u64) + Send + 'static,
) -> impl futures_util::Stream<Item = std::io::Result<Vec<u8>>> + Send + 'static {
    report(0);
    futures_util::stream::try_unfold(
        (source, 0, report),
        move |(mut source, sent, report)| async move {
            if sent == total {
                return Ok(None);
            }
            let mut chunk = vec![0; UPLOAD_CHUNK_BYTES.min(total - sent) as usize];
            source.read_exact(&mut chunk)?;
            let sent = sent + chunk.len() as u64;
            report(sent);
            Ok(Some((chunk, (source, sent, report))))
        },
    )
}

fn accepted(result: std::result::Result<reqwest::Response, reqwest::Error>, kind: &str) -> bool {
    match result {
        Ok(response) if response.status().is_success() => true,
        Ok(response) => {
            tracing::warn!(%kind, status = %response.status(), "backup upload rejected");
            false
        }
        Err(error) => {
            tracing::warn!(
                %kind,
                error = %crate::api::http::describe_error(error),
                "backup upload failed; will retry"
            );
            false
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use futures_util::StreamExt;
    use std::io::{BufRead, BufReader, Write};

    async fn context() -> (tempfile::TempDir, Arc<Context>) {
        let directory = tempfile::tempdir().unwrap();
        let ctx =
            Context::init_for_testing(directory.path().join("db"), directory.path().join("data"))
                .await
                .unwrap();
        std::fs::create_dir_all(Path::new(&ctx.config.data_dir).join("keyvalue")).unwrap();
        UserConfig::save_json(
            &ctx,
            r#"{"userId":42,"username":"backup","displayName":"Backup","isBackupEnabled":true}"#,
        )
        .unwrap();
        ctx.key_manager.lock().await.backup_password =
            Some(crate::keys::BackupPasswordKeys::new([1; 32], [2; 32]));
        (directory, ctx)
    }

    fn successful() -> Status {
        Status {
            identity_state: UploadState::Success,
            identity_last_success_full: Some(Utc::now()),
            archive_state: UploadState::Success,
            archive_last_success_full: Some(Utc::now()),
            ..Status::default()
        }
    }

    async fn attempt(ctx: &Arc<Context>, force: bool, url: &str) -> Result<bool> {
        attempt_with_stall(ctx, force, url, UPLOAD_STALL_TIMEOUT).await
    }

    async fn attempt_with_stall(
        ctx: &Arc<Context>, force: bool, url: &str, stall: Duration,
    ) -> Result<bool> {
        let operation = Operation::new(Duration::from_secs(10));
        let client = crate::api::http::client_builder().build().unwrap();
        let result = operation
            .scope(run_with_client(ctx, force, &operation, &client, url, stall))
            .await;
        operation.cancel();
        operation.drain().await;
        result
    }

    fn server(status: u16) -> (String, std::thread::JoinHandle<(String, Vec<u8>)>) {
        let (url, worker) = servers(vec![status]);
        (
            url,
            std::thread::spawn(move || worker.join().unwrap().remove(0)),
        )
    }

    /// Answers one request per status, in order, each on its own connection.
    fn servers(statuses: Vec<u16>) -> (String, std::thread::JoinHandle<Vec<(String, Vec<u8>)>>) {
        let listener = std::net::TcpListener::bind("127.0.0.1:0").unwrap();
        let url = format!("http://{}/", listener.local_addr().unwrap());
        let worker = std::thread::spawn(move || {
            statuses
                .into_iter()
                .map(|status| respond(&listener, status))
                .collect()
        });
        (url, worker)
    }

    fn respond(listener: &std::net::TcpListener, status: u16) -> (String, Vec<u8>) {
        {
            let (socket, _) = listener.accept().unwrap();
            socket
                .set_read_timeout(Some(Duration::from_secs(10)))
                .unwrap();
            let mut stream = BufReader::new(socket);
            let mut headers = String::new();
            let mut length = 0;
            loop {
                let mut line = String::new();
                assert_ne!(stream.read_line(&mut line).unwrap(), 0);
                if line == "\r\n" {
                    break;
                }
                if let Some(value) = line.to_ascii_lowercase().strip_prefix("content-length: ") {
                    length = value.trim().parse().unwrap();
                }
                headers.push_str(&line);
            }
            let mut body = vec![0; length];
            stream.read_exact(&mut body).unwrap();
            write!(
                stream.get_mut(),
                "HTTP/1.1 {status} Result\r\nContent-Length: 0\r\nConnection: close\r\n\r\n"
            )
            .unwrap();
            (headers, body)
        }
    }

    #[test]
    fn due_dates_and_legacy_dart_timestamps_are_preserved() {
        let now = Utc::now();
        assert!(!due(
            UploadState::Success,
            Some(now - chrono::Duration::hours(23)),
            1,
            now
        ));
        assert!(due(
            UploadState::Success,
            Some(now - chrono::Duration::days(2)),
            1,
            now
        ));
        assert!(!due(
            UploadState::Success,
            Some(now - chrono::Duration::days(6)),
            7,
            now
        ));
        assert!(due(UploadState::Failed, Some(now), 7, now));
        assert!(due(UploadState::Pending, Some(now), 1, now));
        let status: Status = serde_json::from_str(r#"{"identityState":"success","identityLastSuccessFull":"2026-10-20T12:00:00.123456","archiveLastSuccessFull":"2026-10-20T12:00:00.000Z"}"#).unwrap();
        assert!(status.identity_last_success_full.is_some());
        assert!(status.archive_last_success_full.is_some());
        let json = serde_json::to_value(status).unwrap();
        assert_eq!(json["identityState"], "success");
        assert!(json["identityLastSuccessFull"]
            .as_str()
            .unwrap()
            .ends_with('Z'));
    }

    #[tokio::test]
    async fn disabled_recovering_and_current_backups_do_not_upload() {
        let (_directory, ctx) = context().await;
        save_status(&ctx, &successful()).unwrap();
        assert!(attempt(&ctx, false, "http://127.0.0.1:1/").await.unwrap());
        let recovery = Path::new(&ctx.config.data_dir).join("keyvalue/backup_recovery_state.json");
        std::fs::write(&recovery, "{}").unwrap();
        assert!(!attempt(&ctx, true, "http://127.0.0.1:1/").await.unwrap());
        std::fs::remove_file(recovery).unwrap();
        UserConfig::save_json(
            &ctx,
            r#"{"userId":42,"username":"backup","displayName":"Backup","isBackupEnabled":false}"#,
        )
        .unwrap();
        assert!(attempt(&ctx, true, "http://127.0.0.1:1/").await.unwrap());
    }

    #[tokio::test]
    async fn identity_upload_is_encrypted_and_keeps_the_archive_timestamp() {
        let (_directory, ctx) = context().await;
        let mut status = successful();
        status.identity_last_success_full = Some(Utc::now() - chrono::Duration::days(8));
        let archive_date = status.archive_last_success_full;
        save_status(&ctx, &status).unwrap();
        let (url, worker) = server(200);
        assert!(attempt(&ctx, false, &url).await.unwrap());
        let (headers, body) = worker.join().unwrap();
        assert!(headers.starts_with(&format!(
            "PUT /backup/identity/{} HTTP/1.1",
            hex::encode([1; 32])
        )));
        let keys = ctx.key_manager.lock().await;
        BackupIdentity::decrypt_key_manager(keys.backup_password.as_ref().unwrap(), &body).unwrap();
        let status = load_status(&ctx).unwrap();
        assert_eq!(status.identity_state, UploadState::Success);
        assert_eq!(status.archive_last_success_full, archive_date);
    }

    #[tokio::test]
    async fn rejected_and_offline_uploads_retain_success_dates_and_retry() {
        let (_directory, ctx) = context().await;
        let mut status = successful();
        status.identity_state = UploadState::Failed;
        let last_success = status.identity_last_success_full;
        save_status(&ctx, &status).unwrap();
        assert!(!attempt(&ctx, false, "http://127.0.0.1:1/").await.unwrap());
        let (url, worker) = server(503);
        assert!(!attempt(&ctx, false, &url).await.unwrap());
        worker.join().unwrap();
        let status = load_status(&ctx).unwrap();
        assert_eq!(status.identity_state, UploadState::Failed);
        assert_eq!(status.identity_last_success_full, last_success);
        let (url, worker) = server(200);
        assert!(attempt(&ctx, false, &url).await.unwrap());
        worker.join().unwrap();
        assert_eq!(
            load_status(&ctx).unwrap().identity_state,
            UploadState::Success
        );
    }

    #[tokio::test]
    async fn archive_upload_uses_multipart_and_account_authentication() {
        let (_directory, ctx) = context().await;
        let mut status = successful();
        status.archive_state = UploadState::Failed;
        let identity_date = status.identity_last_success_full;
        save_status(&ctx, &status).unwrap();
        let (url, worker) = server(200);
        assert!(attempt(&ctx, false, &url).await.unwrap());
        let (headers, body) = worker.join().unwrap();
        assert!(headers.starts_with("POST /backup/archive/"));
        assert!(headers.contains("x-twonly-user-id: 000000000000002A"));
        assert!(headers.contains("x-twonly-login-token: "));
        assert!(headers.contains("multipart/form-data; boundary="));
        let prefix = body
            .windows(4)
            .position(|part| part == b"\r\n\r\n")
            .unwrap()
            + 4;
        let suffix = body.windows(4).rposition(|part| part == b"\r\n--").unwrap();
        let keys = ctx.key_manager.lock().await;
        let decrypted = keys.main_key.decrypt_backup(&body[prefix..suffix]).unwrap();
        let archive = zip::ZipArchive::new(std::io::Cursor::new(decrypted)).unwrap();
        assert!(archive
            .file_names()
            .any(|name| name.is_ok_and(|name| name == "backup-manifest.json")));
        let status = load_status(&ctx).unwrap();
        assert_eq!(status.archive_state, UploadState::Success);
        assert_eq!(status.identity_last_success_full, identity_date);
    }

    /// Reads the request's header and returns the length of its body.
    fn read_header(stream: &mut impl BufRead) -> u64 {
        let mut length = 0;
        loop {
            let mut line = String::new();
            assert_ne!(stream.read_line(&mut line).unwrap(), 0);
            if line == "\r\n" {
                return length;
            }
            if let Some(value) = line.to_ascii_lowercase().strip_prefix("content-length: ") {
                length = value.trim().parse().unwrap();
            }
        }
    }

    #[tokio::test]
    async fn a_slow_archive_upload_may_take_longer_than_the_stall_limit() {
        const MIB: u64 = 1024 * 1024;
        const SIZE: u64 = 64 * MIB;
        let stall = Duration::from_secs(1);
        // Far more than the sockets buffer, so that the server sets the pace.
        let file = tempfile::tempfile().unwrap();
        file.set_len(SIZE).unwrap();
        let listener = std::net::TcpListener::bind("127.0.0.1:0").unwrap();
        let url = format!("http://{}/", listener.local_addr().unwrap());
        let worker = std::thread::spawn(move || {
            let mut stream = BufReader::new(listener.accept().unwrap().0);
            let length = read_header(&mut stream);
            let mut received = 0;
            while received < length {
                std::thread::sleep(Duration::from_millis(50));
                let part = MIB.min(length - received);
                let read =
                    std::io::copy(&mut (&mut stream).take(part), &mut std::io::sink()).unwrap();
                if read < part {
                    return false;
                }
                received += read;
            }
            write!(
                stream.get_mut(),
                "HTTP/1.1 200 OK\r\nContent-Length: 0\r\n\r\n"
            )
            .unwrap();
            length > SIZE
        });
        let client = crate::api::http::client_builder().build().unwrap();
        let started = std::time::Instant::now();
        assert!(send_archive(client.post(url), file, SIZE, stall).await);
        assert!(started.elapsed() > stall * 2);
        assert!(worker.join().unwrap());
    }

    #[tokio::test]
    async fn a_stalled_archive_upload_fails_and_stays_due() {
        let (_directory, ctx) = context().await;
        let mut status = successful();
        status.archive_state = UploadState::Failed;
        let last_success = status.archive_last_success_full;
        save_status(&ctx, &status).unwrap();
        // Connections are accepted by the system, but nobody reads or answers.
        let listener = std::net::TcpListener::bind("127.0.0.1:0").unwrap();
        let url = format!("http://{}/", listener.local_addr().unwrap());
        let stall = Duration::from_millis(300);
        assert!(!attempt_with_stall(&ctx, false, &url, stall).await.unwrap());
        let status = load_status(&ctx).unwrap();
        assert_eq!(status.archive_state, UploadState::Failed);
        assert_eq!(status.archive_last_success_full, last_success);
        assert!(status.archive_size.unwrap() > 0);
    }

    #[tokio::test]
    async fn an_upload_is_read_piece_by_piece() {
        struct Counting(Arc<std::sync::atomic::AtomicU64>);
        impl Read for Counting {
            fn read(&mut self, buffer: &mut [u8]) -> std::io::Result<usize> {
                self.0
                    .fetch_add(buffer.len() as u64, std::sync::atomic::Ordering::Relaxed);
                Ok(buffer.len())
            }
        }
        let read = Arc::new(std::sync::atomic::AtomicU64::new(0));
        let total = 100_000_000;
        let chunks = read_chunks(Counting(read.clone()), total, |_| {});
        tokio::pin!(chunks);
        assert_eq!(read.load(std::sync::atomic::Ordering::Relaxed), 0);
        let mut received = 0;
        while let Some(chunk) = chunks.next().await {
            received += chunk.unwrap().len() as u64;
            assert_eq!(read.load(std::sync::atomic::Ordering::Relaxed), received);
            assert!(received == total || received.is_multiple_of(UPLOAD_CHUNK_BYTES));
        }
        assert_eq!(received, total);
    }

    #[tokio::test]
    async fn an_archive_shorter_than_announced_fails_the_upload() {
        let chunks = read_chunks(Cursor::new(vec![0; 100_000]), 200_000, |_| {});
        tokio::pin!(chunks);
        assert!(chunks.next().await.unwrap().is_ok());
        assert!(chunks.next().await.unwrap().is_err());
        assert!(chunks.next().await.is_none());
    }

    #[tokio::test]
    async fn simultaneous_scheduled_requests_upload_only_once() {
        let (_directory, ctx) = context().await;
        let mut status = successful();
        status.identity_state = UploadState::Failed;
        save_status(&ctx, &status).unwrap();
        let (url, worker) = server(200);
        let (first, second) = tokio::join!(attempt(&ctx, false, &url), attempt(&ctx, false, &url));
        assert!(first.unwrap());
        assert!(second.unwrap());
        worker.join().unwrap();
    }

    #[tokio::test]
    async fn cancellation_during_upload_retains_pending_status_for_retry() {
        let (_directory, ctx) = context().await;
        let mut status = successful();
        status.identity_state = UploadState::Failed;
        let last_success = status.identity_last_success_full;
        save_status(&ctx, &status).unwrap();
        let listener = std::net::TcpListener::bind("127.0.0.1:0").unwrap();
        let url = format!("http://{}/", listener.local_addr().unwrap());
        let operation = Operation::new(Duration::from_secs(10));
        let cancelled = operation.clone();
        let worker = std::thread::spawn(move || {
            let (mut socket, _) = listener.accept().unwrap();
            socket
                .set_read_timeout(Some(Duration::from_secs(5)))
                .unwrap();
            let mut buffer = [0; 4096];
            assert!(socket.read(&mut buffer).unwrap() > 0);
            cancelled.cancel();
            std::thread::sleep(Duration::from_millis(100));
            let _ = socket.write_all(b"HTTP/1.1 200 OK\r\nContent-Length: 0\r\n\r\n");
        });
        let client = crate::api::http::client_builder().build().unwrap();
        assert!(operation
            .scope(run_with_client(
                &ctx,
                false,
                &operation,
                &client,
                &url,
                UPLOAD_STALL_TIMEOUT,
            ))
            .await
            .is_err());
        operation.drain().await;
        worker.join().unwrap();
        let status = load_status(&ctx).unwrap();
        assert_eq!(status.identity_state, UploadState::Pending);
        assert_eq!(status.identity_last_success_full, last_success);
    }

    async fn change(ctx: &Arc<Context>, password: &str, url: &str) -> Result<()> {
        let operation = Operation::new(Duration::from_secs(60));
        let client = crate::api::http::client_builder().build().unwrap();
        let result = operation
            .scope(change_password_with_client(
                ctx, 42, password, &operation, &client, url,
            ))
            .await;
        operation.cancel();
        operation.drain().await;
        result
    }

    #[tokio::test]
    async fn password_change_moves_the_identity_and_deletes_the_old_one() {
        let (_directory, ctx) = context().await;
        save_status(&ctx, &successful()).unwrap();
        let (url, worker) = servers(vec![200, 204]);
        change(&ctx, "the new password", &url).await.unwrap();
        let requests = worker.join().unwrap();
        let keys = BackupPasswordKeys::from_password("the new password", 42).unwrap();
        assert!(requests[0].0.starts_with(&format!(
            "PUT /backup/identity/{} HTTP/1.1",
            hex::encode(keys.backup_id)
        )));
        // A device recovered with the new password keeps backing up under it.
        let restored = BackupIdentity::decrypt_key_manager(&keys, &requests[0].1).unwrap();
        assert_eq!(restored.backup_password.as_ref(), Some(&keys));
        assert!(requests[1].0.starts_with(&format!(
            "DELETE /backup/identity/{} HTTP/1.1",
            hex::encode([1; 32])
        )));
        assert_eq!(
            ctx.key_manager.lock().await.backup_password.as_ref(),
            Some(&keys)
        );
        let stored = crate::keys::KeyManager::try_from_keychain(&ctx.secure_storage).unwrap();
        assert_eq!(stored.backup_password.as_ref(), Some(&keys));
        assert!(load_retired(&ctx).unwrap().is_empty());
        assert_eq!(
            load_status(&ctx).unwrap().identity_state,
            UploadState::Success
        );
    }

    #[tokio::test]
    async fn failed_password_change_keeps_the_old_password() {
        let (_directory, ctx) = context().await;
        let (url, worker) = server(503);
        assert!(change(&ctx, "the new password", &url).await.is_err());
        worker.join().unwrap();
        assert_eq!(
            ctx.key_manager.lock().await.backup_password,
            Some(BackupPasswordKeys::new([1; 32], [2; 32]))
        );
        assert!(load_retired(&ctx).unwrap().is_empty());
    }

    #[tokio::test]
    async fn the_next_run_deletes_an_old_identity_left_online() {
        let (_directory, ctx) = context().await;
        save_status(&ctx, &successful()).unwrap();
        let (url, worker) = servers(vec![200, 503]);
        change(&ctx, "the new password", &url).await.unwrap();
        worker.join().unwrap();
        assert_eq!(load_retired(&ctx).unwrap(), vec![hex::encode([1; 32])]);
        assert!(!attempt(&ctx, false, "http://127.0.0.1:1/").await.unwrap());
        let (url, worker) = server(404);
        assert!(attempt(&ctx, false, &url).await.unwrap());
        let (headers, _) = worker.join().unwrap();
        assert!(headers.starts_with(&format!(
            "DELETE /backup/identity/{} HTTP/1.1",
            hex::encode([1; 32])
        )));
        assert!(load_retired(&ctx).unwrap().is_empty());
    }

    #[tokio::test]
    async fn cancelled_operation_never_starts_an_upload() {
        let (_directory, ctx) = context().await;
        let operation = Operation::new(Duration::from_secs(1));
        operation.cancel();
        assert!(operation.scope(run(&ctx, true, &operation)).await.is_err());
        assert!(!status_path(&ctx).exists());
    }
}
