/*
 * Copyright (c) 2026, Tobias Müller git@tsmr.eu
 *
 */

use async_trait::async_trait;
use libsignal_protocol::{
    CiphertextMessageType, Direction, GenericSignedPreKey, IdentityChange, IdentityKey,
    IdentityKeyPair, IdentityKeyStore, KyberPreKeyId, KyberPreKeyRecord, KyberPreKeyStore,
    PreKeyId, PreKeyRecord, PreKeyStore, ProtocolAddress, PublicKey, SessionRecord, SessionStore,
    SignalProtocolError, SignedPreKeyId, SignedPreKeyRecord, SignedPreKeyStore,
};
use sqlx::SqlitePool;

#[derive(Debug, thiserror::Error)]
#[error("{0}")]
struct StorageError(String);

fn storage_error(method: &'static str, error: impl std::fmt::Display) -> SignalProtocolError {
    SignalProtocolError::ApplicationCallbackError(method, Box::new(StorageError(error.to_string())))
}

pub struct DbSignalProtocolStore {
    pub identity_store: DbIdentityKeyStore,
    pub pre_key_store: DbPreKeyStore,
    pub signed_pre_key_store: DbSignedPreKeyStore,
    pub kyber_pre_key_store: DbKyberPreKeyStore,
    pub session_store: DbSessionStore,
    pub pool: SqlitePool,
}

impl DbSignalProtocolStore {
    pub fn new(
        pool: SqlitePool, identity_key_pair: IdentityKeyPair, local_registration_id: u32,
    ) -> Self {
        Self {
            pool: pool.clone(),
            identity_store: DbIdentityKeyStore {
                pool: pool.clone(),
                identity_key_pair,
                local_registration_id,
            },
            pre_key_store: DbPreKeyStore { pool: pool.clone() },
            signed_pre_key_store: DbSignedPreKeyStore { pool: pool.clone() },
            kyber_pre_key_store: DbKyberPreKeyStore {
                pool: pool.clone(),
                used: None,
            },
            session_store: DbSessionStore { pool },
        }
    }
}

pub struct DbIdentityKeyStore {
    pool: SqlitePool,
    identity_key_pair: IdentityKeyPair,
    local_registration_id: u32,
}

#[async_trait(?Send)]

impl IdentityKeyStore for DbIdentityKeyStore {
    async fn get_identity_key_pair(&self) -> Result<IdentityKeyPair, SignalProtocolError> {
        Ok(self.identity_key_pair)
    }

    async fn get_local_registration_id(&self) -> Result<u32, SignalProtocolError> {
        Ok(self.local_registration_id)
    }

    async fn save_identity(
        &mut self, address: &ProtocolAddress, identity: &IdentityKey,
    ) -> Result<IdentityChange, SignalProtocolError> {
        let name = address.name();

        let identity_bytes = identity.serialize();

        let timestamp = std::time::SystemTime::now()
            .duration_since(std::time::UNIX_EPOCH)
            .map_err(|_| SignalProtocolError::UntrustedIdentity(address.clone()))?
            .as_millis() as i64;

        let existing = sqlx::query_scalar!(
            r#"SELECT identity_key FROM signal_identities WHERE name = ?"#,
            name,
        )
        .fetch_optional(&self.pool)
        .await
        .map_err(|error| storage_error("save_identity", error))?;

        let changed = if let Some(stored) = existing {
            stored != identity_bytes.as_ref()
        } else {
            false
        };

        sqlx::query!(
            r#"
            INSERT INTO signal_identities(name, identity_key, timestamp)
            VALUES (?, ?, ?)
            ON CONFLICT(name) DO UPDATE SET
                identity_key = excluded.identity_key,
                timestamp = excluded.timestamp
            "#,
            name,
            identity_bytes.as_ref(),
            timestamp,
        )
        .execute(&self.pool)
        .await
        .map_err(|error| storage_error("save_identity", error))?;

        Ok(IdentityChange::from_changed(changed))
    }

    async fn is_trusted_identity(
        &self, address: &ProtocolAddress, identity: &IdentityKey, _direction: Direction,
    ) -> Result<bool, SignalProtocolError> {
        let name = address.name();

        let identity_bytes = identity.serialize();

        let row = sqlx::query_scalar!(
            r#"SELECT identity_key FROM signal_identities WHERE name = ?"#,
            name
        )
        .fetch_optional(&self.pool)
        .await
        .map_err(|error| storage_error("is_trusted_identity", error))?;

        if let Some(stored_key) = row {
            Ok(stored_key == identity_bytes.as_ref())
        } else {
            Ok(true)
        }
    }

    async fn get_identity(
        &self, address: &ProtocolAddress,
    ) -> Result<Option<IdentityKey>, SignalProtocolError> {
        let name = address.name();

        let row = sqlx::query_scalar!(
            r#"SELECT identity_key FROM signal_identities WHERE name = ?"#,
            name
        )
        .fetch_optional(&self.pool)
        .await
        .map_err(|error| storage_error("get_identity", error))?;

        if let Some(bytes) = row {
            let key = IdentityKey::decode(&bytes)
                .map_err(|_| SignalProtocolError::UntrustedIdentity(address.clone()))?;

            Ok(Some(key))
        } else {
            Ok(None)
        }
    }
}

pub struct DbPreKeyStore {
    pool: SqlitePool,
}

#[async_trait(?Send)]

impl PreKeyStore for DbPreKeyStore {
    async fn get_pre_key(&self, prekey_id: PreKeyId) -> Result<PreKeyRecord, SignalProtocolError> {
        let id: u32 = prekey_id.into();

        let row = sqlx::query_scalar!(
            r#"SELECT record_bytes FROM signal_pre_keys WHERE pre_key_id = ?"#,
            id
        )
        .fetch_optional(&self.pool)
        .await
        .map_err(|error| storage_error("get_pre_key", error))?;

        if let Some(bytes) = row {
            PreKeyRecord::deserialize(&bytes).and_then(|record| {
                record.key_pair()?;
                Ok(record)
            }).map_err(|error| {
                tracing::warn!(key_id = id, kind = "ecc", %error, "local Signal prekey record is invalid");
                SignalProtocolError::InvalidPreKeyId
            })
        } else {
            tracing::warn!(
                key_id = id,
                kind = "ecc",
                "local Signal private prekey is missing"
            );
            Err(SignalProtocolError::InvalidPreKeyId)
        }
    }

    async fn save_pre_key(
        &mut self, prekey_id: PreKeyId, record: &PreKeyRecord,
    ) -> Result<(), SignalProtocolError> {
        let id: u32 = prekey_id.into();

        let bytes = record
            .serialize()
            .map_err(|_| SignalProtocolError::InvalidPreKeyId)?;

        let stored = sqlx::query!(
            r#"
            INSERT INTO signal_pre_keys(pre_key_id, record_bytes) VALUES (?, ?)
            ON CONFLICT(pre_key_id) DO UPDATE SET record_bytes = excluded.record_bytes
            WHERE signal_pre_keys.record_bytes = excluded.record_bytes
            "#,
            id,
            bytes,
        )
        .execute(&self.pool)
        .await
        .map_err(|error| storage_error("save_pre_key", error))?;

        if stored.rows_affected() == 0 {
            return Err(storage_error(
                "save_pre_key",
                "refusing to replace an existing private prekey",
            ));
        }
        Ok(())
    }

    async fn remove_pre_key(&mut self, prekey_id: PreKeyId) -> Result<(), SignalProtocolError> {
        let id: u32 = prekey_id.into();

        sqlx::query!(r#"DELETE FROM signal_pre_keys WHERE pre_key_id = ?"#, id)
            .execute(&self.pool)
            .await
            .map_err(|error| storage_error("remove_pre_key", error))?;

        Ok(())
    }
}

pub struct DbSignedPreKeyStore {
    pool: SqlitePool,
}

#[async_trait(?Send)]

impl SignedPreKeyStore for DbSignedPreKeyStore {
    async fn get_signed_pre_key(
        &self, signed_prekey_id: SignedPreKeyId,
    ) -> Result<SignedPreKeyRecord, SignalProtocolError> {
        let id: u32 = signed_prekey_id.into();

        let row = sqlx::query_scalar!(
            r#"SELECT record_bytes FROM signal_signed_pre_keys WHERE signed_pre_key_id = ?"#,
            id,
        )
        .fetch_optional(&self.pool)
        .await
        .map_err(|error| storage_error("get_signed_pre_key", error))?;

        if let Some(bytes) = row {
            SignedPreKeyRecord::deserialize(&bytes).and_then(|record| {
                record.key_pair()?;
                Ok(record)
            }).map_err(|error| {
                tracing::warn!(key_id = id, kind = "signed", %error, "local Signal prekey record is invalid");
                SignalProtocolError::InvalidSignedPreKeyId
            })
        } else {
            tracing::warn!(
                key_id = id,
                kind = "signed",
                "local Signal private prekey is missing"
            );
            Err(SignalProtocolError::InvalidSignedPreKeyId)
        }
    }

    async fn save_signed_pre_key(
        &mut self, signed_prekey_id: SignedPreKeyId, record: &SignedPreKeyRecord,
    ) -> Result<(), SignalProtocolError> {
        let id: u32 = signed_prekey_id.into();

        let bytes = record
            .serialize()
            .map_err(|_| SignalProtocolError::InvalidSignedPreKeyId)?;

        let stored = sqlx::query!(
            r#"
            INSERT INTO signal_signed_pre_keys(signed_pre_key_id, record_bytes)
            VALUES (?, ?)
            ON CONFLICT(signed_pre_key_id)
            DO UPDATE SET record_bytes = excluded.record_bytes
            WHERE signal_signed_pre_keys.record_bytes = excluded.record_bytes
            "#,
            id,
            bytes,
        )
        .execute(&self.pool)
        .await
        .map_err(|error| storage_error("save_signed_pre_key", error))?;

        if stored.rows_affected() == 0 {
            return Err(storage_error(
                "save_signed_pre_key",
                "refusing to replace an existing private prekey",
            ));
        }
        Ok(())
    }
}

/// The Kyber key a prekey message opened its session with.
struct KyberPreKeyUse {
    kyber_pre_key_id: u32,
    signed_pre_key_id: u32,
    base_key: Vec<u8>,
}

pub struct DbKyberPreKeyStore {
    pool: SqlitePool,
    /// Set by libsignal before it stores the new session, and only acted on by
    /// [`Self::finish_use`] after that. Deleting the key any earlier would make
    /// the message unreadable if the app dies in between.
    used: Option<KyberPreKeyUse>,
}

impl DbKyberPreKeyStore {
    /// Forgets a use whose decryption did not complete.
    pub(crate) fn discard_use(&mut self) {
        self.used = None;
    }

    /// Call once the session opened by the last prekey message is stored: a
    /// one-time key is deleted, for a reusable one the base key is remembered.
    pub(crate) async fn finish_use(&mut self, name: &str) -> crate::error::Result<()> {
        let Some(used) = self.used.take() else {
            return Ok(());
        };

        let deleted = sqlx::query!(
            "DELETE FROM signal_kyber_pre_keys WHERE kyber_pre_key_id = ? AND one_time = 1",
            used.kyber_pre_key_id,
        )
        .execute(&self.pool)
        .await?
        .rows_affected();

        if deleted == 0 {
            sqlx::query!(
                r#"INSERT INTO signal_kyber_base_keys(
                       kyber_pre_key_id, signed_pre_key_id, base_key, name
                   )
                   VALUES (?, ?, ?, ?)
                   ON CONFLICT(kyber_pre_key_id, signed_pre_key_id, base_key) DO NOTHING"#,
                used.kyber_pre_key_id,
                used.signed_pre_key_id,
                used.base_key,
                name,
            )
            .execute(&self.pool)
            .await?;
        }

        Ok(())
    }

    /// Like `save_kyber_pre_key`, for a key that is deleted after its first use.
    pub(crate) async fn save_one_time_kyber_pre_key(
        &mut self, kyber_prekey_id: KyberPreKeyId, record: &KyberPreKeyRecord,
    ) -> Result<(), SignalProtocolError> {
        self.insert(kyber_prekey_id, record, true).await
    }

    async fn insert(
        &mut self, kyber_prekey_id: KyberPreKeyId, record: &KyberPreKeyRecord, one_time: bool,
    ) -> Result<(), SignalProtocolError> {
        let id: u32 = kyber_prekey_id.into();

        let bytes = record
            .serialize()
            .map_err(|_| SignalProtocolError::InvalidKyberPreKeyId)?;

        let stored = sqlx::query!(
            r#"
            INSERT INTO signal_kyber_pre_keys(kyber_pre_key_id, record_bytes, one_time)
            VALUES (?, ?, ?)
            ON CONFLICT(kyber_pre_key_id)
            DO UPDATE SET record_bytes = excluded.record_bytes
            WHERE signal_kyber_pre_keys.record_bytes = excluded.record_bytes
            "#,
            id,
            bytes,
            one_time,
        )
        .execute(&self.pool)
        .await
        .map_err(|error| storage_error("save_kyber_pre_key", error))?;

        if stored.rows_affected() == 0 {
            return Err(storage_error(
                "save_kyber_pre_key",
                "refusing to replace an existing private prekey",
            ));
        }
        Ok(())
    }
}

#[async_trait(?Send)]

impl KyberPreKeyStore for DbKyberPreKeyStore {
    async fn get_kyber_pre_key(
        &self, kyber_prekey_id: KyberPreKeyId,
    ) -> Result<KyberPreKeyRecord, SignalProtocolError> {
        let id: u32 = kyber_prekey_id.into();

        let row = sqlx::query_scalar!(
            r#"SELECT record_bytes FROM signal_kyber_pre_keys WHERE kyber_pre_key_id = ?"#,
            id,
        )
        .fetch_optional(&self.pool)
        .await
        .map_err(|error| storage_error("get_kyber_pre_key", error))?;

        if let Some(bytes) = row {
            KyberPreKeyRecord::deserialize(&bytes).and_then(|record| {
                record.key_pair()?;
                Ok(record)
            }).map_err(|error| {
                tracing::warn!(key_id = id, kind = "kyber", %error, "local Signal prekey record is invalid");
                SignalProtocolError::InvalidKyberPreKeyId
            })
        } else {
            tracing::warn!(
                key_id = id,
                kind = "kyber",
                "local Signal private prekey is missing"
            );
            Err(SignalProtocolError::InvalidKyberPreKeyId)
        }
    }

    async fn save_kyber_pre_key(
        &mut self, kyber_prekey_id: KyberPreKeyId, record: &KyberPreKeyRecord,
    ) -> Result<(), SignalProtocolError> {
        self.insert(kyber_prekey_id, record, false).await
    }

    async fn mark_kyber_pre_key_used(
        &mut self, kyber_prekey_id: KyberPreKeyId, ec_prekey_id: SignedPreKeyId,
        base_key: &PublicKey,
    ) -> Result<(), SignalProtocolError> {
        let kyber_pre_key_id: u32 = kyber_prekey_id.into();

        let signed_pre_key_id: u32 = ec_prekey_id.into();

        let base_key = base_key.serialize().to_vec();

        let replayed = sqlx::query_scalar!(
            r#"SELECT EXISTS(
                   SELECT 1 FROM signal_kyber_base_keys
                   WHERE kyber_pre_key_id = ? AND signed_pre_key_id = ? AND base_key = ?
               ) AS "replayed!: bool""#,
            kyber_pre_key_id,
            signed_pre_key_id,
            base_key,
        )
        .fetch_one(&self.pool)
        .await
        .map_err(|error| storage_error("mark_kyber_pre_key_used", error))?;

        if replayed {
            return Err(SignalProtocolError::InvalidMessage(
                CiphertextMessageType::PreKey,
                "reused base key".to_owned(),
            ));
        }

        self.used = Some(KyberPreKeyUse {
            kyber_pre_key_id,
            signed_pre_key_id,
            base_key,
        });

        Ok(())
    }
}

pub struct DbSessionStore {
    pool: SqlitePool,
}

#[async_trait(?Send)]

impl SessionStore for DbSessionStore {
    async fn load_session(
        &self, address: &ProtocolAddress,
    ) -> Result<Option<SessionRecord>, SignalProtocolError> {
        let name = address.name();

        let device_id: u32 = address.device_id().into();

        let row = sqlx::query_scalar!(
            r#"SELECT record_bytes FROM signal_sessions WHERE name = ? AND device_id = ?"#,
            name,
            device_id,
        )
        .fetch_optional(&self.pool)
        .await
        .map_err(|error| storage_error("load_session", error))?;

        if let Some(bytes) = row {
            let record = SessionRecord::deserialize(&bytes)
                .map_err(|_| SignalProtocolError::UntrustedIdentity(address.clone()))?;

            Ok(Some(record))
        } else {
            Ok(None)
        }
    }

    async fn store_session(
        &mut self, address: &ProtocolAddress, record: &SessionRecord,
    ) -> Result<(), SignalProtocolError> {
        let name = address.name();

        let device_id: u32 = address.device_id().into();

        let bytes = record
            .serialize()
            .map_err(|_| SignalProtocolError::UntrustedIdentity(address.clone()))?;

        sqlx::query!(
            r#"
            INSERT INTO signal_sessions(name, device_id, record_bytes)
            VALUES (?, ?, ?)
            ON CONFLICT(name, device_id)
            DO UPDATE SET record_bytes = excluded.record_bytes
            "#,
            name,
            device_id,
            bytes,
        )
        .execute(&self.pool)
        .await
        .map_err(|error| storage_error("store_session", error))?;

        Ok(())
    }
}
