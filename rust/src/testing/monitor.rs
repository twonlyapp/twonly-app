//! What the monitor plays besides the app's Rust core: the phone's background
//! uploader, the parts of the app written in Dart, and the memories importer
//! page. Each mirrors the code it stands in for, named in its documentation,
//! so a server change that breaks that code also breaks the monitor.

use super::Tester;
use crate::keys::BackupPasswordKeys;
use crate::services::direct_media_upload::DirectMediaUploadService;
use crate::services::memory_importer::{
    self, CloudMediaBackupEncrypted, ImportedMemoryMetadata, ImporterGrant,
};
use aes_gcm::aead::{Aead, KeyInit};
use aes_gcm::Aes256Gcm;
use anyhow::Context as _;
use base64::Engine as _;
use chacha20poly1305::ChaCha20Poly1305;
use prost::Message as _;
use rand::RngCore;
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::Mutex;

static CAPTURE_TRANSFERS: AtomicBool = AtomicBool::new(false);

static CAPTURED_TRANSFERS: Mutex<Vec<String>> = Mutex::new(Vec::new());

/// Makes this process stand in for the phone's background uploader: uploads
/// the app hands to the OS are kept for [`Tester::run_native_transfers`]
/// instead of failing for lack of one. Off by default, so the integration
/// tests keep checking what happens on a desktop without an uploader.
pub fn capture_native_transfers() {
    CAPTURE_TRANSFERS.store(true, Ordering::SeqCst);
}

/// Called by the desktop `native::transfer::schedule`. True if the transfer
/// was kept for the monitor.
pub(crate) fn capture_native_transfer(descriptor_json: &str) -> bool {
    if !CAPTURE_TRANSFERS.load(Ordering::SeqCst) {
        return false;
    }

    CAPTURED_TRANSFERS
        .lock()
        .expect("captured transfers")
        .push(descriptor_json.to_owned());

    true
}

fn random<const N: usize>() -> [u8; N] {
    let mut bytes = [0_u8; N];

    rand::rng().fill_bytes(&mut bytes);

    bytes
}

/// Encrypts `plaintext` with a fresh media key the way both the app's memories
/// backup and the importer page do: ChaCha20-Poly1305, the tag appended.
fn seal_media(media_key: &[u8; 32], plaintext: &[u8]) -> anyhow::Result<(Vec<u8>, Vec<u8>)> {
    let nonce = random::<12>();

    let ciphertext = ChaCha20Poly1305::new(&(*media_key).into())
        .encrypt(&nonce.into(), plaintext)
        .map_err(|_| anyhow::anyhow!("could not encrypt the media"))?;

    Ok((nonce.to_vec(), ciphertext))
}

/// One request of a background upload, read from its stored files.
struct NativeRequest {
    role: &'static str,
    url: String,
    method: reqwest::Method,
    headers: Vec<(String, String)>,
    body: Vec<u8>,
}

/// An upload the app handed to the OS. Its requests are read when it is
/// handed over, as the OS takes them then: the app may delete the files
/// afterwards, for example when the upload is cancelled.
pub struct NativeTransfer {
    requests: Vec<NativeRequest>,
}

impl NativeTransfer {
    fn read(descriptor: &serde_json::Value) -> anyhow::Result<Self> {
        let mut requests = Vec::new();

        for role in ["media", "manifest", "complete"] {
            let Some(request) = descriptor.get(role) else {
                continue;
            };

            requests.push(NativeRequest {
                role,
                url: request["url"]
                    .as_str()
                    .context("the prepared request has no URL")?
                    .to_owned(),
                method: reqwest::Method::from_bytes(
                    request["method"].as_str().unwrap_or("POST").as_bytes(),
                )?,
                headers: request["headers"]
                    .as_object()
                    .context("the prepared request has no headers")?
                    .iter()
                    .map(|(name, value)| (name.clone(), value.as_str().unwrap_or_default().into()))
                    .collect(),
                body: std::fs::read(
                    request["body_path"]
                        .as_str()
                        .context("the prepared request has no body")?,
                )?,
            });
        }

        Ok(Self { requests })
    }

    /// Whether this is a media upload, with an attachment the app follows.
    fn is_media(&self) -> bool {
        self.requests.len() > 1
    }

    /// The download tokens the upload hands out, one per recipient, as its
    /// manifest lists them. None for a transfer without a manifest.
    pub fn download_tokens(&self) -> anyhow::Result<Vec<Vec<u8>>> {
        let Some(manifest) = self.requests.iter().find(|request| request.role == "manifest")
        else {
            return Ok(Vec::new());
        };

        Ok(
            crate::api::proto::http_requests::AttachmentManifest::decode(manifest.body.as_slice())?
                .dispatches
                .into_iter()
                .map(|dispatch| dispatch.download_token)
                .collect(),
        )
    }

    /// Sends the requests as the Android worker does (`DirectMediaUploadWorker.kt`):
    /// the media, the manifest, then the completion, each only after the one
    /// before succeeded. Returns every request's role and HTTP status.
    pub async fn send(&self) -> anyhow::Result<Vec<(&'static str, u16)>> {
        let client = super::http_client()?;

        let mut statuses = Vec::new();

        for request in &self.requests {
            let mut builder = client
                .request(request.method.clone(), &request.url)
                .body(request.body.clone());

            for (name, value) in &request.headers {
                builder = builder.header(name, value);
            }

            let status = builder.send().await?.status().as_u16();

            statuses.push((request.role, status));

            if !(200..300).contains(&status) {
                break;
            }
        }

        Ok(statuses)
    }
}

/// Uploads `payload` with a presigned S3 POST, as the memories backup and the
/// importer page do: the policy's fields, then the file.
pub async fn upload_presigned_post(
    url: &str, fields: &std::collections::HashMap<String, String>, payload: &[u8],
) -> anyhow::Result<u16> {
    let boundary = format!("twonly-monitor-{}", hex::encode(random::<16>()));

    let mut entries: Vec<_> = fields.iter().collect();

    entries.sort_unstable_by(|left, right| left.0.cmp(right.0));

    let mut body = Vec::new();

    for (name, value) in entries {
        body.extend(
            format!(
                "--{boundary}\r\nContent-Disposition: form-data; name=\"{name}\"\r\n\r\n{value}\r\n"
            )
            .into_bytes(),
        );
    }

    body.extend(
        format!(
            "--{boundary}\r\nContent-Disposition: form-data; name=\"file\"; filename=\"file\"\r\n\
             Content-Type: application/octet-stream\r\n\r\n"
        )
        .into_bytes(),
    );

    body.extend_from_slice(payload);

    body.extend(format!("\r\n--{boundary}--\r\n").into_bytes());

    Ok(super::http_client()?
        .post(url)
        .header(
            "content-type",
            format!("multipart/form-data; boundary={boundary}"),
        )
        .body(body)
        .send()
        .await?
        .status()
        .as_u16())
}

/// The importer page's side of a pairing (`me.twonly.eu/i`): its key pair and
/// the poll token whose hash it registers with the server.
pub struct ImporterPage {
    private_key: [u8; 32],
    public_key: [u8; 32],
    pub poll_token: [u8; 32],
}

impl Default for ImporterPage {
    fn default() -> Self {
        Self::new()
    }
}

impl ImporterPage {
    pub fn new() -> Self {
        let private_key = random::<32>();

        let public_key =
            x25519_dalek::PublicKey::from(&x25519_dalek::StaticSecret::from(private_key))
                .to_bytes();

        Self {
            private_key,
            public_key,
            poll_token: random::<32>(),
        }
    }

    /// What the page sends as `poll_hash` when it creates the pairing.
    pub fn poll_hash(&self) -> String {
        use sha2::Digest as _;

        base64::engine::general_purpose::URL_SAFE_NO_PAD
            .encode(sha2::Sha256::digest(self.poll_token))
    }

    /// The page's bearer token for polling.
    pub fn poll_bearer(&self) -> String {
        format!(
            "Bearer {}",
            base64::engine::general_purpose::URL_SAFE_NO_PAD.encode(self.poll_token)
        )
    }

    /// The link the page shows as a QR code.
    pub fn pairing_link(&self, pairing_id: &str) -> String {
        format!(
            "{}{pairing_id}/{}",
            memory_importer::PAIRING_LINK_PREFIX,
            base64::engine::general_purpose::URL_SAFE_NO_PAD.encode(self.public_key)
        )
    }

    /// Opens the envelope the app sealed for this page.
    pub fn open_grant(&self, pairing_id: &str, envelope: &str) -> anyhow::Result<ImporterGrant> {
        let pairing_id = uuid::Uuid::parse_str(pairing_id)?;

        let envelope = base64::engine::general_purpose::URL_SAFE_NO_PAD.decode(envelope)?;

        let grant = memory_importer::open_envelope(&pairing_id, self.private_key, &envelope)?;

        Ok(ImporterGrant::decode(grant.as_slice())?)
    }
}

/// The bearer token an importer page uses once it holds a grant.
pub fn importer_bearer(grant: &ImporterGrant) -> String {
    format!(
        "Bearer {}",
        base64::engine::general_purpose::URL_SAFE_NO_PAD.encode(&grant.importer_token)
    )
}

/// One imported memory as the importer page encrypts it: the media key
/// wrapped with the grant's key, and for the thumbnail the metadata sealed
/// with the media key. Returns `(thumbnail payload, full payload)`.
pub fn seal_imported_memory(
    grant: &ImporterGrant, thumbnail: &[u8], full: &[u8], created_at: i64,
) -> anyhow::Result<(Vec<u8>, Vec<u8>)> {
    let media_key = random::<32>();

    let kek: [u8; 32] = grant
        .kek
        .as_slice()
        .try_into()
        .map_err(|_| anyhow::anyhow!("the grant's key has the wrong length"))?;

    // The app unwraps with `MainKey::decrypt_cloud_media_key`: AES-256-GCM,
    // the nonce in front.
    let wrap_nonce = random::<12>();

    let mut encrypted_media_key = wrap_nonce.to_vec();

    encrypted_media_key.extend(
        Aes256Gcm::new(&kek.into())
            .encrypt(&wrap_nonce.into(), media_key.as_slice())
            .map_err(|_| anyhow::anyhow!("could not wrap the media key"))?,
    );

    let metadata = ImportedMemoryMetadata {
        source: "snapchat".into(),
        media_type: 1,
        created_at,
        latitude: None,
        longitude: None,
        had_overlay: false,
    }
    .encode_to_vec();

    let (metadata_nonce, metadata_ciphertext) = seal_media(&media_key, &metadata)?;

    let payload = |plaintext: &[u8], metadata: Option<Vec<u8>>| -> anyhow::Result<Vec<u8>> {
        let (media_nonce, media_ciphertext) = seal_media(&media_key, plaintext)?;

        Ok(CloudMediaBackupEncrypted {
            addition: grant.addition.clone(),
            encrypted_media_key: encrypted_media_key.clone(),
            media_nonce,
            media_ciphertext,
            encrypted_metadata: metadata,
        }
        .encode_to_vec())
    };

    Ok((
        payload(
            thumbnail,
            Some([metadata_nonce, metadata_ciphertext].concat()),
        )?,
        payload(full, None)?,
    ))
}

/// The media id the importer page gives a memory (`mediaIdFor` in the page's
/// `crypto.js`): a UUID v4 from an HMAC of its source and item id, so the same
/// export imported twice lands on the same ids.
pub fn importer_media_id(
    grant: &ImporterGrant, source: &str, source_item_id: &str,
) -> anyhow::Result<String> {
    use hmac::Mac as _;

    let mut mac = hmac::Hmac::<sha2::Sha256>::new_from_slice(&grant.id_key)
        .map_err(|_| anyhow::anyhow!("the grant's id key is unusable"))?;

    mac.update(source.as_bytes());
    mac.update(&[0]);
    mac.update(source_item_id.as_bytes());

    let mut id: [u8; 16] = mac.finalize().into_bytes()[..16]
        .try_into()
        .expect("16 bytes");

    id[6] = (id[6] & 0x0f) | 0x40;
    id[8] = (id[8] & 0x3f) | 0x80;

    Ok(uuid::Uuid::from_bytes(id).hyphenated().to_string())
}

/// The server key of a PIN recovery, sealed as the recovery setup does before
/// registering it: XChaCha20-Poly1305 under the PIN's protection key, the
/// nonce at the end.
pub fn seal_recovery_server_key(
    protection_key: &[u8; 32], server_key: &[u8],
) -> anyhow::Result<Vec<u8>> {
    let nonce = random::<24>();

    let mut sealed = chacha20poly1305::XChaCha20Poly1305::new(&(*protection_key).into())
        .encrypt(&nonce.into(), server_key)
        .map_err(|_| anyhow::anyhow!("could not seal the server key"))?;

    sealed.extend_from_slice(&nonce);

    Ok(sealed)
}

/// Random bytes, for keys and tokens the monitor makes up.
pub fn random_bytes<const N: usize>() -> [u8; N] {
    random::<N>()
}

/// A small WebP image, like the thumbnails the app and the importer make.
pub fn webp_image(width: u32, height: u32, shade: u8) -> anyhow::Result<Vec<u8>> {
    let pixels = image::RgbImage::from_pixel(width, height, image::Rgb([shade, 34, 56]));

    let encoded = webp::Encoder::from_rgb(pixels.as_raw(), width, height)
        .encode_simple(false, 80.0)
        .map_err(|error| anyhow::anyhow!("could not encode a WebP image: {error:?}"))?;

    Ok(encoded.to_vec())
}

/// A debug log as the feedback screen uploads it (`feedback.service.dart`):
/// gzip, then AES-256-GCM with the nonce in front and the tag at the end.
/// Returns the upload body and the key as the hex the form sends.
pub fn encrypt_feedback_log(log: &str) -> anyhow::Result<(Vec<u8>, String)> {
    use std::io::Write as _;

    let mut gzip = flate2::write::GzEncoder::new(Vec::new(), flate2::Compression::default());

    gzip.write_all(log.as_bytes())?;

    let compressed = gzip.finish()?;

    let key = random::<32>();

    let nonce = random::<12>();

    let mut body = nonce.to_vec();

    body.extend(
        Aes256Gcm::new(&key.into())
            .encrypt(&nonce.into(), compressed.as_slice())
            .map_err(|_| anyhow::anyhow!("could not encrypt the debug log"))?,
    );

    Ok((body, hex::encode(key)))
}

/// What logging in as an account needs, for the monitor's own WebSocket: the
/// protocol checks the app's client is too well behaved to make (malformed
/// frames, unanswered pages, an old device). The same values the app sends
/// in `AuthenticateWithLoginToken`, see `api::runtime::auth`.
pub struct Login {
    pub user_id: i64,
    pub login_token: Vec<u8>,
    pub device_id: i64,
    pub app_version: String,
}

/// A key pair like the one an app keeps for each group it administers, to
/// sign group state updates the way `api::groups::GroupApi` does.
pub struct GroupKey(libsignal_protocol::IdentityKeyPair);

impl GroupKey {
    pub fn generate() -> Self {
        use rand::SeedableRng as _;

        Self(libsignal_protocol::IdentityKeyPair::generate(
            &mut rand::rngs::StdRng::from_os_rng(),
        ))
    }

    /// As the server stores it: the serialized identity key.
    pub fn public_key(&self) -> Vec<u8> {
        self.0.identity_key().serialize().to_vec()
    }

    pub fn sign(&self, message: &[u8]) -> anyhow::Result<Vec<u8>> {
        use rand::SeedableRng as _;

        Ok(self
            .0
            .private_key()
            .calculate_signature(message, &mut rand::rngs::StdRng::from_os_rng())?
            .into_vec())
    }
}

impl Tester {
    /// See [`Login`].
    pub async fn login(&self) -> anyhow::Result<Login> {
        let config = crate::user_config::UserConfig::load_required_from(&self.context)?;

        let login_token = self
            .context
            .key_manager
            .lock()
            .await
            .main_key
            .get_login_token()
            .to_vec();

        Ok(Login {
            user_id: config.user_id,
            login_token,
            device_id: config.device_id,
            app_version: crate::api::runtime::auth::APP_VERSION.to_string(),
        })
    }

    /// Takes the upload slots this install keeps ready out of its cache: the
    /// monitor uses them itself, and the app never will.
    pub async fn take_upload_slots(
        &self,
    ) -> anyhow::Result<Vec<crate::api::proto::http_requests::UploadSlot>> {
        let database = self.context.app_db.read().await.clone();

        let mut transaction = database.pool.begin().await?;

        let rows = sqlx::query!(
            r#"SELECT attachment_id, expires_at, maximum_object_bytes, upload_url,
                      upload_fields_json, capability
               FROM direct_media_upload_slots WHERE state = 'cached'"#
        )
        .fetch_all(&mut *transaction)
        .await?;

        sqlx::query!("DELETE FROM direct_media_upload_slots WHERE state = 'cached'")
            .execute(&mut *transaction)
            .await?;

        transaction.commit().await?;

        rows.into_iter()
            .map(|row| {
                Ok(crate::api::proto::http_requests::UploadSlot {
                    attachment_id: row.attachment_id,
                    expires_at_unix_seconds: row.expires_at,
                    maximum_object_bytes: row.maximum_object_bytes,
                    media_upload: Some(crate::api::proto::http_requests::PresignedPostV2 {
                        url: row.upload_url,
                        fields: serde_json::from_str(&row.upload_fields_json)?,
                    }),
                    background_capability: row.capability,
                })
            })
            .collect()
    }

    /// Takes the uploads this install handed to the OS since the last call.
    pub fn take_native_transfers(&self) -> anyhow::Result<Vec<NativeTransfer>> {
        let data_dir = &self.context.config.data_dir;

        let mut captured = CAPTURED_TRANSFERS.lock().expect("captured transfers");

        let (mine, others): (Vec<String>, Vec<String>) =
            captured.drain(..).partition(|descriptor| {
                serde_json::from_str::<serde_json::Value>(descriptor)
                    .ok()
                    .and_then(|value| {
                        value["media"]["body_path"]
                            .as_str()
                            .map(|path| path.starts_with(data_dir.as_str()))
                    })
                    .unwrap_or(false)
            });

        *captured = others;

        mine.iter()
            .map(|descriptor| NativeTransfer::read(&serde_json::from_str(descriptor)?))
            .collect()
    }

    /// Sends the uploads this install handed to the OS, requiring every
    /// request to succeed, then tells the app as the worker's callback does.
    /// Returns how many uploads there were.
    pub async fn run_native_transfers(&self) -> anyhow::Result<usize> {
        let transfers = self.take_native_transfers()?;

        self.finish_native_transfers(&transfers).await?;

        Ok(transfers.len())
    }

    /// Runs `transfers`, taken with [`Self::take_native_transfers`], the way
    /// [`Self::run_native_transfers`] does: for a test that reads them first.
    pub async fn finish_native_transfers(&self, transfers: &[NativeTransfer]) -> anyhow::Result<()> {
        for transfer in transfers {
            if let Some((role, status)) = transfer
                .send()
                .await?
                .into_iter()
                .find(|(_, status)| !(200..300).contains(status))
            {
                anyhow::bail!("the {role} request of an upload returned HTTP {status}");
            }
        }

        if transfers.iter().any(NativeTransfer::is_media) {
            DirectMediaUploadService::new(&self.context)
                .reconcile()
                .await?;
        }

        Ok(())
    }

    /// The message a sent media file became in `group_id`.
    pub async fn media_message_id(&self, media_id: &str, group_id: &str) -> anyhow::Result<String> {
        let database = self.context.app_db.read().await.clone();

        Ok(sqlx::query_scalar::<_, String>(
            "SELECT message_id FROM messages WHERE media_id = ? AND group_id = ?",
        )
        .bind(media_id)
        .bind(group_id)
        .fetch_one(&database.pool)
        .await?)
    }

    /// Waits until the media message `message_id` arrived with its download
    /// token. Returns this install's media id for it and the token.
    pub async fn wait_for_received_media(
        &self, message_id: &str,
    ) -> anyhow::Result<(String, Vec<u8>)> {
        for _ in 0..100 {
            let database = self.context.app_db.read().await.clone();

            let received = sqlx::query_as::<_, (String, Option<Vec<u8>>)>(
                "SELECT f.media_id, f.download_token FROM messages m JOIN media_files f ON \
                 f.media_id = m.media_id WHERE m.message_id = ?",
            )
            .bind(message_id)
            .fetch_optional(&database.pool)
            .await?;

            if let Some((media_id, Some(token))) = received {
                return Ok((media_id, token));
            }

            tokio::time::sleep(std::time::Duration::from_millis(100)).await;
        }

        anyhow::bail!("media message {message_id} did not arrive")
    }

    /// Waits until the upload of `media_id` was handed to the OS.
    pub async fn wait_for_scheduled_upload(&self, media_id: &str) -> anyhow::Result<()> {
        for _ in 0..100 {
            let database = self.context.app_db.read().await.clone();

            let scheduled: bool = sqlx::query_scalar(
                "SELECT EXISTS(SELECT 1 FROM direct_media_upload_jobs WHERE media_id = ? AND \
                 state = 'scheduled')",
            )
            .bind(media_id)
            .fetch_one(&database.pool)
            .await?;

            if scheduled {
                return Ok(());
            }

            tokio::time::sleep(std::time::Duration::from_millis(100)).await;
        }

        anyhow::bail!("the upload of {media_id} was not handed to the OS")
    }

    /// The mini apps the store lists as published, with their bundle hashes.
    pub async fn published_webxdc_apps(&self) -> anyhow::Result<Vec<(String, String)>> {
        let database = self.context.app_db.read().await.clone();

        Ok(sqlx::query_as::<_, (String, String)>(
            "SELECT app_id, bundle_sha256 FROM webxdc_apps WHERE published = 1",
        )
        .fetch_all(&database.pool)
        .await?)
    }

    /// A memory encrypted the way the app's memories backup uploads it
    /// (`memories_cloud.service.dart`): the media key wrapped by the main key
    /// for the addition `app`.
    pub async fn seal_app_memory(&self, plaintext: &[u8]) -> anyhow::Result<Vec<u8>> {
        let media_key = random::<32>();

        let encrypted_media_key = self
            .context
            .key_manager
            .lock()
            .await
            .main_key
            .encrypt_cloud_media_key(&media_key, "app");

        let (media_nonce, media_ciphertext) = seal_media(&media_key, plaintext)?;

        Ok(CloudMediaBackupEncrypted {
            addition: "app".into(),
            encrypted_media_key,
            media_nonce,
            media_ciphertext,
            encrypted_metadata: None,
        }
        .encode_to_vec())
    }

    /// Opens a memory the way the app does, checking its addition.
    pub async fn open_memory(
        &self, importer_id: Option<&str>, payload: &[u8],
    ) -> anyhow::Result<Vec<u8>> {
        let key_manager = self.context.key_manager.lock().await;

        let (plaintext, _, _) =
            memory_importer::open_cloud_payload(&key_manager.main_key, importer_id, payload)
                .map_err(|error| anyhow::anyhow!("the memory did not open: {}", error.reason()))?;

        Ok(plaintext)
    }

    /// Sets or changes the backup password, as the backup settings do
    /// (`RustBackupIdentity::set_backup_password_keys`).
    pub async fn set_backup_password(&self, password: &str) -> anyhow::Result<()> {
        let (ctx, user_id, password) = (self.context.clone(), self.user_id, password.to_owned());

        crate::database::lifecycle::run(move |operation| async move {
            crate::backup::upload::change_password(&ctx, user_id, &password, &operation).await
        })
        .await?;

        // `BackupService.updateBackupPassword` turns backups on afterwards.
        crate::user_config::UserConfig::update(&self.context, |config| {
            config.is_backup_enabled = true;
        })?;

        Ok(())
    }

    /// Uploads the identity and the archive backup now, as "back up now" does
    /// (`RustBackupArchive::upload_backup`).
    pub async fn upload_backup(&self) -> anyhow::Result<bool> {
        let ctx = self.context.clone();

        Ok(crate::database::lifecycle::run_with_budget(
            std::time::Duration::from_secs(5 * 60),
            move |operation| async move { crate::backup::upload::run(&ctx, true, &operation).await },
        )
        .await?)
    }

    /// The identity the new phone obtains from the downloaded backup.
    pub fn decrypt_identity_backup(
        keys: &BackupPasswordKeys, bytes: &[u8],
    ) -> anyhow::Result<Vec<u8>> {
        let restored =
            crate::backup::backup_identity::BackupIdentity::decrypt_key_manager(keys, bytes)?;

        anyhow::ensure!(
            restored.backup_password.as_ref() == Some(keys),
            "wrong backup keys"
        );

        Ok(restored.to_bytes()?)
    }

    /// Like the restore screen, derive the download token from the staged
    /// identity, before installing it alongside the restored databases.
    pub fn stage_recovered_identity(&self, user_id: i64, bytes: &[u8]) -> anyhow::Result<String> {
        let identity = crate::keys::KeyManager::from_bytes(bytes)?;

        anyhow::ensure!(identity.user_id == Some(user_id), "wrong recovered account");

        crate::keys::restore::stage(&self.context.secure_storage, identity)?;

        let pending = crate::keys::restore::pending(&self.context.secure_storage)?
            .context("missing staged identity")?;

        Ok(format!(
            "{}/{}",
            hex::encode_upper(user_id.to_be_bytes()),
            hex::encode(pending.key_manager.main_key.get_backup_download_token())
        ))
    }

    /// Restore the downloaded bytes into this install's private directories.
    pub async fn restore_archive(&self, archive: &[u8]) -> anyhow::Result<()> {
        let path = self._temp_dir.path().join("downloaded.bin");

        std::fs::write(&path, archive)?;

        crate::backup::backup_archive::BackupArchive::restore_from_backup(&self.context, &path)
            .await?;

        anyhow::ensure!(
            crate::keys::restore::pending(&self.context.secure_storage)?.is_none(),
            "the restored identity was not committed"
        );

        Ok(())
    }

    /// Publish the shares and recovery configuration in the same order as
    /// PasswordlessRecoveryService, then send them via the app's heartbeat.
    pub async fn setup_recovery(
        &self, config: crate::user_config::PasswordlessRecoveryConfig,
        shares: Vec<crate::database::app::recovery::table::RecoveryShare>,
    ) -> anyhow::Result<()> {
        let mut tx = self.context.app_db.read().await.pool.begin().await?;

        crate::database::app::recovery::writes::store_shares(&mut tx, shares).await?;

        tx.commit().await?;

        crate::user_config::UserConfig::update(&self.context, |user| {
            user.password_less_recovery = Some(config);
        })?;

        crate::api::messages::incoming::recovery::perform_heartbeat(&self.context).await?;

        Ok(())
    }

    /// The archive size the last backup run recorded.
    pub fn uploaded_archive_size(&self) -> anyhow::Result<Option<u64>> {
        let path = std::path::Path::new(&self.context.config.data_dir)
            .join("keyvalue/current_backup_state.json");

        let status: serde_json::Value = serde_json::from_slice(&std::fs::read(path)?)?;

        Ok(status["archiveSize"].as_u64())
    }

    /// The identity bytes used to set up passwordless recovery.
    pub async fn serialized_key_manager(&self) -> anyhow::Result<Vec<u8>> {
        Ok(self.context.serialize_test_key_manager().await?)
    }
}
