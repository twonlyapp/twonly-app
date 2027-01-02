//! Reading a group state without losing or believing too much: departures that
//! wait next to the list, admin keys the list does not explain, and what must
//! no longer be sent to somebody who is out.

use super::model::GroupRecord;
use super::{crypto, KeyChange};
use crate::api::proto::client::encrypted_content::message_update;
use crate::api::proto::client::{
    self as proto, encrypted_appended_group_state, EncryptedAppendedGroupState, EncryptedContent,
    EncryptedGroupState,
};
use crate::api::proto::http_requests::{AppendGroupState, GroupState};
use crate::error::{Result, TwonlyError};
use prost::Message;
use sqlx::{Sqlite, Transaction};
use std::collections::HashSet;
use std::sync::{LazyLock, Mutex};

/// A member as this device knows them, whether they still are one or not.
pub(super) struct KnownMember {
    pub contact_id: i64,
    pub group_public_key: Option<Vec<u8>>,
    /// The version their goodbye named.
    pub left_in_version: Option<i64>,
}

/// Everybody whose departure can be recognized, this user included.
pub(super) async fn known_members<'e, E>(
    executor: E, group: &GroupRecord, local_user_id: i64,
) -> Result<Vec<KnownMember>>
where
    E: sqlx::Executor<'e, Database = Sqlite>,
{
    let mut members = sqlx::query_as!(
        KnownMember,
        "SELECT contact_id, group_public_key, left_in_version FROM group_members WHERE group_id = \
         ?",
        group.group_id,
    )
    .fetch_all(executor)
    .await?;

    members.push(KnownMember {
        contact_id: local_user_id,
        group_public_key: Some(group.identity()?.identity_key().serialize().to_vec()),
        left_in_version: group.left_in_version,
    });

    Ok(members)
}

/// A group state as the server holds it, decrypted.
pub(super) struct OpenedState {
    pub version_id: u64,
    /// The list as an admin last wrote it.
    pub written: EncryptedGroupState,
    /// The list without those who left since.
    pub state: EncryptedGroupState,
    /// Empty if the server does not report them.
    pub admin_public_keys: Vec<Vec<u8>>,
}

/// Decrypts a state and takes everybody off the list who left since it was
/// written. Whoever changes the list must start from this one: the server
/// drops the waiting departures with every update.
pub(super) fn open(
    group: &GroupRecord, members: &[KnownMember], server: GroupState,
) -> Result<OpenedState> {
    // An update built on a replayed state would write the rollback itself.
    group.ensure_not_older(server.version_id)?;

    let state_key = group.state_key()?;

    let raw = crypto::decrypt(state_key, &server.encrypted_group_state)?;

    let written = EncryptedGroupState::decode(raw.as_slice())
        .map_err(|error| TwonlyError::Generic(error.to_string()))?;

    let mut state = written.clone();

    // Each departure moved the version on by one after the list was written.
    let written_version = server
        .version_id
        .saturating_sub(server.appended_group_states.len() as u64);

    for (version, appended) in (written_version + 1..).zip(&server.appended_group_states) {
        if let Some(contact_id) = departed(group, state_key, members, appended, version) {
            state.member_ids.retain(|id| *id != contact_id);

            state.admin_ids.retain(|id| *id != contact_id);
        }
    }

    Ok(OpenedState {
        version_id: server.version_id,
        written,
        state,
        admin_public_keys: server.admin_public_keys,
    })
}

/// Who left with this append, if anybody.
///
/// The server takes appends without checking membership and stores them until
/// the next update, so a malformed or foreign one is skipped: returning an
/// error would break the group's sync on every later refresh.
fn departed(
    group: &GroupRecord, state_key: &[u8], members: &[KnownMember], appended: &AppendGroupState,
    version: u64,
) -> Option<i64> {
    let group_id = group.group_id.as_str();

    let tbs = appended.append_tbs.as_ref()?;

    let author = members
        .iter()
        .find(|member| member.group_public_key.as_ref() == Some(&tbs.public_key))
        // Their key may never have arrived. Their goodbye names the version.
        .or_else(|| {
            members.iter().find(|member| {
                member
                    .left_in_version
                    .is_some_and(|left| u64::try_from(left) == Ok(version))
            })
        });

    let Some(author) = author else {
        tracing::warn!(group_id, "ignored group-state append from a non-member");

        return None;
    };

    let Ok(public_key) = libsignal_protocol::PublicKey::try_from(tbs.public_key.as_slice()) else {
        tracing::warn!(group_id, "ignored group-state append with an unusable key");

        return None;
    };

    if !public_key.verify_signature(&tbs.encode_to_vec(), &appended.signature) {
        tracing::warn!(
            group_id,
            "ignored group-state append with invalid signature"
        );

        return None;
    }

    let raw = match crypto::decrypt(state_key, &tbs.encrypted_group_state_append) {
        Ok(raw) => raw,
        Err(error) => {
            tracing::warn!(group_id, %error, "ignored undecryptable group-state append");

            return None;
        }
    };

    let Ok(append) = EncryptedAppendedGroupState::decode(raw.as_slice()) else {
        tracing::warn!(
            group_id,
            "ignored group-state append with an invalid payload"
        );

        return None;
    };

    (append.r#type == encrypted_appended_group_state::Type::LeftGroup as i32)
        .then_some(author.contact_id)
}

/// How the keys that may change the group compare to the admins its list names.
#[derive(Debug, Default, PartialEq)]
pub(super) struct AdminKeys {
    /// Registered keys that belong to no visible admin, as far as known.
    pub unexplained: Vec<Vec<u8>>,
    /// Known keys of visible admins that the server does not have, as after
    /// a phone was restored.
    pub unregistered: Vec<Vec<u8>>,
    /// Visible admins whose key never arrived.
    pub without_key: usize,
}

impl AdminKeys {
    pub fn compare(state: &OpenedState, members: &[KnownMember]) -> Self {
        let registered = &state.admin_public_keys;

        let mut keys = Self::default();

        if registered.is_empty() {
            return keys;
        }

        let mut explained = HashSet::new();

        let admins: HashSet<i64> = state.state.admin_ids.iter().copied().collect();

        for admin in admins {
            let key = members
                .iter()
                .find(|member| member.contact_id == admin)
                .and_then(|member| member.group_public_key.as_ref());

            match key {
                Some(key) if registered.contains(key) => {
                    explained.insert(key);
                }
                Some(key) => keys.unregistered.push(key.clone()),
                None => keys.without_key += 1,
            }
        }

        keys.unexplained = registered
            .iter()
            .filter(|key| !explained.contains(key))
            .cloned()
            .collect();

        keys
    }

    /// How many keys certainly belong to no visible admin. Every admin whose
    /// registered key is not known here may explain one of the others.
    pub fn hidden(&self) -> usize {
        self.unexplained
            .len()
            .saturating_sub(self.unregistered.len() + self.without_key)
    }

    /// The key that a restored admin signs with now, and the one it replaces
    /// if there is no doubt about it.
    pub fn repair(&self) -> Option<KeyChange> {
        let add = self.unregistered.first()?;

        let replaced = match self.unexplained.as_slice() {
            [key] if self.unregistered.len() + self.without_key == 1 => Some(key),
            _ => None,
        };

        Some(KeyChange {
            add: Some(add.clone()),
            remove: replaced.cloned(),
        })
    }

    /// The next step of taking all rights from unexplained keys. `None` if
    /// nothing is left to do, or while one of them may belong to an admin
    /// whose key is missing.
    pub fn next_removal(&self) -> Option<KeyChange> {
        if self.without_key != 0 {
            return None;
        }

        Some(KeyChange {
            add: self.unregistered.first().cloned(),
            remove: Some(self.unexplained.first()?.clone()),
        })
    }
}

/// Whether this process has not tried yet to register this key. The server can
/// refuse one for good, and every refresh would ask it again.
pub(super) fn claim_key_repair(group_id: &str, key: &[u8]) -> bool {
    type GroupKeys = HashSet<(String, Vec<u8>)>;

    static TRIED: LazyLock<Mutex<GroupKeys>> = LazyLock::new(Mutex::default);

    TRIED
        .lock()
        .unwrap_or_else(|poisoned| poisoned.into_inner())
        .insert((group_id.to_owned(), key.to_vec()))
}

/// Deletes what still waits to be sent through this group to somebody who is
/// no longer in it. Runs in the transaction that takes them off the list, so
/// no crash can leave one without the other.
///
/// The notice of their removal still goes out, and so does the request to
/// delete a message they have. Media is taken back by the upload service, which
/// has to stop a running transfer first.
pub(super) async fn discard_messages_to_former_members(
    t: &mut Transaction<'_, Sqlite>, group_id: &str,
) -> Result<()> {
    let waiting = sqlx::query!(
        r#"SELECT r.receipt_id AS "receipt_id!", r.message AS "message!"
           FROM receipts r
           JOIN group_members gm ON gm.contact_id = r.contact_id
           WHERE gm.group_id = ? AND gm.member_state = 'leftGroup'"#,
        group_id,
    )
    .fetch_all(&mut **t)
    .await?;

    for receipt in waiting {
        if !carries_content_for(group_id, &receipt.message) {
            continue;
        }

        sqlx::query!(
            "DELETE FROM receipts WHERE receipt_id = ?",
            receipt.receipt_id
        )
        .execute(&mut **t)
        .await?;

        tracing::info!(
            group_id,
            receipt_id = receipt.receipt_id,
            "discarded a queued message to somebody who is no longer in the group"
        );
    }

    Ok(())
}

fn carries_content_for(group_id: &str, message: &[u8]) -> bool {
    let content = proto::Message::decode(message)
        .ok()
        .and_then(|envelope| envelope.encrypted_content)
        .and_then(|content| EncryptedContent::decode(content.as_slice()).ok());

    content.is_some_and(|content| {
        content.group_id.as_deref() == Some(group_id)
            && (content.text_message.is_some()
                || content.additional_data_message.is_some()
                || content.reaction.is_some()
                || content.typing_indicator.is_some()
                || content
                    .message_update
                    .is_some_and(|update| update.r#type == message_update::Type::EditText as i32))
    })
}
