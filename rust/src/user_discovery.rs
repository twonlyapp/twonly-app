/*
 * Copyright (c) 2026, Tobias Müller git@tsmr.eu
 *
 */

use std::collections::HashSet;
use crate::api::server::Server;
use crate::bridge::api::ServerResult;
use crate::context::Context;
use crate::database::app::contacts::table::Contact;
use crate::database::app::AppDatabase;
use std::path::PathBuf;
use std::sync::Arc;
use blahaj::{Share, Sharks};
use libsignal_protocol::{IdentityKey, IdentityKeyPair};
use prost::Message;
use rand::SeedableRng;
use serde::{Deserialize, Serialize};
use tokio::sync::{Mutex, RwLock};
use crate::database::signal::Database;
use crate::keys::KeyManager;
use crate::error::{Result, TwonlyError};
use crate::user_config::MIN_USER_DISCOVERY_THRESHOLD;
use crate::user_discovery::user_discovery_message::{
    UserDiscoveryAnnouncement, UserDiscoveryPromotion, UserDiscoveryRecall,
};
use crate::user_discovery::user_discovery_message::user_discovery_promotion::AnnouncementShareDecrypted;
use crate::user_discovery::user_discovery_message::user_discovery_promotion::announcement_share_decrypted::SignedData;

/// Type of the user id, this must be consistent with the user id defined in
/// the types.proto
pub type UserID = i64;

fn is_supported_threshold(threshold: u32) -> bool {
    (u32::from(MIN_USER_DISCOVERY_THRESHOLD)..=u32::from(u8::MAX)).contains(&threshold)
}

const CONFIG_KEY: &str = "user_discovery_config";

/// Share sets tried before giving up on rebuilding an announcement. Bounds the
/// work a contact sending bad shares can cause; with a few bad shares among
/// many, random sets still find a good one almost surely.
const MAX_REBUILD_ATTEMPTS: usize = 64;

include!(concat!(env!("OUT_DIR"), "/user_discovery.rs"));

use crate::user_discovery::user_discovery_message::VerifiedAnnouncementShares;

fn signature_valid(data: &[u8], public_key: &[u8], signature: &[u8]) -> bool {
    IdentityKey::decode(public_key)
        .is_ok_and(|key| key.public_key().verify_signature(data, signature))
}

/// The signed announcement a rebuilt secret holds, if its signature is valid
/// and `expect` accepts it.
fn signed_announcement(secret: &[u8], expect: &dyn Fn(&SignedData) -> bool) -> Option<SignedData> {
    let announcement = AnnouncementShareDecrypted::decode(secret).ok()?;
    let data = announcement.signed_data?;
    (expect(&data)
        && signature_valid(
            &data.encode_to_vec(),
            &data.public_key,
            &announcement.signature,
        ))
    .then_some(data)
}

/// Interpolates exactly the given shares. `blahaj` interpolates every share
/// it is handed, so one bad or duplicate point among more than `threshold`
/// spoils the result: callers pass exactly `threshold` distinct points.
fn interpolate(threshold: u8, shares: &[&[u8]]) -> Option<Vec<u8>> {
    let points: Vec<Share> = shares
        .iter()
        .map(|bytes| Share::try_from(*bytes).ok())
        .collect::<Option<_>>()?;
    let coordinates: HashSet<u8> = shares.iter().map(|bytes| bytes[0]).collect();
    if points.len() != usize::from(threshold) || coordinates.len() != points.len() {
        return None;
    }
    Sharks(threshold).recover(&points).ok()
}

/// An announcement's polynomial, known from `threshold` shares that rebuild
/// it. Stored with the announced user to check later promotions.
#[derive(Debug, Clone, PartialEq)]
struct KnownShares {
    threshold: u8,
    secret: Vec<u8>,
    shares: Vec<Vec<u8>>,
    verification_shares: Vec<Vec<u8>>,
}

impl KnownShares {
    fn new(threshold: u8, shares: Vec<Vec<u8>>, verification_shares: Vec<Vec<u8>>) -> Option<Self> {
        let points: Vec<&[u8]> = shares.iter().map(Vec::as_slice).collect();
        let secret = interpolate(threshold, &points)?;
        Some(Self {
            threshold,
            secret,
            shares,
            verification_shares,
        })
    }

    fn decode(bytes: &[u8]) -> Option<Self> {
        let stored = VerifiedAnnouncementShares::decode(bytes).ok()?;
        let threshold = u8::try_from(stored.threshold)
            .ok()
            .filter(|threshold| is_supported_threshold(u32::from(*threshold)))?;
        Self::new(threshold, stored.shares, stored.verification_shares)
    }

    fn encode(&self) -> Vec<u8> {
        VerifiedAnnouncementShares {
            threshold: u32::from(self.threshold),
            shares: self.shares.clone(),
            verification_shares: self.verification_shares.clone(),
        }
        .encode_to_vec()
    }

    /// Whether a promoted share was given to its promoter: it lies on this
    /// polynomial and is not one that every contact received.
    fn admits(&self, candidate: &[u8]) -> bool {
        if candidate.len() < 2
            || self
                .verification_shares
                .iter()
                .any(|share| share == candidate)
        {
            return false;
        }
        if self.shares.iter().any(|share| share == candidate) {
            return true;
        }
        let mut points: Vec<&[u8]> = self
            .shares
            .iter()
            .map(Vec::as_slice)
            .filter(|share| share[0] != candidate[0])
            .take(usize::from(self.threshold) - 1)
            .collect();
        points.push(candidate);
        interpolate(self.threshold, &points).as_deref() == Some(self.secret.as_slice())
    }

    /// Rebuilds an announcement from shares of unknown quality, some possibly
    /// bad: tries sets of `threshold` until one yields a validly signed
    /// announcement that `expect` accepts.
    fn rebuild(
        threshold: u8, candidates: &[Vec<u8>], expect: &dyn Fn(&SignedData) -> bool,
    ) -> Option<(SignedData, Self)> {
        let mut unique: Vec<&[u8]> = Vec::new();
        for candidate in candidates {
            if candidate.len() >= 2 && !unique.contains(&candidate.as_slice()) {
                unique.push(candidate);
            }
        }
        let size = usize::from(threshold);
        if unique.len() < size {
            return None;
        }
        let mut rng = rand::rng();
        for attempt in 0..MAX_REBUILD_ATTEMPTS {
            // Most of the time every share is good: try the plain set first.
            let picked: Vec<usize> = if attempt == 0 {
                (0..size).collect()
            } else {
                rand::seq::index::sample(&mut rng, unique.len(), size).into_vec()
            };
            let points: Vec<&[u8]> = picked.iter().map(|index| unique[*index]).collect();
            if let Some(secret) = interpolate(threshold, &points) {
                if let Some(data) = signed_announcement(&secret, expect) {
                    let known = Self {
                        threshold,
                        secret,
                        shares: points.iter().map(|share| share.to_vec()).collect(),
                        verification_shares: vec![],
                    };
                    return Some((data, known));
                }
            }
            // With exactly `threshold` candidates there is no other set.
            if unique.len() == size {
                break;
            }
        }
        None
    }
}

#[derive(Clone, sqlx::FromRow)]

pub struct OtherPromotion {
    pub promotion_id: u32,
    pub public_id: i64,
    pub from_contact_id: UserID,
    pub threshold: u8,
    pub announcement_share: Vec<u8>,
    pub public_key_verified_timestamp: Option<i64>,
    /// The sender's version that carried it. Orders what they said about one
    /// user across that user's announcements.
    pub promotion_version: i64,
}

#[derive(Clone, Hash, PartialEq, Eq, Debug)]

pub struct AnnouncedUser {
    pub user_id: UserID,
    pub public_key: Vec<u8>,
    pub public_id: i64,
}

#[derive(Serialize, Deserialize, Clone, Debug, PartialEq)]

struct UserDiscoveryConfig {
    /// The number of required shares to get the secret
    threshold: u8,
    /// Currently limited to <= 255 as GF 256 is used
    total_number_of_shares: u8,
    /// Version of announcements
    announcement_version: u32,
    /// Version of promotions
    promotion_version: u32,
    /// This is a random public_id associated with a single announcement.
    public_id: i64,
    /// Verification shares
    verification_shares: Vec<Vec<u8>>,
    // The users' id:
    user_id: UserID,
    // If others user should promote the promotion to other users
    share_promotion: bool,
    /// Promotions withdrawn from receivers, served like promotions. Kept here
    /// rather than in `user_discovery_own_promotions` because deleting a
    /// contact cascades its rows away, and the recall must outlive it.
    #[serde(default)]
    recalls: Vec<OwnRecall>,
    /// Discovery was turned off: every promotion is recalled, friends were
    /// asked to stop promoting us, and only contacts that already hold a
    /// share are answered, so the retraction reaches them.
    #[serde(default)]
    retired: bool,
}

#[derive(Serialize, Deserialize, Clone, Debug, PartialEq, Eq)]

struct OwnRecall {
    /// Promotion version the recall was issued at.
    version: u32,
    /// The withdrawn announcement.
    public_id: i64,
    /// First version that could have carried the promotion. Receivers still
    /// behind it never got it, and a recall would only tell them whom we
    /// knew.
    #[serde(default)]
    promoted_since: u32,
}

pub struct UserDiscovery {
    config_path: PathBuf,
    database_dir: PathBuf,
    key_manager: Arc<Mutex<KeyManager>>,
    rust_db: Arc<RwLock<Arc<Database>>>,
    app_db: Arc<RwLock<Arc<AppDatabase>>>,
    /// Fingerprint of the last generation `generation_is_consistent` fully
    /// checked. Rebuilding every share costs hundreds of interpolations, and
    /// the check runs before every send; unchanged data needs it only once.
    checked_generation: std::sync::Mutex<Option<u64>>,
}

impl UserDiscovery {
    /// Refreshes server-owned data for announcements after the API connection
    /// has authenticated. Cryptographic discovery state remains owned here;
    /// the API runtime only invokes this lifecycle hook.
    pub async fn on_connected(&self, ctx: &Arc<Context>) -> Result<()> {
        let database = ctx.app_db.read().await.clone();

        // A deleted account never gets a username, so without its mark it
        // would be asked about on every connection, forever.
        let announcements = sqlx::query!(
            r#"SELECT announced_user_id, announced_public_key
               FROM user_discovery_announced_users
               WHERE username IS NULL AND account_deleted = 0"#
        )
        .fetch_all(&database.pool)
        .await?;

        for announcement in announcements {
            let user = match Server::get_user_by_id(ctx, announcement.announced_user_id).await? {
                ServerResult::Ok(user) => user,
                // The API error handler has already marked the account.
                ServerResult::ErrorCode(code)
                    if code == crate::api::proto::error::ErrorCode::UserIdNotFound as i32 =>
                {
                    continue;
                }
                ServerResult::ErrorCode(code) => {
                    tracing::warn!(
                        user_id = announcement.announced_user_id,
                        code,
                        "could not refresh announced user"
                    );

                    continue;
                }
            };

            if user.public_identity_key.as_deref()
                != Some(announcement.announced_public_key.as_slice())
            {
                tracing::warn!(
                    user_id = announcement.announced_user_id,
                    "server returned a different identity key for announced user"
                );

                continue;
            }

            let Some(username) = user.username else {
                continue;
            };

            let username = String::from_utf8(username)?;

            sqlx::query!(
                "UPDATE user_discovery_announced_users SET username = ? WHERE announced_user_id = \
                 ?",
                username,
                announcement.announced_user_id,
            )
            .execute(&database.pool)
            .await?;
        }

        Ok(())
    }

    pub fn new(
        data_dir: &str, database_dir: &str, key_manager: Arc<Mutex<KeyManager>>,
        rust_db: Arc<RwLock<Arc<Database>>>, app_db: Arc<RwLock<Arc<AppDatabase>>>,
    ) -> Result<Self> {
        Ok(Self {
            config_path: PathBuf::from(data_dir).join("user_discovery_config.json"),
            database_dir: PathBuf::from(database_dir),
            key_manager,
            rust_db,
            app_db,
            checked_generation: std::sync::Mutex::new(None),
        })
    }

    /// At startup, after a restore and before every persisted send.
    ///
    /// Refreshes the session identity snapshot of every announced user: an
    /// identity can change on our side too, when a send sets up a session.
    /// Then brings the announcement and promotions in line with the settings,
    /// so the version sent along is current. Runs with discovery off too, to
    /// retract what was shared before.
    pub async fn initialize_from_config(&self, ctx: &Context) -> Result<()> {
        self.refresh_session_identities(ctx).await?;
        self.prepare(ctx).await
    }

    async fn prepare(&self, ctx: &Context) -> Result<()> {
        let config = crate::user_config::UserConfig::load_required_from(ctx)?;

        if !config.is_user_discovery_enabled {
            return self.retire(ctx).await;
        }

        let key_manager = ctx.key_manager.lock().await;

        let user_id = key_manager.user_id.ok_or_else(|| {
            TwonlyError::Generic("cannot initialize user discovery without user ID".into())
        })?;

        let identity = key_manager
            .signal_identity
            .as_ref()
            .ok_or(TwonlyError::SignalIdentityNotFound)?;

        let identity = IdentityKeyPair::try_from(identity.identity_key_pair_structure.as_slice())
            .map_err(|error| {
            TwonlyError::Generic(format!("invalid Signal identity: {error}"))
        })?;

        let public_key = identity.identity_key().serialize().to_vec();

        drop(key_manager);

        let database = ctx.app_db.read().await.clone();

        let mut transaction = database.pool.begin().await?;

        let stored = Self::read_config(&mut transaction).await?;
        // Legacy JSON and SQLite were committed separately. Regenerate rather
        // than importing a possibly mismatched generation, preserving versions
        // so peers will actually request its replacement.
        let mut previous = match stored.clone() {
            Some(config) => config,
            None => self.read_legacy_config()?.unwrap_or_default(),
        };
        let last_promotion: i64 = sqlx::query_scalar(
            "SELECT COALESCE(MAX(version_id), 0) FROM user_discovery_own_promotions",
        )
        .fetch_one(&mut *transaction)
        .await?;
        previous.promotion_version = previous.promotion_version.max(
            u32::try_from(last_promotion)
                .map_err(|error| TwonlyError::UserDiscoveryStore(error.to_string()))?,
        );
        // Loading user.json clamps legacy values in memory; persist that
        // normalization as part of the one-time discovery upgrade as well.
        if stored.is_none() || previous.threshold < MIN_USER_DISCOVERY_THRESHOLD {
            crate::user_config::UserConfig::update(ctx, |config| {
                config.user_discovery_threshold = config
                    .user_discovery_threshold
                    .max(MIN_USER_DISCOVERY_THRESHOLD);
            })?;
        }
        let current = stored.is_some()
            && !previous.retired
            && previous.threshold == config.user_discovery_threshold
            && previous.share_promotion == config.user_discovery_share_promotion
            && self
                .generation_is_consistent(&previous, user_id, &public_key, &mut transaction)
                .await?;
        if !current {
            Self::write_config(&previous, &mut transaction).await?;
            self.initialize_or_update(
                config.user_discovery_threshold,
                user_id,
                public_key,
                config.user_discovery_share_promotion,
                &mut transaction,
            )
            .await?;
        }
        self.retire_unsupported_promotions(&mut transaction).await?;
        Self::revoke_unshared_promotions(&config, &mut transaction).await?;

        transaction.commit().await?;

        self.refresh_verification_policy(ctx).await
    }

    /// Discovery was turned off. Turning it off must not leave behind what
    /// was shared while it was on, so once:
    /// - every promotion we passed on is recalled,
    /// - the announcement is re-sent with `share_promotion` off, which makes
    ///   our friends recall their promotions of us,
    /// - and from then on only contacts holding a share are answered, with
    ///   exactly that (see [`Self::retirement_version_for`]).
    ///
    /// Turning discovery on again starts a new generation.
    async fn retire(&self, ctx: &Context) -> Result<()> {
        let database = ctx.app_db.read().await.clone();
        let mut transaction = database.pool.begin().await?;

        let Some(stored) = Self::read_config(&mut transaction).await? else {
            return Ok(());
        };
        if stored.retired {
            return Ok(());
        }

        let promoted: Vec<i64> = sqlx::query_scalar(
            "SELECT DISTINCT contact_id FROM user_discovery_own_promotions WHERE promotion != X''",
        )
        .fetch_all(&mut *transaction)
        .await?;
        for contact_id in promoted {
            Self::revoke_promotions_of(contact_id, &mut transaction).await?;
        }

        let mut config = Self::read_config(&mut transaction)
            .await?
            .ok_or(TwonlyError::UserDiscoveryNotInitialized)?;
        config.retired = true;
        config.share_promotion = false;
        config.announcement_version =
            config.announcement_version.checked_add(1).ok_or_else(|| {
                TwonlyError::UserDiscoveryStore("announcement version exhausted".into())
            })?;
        Self::write_config(&config, &mut transaction).await?;

        transaction.commit().await?;

        tracing::info!("User discovery turned off: retracting what was shared.");

        Ok(())
    }

    /// The discovery version to send `contact_id` while discovery is off, if
    /// they are owed the retraction: they hold a share of our announcement,
    /// so they may hold, and pass on, what we shared.
    pub(crate) async fn retirement_version_for(
        connection: &mut sqlx::SqliteConnection, contact_id: UserID,
    ) -> Result<Option<Vec<u8>>> {
        let Some(config) = Self::read_config(connection).await? else {
            return Ok(None);
        };
        if !config.retired {
            return Ok(None);
        }
        let holds_share: bool = sqlx::query_scalar(
            "SELECT EXISTS(SELECT 1 FROM user_discovery_shares WHERE contact_id = ?)",
        )
        .bind(contact_id)
        .fetch_one(&mut *connection)
        .await?;
        Ok(holds_share.then(|| {
            UserDiscoveryVersion {
                announcement: config.announcement_version,
                promotion: config.promotion_version,
            }
            .encode_to_vec()
        }))
    }

    /// Publish corrections for personal claims emitted by older versions.
    /// This also advances the discovery version so peers request revocations.
    async fn refresh_verification_policy(&self, ctx: &Context) -> Result<()> {
        let database = ctx.app_db.read().await.clone();
        let mut transaction = database.pool.begin().await?;

        let pending = sqlx::query_scalar!(
            "SELECT EXISTS(SELECT 1 FROM app_metadata WHERE key = 'verification_policy_refresh')",
        )
        .fetch_one(&mut *transaction)
        .await?
            != 0;

        if pending {
            let contacts = sqlx::query_scalar!(
                "SELECT DISTINCT contact_id FROM user_discovery_own_promotions WHERE promotion != \
                 X''",
            )
            .fetch_all(&mut *transaction)
            .await?;

            for contact in contacts {
                self.update_verification_state_for_user(contact, None, &mut transaction)
                    .await?;
            }

            sqlx::query!("DELETE FROM app_metadata WHERE key = 'verification_policy_refresh'")
                .execute(&mut *transaction)
                .await?;
        }

        transaction.commit().await?;

        Ok(())
    }

    async fn sign_data(&self, input_data: &[u8]) -> Result<Vec<u8>> {
        let key_manager = self.key_manager.lock().await;

        let identity = key_manager
            .signal_identity
            .as_ref()
            .ok_or_else(|| TwonlyError::UserDiscoveryStore("no Signal identity found".into()))?;

        let key_pair = IdentityKeyPair::try_from(identity.identity_key_pair_structure.as_slice())
            .map_err(|error| TwonlyError::UserDiscoveryStore(error.to_string()))?;

        let mut csprng = rand::rngs::StdRng::from_os_rng();

        key_pair
            .private_key()
            .calculate_signature_for_multipart_message(&[input_data], &mut csprng)
            .map(|signature| signature.to_vec())
            .map_err(|error| TwonlyError::UserDiscoveryStore(error.to_string()))
    }

    async fn verify_stored_pubkey(&self, contact_id: UserID, public_key: &[u8]) -> Result<bool> {
        let database = self.rust_db.read().await.clone();

        let stored = sqlx::query_scalar!(
            "SELECT identity_key FROM signal_identities WHERE name = ?",
            contact_id.to_string(),
        )
        .fetch_optional(&database.pool)
        .await
        .map_err(|error| TwonlyError::UserDiscoveryStore(error.to_string()))?;

        Ok(stored.as_deref() == Some(public_key))
    }

    /// Claims about another key remain stored but cannot verify this session.
    /// This snapshot lets all app queries use the same key comparison without
    /// attaching the separate, encrypted Signal database to every connection.
    pub(crate) async fn refresh_session_identity(
        &self, contact_id: UserID, t: &mut sqlx::Transaction<'_, sqlx::Sqlite>,
    ) -> Result<()> {
        let announced: bool = sqlx::query_scalar(
            "SELECT EXISTS(SELECT 1 FROM user_discovery_announced_users WHERE announced_user_id = \
             ?)",
        )
        .bind(contact_id)
        .fetch_one(&mut **t)
        .await?;
        if !announced {
            return Ok(());
        }

        let database = self.rust_db.read().await.clone();
        let identity: Option<Vec<u8>> =
            sqlx::query_scalar("SELECT identity_key FROM signal_identities WHERE name = ?")
                .bind(contact_id.to_string())
                .fetch_optional(&database.pool)
                .await?;

        sqlx::query(
            "UPDATE user_discovery_announced_users SET session_identity_key = ?
             WHERE announced_user_id = ? AND session_identity_key IS NOT ?",
        )
        .bind(&identity)
        .bind(contact_id)
        .bind(&identity)
        .execute(&mut **t)
        .await?;

        Ok(())
    }

    /// [`Self::refresh_session_identity`] for every announced user, in two
    /// reads: this runs before every send.
    async fn refresh_session_identities(&self, ctx: &Context) -> Result<()> {
        let database = ctx.app_db.read().await.clone();
        let mut transaction = database.pool.begin().await?;
        let snapshots: Vec<(i64, Option<Vec<u8>>)> = sqlx::query_as(
            "SELECT announced_user_id, session_identity_key FROM user_discovery_announced_users",
        )
        .fetch_all(&mut *transaction)
        .await?;
        if snapshots.is_empty() {
            return Ok(());
        }

        let signal = self.rust_db.read().await.clone();
        let identities: std::collections::HashMap<String, Vec<u8>> =
            sqlx::query_as::<_, (String, Vec<u8>)>(
                "SELECT name, identity_key FROM signal_identities",
            )
            .fetch_all(&signal.pool)
            .await?
            .into_iter()
            .collect();

        for (contact_id, snapshot) in snapshots {
            let current = identities.get(&contact_id.to_string());
            if current != snapshot.as_ref() {
                sqlx::query(
                    "UPDATE user_discovery_announced_users SET session_identity_key = ? WHERE \
                     announced_user_id = ?",
                )
                .bind(current)
                .bind(contact_id)
                .execute(&mut *transaction)
                .await?;
            }
        }
        transaction.commit().await?;
        Ok(())
    }

    /// Initializes or updates the user discovery.
    ///
    /// This function will generate new verification shares and update the
    /// config.
    ///
    /// # Arguments
    ///
    /// * `threshold` - The number of required shares to get the secret
    /// * `user_id` - The owner's user id
    /// * `public_key` - The owner's public key
    ///
    /// # Returns
    ///
    /// * `Ok(())` - If the user discovery was initialized or updated
    ///   successfully
    /// * `Err(TwonlyError)` - If the user discovery was not initialized or
    ///   updated successfully
    pub async fn initialize_or_update(
        &self, threshold: u8, user_id: UserID, public_key: Vec<u8>, share_promotion: bool,
        t: &mut sqlx::Transaction<'_, sqlx::Sqlite>,
    ) -> Result<()> {
        if threshold < MIN_USER_DISCOVERY_THRESHOLD {
            return Err(TwonlyError::UserDiscoveryStore(format!(
                "user discovery threshold must be at least {MIN_USER_DISCOVERY_THRESHOLD}"
            )));
        }

        tracing::info!("Protocols: initialize_or_update started, getting config from store");

        let mut config = Self::read_config(t).await?.unwrap_or_default();
        config.threshold = threshold;
        config.user_id = user_id;

        let public_id = rand::random();

        let signed_data = SignedData {
            public_id,
            user_id,
            public_key,
        };

        tracing::info!("Protocols: signing data");

        let signature = self.sign_data(&signed_data.encode_to_vec()).await?;

        debug_assert_eq!(threshold, config.threshold);

        tracing::info!("Protocols: setting up announcements");

        let verification_shares = self
            .setup_announcements(&config, signed_data, signature, t)
            .await?;

        debug_assert_eq!(verification_shares.len(), threshold as usize - 1);

        tracing::info!("Protocols: updating config in store");

        config.public_id = public_id;
        config.announcement_version += 1;
        config.verification_shares = verification_shares;
        config.share_promotion = share_promotion;
        config.retired = false;
        Self::write_config(&config, t).await?;

        tracing::info!("Protocols: initialize_or_update finished");

        Ok(())
    }

    ///
    /// Returns the current version of the owner's user discovery state.
    ///
    /// The version is incremented every time the user discovery is initialized
    /// or updated. It should be send contacts which participate in the user
    /// discovery, so they can check if there is new data available for them
    /// using the `get_new_messages` function on there side.  
    ///
    ///
    /// # Returns
    ///
    /// * `Ok(Vec<u8>)` - The current version of the user discovery
    /// * `Err(TwonlyError)` - If there where errors in the store.
    pub async fn get_current_version(&self) -> Result<Vec<u8>> {
        let database = self.app_db.read().await.clone();
        Self::get_current_version_in(&mut *database.pool.acquire().await?).await
    }

    pub(crate) async fn get_current_version_in(
        connection: &mut sqlx::SqliteConnection,
    ) -> Result<Vec<u8>> {
        let config = Self::read_config(connection)
            .await?
            .ok_or(TwonlyError::UserDiscoveryNotInitialized)?;
        Ok(UserDiscoveryVersion {
            announcement: config.announcement_version,
            promotion: config.promotion_version,
        }
        .encode_to_vec())
    }

    ///
    /// Returns all new user discovery messages for the provided contact and his
    /// current version.
    ///
    /// # Arguments
    ///
    /// * `contact_id` - The contact id of the user
    /// * `received_version` - The version of the user discovery the contact has
    ///   received so far
    ///
    /// # Returns
    ///
    /// * `Ok(Vec<Vec<u8>>)` - The new user discovery messages
    /// * `Err(TwonlyError)` - If there where errors in the store or if the
    ///   received version is invalid.
    pub async fn get_new_messages(
        &self, ctx: &Context, contact_id: UserID, received_version: &[u8],
        t: &mut sqlx::Transaction<'_, sqlx::Sqlite>,
    ) -> Result<Vec<Vec<u8>>> {
        let mut messages = vec![];

        let received_version = UserDiscoveryVersion::decode(received_version)?;

        let config = Self::read_config(t)
            .await?
            .ok_or(TwonlyError::UserDiscoveryNotInitialized)?;

        let version = Some(UserDiscoveryVersion {
            announcement: config.announcement_version,
            promotion: config.promotion_version,
        });

        let announcement_share = if received_version.announcement < config.announcement_version {
            Self::share_for(contact_id, config.retired, t).await?
        } else {
            None
        };

        if let Some(announcement_share) = announcement_share {
            messages.push(
                UserDiscoveryMessage {
                    user_discovery_announcement: Some(UserDiscoveryAnnouncement {
                        public_id: config.public_id,
                        threshold: config.threshold as u32,
                        announcement_share,
                        verification_shares: config.verification_shares.clone(),
                        share_promotion: config.share_promotion,
                    }),
                    version,
                    ..Default::default()
                }
                .encode_to_vec(),
            );
        }

        if received_version.promotion < config.promotion_version {
            let promoting_messages = sqlx::query!(
                "SELECT version_id, contact_id, promotion FROM user_discovery_own_promotions \
                 WHERE version_id > ? ORDER BY version_id",
                received_version.promotion,
            )
            .fetch_all(&mut **t)
            .await
            .map_err(|error| TwonlyError::UserDiscoveryStore(error.to_string()))?;

            // Only to receivers that may hold the promotion. Anyone still
            // behind it never got it, and the recall would only tell them
            // whose announcement we passed on.
            let recalls: Vec<&OwnRecall> = config
                .recalls
                .iter()
                .filter(|recall| {
                    recall.version > received_version.promotion
                        && received_version.promotion >= recall.promoted_since
                })
                .collect();

            let size = promoting_messages.len() + recalls.len();

            // (version, message): receivers apply them in order, so a recall
            // must not overtake a promotion it withdraws, nor the reverse.
            let mut filtered: Vec<(i64, Vec<u8>)> = Vec::new();

            for recall in recalls {
                // Sent however the named contact stands now: withdrawing is
                // exactly for contacts no longer shared.
                filtered.push((
                    i64::from(recall.version),
                    UserDiscoveryMessage {
                        version: Some(UserDiscoveryVersion {
                            announcement: config.announcement_version,
                            promotion: recall.version,
                        }),
                        user_discovery_recall: Some(UserDiscoveryRecall {
                            promotion_id: 0,
                            public_id: recall.public_id,
                        }),
                        ..Default::default()
                    }
                    .encode_to_vec(),
                ));
            }

            // Read once: the file is parsed on every load.
            let settings = crate::user_config::UserConfig::load_required_from(ctx)?;

            for row in promoting_messages {
                // A promotion vouches for the contact it names. One blocked,
                // removed or excluded since it was made is not passed on, and
                // none at all once discovery is off.
                if row.promotion.is_empty()
                    || config.retired
                    || !Contact::is_user_discovery_allowed_with(&settings, t, row.contact_id)
                        .await?
                {
                    continue;
                }

                let Ok(mut message) = UserDiscoveryMessage::decode(row.promotion.as_slice()) else {
                    continue;
                };

                if let Some(promotion) = message.user_discovery_promotion.as_mut() {
                    if !is_supported_threshold(promotion.threshold) {
                        continue;
                    }
                    // Older builds also advertised inherited claims. Derive
                    // the assertion from current personal evidence every time
                    // it leaves this device, including after a restoration.
                    promotion.public_key_verified_timestamp =
                        crate::database::app::key_verifications::queries::direct_verified_at(
                            t,
                            row.contact_id,
                        )
                        .await?;
                }

                filtered.push((row.version_id, message.encode_to_vec()));
            }

            filtered.sort_by_key(|(version, _)| *version);
            let mut filtered: Vec<Vec<u8>> = filtered.into_iter().map(|(_, bytes)| bytes).collect();

            let last_version = filtered
                .last()
                .and_then(|bytes| UserDiscoveryMessage::decode(bytes.as_slice()).ok())
                .and_then(|message| message.version);
            if filtered.len() != size || last_version != version {
                filtered.push(
                    UserDiscoveryMessage {
                        version,
                        ..Default::default()
                    }
                    .encode_to_vec(),
                );
            }

            messages.extend(filtered);
        }

        Ok(messages)
    }

    /// The share of our announcement `contact_id` gets. Once given, a share
    /// stays theirs. A new contact takes an unused one; when none is left,
    /// one already given out is shared again, the least shared first. That
    /// is safe: a point counted twice is still one point, so a receiver gets
    /// no closer to the threshold; the two holders just reach fewer people.
    /// Nothing new is given out once discovery is off.
    async fn share_for(
        contact_id: UserID, retired: bool, t: &mut sqlx::Transaction<'_, sqlx::Sqlite>,
    ) -> Result<Option<Vec<u8>>> {
        if let Some(share) = sqlx::query_scalar!(
            "SELECT share FROM user_discovery_shares WHERE contact_id = ? LIMIT 1",
            contact_id,
        )
        .fetch_optional(&mut **t)
        .await
        .map_err(|error| TwonlyError::UserDiscoveryStore(error.to_string()))?
        {
            return Ok(Some(share));
        }

        if retired {
            return Ok(None);
        }

        if let Some(row) = sqlx::query!(
            "SELECT share_id, share FROM user_discovery_shares WHERE contact_id IS NULL LIMIT 1"
        )
        .fetch_optional(&mut **t)
        .await
        .map_err(|error| TwonlyError::UserDiscoveryStore(error.to_string()))?
        {
            sqlx::query!(
                "UPDATE user_discovery_shares SET contact_id = ? WHERE share_id = ?",
                contact_id,
                row.share_id,
            )
            .execute(&mut **t)
            .await
            .map_err(|error| TwonlyError::UserDiscoveryStore(error.to_string()))?;

            return Ok(Some(row.share));
        }

        let share = sqlx::query_scalar!(
            r#"SELECT share AS "share!" FROM user_discovery_shares
               GROUP BY share ORDER BY COUNT(*), MIN(share_id) LIMIT 1"#
        )
        .fetch_optional(&mut **t)
        .await
        .map_err(|error| TwonlyError::UserDiscoveryStore(error.to_string()))?
        .ok_or(TwonlyError::NoSharesLeft)?;

        sqlx::query!(
            "INSERT INTO user_discovery_shares (share, contact_id) VALUES (?, ?)",
            share,
            contact_id,
        )
        .execute(&mut **t)
        .await
        .map_err(|error| TwonlyError::UserDiscoveryStore(error.to_string()))?;

        Ok(Some(share))
    }

    /// Returns the latest version for this discovery.
    /// Before calling this function the application must sure that contact_id
    /// is qualified to be announced.
    pub async fn handle_new_messages(
        &self, contact_id: UserID, public_key_verified_timestamp: Option<i64>,
        messages: Vec<Vec<u8>>, t: &mut sqlx::Transaction<'_, sqlx::Sqlite>,
    ) -> Result<()> {
        let stored = sqlx::query_scalar!(
            "SELECT user_discovery_version FROM contacts WHERE user_id = ?",
            contact_id,
        )
        .fetch_optional(&mut **t)
        .await?
        .flatten();
        let initial = stored
            .as_deref()
            .map(UserDiscoveryVersion::decode)
            .transpose()?
            .unwrap_or_default();
        let mut received = initial;
        let mut announcement_failed = false;
        let mut promotion_failed = false;
        for message in messages {
            let Ok(message) = UserDiscoveryMessage::decode(message.as_slice()) else {
                announcement_failed = true;
                promotion_failed = true;
                tracing::warn!(
                    "Could not parse the discovery message; leaving its version retryable"
                );
                continue;
            };
            let Some(version) = message.version else {
                continue;
            };
            if let Some(uda) = message.user_discovery_announcement {
                if let Err(error) = self
                    .handle_user_discovery_announcement(
                        contact_id,
                        public_key_verified_timestamp,
                        uda,
                        t,
                    )
                    .await
                {
                    announcement_failed = true;
                    tracing::warn!("Ignoring: {error}");
                }
            } else if let Some(udp) = message.user_discovery_promotion {
                if let Err(error) = self
                    .handle_user_discovery_promotion(contact_id, udp, version.promotion, t)
                    .await
                {
                    promotion_failed = true;
                    tracing::warn!("Ignoring: {error}");
                }
            } else if let Some(recall) = message.user_discovery_recall {
                if let Err(error) = Self::handle_user_discovery_recall(contact_id, recall, t).await
                {
                    promotion_failed = true;
                    tracing::warn!("Ignoring: {error}");
                }
            }
            received.announcement = if announcement_failed {
                initial.announcement
            } else {
                received.announcement.max(version.announcement)
            };
            received.promotion = if promotion_failed {
                initial.promotion
            } else {
                received.promotion.max(version.promotion)
            };
        }
        if announcement_failed {
            received.announcement = initial.announcement;
        }
        if promotion_failed {
            received.promotion = initial.promotion;
        }
        let version = received.encode_to_vec();
        sqlx::query!(
            "UPDATE contacts SET user_discovery_version = ? WHERE user_id = ?",
            version,
            contact_id,
        )
        .execute(&mut **t)
        .await?;

        Ok(())
    }

    pub async fn update_verification_state_for_user(
        &self, contact_id: UserID, public_key_verified_timestamp: Option<i64>,
        t: &mut sqlx::Transaction<'_, sqlx::Sqlite>,
    ) -> Result<()> {
        // Callers cannot promote inherited evidence into a personal claim.
        let _ = public_key_verified_timestamp;

        let public_key_verified_timestamp =
            crate::database::app::key_verifications::queries::direct_verified_at(t, contact_id)
                .await?;

        // A blanked row is a superseded or revoked promotion. Re-issuing it
        // would put a revoked contact back into circulation.
        let current_promotion = sqlx::query_scalar!(
            r#"SELECT promotion FROM user_discovery_own_promotions
               WHERE contact_id = ? AND promotion != X''
               ORDER BY version_id DESC LIMIT 1"#,
            contact_id,
        )
        .fetch_optional(&mut **t)
        .await
        .map_err(|error| TwonlyError::UserDiscoveryStore(error.to_string()))?;

        let Some(current_promotion) = current_promotion else {
            // User does not participate, or was revoked.
            return Ok(());
        };

        let old_message = UserDiscoveryMessage::decode(current_promotion.as_slice())?;

        let Some(old_promotion) = old_message.user_discovery_promotion else {
            tracing::warn!("A contact should only have a promotion message...");

            return Ok(());
        };

        if !is_supported_threshold(old_promotion.threshold) {
            self.retire_unsupported_promotions(t).await?;
            return Ok(());
        }

        Self::issue_promotion(
            contact_id,
            UserDiscoveryPromotion {
                promotion_id: rand::random(),
                public_id: old_promotion.public_id,
                threshold: old_promotion.threshold,
                announcement_share: old_promotion.announcement_share,
                public_key_verified_timestamp,
            },
            t,
        )
        .await
    }

    /// Makes `promotion` the contact's current promotion at a new version,
    /// superseding its earlier ones. A pending recall of the same
    /// announcement is dropped: every receiver that has not seen the recall
    /// is behind this version too, so it gets the promotion instead.
    async fn issue_promotion(
        contact_id: UserID, promotion: UserDiscoveryPromotion,
        connection: &mut sqlx::SqliteConnection,
    ) -> Result<()> {
        let mut config = Self::advance_promotion_version(connection).await?;
        let public_id = promotion.public_id;

        let message = UserDiscoveryMessage {
            version: Some(UserDiscoveryVersion {
                announcement: config.announcement_version,
                promotion: config.promotion_version,
            }),
            user_discovery_promotion: Some(promotion),
            ..Default::default()
        }
        .encode_to_vec();

        sqlx::query!(
            "UPDATE user_discovery_own_promotions SET promotion = X'' WHERE contact_id = ?",
            contact_id,
        )
        .execute(&mut *connection)
        .await
        .map_err(|error| TwonlyError::UserDiscoveryStore(error.to_string()))?;

        sqlx::query!(
            "INSERT INTO user_discovery_own_promotions(version_id, contact_id, promotion) VALUES \
             (?, ?, ?)",
            config.promotion_version,
            contact_id,
            message,
        )
        .execute(&mut *connection)
        .await
        .map_err(|error| TwonlyError::UserDiscoveryStore(error.to_string()))?;

        let before = config.recalls.len();
        config
            .recalls
            .retain(|recall| recall.public_id != public_id);
        if config.recalls.len() != before {
            Self::write_config(&config, connection).await?;
        }

        Ok(())
    }

    /// Withdraws every live promotion of `contact_id` from the receivers that
    /// got it. Call it whenever the contact stops being shared: excluded,
    /// blocked, deleted, unapproved. Returns whether anything was revoked.
    ///
    /// The contact's received version is forgotten too, so if they are
    /// shared again their announcement is requested anew and re-promoted.
    pub(crate) async fn revoke_promotions_of(
        contact_id: UserID, connection: &mut sqlx::SqliteConnection,
    ) -> Result<bool> {
        let live: Vec<Vec<u8>> = sqlx::query_scalar(
            "SELECT promotion FROM user_discovery_own_promotions WHERE contact_id = ? AND \
             promotion != X''",
        )
        .bind(contact_id)
        .fetch_all(&mut *connection)
        .await?;

        sqlx::query("UPDATE contacts SET user_discovery_version = NULL WHERE user_id = ?")
            .bind(contact_id)
            .execute(&mut *connection)
            .await?;

        if live.is_empty() {
            return Ok(false);
        }

        sqlx::query(
            "UPDATE user_discovery_own_promotions SET promotion = X'' WHERE contact_id = ?",
        )
        .bind(contact_id)
        .execute(&mut *connection)
        .await?;

        let mut public_ids: Vec<i64> = live
            .iter()
            .filter_map(|bytes| UserDiscoveryMessage::decode(bytes.as_slice()).ok())
            .filter_map(|message| message.user_discovery_promotion)
            .map(|promotion| promotion.public_id)
            .collect();
        public_ids.sort_unstable();
        public_ids.dedup();

        // Without a configuration nothing was ever served, so there is no
        // receiver to tell.
        if public_ids.is_empty() || Self::read_config(connection).await?.is_none() {
            return Ok(true);
        }

        let promoted_since: i64 = sqlx::query_scalar(
            "SELECT COALESCE(MIN(version_id), 0) FROM user_discovery_own_promotions WHERE \
             contact_id = ?",
        )
        .bind(contact_id)
        .fetch_one(&mut *connection)
        .await?;
        let promoted_since = u32::try_from(promoted_since)
            .map_err(|error| TwonlyError::UserDiscoveryStore(error.to_string()))?;

        let mut config = Self::advance_promotion_version(connection).await?;
        for public_id in public_ids {
            config
                .recalls
                .retain(|recall| recall.public_id != public_id);
            config.recalls.push(OwnRecall {
                version: config.promotion_version,
                public_id,
                promoted_since,
            });
        }
        Self::write_config(&config, connection).await?;

        tracing::info!("Revoked the user discovery promotion of {contact_id}.");

        Ok(true)
    }

    /// Revokes the promotions of every contact that is no longer shared.
    /// Eligibility changes along many paths (blocking, manual approval, the
    /// send threshold, ...); checking the outcome here, before each send,
    /// covers them all instead of each path having to remember.
    async fn revoke_unshared_promotions(
        config: &crate::user_config::UserConfig, connection: &mut sqlx::SqliteConnection,
    ) -> Result<()> {
        // Mirrors `Contact::is_user_discovery_allowed`.
        let unshared: Vec<i64> = sqlx::query_scalar(
            r#"SELECT DISTINCT p.contact_id
               FROM user_discovery_own_promotions p
               JOIN contacts c ON c.user_id = p.contact_id
               WHERE p.promotion != X''
                 AND NOT (c.accepted != 0
                          AND c.blocked = 0
                          AND c.media_send_counter >= ?
                          AND c.user_discovery_excluded = 0
                          AND (? = 0 OR COALESCE(c.user_discovery_manual_approved, 0) != 0))"#,
        )
        .bind(config.required_send_images)
        .bind(config.user_discovery_requires_manual_approval)
        .fetch_all(&mut *connection)
        .await?;

        for contact_id in unshared {
            Self::revoke_promotions_of(contact_id, connection).await?;
        }

        Ok(())
    }

    async fn setup_announcements(
        &self, config: &UserDiscoveryConfig, signed_data: SignedData, signature: Vec<u8>,
        t: &mut sqlx::Transaction<'_, sqlx::Sqlite>,
    ) -> Result<Vec<Vec<u8>>> {
        tracing::debug!(
            "Initializing user discovery with {} total shares and with a threshold of {}",
            config.total_number_of_shares,
            config.threshold
        );

        let encrypted_announcement = AnnouncementShareDecrypted {
            signed_data: Some(signed_data),
            signature,
        }
        .encode_to_vec();

        let sharks = Sharks(config.threshold);

        let dealer = sharks.dealer(&encrypted_announcement);

        let mut shares: Vec<Vec<u8>> = dealer
            .take(config.total_number_of_shares as usize)
            .map(|x| Vec::from(&x))
            .collect();

        if shares.len() != config.total_number_of_shares as usize
            || shares.is_empty()
            || shares.len() <= (config.threshold as usize * 2)
        {
            return Err(TwonlyError::ShamirsSecret(
                "Invalid length of shares where generated".to_string(),
            ));
        }

        tracing::debug!(
            "Generated {} shares each with a size of: {}",
            shares.len(),
            shares[0].len()
        );

        let mut verification_shares = vec![];

        let split_index = shares.len() - (config.threshold - 1) as usize;

        verification_shares.extend(shares.drain(split_index..));

        // `WHERE 1` is load-bearing: without a WHERE clause SQLite takes the
        // truncate optimization, which drops every row without ever invoking
        // the update hook the change stream is built on, so the UI would never
        // learn the shares were replaced.
        sqlx::query!("DELETE FROM user_discovery_shares WHERE 1")
            .execute(&mut **t)
            .await
            .map_err(|error| TwonlyError::UserDiscoveryStore(error.to_string()))?;

        for share in shares {
            sqlx::query!(
                "INSERT INTO user_discovery_shares (share) VALUES (?)",
                share
            )
            .execute(&mut **t)
            .await
            .map_err(|error| TwonlyError::UserDiscoveryStore(error.to_string()))?;
        }

        Ok(verification_shares)
    }

    #[cfg(test)]
    async fn get_config_snapshot(&self) -> Result<UserDiscoveryConfig> {
        let database = self.app_db.read().await.clone();
        Self::read_config(&mut *database.pool.acquire().await?)
            .await?
            .ok_or(TwonlyError::UserDiscoveryNotInitialized)
    }

    async fn read_config(
        connection: &mut sqlx::SqliteConnection,
    ) -> Result<Option<UserDiscoveryConfig>> {
        let config: Option<String> =
            sqlx::query_scalar("SELECT value FROM app_metadata WHERE key = ?")
                .bind(CONFIG_KEY)
                .fetch_optional(connection)
                .await?;
        config
            .map(|json| serde_json::from_str(&json).map_err(Into::into))
            .transpose()
    }

    // Used only for the one-time upgrade. SQLite is authoritative thereafter,
    // including after a backup restore; stale JSON must never overwrite it.
    fn read_legacy_config(&self) -> Result<Option<UserDiscoveryConfig>> {
        let _store = crate::database::maintenance::settings_access(&self.database_dir)?;
        match std::fs::read_to_string(&self.config_path) {
            Ok(json) => Ok(serde_json::from_str(&json).ok()),
            Err(error) if error.kind() == std::io::ErrorKind::NotFound => Ok(None),
            Err(error) => Err(error.into()),
        }
    }

    async fn write_config(
        config: &UserDiscoveryConfig, connection: &mut sqlx::SqliteConnection,
    ) -> Result<()> {
        sqlx::query(
            "INSERT INTO app_metadata(key, value) VALUES (?, ?) ON CONFLICT(key) DO UPDATE SET \
             value = excluded.value",
        )
        .bind(CONFIG_KEY)
        .bind(serde_json::to_string(config)?)
        .execute(connection)
        .await?;
        Ok(())
    }

    async fn advance_promotion_version(
        connection: &mut sqlx::SqliteConnection,
    ) -> Result<UserDiscoveryConfig> {
        let mut config = Self::read_config(connection)
            .await?
            .ok_or(TwonlyError::UserDiscoveryNotInitialized)?;
        let last: i64 = sqlx::query_scalar(
            "SELECT COALESCE(MAX(version_id), 0) FROM user_discovery_own_promotions",
        )
        .fetch_one(&mut *connection)
        .await?;
        let last = u32::try_from(last)
            .map_err(|error| TwonlyError::UserDiscoveryStore(error.to_string()))?;
        config.promotion_version = config
            .promotion_version
            .max(last)
            .checked_add(1)
            .ok_or_else(|| TwonlyError::UserDiscoveryStore("promotion version exhausted".into()))?;
        Self::write_config(&config, connection).await?;
        Ok(config)
    }

    /// Every share must reconstruct the same signed announcement. Checking
    /// existence or length alone cannot detect mixed generations.
    ///
    /// Rows may be missing (deleting a contact deletes the share it held)
    /// or repeated (a share handed out again, see [`Self::share_for`]):
    /// neither makes a generation inconsistent, so neither forces a new one.
    async fn generation_is_consistent(
        &self, config: &UserDiscoveryConfig, user_id: UserID, public_key: &[u8],
        connection: &mut sqlx::SqliteConnection,
    ) -> Result<bool> {
        if !is_supported_threshold(u32::from(config.threshold))
            || config.user_id != user_id
            || config.verification_shares.len() + 1 != usize::from(config.threshold)
        {
            return Ok(false);
        }
        let shares: std::collections::BTreeSet<Vec<u8>> =
            sqlx::query_scalar("SELECT share FROM user_discovery_shares")
                .fetch_all(connection)
                .await?
                .into_iter()
                .collect();
        if shares.is_empty()
            || shares.len() + config.verification_shares.len()
                > usize::from(config.total_number_of_shares)
        {
            return Ok(false);
        }

        let fingerprint = {
            use std::hash::{Hash, Hasher};
            let mut hasher = std::collections::hash_map::DefaultHasher::new();
            (
                config.threshold,
                config.total_number_of_shares,
                config.public_id,
                &config.verification_shares,
                user_id,
                public_key,
                &shares,
            )
                .hash(&mut hasher);
            hasher.finish()
        };
        if *self
            .checked_generation
            .lock()
            .map_err(|_| TwonlyError::Generic("discovery check cache was poisoned".into()))?
            == Some(fingerprint)
        {
            return Ok(true);
        }

        let mut coordinates = HashSet::new();
        for bytes in config.verification_shares.iter().chain(&shares) {
            if bytes.len() < 2 || !coordinates.insert(bytes[0]) {
                return Ok(false);
            }
        }
        let mut points: Vec<&[u8]> = config
            .verification_shares
            .iter()
            .map(Vec::as_slice)
            .collect();
        let mut expected = None;
        for share in &shares {
            points.push(share);
            let recovered = interpolate(config.threshold, &points);
            points.pop();
            let Some(secret) = recovered else {
                return Ok(false);
            };
            if let Some(expected) = &expected {
                if expected != &secret {
                    return Ok(false);
                }
            } else {
                let matches = signed_announcement(&secret, &|data| {
                    data.public_id == config.public_id
                        && data.user_id == user_id
                        && data.public_key == public_key
                });
                if matches.is_none() {
                    return Ok(false);
                }
                expected = Some(secret);
            }
        }

        *self
            .checked_generation
            .lock()
            .map_err(|_| TwonlyError::Generic("discovery check cache was poisoned".into()))? =
            Some(fingerprint);

        Ok(true)
    }

    /// Remove legacy relays too: upgrading our own threshold does not rewrite
    /// cached announcements made by other people.
    async fn retire_unsupported_promotions(
        &self, connection: &mut sqlx::SqliteConnection,
    ) -> Result<()> {
        let cached: Vec<(i64, i64, Vec<u8>)> = sqlx::query_as(
            "SELECT version_id, contact_id, promotion FROM user_discovery_own_promotions WHERE \
             promotion != X''",
        )
        .fetch_all(&mut *connection)
        .await?;
        let mut changed = false;
        for (version, contact, bytes) in cached {
            let supported = UserDiscoveryMessage::decode(bytes.as_slice())
                .ok()
                .and_then(|message| message.user_discovery_promotion)
                .is_some_and(|promotion| is_supported_threshold(promotion.threshold));
            if supported {
                continue;
            }
            sqlx::query(
                "UPDATE user_discovery_own_promotions SET promotion = X'' WHERE version_id = ?",
            )
            .bind(version)
            .execute(&mut *connection)
            .await?;
            // Ask the author again on the next exchange, even when we already
            // recorded the version containing the obsolete announcement.
            sqlx::query("UPDATE contacts SET user_discovery_version = NULL WHERE user_id = ?")
                .bind(contact)
                .execute(&mut *connection)
                .await?;
            changed = true;
        }
        sqlx::query(
            "DELETE FROM user_discovery_other_promotions WHERE threshold < ? OR threshold > ?",
        )
        .bind(MIN_USER_DISCOVERY_THRESHOLD)
        .bind(u8::MAX)
        .execute(&mut *connection)
        .await?;
        if changed {
            Self::advance_promotion_version(connection).await?;
        }
        Ok(())
    }

    async fn handle_user_discovery_announcement(
        &self, contact_id: UserID, public_key_verified_timestamp: Option<i64>,
        uda: UserDiscoveryAnnouncement, t: &mut sqlx::Transaction<'_, sqlx::Sqlite>,
    ) -> Result<()> {
        tracing::info!("Got a user discovery announcement from {contact_id}.");

        if !is_supported_threshold(uda.threshold) {
            tracing::warn!(
                "Ignoring user-discovery announcement with unsupported threshold {} (expected \
                 {}..={}).",
                uda.threshold,
                MIN_USER_DISCOVERY_THRESHOLD,
                u8::MAX
            );

            return Ok(());
        }

        if uda.threshold as usize != uda.verification_shares.len() + 1 {
            tracing::warn!(
                "UDA contains to few shares to verify: {} != {} + 1.",
                uda.threshold,
                uda.verification_shares.len(),
            );

            return Err(TwonlyError::MaliciousAnnouncementData(
                "incorrect verification share count".into(),
            ));
        }

        if uda.verification_shares.contains(&uda.announcement_share) {
            return Err(TwonlyError::MaliciousAnnouncementData(
                "announcement share repeats a verification share".into(),
            ));
        }

        let mut shares = uda.verification_shares.clone();
        shares.push(uda.announcement_share.clone());

        let known = KnownShares::new(uda.threshold as u8, shares, uda.verification_shares.clone())
            .ok_or_else(|| {
                TwonlyError::ShamirsSecret("announcement shares do not interpolate".into())
            })?;

        let asd = AnnouncementShareDecrypted::decode(known.secret.as_slice())?;

        let Some(signed_data) = asd.signed_data else {
            return Err(TwonlyError::MaliciousAnnouncementData(
                "missing signed data".into(),
            ));
        };

        if uda.public_id != signed_data.public_id {
            return Err(TwonlyError::MaliciousAnnouncementData(
                "announcement public ID does not match its signed data".into(),
            ));
        }

        if contact_id != signed_data.user_id {
            return Err(TwonlyError::MaliciousAnnouncementData(format!(
                "contact_id ({contact_id}) != signed_data.user_id ({})",
                signed_data.user_id
            )));
        }

        if !self
            .verify_stored_pubkey(contact_id, &signed_data.public_key)
            .await?
        {
            return Err(TwonlyError::MaliciousAnnouncementData(
                "public key does not match with stored one".to_string(),
            ));
        }

        if !signature_valid(
            &signed_data.encode_to_vec(),
            &signed_data.public_key,
            &asd.signature,
        ) {
            return Err(TwonlyError::MaliciousAnnouncementData(
                "signature invalid".to_string(),
            ));
        }

        // Only add this user to the promotions if the users enabled this feature
        if uda.share_promotion {
            Self::issue_promotion(
                contact_id,
                UserDiscoveryPromotion {
                    promotion_id: rand::random(),
                    public_id: signed_data.public_id,
                    threshold: uda.threshold,
                    announcement_share: uda.announcement_share,
                    public_key_verified_timestamp,
                },
                t,
            )
            .await?;
        } else {
            // They stopped asking to be promoted: take back what we
            // passed on for an earlier announcement.
            Self::revoke_promotions_of(contact_id, t).await?;
        }

        let announced_user = AnnouncedUser {
            user_id: signed_data.user_id,
            public_key: signed_data.public_key,
            public_id: uda.public_id,
        };

        // User is known, so add him to thr users relations
        self.push_new_user_relation(
            contact_id,
            announced_user.clone(),
            public_key_verified_timestamp,
            0,
            t,
        )
        .await?;

        Self::store_known_shares(announced_user.user_id, &known, t).await?;

        // Promotions of this announcement that arrived before we could read
        // it: each promoter knows the user only if its share fits.
        self.settle_promotions(&announced_user, &known, t).await?;

        Ok(())
    }

    /// Relates every held promotion of `announced`'s announcement whose share
    /// fits `known`, and discards the others. Returns whether any fits.
    async fn settle_promotions(
        &self, announced: &AnnouncedUser, known: &KnownShares,
        t: &mut sqlx::Transaction<'_, sqlx::Sqlite>,
    ) -> Result<bool> {
        let mut related = false;

        for promotion in self
            .get_other_promotions_by_public_id(announced.public_id, t)
            .await?
        {
            // The announced user does not vouch for themselves.
            if promotion.from_contact_id == announced.user_id {
                continue;
            }

            if !known.admits(&promotion.announcement_share) {
                tracing::warn!(
                    "Discarding a promotion from {} whose share does not belong to the \
                     announcement.",
                    promotion.from_contact_id
                );
                Self::discard_other_promotion(promotion.from_contact_id, announced.public_id, t)
                    .await?;
                continue;
            }

            self.push_new_user_relation(
                promotion.from_contact_id,
                announced.clone(),
                promotion.public_key_verified_timestamp,
                promotion.promotion_version,
                t,
            )
            .await?;

            related = true;
        }

        Ok(related)
    }

    async fn handle_user_discovery_promotion(
        &self, from_contact_id: UserID, udp: UserDiscoveryPromotion, promotion_version: u32,
        t: &mut sqlx::Transaction<'_, sqlx::Sqlite>,
    ) -> Result<()> {
        tracing::debug!("Received a new UDP with public_id = {}.", &udp.public_id);

        if !is_supported_threshold(udp.threshold) {
            tracing::warn!(
                "Ignoring user-discovery promotion with unsupported threshold {} (expected \
                 {}..={}).",
                udp.threshold,
                MIN_USER_DISCOVERY_THRESHOLD,
                u8::MAX
            );

            return Ok(());
        }

        if udp.announcement_share.len() < 2 {
            tracing::info!("Got empty announcement share. Ignoring it..");

            return Ok(());
        }

        let own = Self::read_config(t)
            .await?
            .map(|config| (config.user_id, config.public_id));

        // Our own announcement, passed around by our friends: nothing to learn.
        if own.is_some_and(|(_, own_public_id)| own_public_id == udp.public_id) {
            return Ok(());
        }

        let threshold = udp.threshold as u8;
        let public_id = udp.public_id;
        let promotion = OtherPromotion {
            from_contact_id,
            promotion_id: udp.promotion_id,
            threshold,
            public_id,
            announcement_share: udp.announcement_share,
            public_key_verified_timestamp: udp.public_key_verified_timestamp,
            promotion_version: i64::from(promotion_version),
        };

        if let Some(announced) = self.get_announced_user_by_public_id(public_id, t).await? {
            if announced.user_id == from_contact_id {
                return Ok(());
            }

            let Some(known) = Self::known_shares(announced.user_id, t).await? else {
                // Learned before shares were kept. Hold the promotion: it
                // is settled with all others held once the announcement can
                // be rebuilt, here from what was promoted, or from their own
                // announcement, asked for anew when they are a contact.
                self.store_other_promotion(promotion.clone(), t).await?;

                if let Some(known) = Self::rebuild_known(&announced, threshold, t).await? {
                    Self::store_known_shares(announced.user_id, &known, t).await?;
                    self.settle_promotions(&announced, &known, t).await?;
                } else {
                    tracing::info!("Holding a promotion of a known user until it can be checked.");
                    sqlx::query!(
                        "UPDATE contacts SET user_discovery_version = NULL WHERE user_id = ? AND \
                         user_discovery_version IS NOT NULL",
                        announced.user_id,
                    )
                    .execute(&mut **t)
                    .await?;
                }

                return Ok(());
            };

            // Knowing the public id is not knowing the user: anyone who was
            // passed it could claim that. The share must belong to it.
            if !known.admits(&promotion.announcement_share) {
                tracing::warn!(
                    "Ignoring a promotion from {from_contact_id} whose share does not belong to \
                     the announcement."
                );
                return Ok(());
            }

            self.store_other_promotion(promotion.clone(), t).await?;

            self.push_new_user_relation(
                from_contact_id,
                announced,
                promotion.public_key_verified_timestamp,
                promotion.promotion_version,
                t,
            )
            .await?;

            return Ok(());
        }

        // An announcement its owner has replaced since: the promoter's word
        // about it still changes the vouch they gave for it.
        let updated = sqlx::query!(
            "UPDATE user_discovery_user_relations SET public_key_verified_timestamp = ?, \
             promotion_version = ? WHERE from_contact_id = ? AND public_id = ? AND \
             announced_user_id != from_contact_id",
            promotion.public_key_verified_timestamp,
            promotion.promotion_version,
            from_contact_id,
            public_id,
        )
        .execute(&mut **t)
        .await?
        .rows_affected();

        self.store_other_promotion(promotion, t).await?;

        if updated != 0 {
            return Ok(());
        }

        let promotions = self.get_other_promotions_by_public_id(public_id, t).await?;

        let distinct: HashSet<&[u8]> = promotions
            .iter()
            .map(|promotion| promotion.announcement_share.as_slice())
            .collect();

        if distinct.len() < usize::from(threshold) {
            tracing::debug!(
                "Not enough unique shares ({} < {threshold}) to decrypt announcement. Waiting \
                 for next share.",
                distinct.len(),
            );

            return Ok(());
        }

        let candidates: Vec<Vec<u8>> = promotions
            .iter()
            .map(|promotion| promotion.announcement_share.clone())
            .collect();

        // One bad share must not block everyone else's: look for a set of
        // shares that rebuilds a validly signed announcement.
        let Some((signed_data, known)) =
            KnownShares::rebuild(threshold, &candidates, &|data| data.public_id == public_id)
        else {
            tracing::debug!("No set of the promoted shares rebuilds the announcement yet.");

            return Ok(());
        };

        if own.is_some_and(|(own_user_id, _)| own_user_id == signed_data.user_id) {
            return Ok(());
        }

        let announced_user = AnnouncedUser {
            user_id: signed_data.user_id,
            public_key: signed_data.public_key,
            public_id,
        };

        let related = self.settle_promotions(&announced_user, &known, t).await?;

        if related {
            Self::store_known_shares(announced_user.user_id, &known, t).await?;
        }

        Ok(())
    }

    async fn known_shares(
        announced_user_id: UserID, t: &mut sqlx::Transaction<'_, sqlx::Sqlite>,
    ) -> Result<Option<KnownShares>> {
        let stored: Option<Option<Vec<u8>>> = sqlx::query_scalar!(
            "SELECT verified_shares FROM user_discovery_announced_users WHERE announced_user_id \
             = ?",
            announced_user_id,
        )
        .fetch_optional(&mut **t)
        .await?;

        Ok(stored
            .flatten()
            .and_then(|bytes| KnownShares::decode(&bytes)))
    }

    async fn store_known_shares(
        announced_user_id: UserID, known: &KnownShares, t: &mut sqlx::Transaction<'_, sqlx::Sqlite>,
    ) -> Result<()> {
        let encoded = known.encode();

        sqlx::query!(
            "UPDATE user_discovery_announced_users SET verified_shares = ? WHERE \
             announced_user_id = ?",
            encoded,
            announced_user_id,
        )
        .execute(&mut **t)
        .await?;

        Ok(())
    }

    /// For users learned before shares were kept: rebuilds their announcement
    /// from the promoted shares held for it. `None` if they do not suffice.
    async fn rebuild_known(
        announced: &AnnouncedUser, threshold: u8, t: &mut sqlx::Transaction<'_, sqlx::Sqlite>,
    ) -> Result<Option<KnownShares>> {
        let candidates: Vec<Vec<u8>> = sqlx::query_scalar!(
            "SELECT announcement_share FROM user_discovery_other_promotions WHERE public_id = ? \
             AND from_contact_id != ?",
            announced.public_id,
            announced.user_id,
        )
        .fetch_all(&mut **t)
        .await?;

        Ok(KnownShares::rebuild(threshold, &candidates, &|data| {
            data.public_id == announced.public_id
                && data.user_id == announced.user_id
                && data.public_key == announced.public_key
        })
        .map(|(_, known)| known))
    }

    async fn discard_other_promotion(
        from_contact_id: UserID, public_id: i64, t: &mut sqlx::Transaction<'_, sqlx::Sqlite>,
    ) -> Result<()> {
        sqlx::query!(
            "DELETE FROM user_discovery_other_promotions WHERE from_contact_id = ? AND public_id \
             = ?",
            from_contact_id,
            public_id,
        )
        .execute(&mut **t)
        .await?;

        Ok(())
    }

    /// A contact withdrew its promotion of an announcement. Everything we
    /// hold because of that promotion goes: its share, and the relation
    /// saying the contact knows the announced user. A recall only touches
    /// what its sender contributed, so nobody can retract another's word.
    async fn handle_user_discovery_recall(
        from_contact_id: UserID, recall: UserDiscoveryRecall,
        t: &mut sqlx::Transaction<'_, sqlx::Sqlite>,
    ) -> Result<()> {
        tracing::debug!(
            "Received a recall for public_id = {} from {from_contact_id}.",
            recall.public_id
        );

        Self::discard_other_promotion(from_contact_id, recall.public_id, t).await?;

        let current: Option<i64> = sqlx::query_scalar!(
            "SELECT announced_user_id FROM user_discovery_announced_users WHERE public_id = ?",
            recall.public_id,
        )
        .fetch_optional(&mut **t)
        .await?;

        // Matched by the announcement the vouch was given for: its owner may
        // have replaced it since. Vouches from before that was recorded fall
        // back to the announcement held now. The contact's own announcement
        // is not a promotion and cannot be recalled as one.
        let mut announced: Vec<i64> = sqlx::query_scalar!(
            r#"DELETE FROM user_discovery_user_relations
               WHERE from_contact_id = ? AND announced_user_id != from_contact_id
                 AND (public_id = ? OR (public_id IS NULL AND announced_user_id = ?))
               RETURNING announced_user_id AS "announced_user_id!""#,
            from_contact_id,
            recall.public_id,
            current,
        )
        .fetch_all(&mut **t)
        .await?;
        announced.extend(current.filter(|id| *id != from_contact_id));

        // Nobody vouches for the user any more: forget them. Fewer than the
        // threshold already hides them from suggestions.
        for announced in announced {
            sqlx::query!(
                r#"DELETE FROM user_discovery_announced_users
                   WHERE announced_user_id = ?
                     AND NOT EXISTS (SELECT 1 FROM user_discovery_user_relations
                                     WHERE announced_user_id = ?)"#,
                announced,
                announced,
            )
            .execute(&mut **t)
            .await?;
        }

        Ok(())
    }

    async fn store_other_promotion(
        &self, promotion: OtherPromotion, t: &mut sqlx::Transaction<'_, sqlx::Sqlite>,
    ) -> Result<()> {
        sqlx::query!(
            r#"
            INSERT INTO user_discovery_other_promotions (
                from_contact_id, promotion_id, public_id, threshold,
                announcement_share, public_key_verified_timestamp, promotion_version
            ) VALUES (?, ?, ?, ?, ?, ?, ?)
            ON CONFLICT(from_contact_id, public_id) DO UPDATE SET
                promotion_id = excluded.promotion_id,
                threshold = excluded.threshold,
                announcement_share = excluded.announcement_share,
                public_key_verified_timestamp = excluded.public_key_verified_timestamp,
                promotion_version = excluded.promotion_version
            "#,
            promotion.from_contact_id,
            promotion.promotion_id,
            promotion.public_id,
            promotion.threshold,
            promotion.announcement_share,
            promotion.public_key_verified_timestamp,
            promotion.promotion_version,
        )
        .execute(&mut **t)
        .await
        .map_err(|error| TwonlyError::UserDiscoveryStore(error.to_string()))?;

        Ok(())
    }

    async fn get_announced_user_by_public_id(
        &self, public_id: i64, t: &mut sqlx::Transaction<'_, sqlx::Sqlite>,
    ) -> Result<Option<AnnouncedUser>> {
        let row = sqlx::query!(
            r#"
            SELECT announced_user_id, announced_public_key, public_id
            FROM user_discovery_announced_users
            WHERE public_id = ?
            "#,
            public_id,
        )
        .fetch_optional(&mut **t)
        .await
        .map_err(|error| TwonlyError::UserDiscoveryStore(error.to_string()))?;

        Ok(row.map(|row| AnnouncedUser {
            user_id: row.announced_user_id,
            public_key: row.announced_public_key,
            public_id: row.public_id,
        }))
    }

    async fn get_other_promotions_by_public_id(
        &self, public_id: i64, t: &mut sqlx::Transaction<'_, sqlx::Sqlite>,
    ) -> Result<Vec<OtherPromotion>> {
        let rows = sqlx::query!(
            r#"
            SELECT promotion_id, public_id, from_contact_id, threshold,
                   announcement_share, public_key_verified_timestamp, promotion_version
            FROM user_discovery_other_promotions
            WHERE public_id = ?
            "#,
            public_id,
        )
        .fetch_all(&mut **t)
        .await
        .map_err(|error| TwonlyError::UserDiscoveryStore(error.to_string()))?;

        rows.into_iter()
            .map(|row| {
                Ok(OtherPromotion {
                    promotion_id: u32::try_from(row.promotion_id)
                        .map_err(|error| TwonlyError::UserDiscoveryStore(error.to_string()))?,
                    public_id: row.public_id,
                    from_contact_id: row.from_contact_id,
                    threshold: u8::try_from(row.threshold)
                        .map_err(|error| TwonlyError::UserDiscoveryStore(error.to_string()))?,
                    announcement_share: row.announcement_share,
                    public_key_verified_timestamp: row.public_key_verified_timestamp,
                    promotion_version: row.promotion_version,
                })
            })
            .collect()
    }

    async fn push_new_user_relation(
        &self, from_contact_id: UserID, announced_user: AnnouncedUser,
        public_key_verified_timestamp: Option<i64>, promotion_version: i64,
        t: &mut sqlx::Transaction<'_, sqlx::Sqlite>,
    ) -> Result<()> {
        // An announcement can become readable long after its promotion came
        // in. What the contact has said about the user since, under another
        // announcement, stands: they may have withdrawn the vouch.
        let superseded = sqlx::query_scalar!(
            r#"SELECT EXISTS(
                   SELECT 1 FROM user_discovery_user_relations
                   WHERE announced_user_id = ? AND from_contact_id = ?
                     AND announced_user_id != from_contact_id
                     AND public_id != ? AND promotion_version > ?
               ) AS "superseded!: bool""#,
            announced_user.user_id,
            from_contact_id,
            announced_user.public_id,
            promotion_version,
        )
        .fetch_one(&mut **t)
        .await?;

        if superseded {
            return Self::discard_other_promotion(from_contact_id, announced_user.public_id, t)
                .await;
        }

        sqlx::query!(
            r#"
            INSERT INTO user_discovery_announced_users (
                announced_user_id, announced_public_key, public_id
            ) VALUES (?, ?, ?)
            ON CONFLICT DO UPDATE SET
                announced_user_id = excluded.announced_user_id,
                announced_public_key = excluded.announced_public_key,
                public_id = excluded.public_id
            "#,
            announced_user.user_id,
            announced_user.public_key,
            announced_user.public_id,
        )
        .execute(&mut **t)
        .await
        .map_err(|error| TwonlyError::UserDiscoveryStore(error.to_string()))?;

        self.refresh_session_identity(announced_user.user_id, t)
            .await?;

        // Their promotion of an earlier announcement is superseded. Kept, it
        // could bring back a vouch they have withdrawn since.
        sqlx::query!(
            "DELETE FROM user_discovery_other_promotions WHERE from_contact_id = ? AND public_id \
             IN (SELECT public_id FROM user_discovery_user_relations WHERE announced_user_id = ? \
             AND from_contact_id = ? AND public_id != ?)",
            from_contact_id,
            announced_user.user_id,
            from_contact_id,
            announced_user.public_id,
        )
        .execute(&mut **t)
        .await?;

        // The vouch is for this key only. `announced_public_key` may be
        // replaced later, and must not take the vouch with it.
        sqlx::query!(
            r#"
            INSERT INTO user_discovery_user_relations (
                announced_user_id, from_contact_id, public_key_verified_timestamp,
                public_id, public_key, promotion_version
            ) VALUES (?, ?, ?, ?, ?, ?)
            ON CONFLICT(announced_user_id, from_contact_id) DO UPDATE SET
                public_key_verified_timestamp = excluded.public_key_verified_timestamp,
                public_id = excluded.public_id,
                public_key = excluded.public_key,
                promotion_version = excluded.promotion_version
            "#,
            announced_user.user_id,
            from_contact_id,
            public_key_verified_timestamp,
            announced_user.public_id,
            announced_user.public_key,
            promotion_version,
        )
        .execute(&mut **t)
        .await
        .map_err(|error| TwonlyError::UserDiscoveryStore(error.to_string()))?;

        Ok(())
    }
}

impl Default for UserDiscoveryConfig {
    fn default() -> Self {
        Self {
            threshold: MIN_USER_DISCOVERY_THRESHOLD,
            total_number_of_shares: 255,
            announcement_version: 0,
            promotion_version: 0,
            verification_shares: vec![],
            public_id: 0,
            share_promotion: true,
            user_id: 0,
            recalls: vec![],
            retired: false,
        }
    }
}

#[cfg(test)]
mod tests {

    use super::*;

    async fn initialized_discovery() -> Result<(tempfile::TempDir, Arc<Context>)> {
        let directory = tempfile::tempdir()?;
        let ctx =
            Context::init_for_testing(directory.path().join("db"), directory.path().join("data"))
                .await?;
        crate::api::ApiRuntime::close(&ctx).await?;
        crate::user_config::UserConfig::save_json(
            &ctx,
            r#"{"userId":42,"username":"me","displayName":"Me","isUserDiscoveryEnabled":true}"#,
        )?;
        let identity = IdentityKeyPair::generate(&mut rand::rngs::StdRng::from_os_rng());
        ctx.inject_test_signal_identity(identity.serialize().to_vec(), 1)
            .await?;
        ctx.inject_test_user_id(42).await?;
        Ok((directory, ctx))
    }

    #[tokio::test]
    async fn outgoing_discovery_version_uses_the_envelope_transaction() -> Result<()> {
        let (_directory, ctx) = initialized_discovery().await?;
        let database = ctx.app_db.read().await.clone();
        sqlx::query(
            "INSERT INTO contacts(user_id, username, accepted, media_send_counter) VALUES (7, \
             'peer', 1, 4)",
        )
        .execute(&database.pool)
        .await?;
        let mut tx = database.pool.begin().await?;
        let mut content = crate::api::proto::client::EncryptedContent::default();
        tokio::time::timeout(
            std::time::Duration::from_secs(2),
            crate::api::messages::outgoing::decorate_content(&ctx, &mut tx, 7, &mut content, true),
        )
        .await
        .expect("must not acquire the pool while holding its writer")?;
        let version = UserDiscoveryVersion::decode(
            content.sender_user_discovery_version.unwrap().as_slice(),
        )?;
        assert_eq!(version.announcement, 1);
        tx.rollback().await?;
        Ok(())
    }

    #[tokio::test]
    async fn backup_restore_preserves_the_authoritative_discovery_generation() -> Result<()> {
        let (_directory, ctx) = initialized_discovery().await?;
        let original = ctx.user_discovery.get().await.get_config_snapshot().await?;
        let archive = crate::backup::backup_archive::BackupArchive::create_backup(&ctx).await?;
        crate::user_config::UserConfig::update(&ctx, |config| config.user_discovery_threshold = 4)?;
        ctx.user_discovery
            .get()
            .await
            .initialize_from_config(&ctx)
            .await?;
        assert_ne!(
            ctx.user_discovery
                .get()
                .await
                .get_config_snapshot()
                .await?
                .public_id,
            original.public_id
        );
        crate::backup::backup_archive::BackupArchive::restore_from_backup(&ctx, &archive).await?;
        ctx.user_discovery
            .get()
            .await
            .initialize_from_config(&ctx)
            .await?;
        let restored = ctx.user_discovery.get().await.get_config_snapshot().await?;
        assert_eq!(restored.public_id, original.public_id);
        assert_eq!(restored.threshold, original.threshold);
        assert_eq!(restored.announcement_version, original.announcement_version);
        crate::api::ApiRuntime::close(&ctx).await?;
        Ok(())
    }

    #[tokio::test]
    async fn discovery_generation_rolls_back_with_its_shares() -> Result<()> {
        let (_directory, ctx) = initialized_discovery().await?;
        let discovery = ctx.user_discovery.get().await;
        let database = ctx.app_db.read().await.clone();
        let before = discovery.get_current_version().await?;
        let original = discovery.get_config_snapshot().await?;
        let shares: Vec<Vec<u8>> =
            sqlx::query_scalar("SELECT share FROM user_discovery_shares ORDER BY share_id")
                .fetch_all(&database.pool)
                .await?;
        let public_key = IdentityKeyPair::try_from(
            ctx.key_manager
                .lock()
                .await
                .signal_identity
                .as_ref()
                .unwrap()
                .identity_key_pair_structure
                .as_slice(),
        )?
        .identity_key()
        .serialize()
        .to_vec();
        let mut tx = database.pool.begin().await?;
        discovery
            .initialize_or_update(4, 42, public_key.clone(), true, &mut tx)
            .await?;
        assert_eq!(
            UserDiscovery::read_config(&mut tx)
                .await?
                .unwrap()
                .threshold,
            4
        );
        tx.rollback().await?;
        assert_eq!(discovery.get_current_version().await?, before);
        assert_eq!(
            discovery.get_config_snapshot().await?.public_id,
            original.public_id
        );
        assert_eq!(
            sqlx::query_scalar::<_, Vec<u8>>(
                "SELECT share FROM user_discovery_shares ORDER BY share_id"
            )
            .fetch_all(&database.pool)
            .await?,
            shares
        );
        let mut tx = database.pool.begin().await?;
        assert!(
            discovery
                .generation_is_consistent(&original, 42, &public_key, &mut tx)
                .await?
        );
        tx.rollback().await?;
        Ok(())
    }

    #[tokio::test]
    async fn legacy_threshold_two_is_persisted_as_three_and_reannounced() -> Result<()> {
        let (_directory, ctx) = initialized_discovery().await?;
        let discovery = ctx.user_discovery.get().await;
        let database = ctx.app_db.read().await.clone();
        let mut legacy = discovery.get_config_snapshot().await?;
        legacy.threshold = 2;
        legacy.announcement_version = 7;
        let old_public_id = legacy.public_id;
        // Model an old installation, including inconsistent JSON/SQL shares.
        std::fs::write(&discovery.config_path, serde_json::to_vec(&legacy)?)?;
        sqlx::query("DELETE FROM app_metadata WHERE key = ?")
            .bind(CONFIG_KEY)
            .execute(&database.pool)
            .await?;
        sqlx::query("UPDATE user_discovery_shares SET share = X'0102'")
            .execute(&database.pool)
            .await?;
        let settings_path = PathBuf::from(&ctx.config.data_dir).join("keyvalue/user.json");
        let mut settings: serde_json::Value =
            serde_json::from_slice(&std::fs::read(&settings_path)?)?;
        settings["userDiscoveryThreshold"] = 2.into();
        std::fs::write(&settings_path, serde_json::to_vec(&settings)?)?;

        discovery.initialize_from_config(&ctx).await?;
        let current = discovery.get_config_snapshot().await?;
        assert_eq!(current.threshold, 3);
        assert_eq!(current.announcement_version, 8);
        assert_ne!(current.public_id, old_public_id);
        let settings: serde_json::Value = serde_json::from_slice(&std::fs::read(&settings_path)?)?;
        assert_eq!(settings["userDiscoveryThreshold"], 3);
        sqlx::query("INSERT INTO contacts(user_id, username) VALUES (7, 'peer')")
            .execute(&database.pool)
            .await?;
        let mut tx = database.pool.begin().await?;
        let messages = discovery
            .get_new_messages(
                &ctx,
                7,
                &UserDiscoveryVersion {
                    announcement: 7,
                    promotion: current.promotion_version,
                }
                .encode_to_vec(),
                &mut tx,
            )
            .await?;
        let announcement = UserDiscoveryMessage::decode(messages[0].as_slice())?
            .user_discovery_announcement
            .unwrap();
        assert_eq!(announcement.threshold, 3);
        let shares: Vec<_> = announcement
            .verification_shares
            .iter()
            .chain(std::iter::once(&announcement.announcement_share))
            .map(|bytes| Share::try_from(bytes.as_slice()).unwrap())
            .collect();
        let recovered = Sharks(3).recover(&shares).unwrap();
        let data = AnnouncementShareDecrypted::decode(recovered.as_slice())?
            .signed_data
            .unwrap();
        assert_eq!(data.public_id, current.public_id);
        assert_eq!(data.user_id, 42);
        tx.commit().await?;
        // The obsolete JSON must not undo the upgrade or cause regeneration
        // on every send/restart.
        discovery.initialize_from_config(&ctx).await?;
        assert_eq!(
            discovery.get_config_snapshot().await?.public_id,
            current.public_id
        );
        Ok(())
    }

    #[tokio::test]
    async fn mixed_generation_is_repaired_without_lowering_a_higher_threshold() -> Result<()> {
        let (_directory, ctx) = initialized_discovery().await?;
        let discovery = ctx.user_discovery.get().await;
        crate::user_config::UserConfig::update(&ctx, |config| config.user_discovery_threshold = 4)?;
        discovery.initialize_from_config(&ctx).await?;
        let original = discovery.get_config_snapshot().await?;
        let database = ctx.app_db.read().await.clone();
        // Same lengths still need checking: a generation with different
        // polynomial coefficients reconstructs different plaintext.
        let key = IdentityKeyPair::try_from(
            ctx.key_manager
                .lock()
                .await
                .signal_identity
                .as_ref()
                .unwrap()
                .identity_key_pair_structure
                .as_slice(),
        )?
        .identity_key()
        .serialize()
        .to_vec();
        let mut tx = database.pool.begin().await?;
        discovery
            .initialize_or_update(4, 42, key.clone(), true, &mut tx)
            .await?;
        let foreign: Vec<u8> =
            sqlx::query_scalar("SELECT share FROM user_discovery_shares LIMIT 1")
                .fetch_one(&mut *tx)
                .await?;
        tx.rollback().await?;
        sqlx::query(
            "UPDATE user_discovery_shares SET share = ? WHERE share_id = (SELECT MAX(share_id) \
             FROM user_discovery_shares)",
        )
        .bind(foreign)
        .execute(&database.pool)
        .await?;
        discovery.initialize_from_config(&ctx).await?;
        let current = discovery.get_config_snapshot().await?;
        assert_eq!(current.threshold, 4);
        assert!(current.announcement_version > original.announcement_version);
        assert_ne!(current.public_id, original.public_id);
        let mut tx = database.pool.begin().await?;
        assert!(
            discovery
                .generation_is_consistent(&current, 42, &key, &mut tx)
                .await?
        );
        tx.rollback().await?;
        Ok(())
    }

    #[tokio::test]
    async fn legacy_cached_promotions_are_retired_and_do_not_hide_later_updates() -> Result<()> {
        let (_directory, ctx) = initialized_discovery().await?;
        let discovery = ctx.user_discovery.get().await;
        let database = ctx.app_db.read().await.clone();
        sqlx::query(
            "INSERT INTO contacts(user_id, username, accepted, media_send_counter, \
             user_discovery_version) VALUES (7, 'old', 1, 4, X'0801'), (8, 'current', 1, 4, NULL)",
        )
        .execute(&database.pool)
        .await?;
        for (contact, threshold) in [(7, 2), (8, 3)] {
            let bytes = UserDiscoveryMessage {
                version: Some(UserDiscoveryVersion {
                    announcement: 1,
                    promotion: (contact - 6) as u32,
                }),
                user_discovery_promotion: Some(UserDiscoveryPromotion {
                    threshold,
                    public_id: contact,
                    announcement_share: vec![1, 2],
                    ..Default::default()
                }),
                ..Default::default()
            }
            .encode_to_vec();
            sqlx::query(
                "INSERT INTO user_discovery_own_promotions(contact_id, promotion) VALUES (?, ?)",
            )
            .bind(contact)
            .bind(bytes)
            .execute(&database.pool)
            .await?;
        }
        sqlx::query(
            "INSERT INTO \
             user_discovery_other_promotions(from_contact_id,promotion_id,public_id,threshold,\
             announcement_share) VALUES (7,1,70,2,X'0102')",
        )
        .execute(&database.pool)
        .await?;
        // Sending must filter legacy caches even before startup cleanup runs.
        let mut tx = database.pool.begin().await?;
        let mut config = UserDiscovery::read_config(&mut tx).await?.unwrap();
        config.promotion_version = 2;
        UserDiscovery::write_config(&config, &mut tx).await?;
        let request = UserDiscoveryVersion {
            announcement: config.announcement_version,
            promotion: 0,
        }
        .encode_to_vec();
        let messages = discovery
            .get_new_messages(&ctx, 8, &request, &mut tx)
            .await?;
        let promotions: Vec<_> = messages
            .iter()
            .filter_map(|bytes| {
                UserDiscoveryMessage::decode(bytes.as_slice())
                    .unwrap()
                    .user_discovery_promotion
            })
            .collect();
        assert_eq!(promotions.len(), 1);
        assert_eq!(promotions[0].threshold, 3);
        tx.commit().await?;
        discovery.initialize_from_config(&ctx).await?;
        assert_eq!(
            sqlx::query_scalar::<_, i64>(
                "SELECT length(promotion) FROM user_discovery_own_promotions WHERE contact_id = 7"
            )
            .fetch_one(&database.pool)
            .await?,
            0
        );
        assert!(sqlx::query_scalar::<_, Option<Vec<u8>>>(
            "SELECT user_discovery_version FROM contacts WHERE user_id = 7"
        )
        .fetch_one(&database.pool)
        .await?
        .is_none());
        assert_eq!(
            sqlx::query_scalar::<_, i64>("SELECT COUNT(*) FROM user_discovery_other_promotions")
                .fetch_one(&database.pool)
                .await?,
            0
        );
        let cleaned = discovery.get_config_snapshot().await?;
        assert!(cleaned.promotion_version > 2);
        discovery.initialize_from_config(&ctx).await?;
        assert_eq!(
            discovery.get_config_snapshot().await?.promotion_version,
            cleaned.promotion_version
        );

        let mut tx = database.pool.begin().await?;
        // A cursor bump without a promotion must still return a terminal
        // version, otherwise receivers ask for the same update forever.
        let messages = discovery
            .get_new_messages(
                &ctx,
                8,
                &UserDiscoveryVersion {
                    announcement: cleaned.announcement_version,
                    promotion: 2,
                }
                .encode_to_vec(),
                &mut tx,
            )
            .await?;
        assert_eq!(messages.len(), 1);
        assert_eq!(
            UserDiscoveryMessage::decode(messages[0].as_slice())?
                .version
                .unwrap()
                .promotion,
            cleaned.promotion_version
        );
        discovery
            .update_verification_state_for_user(8, None, &mut tx)
            .await?;
        let messages = discovery
            .get_new_messages(
                &ctx,
                8,
                &UserDiscoveryVersion {
                    announcement: cleaned.announcement_version,
                    promotion: cleaned.promotion_version,
                }
                .encode_to_vec(),
                &mut tx,
            )
            .await?;
        assert!(messages.iter().any(|bytes| {
            UserDiscoveryMessage::decode(bytes.as_slice())
                .unwrap()
                .user_discovery_promotion
                .is_some()
        }));
        tx.commit().await?;
        Ok(())
    }

    #[tokio::test]
    async fn malformed_announcement_is_retryable_even_after_a_version_marker() -> Result<()> {
        let (_directory, ctx) = initialized_discovery().await?;
        let discovery = ctx.user_discovery.get().await;
        let database = ctx.app_db.read().await.clone();
        sqlx::query("INSERT INTO contacts(user_id, username) VALUES (7, 'peer')")
            .execute(&database.pool)
            .await?;
        let version = UserDiscoveryVersion {
            announcement: 5,
            promotion: 9,
        };
        let malformed = UserDiscoveryMessage {
            version: Some(version),
            user_discovery_announcement: Some(UserDiscoveryAnnouncement {
                threshold: 3,
                announcement_share: vec![1, 2],
                verification_shares: vec![vec![2, 3, 4], vec![3, 4, 5]],
                ..Default::default()
            }),
            ..Default::default()
        }
        .encode_to_vec();
        let marker = UserDiscoveryMessage {
            version: Some(version),
            ..Default::default()
        }
        .encode_to_vec();
        let mut tx = database.pool.begin().await?;
        discovery
            .handle_new_messages(7, None, vec![malformed, marker], &mut tx)
            .await?;
        let received: Vec<u8> =
            sqlx::query_scalar("SELECT user_discovery_version FROM contacts WHERE user_id = 7")
                .fetch_one(&mut *tx)
                .await?;
        let received = UserDiscoveryVersion::decode(received.as_slice())?;
        assert_eq!(received.announcement, 0);
        assert_eq!(received.promotion, 9);
        tx.commit().await?;
        Ok(())
    }

    #[tokio::test]
    async fn discovery_verification_requires_the_current_session_key() -> Result<()> {
        use crate::database::app::key_verifications::queries as verification_queries;
        use crate::database::app::key_verifications::table::VerificationStatus;
        use crate::database::app::recovery::queries as recovery_queries;

        let directory = tempfile::tempdir()?;
        let ctx =
            Context::init_for_testing(directory.path().join("db"), directory.path().join("data"))
                .await?;
        crate::api::ApiRuntime::close(&ctx).await?;
        let discovery = ctx.user_discovery.get().await;
        let database = ctx.app_db.read().await.clone();
        let signal = ctx.rust_db.read().await.clone();
        let mut tx = database.pool.begin().await?;
        sqlx::raw_sql(
            "INSERT INTO contacts(user_id,username,accepted) VALUES (1,'bob',1),(7,'carol',1);
             INSERT INTO key_verifications(contact_id,type) VALUES (1,'manual');
             INSERT INTO groups(group_id,group_name) VALUES ('g','group');
             INSERT INTO group_members(group_id,contact_id) VALUES ('g',7);",
        )
        .execute(&mut *tx)
        .await?;
        let announced = |key| AnnouncedUser {
            user_id: 7,
            public_key: vec![key],
            public_id: 70,
        };

        discovery
            .push_new_user_relation(1, announced(1), Some(123), 1, &mut tx)
            .await?;
        assert!(verification_queries::transferred(&mut tx, 7)
            .await?
            .relations
            .is_empty());

        // A server-authorized identity can establish a session while the old
        // discovery claim remains stored. Only the inherited trust disappears.
        sqlx::query(
            "INSERT INTO signal_identities(name,identity_key,timestamp) VALUES ('7',X'02',0)",
        )
        .execute(&signal.pool)
        .await?;
        discovery.refresh_session_identity(7, &mut tx).await?;
        assert!(verification_queries::transferred(&mut tx, 7)
            .await?
            .relations
            .is_empty());
        assert_eq!(
            verification_queries::groups(&mut tx, Some("g")).await?[0].status,
            VerificationStatus::NotTrusted,
        );
        assert!(!recovery_queries::verified_ids(&mut tx).await?.contains(&7));
        assert_eq!(
            Contact::get_contact_by_id(&mut tx, 7)
                .await?
                .unwrap()
                .accepted,
            1
        );
        let timestamp: Option<i64> = sqlx::query_scalar(
            "SELECT public_key_verified_timestamp FROM user_discovery_user_relations WHERE \
             announced_user_id = 7",
        )
        .fetch_one(&mut *tx)
        .await?;
        assert_eq!(timestamp, Some(123));

        discovery
            .push_new_user_relation(1, announced(2), Some(124), 1, &mut tx)
            .await?;
        assert_eq!(
            verification_queries::transferred(&mut tx, 7)
                .await?
                .relations
                .len(),
            1
        );
        assert_eq!(
            verification_queries::groups(&mut tx, Some("g")).await?[0].status,
            VerificationStatus::PartialTrusted,
        );
        assert!(recovery_queries::verified_ids(&mut tx).await?.contains(&7));

        // A later claim for the old key cannot restore inherited verification.
        discovery
            .push_new_user_relation(1, announced(1), Some(125), 1, &mut tx)
            .await?;
        assert!(verification_queries::transferred(&mut tx, 7)
            .await?
            .relations
            .is_empty());

        // Independent personal verification still applies.
        crate::database::app::key_verifications::writes::insert(&mut tx, 7, "manual", None).await?;
        assert_eq!(
            verification_queries::groups(&mut tx, Some("g")).await?[0].status,
            VerificationStatus::Trusted,
        );
        tx.commit().await?;
        Ok(())
    }

    #[tokio::test]
    async fn initialization_refreshes_discovery_identity_snapshots() -> Result<()> {
        let directory = tempfile::tempdir()?;
        let ctx =
            Context::init_for_testing(directory.path().join("db"), directory.path().join("data"))
                .await?;
        crate::api::ApiRuntime::close(&ctx).await?;
        crate::user_config::UserConfig::save_json(
            &ctx,
            r#"{"userId":42,"username":"me","displayName":"Me","isUserDiscoveryEnabled":false}"#,
        )?;
        let database = ctx.app_db.read().await.clone();
        let signal = ctx.rust_db.read().await.clone();
        sqlx::raw_sql(
            "INSERT INTO user_discovery_announced_users
             (announced_user_id,announced_public_key,public_id,session_identity_key)
             VALUES (7,X'01',70,NULL),(8,X'02',80,X'02'),(9,X'03',90,X'03');",
        )
        .execute(&database.pool)
        .await?;
        sqlx::raw_sql(
            "INSERT INTO signal_identities(name,identity_key,timestamp)
             VALUES ('7',X'01',0),('8',X'09',0);",
        )
        .execute(&signal.pool)
        .await?;
        ctx.user_discovery
            .get()
            .await
            .initialize_from_config(&ctx)
            .await?;
        let identities: Vec<Option<Vec<u8>>> = sqlx::query_scalar(
            "SELECT session_identity_key FROM user_discovery_announced_users ORDER BY \
             announced_user_id",
        )
        .fetch_all(&database.pool)
        .await?;
        assert_eq!(identities, vec![Some(vec![1]), Some(vec![9]), None]);
        Ok(())
    }

    #[test]

    fn only_accepts_supported_discovery_thresholds() {
        assert!(!is_supported_threshold(u32::from(
            MIN_USER_DISCOVERY_THRESHOLD - 1
        )));

        assert!(is_supported_threshold(u32::from(
            MIN_USER_DISCOVERY_THRESHOLD
        )));

        assert!(is_supported_threshold(u32::from(u8::MAX)));

        assert!(!is_supported_threshold(u32::from(u8::MAX) + 1));
    }

    #[tokio::test]

    async fn inherited_claims_are_never_advertised_as_personal_verification() -> Result<()> {
        let directory = tempfile::tempdir()?;
        let ctx =
            Context::init_for_testing(directory.path().join("db"), directory.path().join("data"))
                .await?;
        crate::api::ApiRuntime::close(&ctx).await?;
        crate::user_config::UserConfig::save_json(
            &ctx,
            r#"{"userId":42,"username":"me","displayName":"Me"}"#,
        )?;
        let discovery = ctx.user_discovery.get().await;
        let database = ctx.app_db.read().await.clone();
        let mut tx = database.pool.begin().await?;
        UserDiscovery::write_config(
            &UserDiscoveryConfig {
                user_id: 42,
                announcement_version: 1,
                promotion_version: 2,
                ..Default::default()
            },
            &mut tx,
        )
        .await?;
        sqlx::raw_sql(
            "INSERT INTO contacts(user_id,username,accepted,media_send_counter)
             VALUES (1,'root',1,4),(2,'inherited',1,4);
             INSERT INTO key_verifications(contact_id,type,verified_by)
             VALUES (1,'manual',NULL),(2,'contactSharedByVerified',1);",
        )
        .execute(&mut *tx)
        .await?;

        for id in [1, 2] {
            let message = UserDiscoveryMessage {
                version: Some(UserDiscoveryVersion {
                    announcement: 1,
                    promotion: id as u32,
                }),
                user_discovery_promotion: Some(UserDiscoveryPromotion {
                    public_id: id,
                    threshold: 3,
                    public_key_verified_timestamp: Some(123),
                    ..Default::default()
                }),
                ..Default::default()
            }
            .encode_to_vec();
            sqlx::query(
                "INSERT INTO user_discovery_own_promotions(contact_id,promotion) VALUES (?,?)",
            )
            .bind(id)
            .bind(message)
            .execute(&mut *tx)
            .await?;
        }
        let version = UserDiscoveryVersion {
            announcement: 1,
            promotion: 0,
        }
        .encode_to_vec();
        let messages = discovery
            .get_new_messages(&ctx, 1, &version, &mut tx)
            .await?;
        assert_eq!(messages.len(), 2);
        for bytes in messages {
            let message = UserDiscoveryMessage::decode(bytes.as_slice())?;
            let promotion = message.user_discovery_promotion.unwrap();
            assert_eq!(
                promotion.public_key_verified_timestamp.is_some(),
                promotion.public_id == 1
            );
        }
        discovery
            .update_verification_state_for_user(2, Some(999), &mut tx)
            .await?;
        let promotion: Vec<u8> = sqlx::query_scalar(
            "SELECT promotion FROM user_discovery_own_promotions WHERE contact_id = 2 ORDER BY \
             version_id DESC LIMIT 1",
        )
        .fetch_one(&mut *tx)
        .await?;
        assert!(UserDiscoveryMessage::decode(promotion.as_slice())?
            .user_discovery_promotion
            .unwrap()
            .public_key_verified_timestamp
            .is_none());
        tx.commit().await?;

        let old_version = discovery.get_config_snapshot().await?.promotion_version;
        discovery.refresh_verification_policy(&ctx).await?;
        assert!(discovery.get_config_snapshot().await?.promotion_version > old_version);
        let old_version = discovery.get_config_snapshot().await?.promotion_version;
        discovery.refresh_verification_policy(&ctx).await?;
        assert_eq!(
            discovery.get_config_snapshot().await?.promotion_version,
            old_version
        );
        Ok(())
    }

    #[tokio::test]

    async fn promotions_of_contacts_no_longer_allowed_are_not_passed_on() -> Result<()> {
        let directory = tempfile::tempdir()?;
        let ctx =
            Context::init_for_testing(directory.path().join("db"), directory.path().join("data"))
                .await?;
        crate::api::ApiRuntime::close(&ctx).await?;
        crate::user_config::UserConfig::save_json(
            &ctx,
            r#"{"userId":42,"username":"me","displayName":"Me"}"#,
        )?;
        let discovery = ctx.user_discovery.get().await;
        let database = ctx.app_db.read().await.clone();
        let mut tx = database.pool.begin().await?;
        UserDiscovery::write_config(
            &UserDiscoveryConfig {
                user_id: 42,
                announcement_version: 1,
                promotion_version: 3,
                ..Default::default()
            },
            &mut tx,
        )
        .await?;
        sqlx::raw_sql(
            "INSERT INTO contacts(user_id,username,accepted,blocked,user_discovery_excluded,
                                  media_send_counter)
             VALUES (1,'friend',1,0,0,4),(2,'blocked',1,1,0,4),(3,'excluded',1,0,1,4);",
        )
        .execute(&mut *tx)
        .await?;

        for id in [1, 2, 3] {
            let message = UserDiscoveryMessage {
                version: Some(UserDiscoveryVersion {
                    announcement: 1,
                    promotion: id as u32,
                }),
                user_discovery_promotion: Some(UserDiscoveryPromotion {
                    public_id: id,
                    threshold: 3,
                    ..Default::default()
                }),
                ..Default::default()
            }
            .encode_to_vec();
            sqlx::query(
                "INSERT INTO user_discovery_own_promotions(contact_id,promotion) VALUES (?,?)",
            )
            .bind(id)
            .bind(message)
            .execute(&mut *tx)
            .await?;
        }

        let version = UserDiscoveryVersion {
            announcement: 1,
            promotion: 0,
        }
        .encode_to_vec();
        let promoted: Vec<Option<i64>> = discovery
            .get_new_messages(&ctx, 1, &version, &mut tx)
            .await?
            .into_iter()
            .map(|bytes| UserDiscoveryMessage::decode(bytes.as_slice()))
            .collect::<std::result::Result<Vec<_>, _>>()?
            .into_iter()
            .map(|message| message.user_discovery_promotion.map(|p| p.public_id))
            .collect();
        // The friend's promotion, then the bare version that moves the
        // receiver past the two left out.
        assert_eq!(promoted, vec![Some(1), None]);
        Ok(())
    }

    fn promotion_of(public_id: i64) -> UserDiscoveryPromotion {
        UserDiscoveryPromotion {
            promotion_id: rand::random(),
            public_id,
            threshold: 3,
            announcement_share: vec![1, 2],
            public_key_verified_timestamp: None,
        }
    }

    fn request(config: &UserDiscoveryConfig, promotion: u32) -> Vec<u8> {
        UserDiscoveryVersion {
            announcement: config.announcement_version,
            promotion,
        }
        .encode_to_vec()
    }

    /// (promoted public_ids, recalled public_ids), in the order served.
    fn served(messages: &[Vec<u8>]) -> (Vec<i64>, Vec<i64>) {
        let mut promoted = vec![];
        let mut recalled = vec![];
        for bytes in messages {
            let message = UserDiscoveryMessage::decode(bytes.as_slice()).unwrap();
            if let Some(promotion) = message.user_discovery_promotion {
                promoted.push(promotion.public_id);
            }
            if let Some(recall) = message.user_discovery_recall {
                recalled.push(recall.public_id);
            }
        }
        (promoted, recalled)
    }

    #[tokio::test]
    async fn unshared_contacts_are_recalled_from_receivers() -> Result<()> {
        let (_directory, ctx) = initialized_discovery().await?;
        let discovery = ctx.user_discovery.get().await;
        let database = ctx.app_db.read().await.clone();
        sqlx::query(
            "INSERT INTO contacts(user_id, username, accepted, media_send_counter) VALUES (7, \
             'promoted', 1, 4), (8, 'receiver', 1, 4)",
        )
        .execute(&database.pool)
        .await?;
        let mut tx = database.pool.begin().await?;
        UserDiscovery::issue_promotion(7, promotion_of(70), &mut tx).await?;
        tx.commit().await?;
        let promoted = discovery.get_config_snapshot().await?;

        let mut tx = database.pool.begin().await?;
        let messages = discovery
            .get_new_messages(&ctx, 8, &request(&promoted, 0), &mut tx)
            .await?;
        assert_eq!(served(&messages), (vec![70], vec![]));
        tx.commit().await?;

        // Blocking goes through a plain contact update, not a discovery
        // call: the check before the next send must still notice.
        sqlx::query(
            "UPDATE contacts SET blocked = 1, user_discovery_version = X'08' WHERE user_id = 7",
        )
        .execute(&database.pool)
        .await?;
        discovery.initialize_from_config(&ctx).await?;
        let revoked = discovery.get_config_snapshot().await?;
        assert!(revoked.promotion_version > promoted.promotion_version);
        assert_eq!(
            revoked.recalls,
            vec![OwnRecall {
                version: revoked.promotion_version,
                public_id: 70,
                promoted_since: promoted.promotion_version,
            }]
        );
        // Their announcement is asked for again once they are shared again.
        assert!(sqlx::query_scalar::<_, Option<Vec<u8>>>(
            "SELECT user_discovery_version FROM contacts WHERE user_id = 7"
        )
        .fetch_one(&database.pool)
        .await?
        .is_none());

        // Checking again changes nothing.
        discovery.initialize_from_config(&ctx).await?;
        assert_eq!(discovery.get_config_snapshot().await?, revoked);

        let mut tx = database.pool.begin().await?;
        // A receiver holding the promotion is told to drop it...
        let messages = discovery
            .get_new_messages(
                &ctx,
                8,
                &request(&revoked, promoted.promotion_version),
                &mut tx,
            )
            .await?;
        assert_eq!(served(&messages), (vec![], vec![70]));
        assert_eq!(
            UserDiscoveryMessage::decode(messages.last().unwrap().as_slice())?.version,
            Some(UserDiscoveryVersion {
                announcement: revoked.announcement_version,
                promotion: revoked.promotion_version,
            })
        );
        // ...and one that never had it neither gets it nor learns of it.
        let messages = discovery
            .get_new_messages(&ctx, 8, &request(&revoked, 0), &mut tx)
            .await?;
        assert_eq!(served(&messages), (vec![], vec![]));
        // Re-verifying a revoked contact must not put them back into
        // circulation.
        discovery
            .update_verification_state_for_user(7, None, &mut tx)
            .await?;
        tx.commit().await?;
        assert_eq!(discovery.get_config_snapshot().await?, revoked);

        // Shared again: their re-sent announcement promotes them afresh and
        // supersedes the recall, for every receiver however far behind.
        sqlx::query("UPDATE contacts SET blocked = 0 WHERE user_id = 7")
            .execute(&database.pool)
            .await?;
        let mut tx = database.pool.begin().await?;
        UserDiscovery::issue_promotion(7, promotion_of(70), &mut tx).await?;
        let restored = UserDiscovery::read_config(&mut tx).await?.unwrap();
        assert!(restored.recalls.is_empty());
        for since in [0, promoted.promotion_version, revoked.promotion_version] {
            let messages = discovery
                .get_new_messages(&ctx, 8, &request(&restored, since), &mut tx)
                .await?;
            assert_eq!(served(&messages), (vec![70], vec![]));
        }
        tx.commit().await?;
        Ok(())
    }

    #[tokio::test]
    async fn recalls_are_served_in_version_order() -> Result<()> {
        let (_directory, ctx) = initialized_discovery().await?;
        let discovery = ctx.user_discovery.get().await;
        let database = ctx.app_db.read().await.clone();
        sqlx::query(
            "INSERT INTO contacts(user_id, username, accepted, media_send_counter) VALUES (6, \
             'early', 1, 4), (7, 'late', 1, 4), (8, 'receiver', 1, 4)",
        )
        .execute(&database.pool)
        .await?;
        let mut tx = database.pool.begin().await?;
        UserDiscovery::issue_promotion(6, promotion_of(60), &mut tx).await?;
        UserDiscovery::revoke_promotions_of(6, &mut tx).await?;
        UserDiscovery::issue_promotion(7, promotion_of(70), &mut tx).await?;
        let config = UserDiscovery::read_config(&mut tx).await?.unwrap();
        let versions: Vec<u32> = discovery
            .get_new_messages(&ctx, 8, &request(&config, 0), &mut tx)
            .await?
            .iter()
            .map(|bytes| {
                UserDiscoveryMessage::decode(bytes.as_slice())
                    .unwrap()
                    .version
                    .unwrap()
                    .promotion
            })
            .collect();
        let mut sorted = versions.clone();
        sorted.sort_unstable();
        assert_eq!(versions, sorted);
        tx.rollback().await?;
        Ok(())
    }

    #[tokio::test]
    async fn deleting_a_contact_recalls_its_promotion() -> Result<()> {
        let (_directory, ctx) = initialized_discovery().await?;
        let discovery = ctx.user_discovery.get().await;
        let database = ctx.app_db.read().await.clone();
        sqlx::query(
            "INSERT INTO contacts(user_id, username, accepted, media_send_counter) VALUES (7, \
             'promoted', 1, 4), (8, 'receiver', 1, 4)",
        )
        .execute(&database.pool)
        .await?;
        let mut tx = database.pool.begin().await?;
        UserDiscovery::issue_promotion(7, promotion_of(70), &mut tx).await?;
        let promoted = UserDiscovery::read_config(&mut tx).await?.unwrap();
        crate::database::app::contacts::writes::delete(&mut tx, 7).await?;
        let rows: i64 = sqlx::query_scalar(
            "SELECT COUNT(*) FROM user_discovery_own_promotions WHERE contact_id = 7",
        )
        .fetch_one(&mut *tx)
        .await?;
        assert_eq!(rows, 0);
        let config = UserDiscovery::read_config(&mut tx).await?.unwrap();
        let messages = discovery
            .get_new_messages(
                &ctx,
                8,
                &request(&config, promoted.promotion_version),
                &mut tx,
            )
            .await?;
        assert_eq!(served(&messages), (vec![], vec![70]));
        tx.commit().await?;
        Ok(())
    }

    #[tokio::test]
    async fn a_recall_only_retracts_what_its_sender_contributed() -> Result<()> {
        let (_directory, ctx) = initialized_discovery().await?;
        let discovery = ctx.user_discovery.get().await;
        let database = ctx.app_db.read().await.clone();
        sqlx::raw_sql(
            "INSERT INTO contacts(user_id,username,accepted,media_send_counter)
                 VALUES (1,'bob',1,4),(2,'dave',1,4),(9,'x',1,4);
             INSERT INTO user_discovery_announced_users(announced_user_id,announced_public_key,public_id)
                 VALUES (9,X'09',90);
             INSERT INTO user_discovery_user_relations(announced_user_id,from_contact_id)
                 VALUES (9,1),(9,2),(9,9);
             INSERT INTO user_discovery_other_promotions
                 (from_contact_id,promotion_id,public_id,threshold,announcement_share)
                 VALUES (1,1,90,3,X'01'),(2,2,90,3,X'02'),(1,3,91,3,X'03');",
        )
        .execute(&database.pool)
        .await?;
        let recall = |public_id| {
            UserDiscoveryMessage {
                version: Some(UserDiscoveryVersion {
                    announcement: 0,
                    promotion: 5,
                }),
                user_discovery_recall: Some(UserDiscoveryRecall {
                    promotion_id: 0,
                    public_id,
                }),
                ..Default::default()
            }
            .encode_to_vec()
        };

        let mut tx = database.pool.begin().await?;
        discovery
            .handle_new_messages(1, None, vec![recall(90)], &mut tx)
            .await?;
        let shares: Vec<(i64, i64)> = sqlx::query_as(
            "SELECT from_contact_id, public_id FROM user_discovery_other_promotions ORDER BY 1, 2",
        )
        .fetch_all(&mut *tx)
        .await?;
        assert_eq!(shares, vec![(1, 91), (2, 90)]);
        let relations: Vec<i64> = sqlx::query_scalar(
            "SELECT from_contact_id FROM user_discovery_user_relations ORDER BY 1",
        )
        .fetch_all(&mut *tx)
        .await?;
        assert_eq!(relations, vec![2, 9]);
        let received: Vec<u8> =
            sqlx::query_scalar("SELECT user_discovery_version FROM contacts WHERE user_id = 1")
                .fetch_one(&mut *tx)
                .await?;
        assert_eq!(
            UserDiscoveryVersion::decode(received.as_slice())?.promotion,
            5
        );

        // The announced user's own announcement is not a promotion.
        discovery
            .handle_new_messages(9, None, vec![recall(90)], &mut tx)
            .await?;
        // The last promoter withdrawing leaves only the direct relation.
        discovery
            .handle_new_messages(2, None, vec![recall(90)], &mut tx)
            .await?;
        let relations: Vec<i64> =
            sqlx::query_scalar("SELECT from_contact_id FROM user_discovery_user_relations")
                .fetch_all(&mut *tx)
                .await?;
        assert_eq!(relations, vec![9]);
        assert!(discovery
            .get_announced_user_by_public_id(90, &mut tx)
            .await?
            .is_some());

        // Without anyone vouching, the announced user is forgotten.
        sqlx::query("DELETE FROM user_discovery_user_relations WHERE from_contact_id = 9")
            .execute(&mut *tx)
            .await?;
        sqlx::query(
            "INSERT INTO user_discovery_user_relations(announced_user_id,from_contact_id) VALUES \
             (9,1)",
        )
        .execute(&mut *tx)
        .await?;
        discovery
            .handle_new_messages(1, None, vec![recall(90)], &mut tx)
            .await?;
        assert!(discovery
            .get_announced_user_by_public_id(90, &mut tx)
            .await?
            .is_none());
        tx.commit().await?;
        Ok(())
    }

    /// Two devices: the promoter excludes a contact, and the receiver that
    /// learned of them through it forgets them.
    #[tokio::test]
    async fn exclusion_reaches_the_receiver_over_the_wire() -> Result<()> {
        let (_sender_directory, sender) = initialized_discovery().await?;
        let (_receiver_directory, receiver) = initialized_discovery().await?;
        let sender_db = sender.app_db.read().await.clone();
        let receiver_db = receiver.app_db.read().await.clone();
        // On the sender, 7 is promoted to receiver 8. The receiver knows the
        // sender as 1 and already reconstructed 7's announcement.
        let seven = TestAnnouncement::new(7, 3);
        sqlx::query(
            "INSERT INTO contacts(user_id, username, accepted, media_send_counter) VALUES (7, \
             'promoted', 1, 4), (8, 'receiver', 1, 4)",
        )
        .execute(&sender_db.pool)
        .await?;
        sqlx::query(
            "INSERT INTO contacts(user_id,username,accepted,media_send_counter) VALUES \
             (1,'sender',1,4)",
        )
        .execute(&receiver_db.pool)
        .await?;
        seven.store_known(&receiver_db, 0).await?;

        let exchange = |since: Vec<u8>| {
            let sender = sender.clone();
            let receiver = receiver.clone();
            let sender_db = sender_db.clone();
            let receiver_db = receiver_db.clone();
            async move {
                let mut tx = sender_db.pool.begin().await?;
                let messages = sender
                    .user_discovery
                    .get()
                    .await
                    .get_new_messages(&sender, 8, &since, &mut tx)
                    .await?;
                tx.commit().await?;
                let mut tx = receiver_db.pool.begin().await?;
                receiver
                    .user_discovery
                    .get()
                    .await
                    .handle_new_messages(1, None, messages, &mut tx)
                    .await?;
                let version: Vec<u8> = sqlx::query_scalar(
                    "SELECT user_discovery_version FROM contacts WHERE user_id = 1",
                )
                .fetch_one(&mut *tx)
                .await?;
                tx.commit().await?;
                Result::<Vec<u8>>::Ok(version)
            }
        };
        let relations = || {
            let receiver_db = receiver_db.clone();
            async move {
                Result::<Vec<(i64, i64)>>::Ok(
                    sqlx::query_as(
                        "SELECT announced_user_id, from_contact_id FROM \
                         user_discovery_user_relations",
                    )
                    .fetch_all(&receiver_db.pool)
                    .await?,
                )
            }
        };

        let mut tx = sender_db.pool.begin().await?;
        UserDiscovery::issue_promotion(7, seven.promotion(1), &mut tx).await?;
        tx.commit().await?;
        let start = request(
            &sender
                .user_discovery
                .get()
                .await
                .get_config_snapshot()
                .await?,
            0,
        );
        let since = exchange(start).await?;
        assert_eq!(relations().await?, vec![(7, 1)]);

        let mut tx = sender_db.pool.begin().await?;
        sqlx::query("UPDATE contacts SET user_discovery_excluded = 1 WHERE user_id = 7")
            .execute(&mut *tx)
            .await?;
        UserDiscovery::revoke_promotions_of(7, &mut tx).await?;
        tx.commit().await?;
        exchange(since).await?;
        assert!(relations().await?.is_empty());
        let shares: i64 =
            sqlx::query_scalar("SELECT COUNT(*) FROM user_discovery_other_promotions")
                .fetch_one(&receiver_db.pool)
                .await?;
        assert_eq!(shares, 0);
        assert!(sqlx::query_scalar::<_, i64>(
            "SELECT announced_user_id FROM user_discovery_announced_users"
        )
        .fetch_optional(&receiver_db.pool)
        .await?
        .is_none());
        crate::api::ApiRuntime::close(&sender).await?;
        crate::api::ApiRuntime::close(&receiver).await?;
        Ok(())
    }

    /// A real signed announcement and its shares, as its owner would deal it.
    struct TestAnnouncement {
        user_id: UserID,
        public_id: i64,
        public_key: Vec<u8>,
        threshold: u8,
        verification: Vec<Vec<u8>>,
        shares: Vec<Vec<u8>>,
    }

    impl TestAnnouncement {
        fn new(user_id: UserID, threshold: u8) -> Self {
            let mut rng = rand::rngs::StdRng::from_os_rng();
            Self::with_identity(user_id, threshold, &IdentityKeyPair::generate(&mut rng))
        }

        fn with_identity(user_id: UserID, threshold: u8, pair: &IdentityKeyPair) -> Self {
            let mut rng = rand::rngs::StdRng::from_os_rng();
            let data = SignedData {
                public_id: rand::random(),
                user_id,
                public_key: pair.identity_key().serialize().to_vec(),
            };
            let signature = pair
                .private_key()
                .calculate_signature_for_multipart_message(&[&data.encode_to_vec()], &mut rng)
                .unwrap()
                .to_vec();
            let secret = AnnouncementShareDecrypted {
                signed_data: Some(data.clone()),
                signature,
            }
            .encode_to_vec();
            let mut shares: Vec<Vec<u8>> = Sharks(threshold)
                .dealer(&secret)
                .take(20)
                .map(|share| Vec::from(&share))
                .collect();
            let verification = shares.split_off(20 - (usize::from(threshold) - 1));
            Self {
                user_id,
                public_id: data.public_id,
                public_key: data.public_key,
                threshold,
                verification,
                shares,
            }
        }

        fn promotion(&self, share: usize) -> UserDiscoveryPromotion {
            UserDiscoveryPromotion {
                promotion_id: rand::random(),
                public_id: self.public_id,
                threshold: u32::from(self.threshold),
                announcement_share: self.shares[share].clone(),
                public_key_verified_timestamp: None,
            }
        }

        fn promotion_message(&self, share: usize, version: u32) -> Vec<u8> {
            UserDiscoveryMessage {
                version: Some(UserDiscoveryVersion {
                    announcement: 0,
                    promotion: version,
                }),
                user_discovery_promotion: Some(self.promotion(share)),
                ..Default::default()
            }
            .encode_to_vec()
        }

        /// A promotion stating when the promoter verified the user.
        fn vouch_message(&self, share: usize, version: u32, verified_at: Option<i64>) -> Vec<u8> {
            UserDiscoveryMessage {
                version: Some(UserDiscoveryVersion {
                    announcement: 0,
                    promotion: version,
                }),
                user_discovery_promotion: Some(UserDiscoveryPromotion {
                    public_key_verified_timestamp: verified_at,
                    ..self.promotion(share)
                }),
                ..Default::default()
            }
            .encode_to_vec()
        }

        fn recall_message(&self, version: u32) -> Vec<u8> {
            UserDiscoveryMessage {
                version: Some(UserDiscoveryVersion {
                    announcement: 0,
                    promotion: version,
                }),
                user_discovery_recall: Some(UserDiscoveryRecall {
                    promotion_id: 0,
                    public_id: self.public_id,
                }),
                ..Default::default()
            }
            .encode_to_vec()
        }

        fn announcement_message(&self, version: u32) -> Vec<u8> {
            UserDiscoveryMessage {
                version: Some(UserDiscoveryVersion {
                    announcement: version,
                    promotion: 0,
                }),
                user_discovery_announcement: Some(UserDiscoveryAnnouncement {
                    public_id: self.public_id,
                    threshold: u32::from(self.threshold),
                    announcement_share: self.shares[0].clone(),
                    verification_shares: self.verification.clone(),
                    share_promotion: true,
                }),
                ..Default::default()
            }
            .encode_to_vec()
        }

        fn forged_promotion_message(&self, version: u32) -> Vec<u8> {
            let mut share = self.shares[19 - usize::from(self.threshold)].clone();
            share[1] ^= 0xff;
            UserDiscoveryMessage {
                version: Some(UserDiscoveryVersion {
                    announcement: 0,
                    promotion: version,
                }),
                user_discovery_promotion: Some(UserDiscoveryPromotion {
                    announcement_share: share,
                    ..self.promotion(0)
                }),
                ..Default::default()
            }
            .encode_to_vec()
        }

        /// The receiver learned the user directly, holding `share`.
        async fn store_known(&self, database: &AppDatabase, share: usize) -> Result<()> {
            let mut shares = self.verification.clone();
            shares.push(self.shares[share].clone());
            let known =
                KnownShares::new(self.threshold, shares, self.verification.clone()).unwrap();
            sqlx::query(
                "INSERT INTO user_discovery_announced_users(announced_user_id, \
                 announced_public_key, public_id, verified_shares) VALUES (?, ?, ?, ?)",
            )
            .bind(self.user_id)
            .bind(&self.public_key)
            .bind(self.public_id)
            .bind(known.encode())
            .execute(&database.pool)
            .await?;
            Ok(())
        }
    }

    /// A receiver that has nothing of ours yet.
    fn from_scratch() -> Vec<u8> {
        UserDiscoveryVersion::default().encode_to_vec()
    }

    async fn relations_of(database: &AppDatabase, announced: UserID) -> Result<Vec<i64>> {
        Ok(sqlx::query_scalar(
            "SELECT from_contact_id FROM user_discovery_user_relations WHERE announced_user_id = \
             ? ORDER BY from_contact_id",
        )
        .bind(announced)
        .fetch_all(&database.pool)
        .await?)
    }

    async fn receive(ctx: &Context, from: UserID, messages: Vec<Vec<u8>>) -> Result<()> {
        let database = ctx.app_db.read().await.clone();
        let mut tx = database.pool.begin().await?;
        ctx.user_discovery
            .get()
            .await
            .handle_new_messages(from, None, messages, &mut tx)
            .await?;
        tx.commit().await?;
        Ok(())
    }

    async fn contacts(database: &AppDatabase, ids: &[i64]) -> Result<()> {
        for id in ids {
            sqlx::query(
                "INSERT INTO contacts(user_id, username, accepted, media_send_counter) VALUES (?, \
                 ?, 1, 4)",
            )
            .bind(id)
            .bind(format!("contact{id}"))
            .execute(&database.pool)
            .await?;
        }
        Ok(())
    }

    #[tokio::test]
    async fn knowing_a_public_id_is_not_enough_to_claim_a_known_user() -> Result<()> {
        let (_directory, ctx) = initialized_discovery().await?;
        let database = ctx.app_db.read().await.clone();
        let x = TestAnnouncement::new(9, 3);
        contacts(&database, &[1, 2, 3, 9]).await?;
        x.store_known(&database, 0).await?;

        // A share that is not on the announcement's polynomial.
        receive(&ctx, 1, vec![x.forged_promotion_message(1)]).await?;
        // A verification share: every contact of 9 has it, so it proves
        // nothing about the promoter.
        let mut copied = x.promotion(0);
        copied.announcement_share = x.verification[0].clone();
        receive(
            &ctx,
            2,
            vec![UserDiscoveryMessage {
                version: Some(UserDiscoveryVersion {
                    announcement: 0,
                    promotion: 1,
                }),
                user_discovery_promotion: Some(copied),
                ..Default::default()
            }
            .encode_to_vec()],
        )
        .await?;
        assert!(relations_of(&database, 9).await?.is_empty());
        let stored: i64 =
            sqlx::query_scalar("SELECT COUNT(*) FROM user_discovery_other_promotions")
                .fetch_one(&database.pool)
                .await?;
        assert_eq!(stored, 0);

        // A share 9 really gave out is believed.
        receive(&ctx, 3, vec![x.promotion_message(1, 1)]).await?;
        assert_eq!(relations_of(&database, 9).await?, vec![3]);
        Ok(())
    }

    #[tokio::test]
    async fn one_bad_share_does_not_block_rebuilding_an_announcement() -> Result<()> {
        let (_directory, ctx) = initialized_discovery().await?;
        let database = ctx.app_db.read().await.clone();
        let x = TestAnnouncement::new(9, 3);
        contacts(&database, &[1, 2, 3, 4]).await?;

        // The bad share arrives first, so every set built in arrival order
        // contains it.
        receive(&ctx, 3, vec![x.forged_promotion_message(1)]).await?;
        receive(&ctx, 1, vec![x.promotion_message(1, 1)]).await?;
        receive(&ctx, 2, vec![x.promotion_message(2, 1)]).await?;
        receive(&ctx, 4, vec![x.promotion_message(3, 1)]).await?;

        assert_eq!(relations_of(&database, 9).await?, vec![1, 2, 4]);
        let promoters: Vec<i64> = sqlx::query_scalar(
            "SELECT from_contact_id FROM user_discovery_other_promotions ORDER BY 1",
        )
        .fetch_all(&database.pool)
        .await?;
        assert_eq!(promoters, vec![1, 2, 4]);
        let discovery = ctx.user_discovery.get().await;
        let mut tx = database.pool.begin().await?;
        let known = UserDiscovery::known_shares(9, &mut tx).await?.unwrap();
        assert!(known.admits(&x.shares[5]));
        tx.rollback().await?;

        // Later promoters are checked against what was learned.
        contacts(&database, &[5, 6]).await?;
        receive(&ctx, 5, vec![x.forged_promotion_message(2)]).await?;
        receive(&ctx, 6, vec![x.promotion_message(6, 2)]).await?;
        assert_eq!(relations_of(&database, 9).await?, vec![1, 2, 4, 6]);
        drop(discovery);
        Ok(())
    }

    #[tokio::test]
    async fn users_learned_before_shares_were_kept_are_checked_too() -> Result<()> {
        let (_directory, ctx) = initialized_discovery().await?;
        let database = ctx.app_db.read().await.clone();
        let x = TestAnnouncement::new(9, 3);
        contacts(&database, &[1, 2, 3, 4]).await?;
        // As an older build left it: the user and two promotions, no shares
        // kept.
        sqlx::query(
            "INSERT INTO user_discovery_announced_users(announced_user_id, announced_public_key, \
             public_id) VALUES (9, ?, ?)",
        )
        .bind(&x.public_key)
        .bind(x.public_id)
        .execute(&database.pool)
        .await?;
        for (contact, share) in [(1, 1), (2, 2)] {
            sqlx::query(
                "INSERT INTO user_discovery_other_promotions(from_contact_id, promotion_id, \
                 public_id, threshold, announcement_share) VALUES (?, 1, ?, 3, ?)",
            )
            .bind(contact)
            .bind(x.public_id)
            .bind(&x.shares[share])
            .execute(&database.pool)
            .await?;
        }

        // Too few shares to tell good from bad: held, not believed.
        receive(&ctx, 4, vec![x.forged_promotion_message(1)]).await?;
        assert!(relations_of(&database, 9).await?.is_empty());
        // Enough now: every held promotion is settled, the bad one dropped.
        receive(&ctx, 3, vec![x.promotion_message(3, 1)]).await?;
        assert_eq!(relations_of(&database, 9).await?, vec![1, 2, 3]);
        let promoters: Vec<i64> = sqlx::query_scalar(
            "SELECT from_contact_id FROM user_discovery_other_promotions ORDER BY 1",
        )
        .fetch_all(&database.pool)
        .await?;
        assert_eq!(promoters, vec![1, 2, 3]);
        let kept: Option<Vec<u8>> = sqlx::query_scalar(
            "SELECT verified_shares FROM user_discovery_announced_users WHERE announced_user_id = 9",
        )
        .fetch_one(&database.pool)
        .await?;
        assert!(kept.is_some());
        Ok(())
    }

    #[tokio::test]
    async fn held_promotions_are_settled_by_the_announcement() -> Result<()> {
        let (_directory, ctx) = initialized_discovery().await?;
        let database = ctx.app_db.read().await.clone();
        let friend = TestAnnouncement::new(7, 3);
        contacts(&database, &[1, 7]).await?;
        sqlx::query("UPDATE contacts SET user_discovery_version = X'0801' WHERE user_id = 7")
            .execute(&database.pool)
            .await?;
        sqlx::query(
            "INSERT INTO signal_identities(name, identity_key, timestamp) VALUES ('7', ?, 0)",
        )
        .bind(&friend.public_key)
        .execute(&ctx.rust_db.read().await.pool)
        .await?;
        // Learned by an older build: no shares kept.
        sqlx::query(
            "INSERT INTO user_discovery_announced_users(announced_user_id, announced_public_key, \
             public_id) VALUES (7, ?, ?)",
        )
        .bind(&friend.public_key)
        .bind(friend.public_id)
        .execute(&database.pool)
        .await?;

        receive(&ctx, 1, vec![friend.promotion_message(1, 1)]).await?;
        assert!(relations_of(&database, 7).await?.is_empty());
        // 7 is a contact: their announcement is asked for anew.
        assert!(sqlx::query_scalar::<_, Option<Vec<u8>>>(
            "SELECT user_discovery_version FROM contacts WHERE user_id = 7"
        )
        .fetch_one(&database.pool)
        .await?
        .is_none());

        receive(
            &ctx,
            7,
            vec![UserDiscoveryMessage {
                version: Some(UserDiscoveryVersion {
                    announcement: 1,
                    promotion: 0,
                }),
                user_discovery_announcement: Some(UserDiscoveryAnnouncement {
                    public_id: friend.public_id,
                    threshold: 3,
                    announcement_share: friend.shares[0].clone(),
                    verification_shares: friend.verification.clone(),
                    share_promotion: true,
                }),
                ..Default::default()
            }
            .encode_to_vec()],
        )
        .await?;
        assert_eq!(relations_of(&database, 7).await?, vec![1, 7]);
        Ok(())
    }

    #[tokio::test]
    async fn deleting_a_share_holder_keeps_the_generation() -> Result<()> {
        let (_directory, ctx) = initialized_discovery().await?;
        let discovery = ctx.user_discovery.get().await;
        let database = ctx.app_db.read().await.clone();
        contacts(&database, &[7, 8]).await?;
        let before = discovery.get_config_snapshot().await?;
        let mut tx = database.pool.begin().await?;
        for contact in [7, 8] {
            discovery
                .get_new_messages(&ctx, contact, &from_scratch(), &mut tx)
                .await?;
        }
        crate::database::app::contacts::writes::delete(&mut tx, 7).await?;
        tx.commit().await?;

        discovery.prepare(&ctx).await?;
        let after = discovery.get_config_snapshot().await?;
        assert_eq!(after.public_id, before.public_id);
        assert_eq!(after.announcement_version, before.announcement_version);
        Ok(())
    }

    #[tokio::test]
    async fn shares_are_handed_out_again_once_all_are_given() -> Result<()> {
        let (_directory, ctx) = initialized_discovery().await?;
        let discovery = ctx.user_discovery.get().await;
        let database = ctx.app_db.read().await.clone();
        contacts(&database, &[5, 6, 7, 8]).await?;
        let config = discovery.get_config_snapshot().await?;
        // Leave two shares, both already given.
        sqlx::raw_sql(
            "DELETE FROM user_discovery_shares WHERE share_id NOT IN
                 (SELECT share_id FROM user_discovery_shares ORDER BY share_id LIMIT 2);
             UPDATE user_discovery_shares SET contact_id = 5
                 WHERE share_id = (SELECT MIN(share_id) FROM user_discovery_shares);
             UPDATE user_discovery_shares SET contact_id = 6
                 WHERE share_id = (SELECT MAX(share_id) FROM user_discovery_shares);",
        )
        .execute(&database.pool)
        .await?;
        let given: Vec<Vec<u8>> =
            sqlx::query_scalar("SELECT share FROM user_discovery_shares ORDER BY share_id")
                .fetch_all(&database.pool)
                .await?;

        let mut tx = database.pool.begin().await?;
        let mut handed = vec![];
        for contact in [7, 8] {
            let messages = discovery
                .get_new_messages(&ctx, contact, &from_scratch(), &mut tx)
                .await?;
            handed.push(
                UserDiscoveryMessage::decode(messages[0].as_slice())?
                    .user_discovery_announcement
                    .unwrap()
                    .announcement_share,
            );
        }
        tx.commit().await?;
        // Each existing share once more, never a new point.
        handed.sort();
        let mut expected = given.clone();
        expected.sort();
        assert_eq!(handed, expected);

        discovery.prepare(&ctx).await?;
        assert_eq!(
            discovery.get_config_snapshot().await?.public_id,
            config.public_id
        );
        Ok(())
    }

    #[tokio::test]
    async fn turning_discovery_off_retracts_what_was_shared() -> Result<()> {
        let (_directory, ctx) = initialized_discovery().await?;
        let discovery = ctx.user_discovery.get().await;
        let database = ctx.app_db.read().await.clone();
        contacts(&database, &[7, 8, 9]).await?;
        let mut tx = database.pool.begin().await?;
        UserDiscovery::issue_promotion(7, promotion_of(70), &mut tx).await?;
        let on = UserDiscovery::read_config(&mut tx).await?.unwrap();
        // 8 got our announcement and the promotion; 9 never asked.
        discovery
            .get_new_messages(&ctx, 8, &from_scratch(), &mut tx)
            .await?;
        tx.commit().await?;

        crate::user_config::UserConfig::update(&ctx, |config| {
            config.is_user_discovery_enabled = false
        })?;
        discovery.prepare(&ctx).await?;
        let off = discovery.get_config_snapshot().await?;
        assert!(off.retired);
        assert!(!off.share_promotion);
        assert!(off.announcement_version > on.announcement_version);
        assert_eq!(off.public_id, on.public_id);
        assert_eq!(off.recalls.len(), 1);
        // Once only.
        discovery.prepare(&ctx).await?;
        assert_eq!(discovery.get_config_snapshot().await?, off);

        let mut tx = database.pool.begin().await?;
        assert!(UserDiscovery::retirement_version_for(&mut tx, 8)
            .await?
            .is_some());
        assert!(UserDiscovery::retirement_version_for(&mut tx, 9)
            .await?
            .is_none());
        let messages = discovery
            .get_new_messages(
                &ctx,
                8,
                &UserDiscoveryVersion {
                    announcement: on.announcement_version,
                    promotion: on.promotion_version,
                }
                .encode_to_vec(),
                &mut tx,
            )
            .await?;
        let announcement = UserDiscoveryMessage::decode(messages[0].as_slice())?
            .user_discovery_announcement
            .unwrap();
        // The same share as before, now asking not to be passed on.
        assert!(!announcement.share_promotion);
        assert_eq!(served(&messages), (vec![], vec![70]));
        // Nobody new gets a share.
        let messages = discovery
            .get_new_messages(&ctx, 9, &from_scratch(), &mut tx)
            .await?;
        assert!(messages.iter().all(|bytes| {
            UserDiscoveryMessage::decode(bytes.as_slice())
                .unwrap()
                .user_discovery_announcement
                .is_none()
        }));
        tx.commit().await?;

        crate::user_config::UserConfig::update(&ctx, |config| {
            config.is_user_discovery_enabled = true
        })?;
        discovery.prepare(&ctx).await?;
        let again = discovery.get_config_snapshot().await?;
        assert!(!again.retired);
        assert!(again.share_promotion);
        assert_ne!(again.public_id, on.public_id);
        Ok(())
    }

    #[tokio::test]
    async fn a_friend_asking_not_to_be_promoted_is_recalled() -> Result<()> {
        let (_directory, ctx) = initialized_discovery().await?;
        let discovery = ctx.user_discovery.get().await;
        let database = ctx.app_db.read().await.clone();
        let friend = TestAnnouncement::new(7, 3);
        contacts(&database, &[7]).await?;
        sqlx::query(
            "INSERT INTO signal_identities(name, identity_key, timestamp) VALUES ('7', ?, 0)",
        )
        .bind(&friend.public_key)
        .execute(&ctx.rust_db.read().await.pool)
        .await?;
        let announcement = |share_promotion, version| {
            UserDiscoveryMessage {
                version: Some(UserDiscoveryVersion {
                    announcement: version,
                    promotion: 0,
                }),
                user_discovery_announcement: Some(UserDiscoveryAnnouncement {
                    public_id: friend.public_id,
                    threshold: 3,
                    announcement_share: friend.shares[0].clone(),
                    verification_shares: friend.verification.clone(),
                    share_promotion,
                }),
                ..Default::default()
            }
            .encode_to_vec()
        };

        receive(&ctx, 7, vec![announcement(true, 1)]).await?;
        let promoting = discovery.get_config_snapshot().await?;
        assert!(promoting.recalls.is_empty());

        // Their discovery was turned off: they re-announce, asking not to be
        // passed on, and our promotion of them is withdrawn.
        receive(&ctx, 7, vec![announcement(false, 2)]).await?;
        let recalled = discovery.get_config_snapshot().await?;
        assert_eq!(
            recalled
                .recalls
                .iter()
                .map(|recall| recall.public_id)
                .collect::<Vec<_>>(),
            vec![friend.public_id]
        );
        let live: i64 = sqlx::query_scalar(
            "SELECT COUNT(*) FROM user_discovery_own_promotions WHERE promotion != X''",
        )
        .fetch_one(&database.pool)
        .await?;
        assert_eq!(live, 0);
        Ok(())
    }

    /// A receiver with contacts 1 (personally verified), 2, 3 and 7, whose
    /// session with 7 uses `session_key`.
    async fn receiver_of_vouches(session_key: &[u8]) -> Result<(tempfile::TempDir, Arc<Context>)> {
        let (directory, ctx) = initialized_discovery().await?;
        let database = ctx.app_db.read().await.clone();
        contacts(&database, &[1, 2, 3, 7]).await?;
        sqlx::query!("INSERT INTO key_verifications(contact_id, type) VALUES (1, 'qrScanned')")
            .execute(&database.pool)
            .await?;
        sqlx::query!(
            "INSERT INTO signal_identities(name, identity_key, timestamp) VALUES ('7', ?, 0)",
            session_key,
        )
        .execute(&ctx.rust_db.read().await.pool)
        .await?;
        Ok((directory, ctx))
    }

    /// Who the app names as having verified `user_id`.
    async fn vouchers_of(ctx: &Context, user_id: UserID) -> Result<Vec<i64>> {
        let database = ctx.app_db.read().await.clone();
        let mut tx = database.pool.begin().await?;
        Ok(
            crate::database::app::key_verifications::queries::transferred(&mut tx, user_id)
                .await?
                .relations
                .iter()
                .map(|relation| relation.contact_id)
                .collect(),
        )
    }

    /// The server handed us another key for 7 than the one friends verified.
    /// Its owner announcing that key must not collect the friends' vouches.
    #[tokio::test]
    async fn a_vouch_does_not_move_to_another_key() -> Result<()> {
        let genuine = TestAnnouncement::new(7, 3);
        let impostor = TestAnnouncement::new(7, 3);
        let (_directory, ctx) = receiver_of_vouches(&impostor.public_key).await?;
        receive(&ctx, 1, vec![genuine.vouch_message(1, 1, Some(123))]).await?;
        receive(&ctx, 2, vec![genuine.promotion_message(2, 1)]).await?;
        receive(&ctx, 3, vec![genuine.promotion_message(3, 1)]).await?;
        assert!(vouchers_of(&ctx, 7).await?.is_empty());

        receive(&ctx, 7, vec![impostor.announcement_message(1)]).await?;
        assert!(vouchers_of(&ctx, 7).await?.is_empty());

        // The vouch still stands for the key it was given for.
        let database = ctx.app_db.read().await.clone();
        let vouched: Option<Vec<u8>> = sqlx::query_scalar!(
            "SELECT public_key FROM user_discovery_user_relations WHERE announced_user_id = 7 AND \
             from_contact_id = 1"
        )
        .fetch_one(&database.pool)
        .await?;
        assert_eq!(vouched, Some(genuine.public_key));
        Ok(())
    }

    /// 7 re-announces under the same key after 1 vouched for them. The vouch
    /// stays valid, and so must every way of withdrawing it.
    #[tokio::test]
    async fn a_vouch_can_be_withdrawn_after_a_new_announcement() -> Result<()> {
        for recall in [false, true] {
            let identity = IdentityKeyPair::generate(&mut rand::rngs::StdRng::from_os_rng());
            let first = TestAnnouncement::with_identity(7, 3, &identity);
            let second = TestAnnouncement::with_identity(7, 3, &identity);
            let (_directory, ctx) = receiver_of_vouches(&first.public_key).await?;
            receive(&ctx, 7, vec![first.announcement_message(1)]).await?;
            receive(&ctx, 1, vec![first.vouch_message(1, 1, Some(123))]).await?;
            receive(&ctx, 7, vec![second.announcement_message(2)]).await?;
            assert_eq!(vouchers_of(&ctx, 7).await?, vec![1]);

            let withdrawal = if recall {
                first.recall_message(2)
            } else {
                first.vouch_message(1, 2, None)
            };
            receive(&ctx, 1, vec![withdrawal]).await?;
            assert!(vouchers_of(&ctx, 7).await?.is_empty(), "recall {recall}");
        }
        Ok(())
    }

    /// Late promotions of a replaced announcement complete its threshold. A
    /// vouch withdrawn since under the new one must stay withdrawn.
    #[tokio::test]
    async fn a_superseded_promotion_does_not_revive_a_withdrawn_vouch() -> Result<()> {
        let identity = IdentityKeyPair::generate(&mut rand::rngs::StdRng::from_os_rng());
        let first = TestAnnouncement::with_identity(7, 3, &identity);
        let second = TestAnnouncement::with_identity(7, 3, &identity);
        let (_directory, ctx) = receiver_of_vouches(&first.public_key).await?;
        let database = ctx.app_db.read().await.clone();
        contacts(&database, &[4]).await?;
        receive(&ctx, 7, vec![first.announcement_message(1)]).await?;
        receive(&ctx, 1, vec![first.vouch_message(1, 1, Some(123))]).await?;
        receive(&ctx, 7, vec![second.announcement_message(2)]).await?;
        receive(&ctx, 1, vec![second.vouch_message(1, 2, Some(123))]).await?;
        receive(&ctx, 1, vec![second.vouch_message(1, 3, None)]).await?;
        assert!(vouchers_of(&ctx, 7).await?.is_empty());

        for (contact, share) in [(2, 2), (3, 3), (4, 4)] {
            receive(&ctx, contact, vec![first.promotion_message(share, 1)]).await?;
        }
        assert!(vouchers_of(&ctx, 7).await?.is_empty());
        Ok(())
    }

    /// 1 vouched for an announcement nobody could read yet, then vouched for
    /// the next one and withdrew that. The first becoming readable at last
    /// must not bring the vouch back.
    #[tokio::test]
    async fn a_pending_promotion_does_not_revive_a_withdrawn_vouch() -> Result<()> {
        let identity = IdentityKeyPair::generate(&mut rand::rngs::StdRng::from_os_rng());
        let first = TestAnnouncement::with_identity(7, 3, &identity);
        let second = TestAnnouncement::with_identity(7, 3, &identity);
        let (_directory, ctx) = receiver_of_vouches(&first.public_key).await?;
        receive(&ctx, 1, vec![first.vouch_message(1, 1, Some(123))]).await?;
        receive(&ctx, 7, vec![second.announcement_message(1)]).await?;
        receive(&ctx, 1, vec![second.vouch_message(1, 2, Some(123))]).await?;
        assert_eq!(vouchers_of(&ctx, 7).await?, vec![1]);
        receive(&ctx, 1, vec![second.vouch_message(1, 3, None)]).await?;
        assert!(vouchers_of(&ctx, 7).await?.is_empty());

        receive(&ctx, 2, vec![first.promotion_message(2, 1)]).await?;
        receive(&ctx, 3, vec![first.promotion_message(3, 1)]).await?;
        assert!(vouchers_of(&ctx, 7).await?.is_empty());

        // The late shares did complete the first announcement.
        let database = ctx.app_db.read().await.clone();
        let related = sqlx::query_scalar!(
            r#"SELECT COUNT(*) AS "count!" FROM user_discovery_user_relations
               WHERE announced_user_id = 7 AND from_contact_id IN (2, 3)"#
        )
        .fetch_one(&database.pool)
        .await?;
        assert_eq!(related, 2);
        Ok(())
    }

    /// The other direction: the announcement that becomes readable late is
    /// the newer one, so what was said under it replaces the older vouch.
    #[tokio::test]
    async fn a_pending_newer_promotion_replaces_an_older_vouch() -> Result<()> {
        for verified_at in [None, Some(456)] {
            let identity = IdentityKeyPair::generate(&mut rand::rngs::StdRng::from_os_rng());
            let first = TestAnnouncement::with_identity(7, 3, &identity);
            let second = TestAnnouncement::with_identity(7, 3, &identity);
            let (_directory, ctx) = receiver_of_vouches(&first.public_key).await?;
            receive(&ctx, 7, vec![first.announcement_message(1)]).await?;
            receive(&ctx, 1, vec![first.vouch_message(1, 1, Some(123))]).await?;
            assert_eq!(vouchers_of(&ctx, 7).await?, vec![1]);

            receive(&ctx, 1, vec![second.vouch_message(1, 2, verified_at)]).await?;
            receive(&ctx, 2, vec![second.promotion_message(2, 1)]).await?;
            receive(&ctx, 3, vec![second.promotion_message(3, 1)]).await?;
            let expected = if verified_at.is_some() { vec![1] } else { vec![] };
            assert_eq!(vouchers_of(&ctx, 7).await?, expected);
        }
        Ok(())
    }
}
