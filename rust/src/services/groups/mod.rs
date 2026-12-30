/*
 * Copyright (c) 2026, Tobias Müller git@tsmr.eu
 *
 */

pub(crate) mod crypto;
pub(crate) mod model;
mod protection;
pub(crate) mod vacation;

use crate::api::groups::GroupApi;
use crate::api::messages::incoming::messages::{
    queue_encrypted_content, retransmit_queued_receipts,
};
use crate::api::messages::outgoing::send_c2c_message_to_contact;
use crate::api::proto::client::encrypted_content::GroupJoin;
use crate::api::proto::client::{
    self as proto, encrypted_appended_group_state, encrypted_content, EncryptedAppendedGroupState,
    EncryptedContent, EncryptedGroupState,
};
use crate::api::proto::http_requests::{append_group_state, AppendGroupState, NewGroupState};
use crate::api::server::Server;
use crate::bridge::api::ServerResult;
use crate::context::Context;
use crate::database::app::contacts::table::{Contact, UpdateContact};
use crate::database::app::groups::native::{
    GetGroupPublicKey, GetMissingGroupPublicKeys, GetUnjoinedGroups, Group, InsertGroup,
    InsertGroupHistory, InsertGroupMember, UpdateGroup, UpdateGroupMemberState,
};
use crate::error::{Result, TwonlyError};
use crate::services::messages::MessageService;
use crate::utils::{current_time, new_uuid_v4, start_of_local_day};
use model::GroupRecord;
use prost::Message;
use protection::{AdminKeys, OpenedState};
use rand::{RngCore, SeedableRng};
use std::collections::{BTreeSet, HashMap};
use std::sync::{Arc, LazyLock, Mutex};
use std::time::{Duration, Instant};

/// The message type of the chat entry that says a lost streak was restored.
pub(crate) const RESTORED_FLAMES_MESSAGE_TYPE: &str = "restoreFlameCounter";

/// The chat entry that says a key of no visible admin may change the group.
const UNKNOWN_ADMIN_KEY_ACTION: &str = "unknownAdminKey";

const DEFAULT_DELETE_MS: i64 = 86_400_000;

/// How long to wait before asking the same member for its group public key
/// again. A peer that cannot answer -- an old client, a member who never comes
/// online -- would otherwise be re-asked on every reconnect and every group
/// update.
const PUBLIC_KEY_REQUEST_INTERVAL: Duration = Duration::from_secs(24 * 60 * 60);

pub struct GroupService {
    ctx: Arc<Context>,
}

/// Serializes group-state refreshes per group.
///
/// A refresh reads the server state, may repair it through `update_remote`, and
/// only then writes it locally. Two refreshes running at once read the same
/// `version_id`, so the second repair is rejected by the group server with 409.
/// The single app-database connection used to serialize this by accident, back
/// when the fetch ran inside the transaction; taking the network out of the
/// transaction is what makes an explicit lock necessary.
///
/// Acquire this *before* a database connection and never while holding one:
/// the reverse order deadlocks against the one-connection pool.
static GROUP_STATE_LOCKS: LazyLock<Mutex<HashMap<String, Arc<tokio::sync::Mutex<()>>>>> =
    LazyLock::new(|| Mutex::new(HashMap::new()));

fn group_state_lock(group_id: &str) -> Arc<tokio::sync::Mutex<()>> {
    let mut locks = match GROUP_STATE_LOCKS.lock() {
        Ok(locks) => locks,
        Err(poisoned) => poisoned.into_inner(),
    };

    locks.entry(group_id.to_owned()).or_default().clone()
}

/// How many versions a group-state update chases before it gives up.
const STATE_UPDATE_ATTEMPTS: usize = 3;

/// The admin rights a state update grants or revokes alongside the new state.
#[derive(Debug, Default, PartialEq)]

struct KeyChange {
    add: Option<Vec<u8>>,
    remove: Option<Vec<u8>>,
}

/// A tidied group state that still has to reach the group server: without
/// those who left, and with the key a restored admin signs with now.
///
/// Every admin that reads the same state comes to the same one; whoever pushes
/// first wins, and the losers' rejections are of no consequence. It is carried
/// out of the transaction because pushing it is a network round trip and the
/// app database has one connection.
struct PendingTidying {
    group: GroupRecord,
    version_id: u64,
    state: EncryptedGroupState,
    keys: KeyChange,
}

/// How far a member got with leaving.
enum Departure {
    /// Admins leave by writing a list without themselves.
    IsAdmin,
    /// The server stored it, as this version.
    Announced(u64),
    /// Nothing to do. `listed` while the departure waits next to a list that
    /// still names the user.
    AlreadyOut { version: u64, listed: bool },
}

/// What applying a fetched group state leaves for after its transaction, where
/// network round trips are allowed again.
struct AppliedGroupState {
    updated: bool,
    tidying: Option<PendingTidying>,
    /// Members stored as `[Unknown]` contacts, whose usernames still have to
    /// be looked up.
    unknown_members: Vec<i64>,
}

/// When each member was last asked to resend its group public key.
///
/// Process-local on purpose: the point is to keep one session from re-asking a
/// silent peer on every reconnect, not to remember the attempt across restarts.
/// `force` bypasses it, so the user can always retry by opening the group.
static PUBLIC_KEY_REQUESTS: LazyLock<Mutex<HashMap<(String, i64), Instant>>> =
    LazyLock::new(|| Mutex::new(HashMap::new()));

/// When each group was last refreshed because a member disagreed with our view
/// of its membership: one it excludes wrote to it, or one it includes reported
/// not being in it.
///
/// Process-local for the same reason as [`PUBLIC_KEY_REQUESTS`]: it exists to
/// keep a busy group from refetching its state on every inbound message while
/// the server still reports the member as gone, not to remember across
/// restarts.
static STALE_MEMBERSHIP_REFRESHES: LazyLock<Mutex<HashMap<String, Instant>>> =
    LazyLock::new(|| Mutex::new(HashMap::new()));

/// Shortest gap between two refreshes prompted by the same group.
const STALE_MEMBERSHIP_REFRESH_INTERVAL: Duration = Duration::from_secs(300);

/// Records a refresh and reports whether it should be fetched at all.
/// The members `group_id` currently counts, as sending does: a row without a
/// state predates the states and is a member.
async fn active_member_ids(pool: &sqlx::SqlitePool, group_id: &str) -> Result<BTreeSet<i64>> {
    Ok(sqlx::query_scalar::<_, i64>(
        "SELECT contact_id FROM group_members WHERE group_id = ? AND (member_state IS NULL OR \
         member_state != 'leftGroup')",
    )
    .bind(group_id)
    .fetch_all(pool)
    .await?
    .into_iter()
    .collect())
}

fn claim_stale_membership_refresh(group_id: &str) -> bool {
    let mut refreshes = match STALE_MEMBERSHIP_REFRESHES.lock() {
        Ok(refreshes) => refreshes,
        Err(poisoned) => poisoned.into_inner(),
    };

    let now = Instant::now();

    if refreshes
        .get(group_id)
        .is_some_and(|at| now.duration_since(*at) < STALE_MEMBERSHIP_REFRESH_INTERVAL)
    {
        return false;
    }

    refreshes.insert(group_id.to_owned(), now);

    true
}

/// Records a request and reports whether it should be sent at all.
fn claim_public_key_request(group_id: &str, contact_id: i64, force: bool) -> bool {
    let mut requests = match PUBLIC_KEY_REQUESTS.lock() {
        Ok(requests) => requests,
        Err(poisoned) => poisoned.into_inner(),
    };

    let key = (group_id.to_owned(), contact_id);

    let now = Instant::now();

    if !force
        && requests
            .get(&key)
            .is_some_and(|sent| now.duration_since(*sent) < PUBLIC_KEY_REQUEST_INTERVAL)
    {
        return false;
    }

    requests.insert(key, now);

    true
}

/// Claims a membership repair by rotating the receipt it refers to, and
/// returns its new ID. A delayed error for an already retried or acknowledged
/// receipt must not create a new invitation. Check the group too: receipt
/// ownership alone is not sufficient.
async fn retry_membership_receipt(
    t: &mut sqlx::Transaction<'_, sqlx::Sqlite>, from_user_id: i64, group_id: &str,
    related_receipt_id: &str,
) -> Result<Option<String>> {
    let message = sqlx::query_scalar!(
        "SELECT message FROM receipts WHERE receipt_id = ? AND contact_id = ?",
        related_receipt_id,
        from_user_id,
    )
    .fetch_optional(&mut **t)
    .await?;

    let Some(message) = message else {
        return Ok(None);
    };

    let envelope = proto::Message::decode(message.as_slice())?;

    let Some(content) = envelope.encrypted_content else {
        return Ok(None);
    };

    if EncryptedContent::decode(content.as_slice())?
        .group_id
        .as_deref()
        != Some(group_id)
    {
        return Ok(None);
    }

    let new_receipt_id = new_uuid_v4();

    sqlx::query!(
        r#"UPDATE receipts
               SET receipt_id = ?,
                   mark_for_retry = ?,
                   retry_count = retry_count + 1,
                   ack_by_server_at = NULL
               WHERE receipt_id = ? AND contact_id = ?"#,
        new_receipt_id,
        current_time().timestamp(),
        related_receipt_id,
        from_user_id,
    )
    .execute(&mut **t)
    .await?;

    Ok(Some(new_receipt_id))
}

/// Whether an invitation to `group_id` is still queued for the contact, that
/// is, not yet acknowledged by them.
async fn group_create_pending<'e, E>(executor: E, contact_id: i64, group_id: &str) -> Result<bool>
where
    E: sqlx::Executor<'e, Database = sqlx::Sqlite>,
{
    let messages = sqlx::query_scalar!(
        "SELECT message FROM receipts WHERE contact_id = ?",
        contact_id,
    )
    .fetch_all(executor)
    .await?;

    Ok(messages.iter().any(|message| {
        proto::Message::decode(message.as_slice())
            .ok()
            .and_then(|envelope| envelope.encrypted_content)
            .and_then(|content| EncryptedContent::decode(content.as_slice()).ok())
            .is_some_and(|content| {
                content.group_create.is_some() && content.group_id.as_deref() == Some(group_id)
            })
    }))
}

impl GroupService {
    pub async fn on_connected(&self) -> Result<()> {
        self.settle_deliberate_departures().await?;

        self.fetch_group_states_for_unjoined_groups().await?;

        self.fetch_missing_group_public_keys(None, false).await?;

        self.sync_flame_counters(None).await
    }

    /// Tells each peer where their shared streak stands. Normally at most once
    /// per day per chat; `force_for_group` overrides that guard and asks the
    /// peer to take our value, which is how a restore reaches the other side.
    pub(crate) async fn sync_flame_counters(&self, force_for_group: Option<&str>) -> Result<()> {
        let db = self.ctx.app_db.read().await.clone();

        let groups = Group::flame_sync_candidates(&db.pool).await?;

        if groups.is_empty() {
            return Ok(());
        }

        let best_friend_id = Group::best_friend_group_id(&db.pool).await?;

        let states = Group::flame_states(&db.pool, None).await?;

        let now = current_time().timestamp();

        let start_today = start_of_local_day()?;

        for group in groups {
            let Some(changed) = group.last_flame_counter_change else {
                continue;
            };

            let forced = force_for_group == Some(group.group_id.as_str());

            if changed < start_today {
                continue;
            }

            if !forced
                && group
                    .last_flame_sync
                    .is_some_and(|sync| sync >= start_today)
            {
                continue;
            }

            let is_best_friend = best_friend_id.as_deref() == Some(group.group_id.as_str());

            // The stored column can still hold a streak that today's derivation
            // has already let expire, so send what the user actually sees.
            let counter = states.get(&group.group_id).map_or(0, |state| state.counter);

            // A forced sync carries a value the user just chose, however small.
            if counter <= 2 && !is_best_friend && !forced {
                continue;
            }

            let carried_over_days = if forced {
                Group::carried_over_days(&db.pool, &group.group_id).await?
            } else {
                None
            };

            MessageService::new(&self.ctx)
                .send_to_group(
                    group.group_id.clone(),
                    EncryptedContent {
                        flame_sync: Some(encrypted_content::FlameSync {
                            flame_counter: counter,
                            last_flame_counter_change: changed * 1000,
                            best_friend: is_best_friend,
                            force_update: forced,
                            carried_over_days,
                        }),
                        ..Default::default()
                    }
                    .encode_to_vec(),
                    None,
                    false,
                )
                .await?;

            Group::set_last_flame_sync(&db.pool, &group.group_id, now).await?;
        }

        Ok(())
    }

    /// Puts a lost streak back, tells the chat it happened, and pushes the
    /// restored value to the peer so both sides agree again.
    pub(crate) async fn restore_flames(&self, group_id: String) -> Result<bool> {
        let database = self.ctx.app_db.read().await.clone();

        let mut transaction = database.pool.begin().await?;

        let restored = Group::restore_flames(&mut transaction, &group_id).await?;

        transaction.commit().await?;

        let Some(restored) = restored else {
            return Ok(false);
        };

        let data = proto::AdditionalMessageData {
            r#type: proto::additional_message_data::Type::RestoredFlameCounter as i32,
            link: None,
            contacts: Vec::new(),
            restored_flame_counter: Some(restored),
            ask_about_user_id: None,
            webxdc_app: None,
            webxdc_update: None,
            webxdc_origin: None,
            webxdc_sync: None,
            webxdc_sync_request: None,
            sticker: None,
            live_location: None,
            vacation: None,
            photo_location: None,
            story_expires_at_ms: None,
        }
        .encode_to_vec();

        MessageService::new(&self.ctx)
            .insert_and_send_additional_data(
                group_id.clone(),
                RESTORED_FLAMES_MESSAGE_TYPE.into(),
                data,
                false,
            )
            .await?;

        self.sync_flame_counters(Some(&group_id)).await?;

        Ok(true)
    }

    /// Imports a streak from another app into a new direct chat, then forces
    /// it onto the peer so both sides show the same number. Returns `false`
    /// when the chat cannot import.
    pub(crate) async fn carry_over_flames(&self, group_id: String, days: i64) -> Result<bool> {
        let database = self.ctx.app_db.read().await.clone();

        let mut transaction = database.pool.begin().await?;

        let done = Group::carry_over_flames(
            &mut transaction,
            &group_id,
            days,
            current_time().timestamp(),
        )
        .await?;

        transaction.commit().await?;

        if !done {
            return Ok(false);
        }

        self.sync_flame_counters(Some(&group_id)).await?;

        Ok(true)
    }

    pub fn new(ctx: &Arc<Context>) -> Self {
        Self { ctx: ctx.clone() }
    }

    /// Repairs a group after a peer reported that it does not know the group.
    ///
    /// Owns its transaction instead of borrowing the inbound one: the refresh
    /// below reaches the group server, which must not happen while the single
    /// app-database connection is held.
    pub(crate) async fn handle_membership_error(
        &self, from_user_id: i64, group_id: String, related_receipt_id: String,
    ) -> Result<()> {
        // Every message the peer could not place reports it separately, often a
        // dozen at once, and one refresh serves all of them.
        if claim_stale_membership_refresh(&group_id) {
            let _ = self.fetch_group_state(group_id.clone()).await;
        }

        let database = self.ctx.app_db.read().await.clone();

        let mut transaction = database.pool.begin().await?;

        let t = &mut transaction;

        let Some(retried_receipt_id) =
            retry_membership_receipt(t, from_user_id, &group_id, &related_receipt_id).await?
        else {
            tracing::info!(
                group_id,
                from_user_id,
                related_receipt_id,
                "ignoring an obsolete or unrelated group membership error"
            );

            return Ok(());
        };

        let group = GroupRecord::load_in_transaction(t, &group_id).await?;

        // A member row without a state predates the states and is a member, as
        // it is for sending.
        let is_still_member = sqlx::query_scalar!(
            r#"SELECT EXISTS(
                SELECT 1 FROM group_members
                WHERE group_id = ? AND contact_id = ?
                  AND (member_state IS NULL OR member_state != 'leftGroup')
            )"#,
            group_id,
            from_user_id,
        )
        .fetch_one(&mut **t)
        .await?
            != 0;

        if is_still_member {
            // One invitation answers every report; the queue still holds it
            // until the peer acknowledges it.
            if !group_create_pending(&mut **t, from_user_id, &group_id).await? {
                queue_encrypted_content(
                    t,
                    from_user_id,
                    EncryptedContent {
                        group_id: Some(group_id.clone()),
                        group_create: Some(encrypted_content::GroupCreate {
                            state_key: group.state_key()?.to_vec(),
                            group_public_key: group.identity()?.identity_key().serialize().to_vec(),
                            group_name: Some(group.group_name.clone()),
                            is_repair: Some(true),
                        }),
                        ..Default::default()
                    },
                    true,
                )
                .await?;
            }

            // The queue goes out oldest first, so the retried message would
            // reach the peer ahead of the invitation and fail once more. Held
            // for the resend window, it follows the invitation instead.
            let now = current_time().timestamp();

            sqlx::query!(
                "UPDATE receipts SET ack_by_server_at = COALESCE(ack_by_server_at, ?), last_retry \
                 = ? WHERE receipt_id = ?",
                now,
                now,
                retried_receipt_id,
            )
            .execute(&mut **t)
            .await?;
        }

        transaction.commit().await?;

        Ok(())
    }

    pub async fn create_group(&self, group_name: String, member_ids: Vec<i64>) -> Result<bool> {
        let local = self.ctx.user_id().await?;

        let group_id = new_uuid_v4();

        let mut key = vec![0; 32];

        rand::rng().fill_bytes(&mut key);

        let identity = self
            .ctx
            .key_manager
            .lock()
            .await
            .main_key
            .derive_group_identity(&group_id)?;

        let members: Vec<i64> = std::iter::once(local)
            .chain(member_ids.iter().copied())
            .collect::<BTreeSet<_>>()
            .into_iter()
            .collect();

        let group_state = EncryptedGroupState {
            member_ids: members,
            admin_ids: vec![local],
            group_name: group_name.clone(),
            delete_messages_after_milliseconds: Some(DEFAULT_DELETE_MS),
            padding: vec![],
        };

        GroupApi::create(NewGroupState {
            group_id: group_id.clone(),
            version_id: 1,
            encrypted_group_state: crypto::encrypt(&key, &group_state.encode_to_vec())?,
            public_key: identity.identity_key().serialize().to_vec(),
        })
        .await?;

        let db = self.ctx.app_db.read().await.clone();

        let mut tr = db.pool.begin().await?;

        let serialized_identity = identity.serialize().to_vec();

        InsertGroup::builder()
            .group_id(group_id.clone())
            .group_name(group_name.clone())
            .state_encryption_key(key.clone())
            .my_group_private_key(serialized_identity)
            .build()
            .execute(&mut tr)
            .await?;

        for id in member_ids {
            InsertGroupMember::builder()
                .group_id(group_id.clone())
                .contact_id(id)
                .member_state("normal".into())
                .build()
                .execute(&mut tr)
                .await?;
        }

        Self::history(&mut tr, &group_id, "createdGroup", None, None, None).await?;

        tr.commit().await?;

        MessageService::new(&self.ctx)
            .send_to_group(
                group_id.clone(),
                EncryptedContent {
                    group_create: Some(encrypted_content::GroupCreate {
                        state_key: key,
                        group_public_key: identity.identity_key().serialize().to_vec(),
                        group_name: Some(group_name),
                        is_repair: None,
                    }),
                    ..Default::default()
                }
                .encode_to_vec(),
                None,
                true,
            )
            .await?;

        Ok(true)
    }

    /// Refreshes one group from the group server.
    ///
    /// The round-trip happens before the transaction opens, under the group's
    /// [`group_state_lock`]. The app database allows a single connection, so
    /// holding it across network I/O starves every other database user until
    /// the acquire timeout and surfaces as `pool timed out while waiting for an
    /// open connection`.
    pub async fn fetch_group_state(&self, group_id: String) -> Result<bool> {
        let lock = group_state_lock(&group_id);

        let _guard = lock.lock().await;

        let is_direct_chat = {
            let database = self.ctx.app_db.read().await.clone();

            sqlx::query_scalar!(
                "SELECT is_direct_chat FROM groups WHERE group_id = ?",
                group_id
            )
            .fetch_optional(&database.pool)
            .await?
            .unwrap_or(0)
                != 0
        };

        if is_direct_chat {
            tracing::warn!(group_id, "not fetching a group state for a direct chat");

            return Ok(false);
        }

        // Taken under the group lock, so the comparison below sees only what
        // this refresh changed.
        let active_before = {
            let database = self.ctx.app_db.read().await.clone();

            active_member_ids(&database.pool, &group_id).await?
        };

        let server = GroupApi::fetch_group_state(&group_id).await;

        let database = self.ctx.app_db.read().await.clone();

        // Without an answer, ask again after the next connect. An answer that
        // cannot be applied is one, and would be the same next time.
        let pending = server.is_err();

        sqlx::query!(
            "UPDATE groups SET refresh_pending = ?1 WHERE group_id = ?2 AND refresh_pending != ?1",
            pending,
            group_id,
        )
        .execute(&database.pool)
        .await?;

        let server = server?;

        let mut t = database.pool.begin().await?;

        let AppliedGroupState {
            updated,
            tidying,
            unknown_members,
        } = self
            .apply_fetched_group_state(&mut t, &group_id, server)
            .await?;

        t.commit().await?;

        if let Err(error) = self
            .release_messages_from_new_members(&database.pool, &group_id, &active_before)
            .await
        {
            tracing::warn!(
                group_id,
                %error,
                "could not retry messages from new group members"
            );
        }

        // An OS upload may already hold an immutable manifest from before
        // this membership change. Abandon it before rebuilding its recipients.
        crate::services::direct_media_upload::DirectMediaUploadService::new(&self.ctx)
            .reconcile_group_recipients(Some(&group_id))
            .await?;

        if let Some(tidying) = tidying {
            // Every admin that reads the same leave-append folds it away, and
            // the group server takes whichever gets there first. A rejection
            // means another admin already did the work, so the state this
            // refresh applied stands either way and the next refresh reads the
            // folded version.
            if let Err(error) = GroupApi::update_remote(
                &tidying.group,
                tidying.version_id,
                &tidying.state,
                tidying.keys.add,
                tidying.keys.remove,
            )
            .await
            {
                tracing::warn!(group_id, %error, "tidied group state was not accepted");
            }
        }

        // Before the flush below: a member whose account is gone gets marked
        // deleted here, which drops the key request queued for them.
        if !unknown_members.is_empty() {
            if let Err(error) = Server::refresh_usernames(&self.ctx, unknown_members).await {
                tracing::warn!(group_id, %error, "could not look up new group members");
            }
        }

        // `apply_state` may have queued public-key requests. Nothing else
        // flushes them here -- this is not an inbound-message path -- and they
        // would otherwise wait for the next reconnect.
        let ctx = self.ctx.clone();

        crate::database::lifecycle::spawn(async move {
            if let Err(error) = retransmit_queued_receipts(&ctx).await {
                tracing::warn!("failed to flush messages queued by a group refresh: {error}");
            }
        });

        Ok(updated)
    }

    /// Retries, right away, what members this refresh listed for the first
    /// time sent before this device knew them.
    ///
    /// The inbound membership check parks a message from a sender the group
    /// does not list yet, rather than refusing it: someone added to a group
    /// usually receives the invitation and the first messages in one mailbox
    /// page, before the refresh that names the other members has run. Their
    /// backoff would hold those messages for a minute or more; the refresh
    /// that settles the question releases them instead.
    async fn release_messages_from_new_members(
        &self, pool: &sqlx::SqlitePool, group_id: &str, active_before: &BTreeSet<i64>,
    ) -> Result<()> {
        let active_after = active_member_ids(pool, group_id).await?;

        let now = current_time().timestamp();

        let mut released = 0;

        for member in active_after.difference(active_before) {
            released += crate::database::app::receipts::table::Receipt::release_parked_from(
                pool, *member, now,
            )
            .await?;
        }

        if released > 0 {
            tracing::info!(
                group_id,
                released,
                "retrying messages parked until their senders joined the group"
            );

            crate::api::messages::incoming::spawn_parked_message_retry(&self.ctx);
        }

        Ok(())
    }

    /// Applies a group state that has already been fetched. Database work
    /// only: the admin-side compaction of leave-appends and the lookup of
    /// unknown members are handed back to the caller instead of done from here,
    /// because they are network round trips and this runs while the caller
    /// holds the app database's one connection.
    async fn apply_fetched_group_state(
        &self, t: &mut sqlx::Transaction<'_, sqlx::Sqlite>, group_id: &str,
        server: Option<crate::api::proto::http_requests::GroupState>,
    ) -> Result<AppliedGroupState> {
        let group = GroupRecord::load_in_transaction(t, group_id).await?;

        let Some(server) = server else {
            sqlx::query!(
                "UPDATE groups SET left_group = 1, left_in_version = NULL, unknown_admin_keys = 0 \
                 WHERE group_id = ?",
                group_id,
            )
            .execute(&mut **t)
            .await?;

            return Ok(AppliedGroupState {
                updated: false,
                tidying: None,
                unknown_members: Vec::new(),
            });
        };

        let local_user_id = self.ctx.user_id().await?;

        let members = protection::known_members(&mut **t, &group, local_user_id).await?;

        let mut opened = protection::open(&group, &members, server)?;

        // Whoever left stays out while the list still names them: an older app
        // may have overwritten the departure. Only a list that names them after
        // one that did not is a new membership.
        if group.left_in_version.is_some() {
            if opened.written.member_ids.contains(&local_user_id) {
                opened.state.member_ids.retain(|id| *id != local_user_id);

                opened.state.admin_ids.retain(|id| *id != local_user_id);
            } else {
                sqlx::query!(
                    "UPDATE groups SET left_in_version = NULL WHERE group_id = ?",
                    group_id,
                )
                .execute(&mut **t)
                .await?;
            }
        }

        let admin_keys = AdminKeys::compare(&opened, &members);

        Self::note_unknown_admin_keys(t, group_id, admin_keys.hidden()).await?;

        let tidying = Self::tidying(&group, &opened, &admin_keys, local_user_id)?;

        let unknown_members = self
            .apply_state(t, group_id, opened.version_id as i64, &opened.state)
            .await?;

        Ok(AppliedGroupState {
            updated: true,
            tidying,
            unknown_members,
        })
    }

    /// What this device, as an admin, has to write back after reading a state.
    fn tidying(
        group: &GroupRecord, opened: &OpenedState, admin_keys: &AdminKeys, local_user_id: i64,
    ) -> Result<Option<PendingTidying>> {
        let own_key = group.identity()?.identity_key().serialize();

        let registered = &opened.admin_public_keys;

        // The server refuses an update signed with a key it does not have.
        let may_write = opened.state.admin_ids.contains(&local_user_id)
            && (registered.is_empty()
                || registered
                    .iter()
                    .any(|key| key.as_slice() == own_key.as_ref()));

        if !may_write {
            return Ok(None);
        }

        let keys = admin_keys.repair().filter(|keys| {
            keys.add
                .as_ref()
                .is_some_and(|key| protection::claim_key_repair(&group.group_id, key))
        });

        if keys.is_none() && opened.state == opened.written {
            return Ok(None);
        }

        Ok(Some(PendingTidying {
            group: group.clone(),
            version_id: opened.version_id,
            state: opened.state.clone(),
            keys: keys.unwrap_or_default(),
        }))
    }

    /// Stores how many keys belong to no visible admin, and puts a notice into
    /// the chat when the first one appears.
    async fn note_unknown_admin_keys(
        t: &mut sqlx::Transaction<'_, sqlx::Sqlite>, group_id: &str, count: usize,
    ) -> Result<()> {
        let count = count as i64;

        let before = sqlx::query_scalar!(
            "SELECT unknown_admin_keys FROM groups WHERE group_id = ?",
            group_id,
        )
        .fetch_one(&mut **t)
        .await?;

        if before == count {
            return Ok(());
        }

        sqlx::query!(
            "UPDATE groups SET unknown_admin_keys = ? WHERE group_id = ?",
            count,
            group_id,
        )
        .execute(&mut **t)
        .await?;

        if before == 0 {
            tracing::warn!(
                group_id,
                count,
                "keys of no visible admin may change the group"
            );

            Self::history(t, group_id, UNKNOWN_ADMIN_KEY_ACTION, None, None, None).await?;
        }

        Ok(())
    }

    /// How many keys may change the group that belong to none of its admins.
    pub async fn unknown_admin_keys(&self, group_id: &str) -> Result<i64> {
        let database = self.ctx.app_db.read().await.clone();

        Ok(sqlx::query_scalar!(
            "SELECT unknown_admin_keys FROM groups WHERE group_id = ?",
            group_id,
        )
        .fetch_optional(&database.pool)
        .await?
        .unwrap_or(0))
    }

    /// Takes the right to change the group from every key that belongs to none
    /// of its admins. `false` while the key of a visible admin is missing: one
    /// of the others may be theirs.
    pub async fn remove_unknown_admin_keys(&self, group_id: String) -> Result<bool> {
        let (db, group) = self.load_group(&group_id).await?;

        let user_id = self.ctx.user_id().await?;

        let members = protection::known_members(&db.pool, &group, user_id).await?;

        // The server takes one key per update.
        loop {
            let mut complete = false;

            let written = self
                .update_state_with_retry(&group, |opened| {
                    let keys = AdminKeys::compare(opened, &members);

                    complete = keys.unexplained.is_empty();

                    Ok(keys.next_removal())
                })
                .await?;

            if written.is_none() {
                self.fetch_group_state(group_id).await?;

                return Ok(complete);
            }
        }
    }

    /// Reads the current state for a change: without those who left since the
    /// list was written, as the change would bring them back.
    async fn load_state(&self, group: &GroupRecord) -> Result<OpenedState> {
        let server = GroupApi::fetch_group_state(&group.group_id)
            .await?
            .ok_or_else(|| TwonlyError::Generic("group state does not exist".into()))?;

        let user_id = self.ctx.user_id().await?;

        let database = self.ctx.app_db.read().await.clone();

        let members = protection::known_members(&database.pool, group, user_id).await?;

        protection::open(group, &members, server)
    }

    /// Reads the group state, applies `change`, and writes it back, re-reading
    /// and re-applying while the group server rejects the write as stale.
    ///
    /// The server accepts an update only against the version it currently
    /// holds, so two admins acting at once -- or one racing the compaction a
    /// member's leave-append triggers -- leave the loser holding a state the
    /// server has already moved past. The loser's intent is still valid; only
    /// the version it was expressed against is not. That is why `change` is a
    /// function of the state rather than a finished state: it can simply be
    /// applied again to the version that won.
    ///
    /// `change` returning `None` means there is nothing left to write, which
    /// this reports back as `None`. Otherwise it answers the version it wrote.
    async fn update_state_with_retry(
        &self, group: &GroupRecord,
        mut change: impl FnMut(&mut OpenedState) -> Result<Option<KeyChange>>,
    ) -> Result<Option<u64>> {
        let mut attempt = 1;

        loop {
            let mut opened = self.load_state(group).await?;

            let Some(keys) = change(&mut opened)? else {
                return Ok(None);
            };

            let version = opened.version_id;

            match GroupApi::update_remote(group, version, &opened.state, keys.add, keys.remove)
                .await
            {
                Ok(()) => return Ok(Some(version + 1)),
                Err(TwonlyError::GroupStateConflict) if attempt < STATE_UPDATE_ATTEMPTS => {
                    attempt += 1;

                    tracing::info!(
                        group_id = group.group_id,
                        attempt,
                        "group state moved on while updating it, applying the change again"
                    );
                }
                Err(error) => return Err(error),
            }
        }
    }

    pub async fn update_group_name(&self, group_id: String, name: String) -> Result<bool> {
        let (db, g) = self.load_group(&group_id).await?;

        let version = self
            .update_state_with_retry(&g, |opened| {
                opened.state.group_name = name.clone();

                Ok(Some(KeyChange::default()))
            })
            .await?;

        self.announce(
            &group_id,
            "updatedGroupName",
            None,
            Some(name.clone()),
            None,
            version,
        )
        .await?;

        let mut tr = db.pool.begin().await?;

        Self::history(
            &mut tr,
            &group_id,
            "updatedGroupName",
            None,
            Some(&name),
            None,
        )
        .await?;

        tr.commit().await?;

        self.fetch_group_state(group_id).await
    }

    pub async fn update_chat_deletion_time(&self, group_id: String, ms: i64) -> Result<bool> {
        let (db, g) = self.load_group(&group_id).await?;

        let version = self
            .update_state_with_retry(&g, |opened| {
                opened.state.delete_messages_after_milliseconds = Some(ms);

                Ok(Some(KeyChange::default()))
            })
            .await?;

        self.announce(
            &group_id,
            "changeDisplayMaxTime",
            None,
            None,
            Some(ms),
            version,
        )
        .await?;

        let mut tr = db.pool.begin().await?;

        Self::history(
            &mut tr,
            &group_id,
            "changeDisplayMaxTime",
            None,
            None,
            Some(ms),
        )
        .await?;

        tr.commit().await?;

        self.fetch_group_state(group_id).await
    }

    /// Resolves the group public key a member signs its group-state appends
    /// with. Our own key lives in the group record; everyone else's arrives
    /// through `group_join` and may still be missing.
    async fn member_public_key(
        &self, db: &Arc<crate::database::app::AppDatabase>, group: &GroupRecord, group_id: &str,
        contact_id: i64,
    ) -> Result<Vec<u8>> {
        if contact_id == self.ctx.user_id().await? {
            return Ok(group.identity()?.identity_key().serialize().to_vec());
        }

        GetGroupPublicKey::builder()
            .group_id(group_id.to_owned())
            .contact_id(contact_id)
            .build()
            .fetch_pool(&db.pool)
            .await?
            .ok_or_else(|| {
                TwonlyError::Generic(format!(
                    "group public key for contact {contact_id} not found"
                ))
            })
    }

    pub async fn manage_admin(
        &self, group_id: String, contact_id: i64, remove: bool,
    ) -> Result<bool> {
        let (db, g) = self.load_group(&group_id).await?;

        let public_key = self
            .member_public_key(&db, &g, &group_id, contact_id)
            .await?;

        let kind = if remove {
            "demoteToMember"
        } else {
            "promoteToAdmin"
        };

        let version = self
            .update_state_with_retry(&g, |opened| {
                let state = &mut opened.state;

                if remove {
                    state.admin_ids.retain(|x| *x != contact_id)
                } else if !state.admin_ids.contains(&contact_id) {
                    state.admin_ids.push(contact_id)
                };

                Ok(Some(KeyChange {
                    add: (!remove).then(|| public_key.clone()),
                    remove: remove.then(|| public_key.clone()),
                }))
            })
            .await?;

        self.announce(&group_id, kind, Some(contact_id), None, None, version)
            .await?;

        let mut tr = db.pool.begin().await?;

        Self::history(&mut tr, &group_id, kind, Some(contact_id), None, None).await?;

        tr.commit().await?;

        self.fetch_group_state(group_id).await
    }

    pub async fn add_members(&self, group_id: String, ids: Vec<i64>) -> Result<bool> {
        let (db, g) = self.load_group(&group_id).await?;

        let version = self
            .update_state_with_retry(&g, |opened| {
                let state = &mut opened.state;

                for id in &ids {
                    if !state.member_ids.contains(id) {
                        state.member_ids.push(*id)
                    }
                }

                Ok(Some(KeyChange::default()))
            })
            .await?;

        let identity = g.identity()?;

        for id in ids {
            self.announce(&group_id, "addMember", Some(id), None, None, version)
                .await?;

            let mut tr = db.pool.begin().await?;

            Self::history(&mut tr, &group_id, "addMember", Some(id), None, None).await?;

            tr.commit().await?;

            send_c2c_message_to_contact()
                .ctx(&self.ctx)
                .contact_id(id)
                .encrypted_content(
                    EncryptedContent {
                        group_id: Some(group_id.clone()),
                        group_create: Some(encrypted_content::GroupCreate {
                            state_key: g.state_key()?.to_vec(),
                            group_public_key: identity.identity_key().serialize().to_vec(),
                            group_name: Some(g.group_name.clone()),
                            is_repair: None,
                        }),
                        ..Default::default()
                    }
                    .encode_to_vec(),
                )
                .call()
                .await?;
        }

        self.fetch_group_state(group_id).await
    }

    /// Removes a member from the group.
    ///
    /// The member's group public key is only needed to revoke an admin's
    /// signing rights, so a plain member can be removed without it. That
    /// matters: a key that never arrived would otherwise make the member
    /// unremovable.
    pub async fn remove_member(&self, group_id: String, contact_id: i64) -> Result<bool> {
        let (db, g) = self.load_group(&group_id).await?;

        // Looked up before the state is read so the change below stays a plain
        // function of it. A member who is not an admin never has this key
        // consulted, which is what keeps one that never arrived from making
        // them unremovable.
        let public_key = self
            .member_public_key(&db, &g, &group_id, contact_id)
            .await
            .ok();

        let removed = self
            .update_state_with_retry(&g, |opened| {
                let state = &mut opened.state;

                if !state.member_ids.contains(&contact_id) {
                    return Ok(None);
                }

                state.member_ids.retain(|x| *x != contact_id);

                let was_admin = state.admin_ids.contains(&contact_id);

                state.admin_ids.retain(|x| *x != contact_id);

                if !was_admin {
                    return Ok(Some(KeyChange::default()));
                }

                let revoked = public_key.clone().ok_or_else(|| {
                    TwonlyError::Generic(format!(
                        "group public key for contact {contact_id} not found"
                    ))
                })?;

                Ok(Some(KeyChange {
                    add: None,
                    remove: Some(revoked),
                }))
            })
            .await?;

        if removed.is_none() {
            // Somebody else already took them out of the group.
            return Ok(true);
        }

        self.announce(
            &group_id,
            "removedMember",
            Some(contact_id),
            None,
            None,
            removed,
        )
        .await?;

        let mut tr = db.pool.begin().await?;

        Self::history(
            &mut tr,
            &group_id,
            "removedMember",
            Some(contact_id),
            None,
            None,
        )
        .await?;

        if contact_id == self.ctx.user_id().await? {
            Self::mark_left(&mut tr, &group_id, removed).await?;
        }

        tr.commit().await?;

        self.fetch_group_state(group_id).await
    }

    pub async fn leave_group(&self, group_id: String) -> Result<bool> {
        let (db, group) = self.load_group(&group_id).await?;

        let user_id = self.ctx.user_id().await?;

        let left_in_version = match self.append_departure(&group, user_id).await? {
            Departure::IsAdmin => return self.remove_member(group_id, user_id).await,
            Departure::Announced(version) => Some(version),
            Departure::AlreadyOut { version, listed } => listed.then_some(version),
        };

        self.announce(&group_id, "leftGroup", None, None, None, left_in_version)
            .await?;

        let mut tr = db.pool.begin().await?;

        Self::history(&mut tr, &group_id, "leftGroup", None, None, None).await?;

        Self::mark_left(&mut tr, &group_id, left_in_version).await?;

        tr.commit().await?;

        Ok(true)
    }

    async fn mark_left(
        t: &mut sqlx::Transaction<'_, sqlx::Sqlite>, group_id: &str, left_in_version: Option<u64>,
    ) -> Result<()> {
        let left_in_version = left_in_version.map(|version| version as i64);

        sqlx::query!(
            "UPDATE groups SET left_group = 1, left_in_version = ? WHERE group_id = ?",
            left_in_version,
            group_id,
        )
        .execute(&mut **t)
        .await?;

        Ok(())
    }

    /// Tells the group server that this user leaves.
    ///
    /// The append is addressed to the version the server holds right now, not
    /// to the local mirror of it: an admin promoting somebody, or anyone else's
    /// leave, moves the group on without this member having refreshed, and the
    /// server rejects an append that does not follow its current version.
    /// Reading it here is also what decides which way out of the group applies.
    async fn append_departure(&self, group: &GroupRecord, user_id: i64) -> Result<Departure> {
        let identity = group.identity()?;

        let public_key = identity.identity_key().serialize().to_vec();

        let mut attempt = 1;

        loop {
            let opened = self.load_state(group).await?;

            if opened.state.admin_ids.contains(&user_id) {
                return Ok(Departure::IsAdmin);
            }

            let version = opened.version_id;

            if !opened.state.member_ids.contains(&user_id) {
                return Ok(Departure::AlreadyOut {
                    version,
                    listed: opened.written.member_ids.contains(&user_id),
                });
            }

            let append = EncryptedAppendedGroupState {
                r#type: encrypted_appended_group_state::Type::LeftGroup as i32,
            };

            let append_tbs = append_group_state::AppendTbs {
                encrypted_group_state_append: crypto::encrypt(
                    group.state_key()?,
                    &append.encode_to_vec(),
                )?,
                public_key: public_key.clone(),
                group_id: group.group_id.clone(),
                nonce: GroupApi::get_challenge(&public_key).await?,
            };

            let mut rng = rand::rngs::StdRng::from_os_rng();

            let signature = identity
                .private_key()
                .calculate_signature(&append_tbs.encode_to_vec(), &mut rng)
                .map_err(|error| TwonlyError::Signal(error.to_string()))?
                .into_vec();

            match GroupApi::append(AppendGroupState {
                signature,
                append_tbs: Some(append_tbs),
                version_id: version + 1,
            })
            .await
            {
                Ok(()) => return Ok(Departure::Announced(version + 1)),
                Err(TwonlyError::GroupStateConflict) if attempt < STATE_UPDATE_ATTEMPTS => {
                    attempt += 1;

                    tracing::info!(
                        group_id = group.group_id,
                        attempt,
                        "group state moved on while leaving it, appending to the new version"
                    );
                }
                Err(error) => return Err(error),
            }
        }
    }

    /// Leaves a group once more that this user already left, if its list still
    /// names them: somebody overwrote their departure.
    pub async fn leave_again(&self, group_id: String) -> Result<()> {
        let (db, group) = self.load_group(&group_id).await?;

        // Added again meanwhile, or never left on purpose.
        if group.left_in_version.is_none() {
            return Ok(());
        }

        let departure = self
            .append_departure(&group, self.ctx.user_id().await?)
            .await?;

        let left_in_version = match departure {
            // Leaving took the admin rights away, so this is a new membership,
            // and its invitation is on the way.
            Departure::IsAdmin | Departure::AlreadyOut { listed: true, .. } => return Ok(()),
            Departure::AlreadyOut { listed: false, .. } => None,
            Departure::Announced(version) => Some(version),
        };

        let mut tr = db.pool.begin().await?;

        Self::mark_left(&mut tr, &group_id, left_in_version).await?;

        tr.commit().await?;

        if left_in_version.is_some() {
            self.announce(&group_id, "leftGroup", None, None, None, left_in_version)
                .await?;
        }

        Ok(())
    }

    /// Schedules [`Self::leave_again`]. The sender of the invitation decides
    /// how often this runs, so it shares the interval of
    /// [`Self::spawn_stale_membership_refresh`].
    pub fn spawn_leave_again(ctx: &Arc<Context>, group_id: String) {
        if !claim_stale_membership_refresh(&group_id) {
            return;
        }

        let ctx = ctx.clone();

        crate::database::lifecycle::spawn(async move {
            if let Err(error) = Self::new(&ctx).leave_again(group_id.clone()).await {
                tracing::warn!(group_id, %error, "could not leave the group again");
            }
        });
    }

    /// Settles the groups an earlier version marked as left without noting
    /// whether the person did it. Those they left, or whose chat they deleted,
    /// stay left. All others are asked for once, by the refresh after this.
    async fn settle_deliberate_departures(&self) -> Result<()> {
        let user_id = self.ctx.user_id().await?;

        let database = self.ctx.app_db.read().await.clone();

        sqlx::query!(
            r#"
            UPDATE groups
            SET refresh_pending = 0,
                left_in_version = COALESCE(left_in_version, state_version_id)
            WHERE refresh_pending = 1 AND left_group = 1 AND (
                left_in_version IS NOT NULL
                OR deleted_content = 1
                OR (
                    SELECT MAX(action_at) FROM group_histories h
                    WHERE h.group_id = groups.group_id AND h.contact_id IS NULL
                      AND (h.type = 'leftGroup'
                           OR (h.type = 'removedMember' AND h.affected_contact_id = ?))
                ) >= COALESCE((
                    SELECT MAX(action_at) FROM group_histories h
                    WHERE h.group_id = groups.group_id AND h.contact_id IS NOT NULL
                      AND h.type = 'addMember' AND h.affected_contact_id IS NULL
                ), 0)
            )
            "#,
            user_id,
        )
        .execute(&database.pool)
        .await?;

        Ok(())
    }

    pub async fn add_hidden_contact(&self, contact_id: i64) -> Result<bool> {
        let user = match Server::get_user_by_id(&self.ctx, contact_id).await? {
            ServerResult::Ok(u) => u,
            ServerResult::ErrorCode(code) => {
                return Err(TwonlyError::Generic(format!(
                    "Failed to get user by id: {}",
                    code
                )));
            }
        };

        let username = String::from_utf8(
            user.username
                .ok_or_else(|| TwonlyError::Generic("user response has no username".into()))?,
        )?;

        let database = self.ctx.app_db.read().await.clone();

        let mut tr = database.pool.begin().await?;

        UpdateContact::builder()
            .user_id(contact_id)
            .username(username)
            .deleted_by_user(true)
            .build()
            .insert_on_conflict_update(&mut tr)
            .await?;

        tr.commit().await?;

        Ok(true)
    }

    /// Refreshes one group and then announces our own group public key to it.
    ///
    /// The order matters: `broadcast_group_public_key` resolves its recipients
    /// from `group_members`, which holds nothing but the sender of the
    /// `group_create` until the refresh fills in the rest of the group.
    /// Announcing first would reach that one member and leave every other
    /// member unable to promote or remove us. The announcement still runs when
    /// the refresh fails, so an offline group server costs reach, not delivery.
    pub fn spawn_state_refresh_and_announce(ctx: &Arc<Context>, group_id: String) {
        let ctx = ctx.clone();

        crate::database::lifecycle::spawn(async move {
            let service = Self::new(&ctx);

            if let Err(error) = service.fetch_group_state(group_id.clone()).await {
                tracing::warn!(
                    group_id,
                    "group state refresh before announce failed: {error}"
                );
            }

            if let Err(error) = service.announce_group_public_key(&group_id).await {
                tracing::warn!(group_id, "group public key announcement failed: {error}");
            }
        });
    }

    /// Sends our group public key to every current member of `group_id`.
    async fn announce_group_public_key(&self, group_id: &str) -> Result<()> {
        let database = self.ctx.app_db.read().await.clone();

        let mut transaction = database.pool.begin().await?;

        self.broadcast_group_public_key(&mut transaction, group_id)
            .await?;

        transaction.commit().await?;

        Ok(())
    }

    /// Schedules the server-side half of a group refresh.
    ///
    /// Callers reach this from inside the inbound transaction, and a refresh
    /// talks to the group server, so it cannot run there: it would pin the only
    /// app-database connection across the network and, once it takes a group
    /// lock, invert the lock order this module depends on. Running it detached
    /// lets the caller commit first; every call site treats the refresh as best
    /// effort already.
    /// Reconciles a group whose local membership contradicts what the group
    /// itself is doing.
    ///
    /// A member recorded as having left is excluded from every outgoing group
    /// message, while `Group::is_member` accepts what they send: they can talk
    /// to us and we can never talk to them, and nothing says so at either end.
    /// A message from such a member is proof the local row is stale -- a
    /// restored backup predating their join, or a membership update lost while
    /// their session was broken. The group server holds the authority, so the
    /// state is refetched rather than the message being taken as permission to
    /// rejoin them; if the server agrees they are gone, nothing changes and the
    /// interval keeps a busy group from asking again.
    pub fn spawn_stale_membership_refresh(ctx: &Arc<Context>, group_id: String, contact_id: i64) {
        if !claim_stale_membership_refresh(&group_id) {
            return;
        }

        tracing::info!(
            group_id,
            contact_id,
            "a group member recorded as having left is still writing to the group; refreshing the \
             group state"
        );

        Self::spawn_state_refresh(ctx, Some(group_id));
    }

    /// Settles a group public key from someone the group, as this device knows
    /// it, does not include.
    ///
    /// Only the group server can say whether they joined since the last refresh
    /// or are naming a group they are not in. A refresh that finds them adds
    /// them without a key and asks for it again; one that does not changes
    /// nothing. The sender decides how often this runs, so it shares the
    /// interval of [`Self::spawn_stale_membership_refresh`].
    pub fn spawn_unknown_member_refresh(ctx: &Arc<Context>, group_id: String, contact_id: i64) {
        if !claim_stale_membership_refresh(&group_id) {
            return;
        }

        tracing::info!(
            group_id,
            contact_id,
            "a group public key arrived from someone who is not a member; refreshing the group \
             state"
        );

        Self::spawn_state_refresh(ctx, Some(group_id));
    }

    /// Compares the key an admin announced with those the group server has, and
    /// registers it if it is missing. The sender decides how often this runs,
    /// so it shares the interval of [`Self::spawn_stale_membership_refresh`].
    pub fn spawn_admin_key_refresh(ctx: &Arc<Context>, group_id: String, contact_id: i64) {
        if !claim_stale_membership_refresh(&group_id) {
            return;
        }

        tracing::info!(
            group_id,
            contact_id,
            "an admin announced a new group public key; refreshing the group state"
        );

        Self::spawn_state_refresh(ctx, Some(group_id));
    }

    /// Settles a message from someone the group, as this device knows it, does
    /// not list. Their message is parked meanwhile; a refresh that lists them
    /// retries it at once, see [`Self::release_messages_from_new_members`].
    /// The sender decides how often this runs, so it shares the interval of
    /// [`Self::spawn_stale_membership_refresh`].
    pub fn spawn_unlisted_sender_refresh(ctx: &Arc<Context>, group_id: String, contact_id: i64) {
        if !claim_stale_membership_refresh(&group_id) {
            return;
        }

        tracing::info!(
            group_id,
            contact_id,
            "a message arrived from someone the group does not list yet; refreshing the group \
             state"
        );

        Self::spawn_state_refresh(ctx, Some(group_id));
    }

    pub fn spawn_state_refresh(ctx: &Arc<Context>, group_id: Option<String>) {
        let ctx = ctx.clone();

        crate::database::lifecycle::spawn(async move {
            let service = Self::new(&ctx);

            let result = match group_id {
                Some(group_id) => service.fetch_group_state(group_id).await.map(|_| ()),
                None => service.fetch_group_states_for_unjoined_groups().await,
            };

            if let Err(error) = result {
                tracing::warn!("scheduled group state refresh failed: {error}");
            }
        });
    }

    pub async fn broadcast_group_public_key(
        &self, tr: &mut sqlx::Transaction<'_, sqlx::Sqlite>, group_id: &str,
    ) -> Result<()> {
        let group = sqlx::query!(
            "SELECT my_group_private_key FROM groups WHERE group_id = ?",
            group_id
        )
        .fetch_optional(&mut **tr)
        .await
        .ok()
        .flatten();

        if let Some(record) = group {
            if let Some(private_key) = record.my_group_private_key {
                if let Ok(identity) =
                    libsignal_protocol::IdentityKeyPair::try_from(private_key.as_slice())
                {
                    let content = EncryptedContent {
                        group_join: Some(GroupJoin {
                            group_public_key: identity.identity_key().serialize().to_vec(),
                        }),
                        ..Default::default()
                    };

                    let _ = MessageService::new(&self.ctx)
                        .send_to_group_in_transaction(
                            tr,
                            group_id.to_string(),
                            content.encode_to_vec(),
                            None,
                            false,
                        )
                        .await;
                }
            }
        }

        Ok(())
    }

    /// Refreshes every group this client has not joined yet, and those whose
    /// last refresh got no answer.
    ///
    /// The ids are read on their own connection and each group is then
    /// refreshed by [`Self::fetch_group_state`], so no connection is held
    /// across the per-group round-trips.
    pub async fn fetch_group_states_for_unjoined_groups(&self) -> Result<()> {
        let db = self.ctx.app_db.read().await.clone();

        let ids = GetUnjoinedGroups::builder()
            .build()
            .fetch_all(&db.pool)
            .await?;

        for id in ids {
            if let Err(e) = self.fetch_group_state(id.clone()).await {
                tracing::warn!(group_id = id, "group state refresh failed: {e}")
            }
        }

        Ok(())
    }

    /// Asks every member whose group public key is still unknown to resend it.
    ///
    /// Without the key an admin cannot promote or remove that member, because
    /// the group server needs it to authorize the member's future signed
    /// appends. Pass a `group_id` to limit the sweep to one group, and `force`
    /// to ignore [`PUBLIC_KEY_REQUEST_INTERVAL`] -- the group view does, so the
    /// user always has a way to retry by hand.
    pub async fn fetch_missing_group_public_keys(
        &self, group_id: Option<String>, force: bool,
    ) -> Result<()> {
        let db = self.ctx.app_db.read().await.clone();

        let rows = GetMissingGroupPublicKeys::builder()
            .maybe_group_id(group_id)
            .build()
            .fetch_all(&db.pool)
            .await?;

        for row in rows {
            if !claim_public_key_request(&row.group_id, row.contact_id, force) {
                continue;
            }

            send_c2c_message_to_contact()
                .ctx(&self.ctx)
                .contact_id(row.contact_id)
                .encrypted_content(
                    EncryptedContent {
                        group_id: Some(row.group_id),
                        resend_group_public_key: Some(encrypted_content::ResendGroupPublicKey {}),
                        ..Default::default()
                    }
                    .encode_to_vec(),
                )
                .call()
                .await?;
        }

        Ok(())
    }

    /// Same request, queued inside the caller's transaction.
    ///
    /// [`Self::fetch_missing_group_public_keys`] sends immediately, which needs
    /// its own database access and so cannot run while a transaction holds the
    /// single app-database connection.
    async fn queue_missing_group_public_key_requests(
        t: &mut sqlx::Transaction<'_, sqlx::Sqlite>, group_id: &str,
    ) -> Result<()> {
        let rows = GetMissingGroupPublicKeys::builder()
            .group_id(group_id.to_owned())
            .build()
            .fetch_all_in_transaction(t)
            .await?;

        for row in rows {
            if !claim_public_key_request(&row.group_id, row.contact_id, false) {
                continue;
            }

            queue_encrypted_content(
                t,
                row.contact_id,
                EncryptedContent {
                    group_id: Some(row.group_id),
                    resend_group_public_key: Some(encrypted_content::ResendGroupPublicKey {}),
                    ..Default::default()
                },
                true,
            )
            .await?;
        }

        Ok(())
    }

    // --- Private helpers ---

    async fn load_group(
        &self, group_id: &str,
    ) -> Result<(Arc<crate::database::app::AppDatabase>, GroupRecord)> {
        let db = self.ctx.app_db.read().await.clone();

        let row = GroupRecord::load(&db.pool, group_id).await?;

        Ok((db, row))
    }

    async fn announce(
        &self, group_id: &str, action: &str, affected: Option<i64>, name: Option<String>,
        delete_ms: Option<i64>, state_version: Option<u64>,
    ) -> Result<()> {
        MessageService::new(&self.ctx)
            .send_to_group(
                group_id.into(),
                EncryptedContent {
                    group_update: Some(encrypted_content::GroupUpdate {
                        group_action_type: action.into(),
                        affected_contact_id: affected,
                        new_group_name: name,
                        new_delete_messages_after_milliseconds: delete_ms,
                        state_version,
                    }),
                    ..Default::default()
                }
                .encode_to_vec(),
                None,
                false,
            )
            .await
    }

    async fn history(
        t: &mut sqlx::Transaction<'_, sqlx::Sqlite>, group_id: &str, kind: &str,
        affected: Option<i64>, name: Option<&str>, delete_ms: Option<i64>,
    ) -> Result<()> {
        InsertGroupHistory::builder()
            .group_id(group_id.to_string())
            .r#type(kind.to_string())
            .maybe_affected_contact_id(affected)
            .maybe_new_group_name(name.map(|n| n.to_string()))
            .maybe_new_delete_messages_after_milliseconds(delete_ms)
            .build()
            .execute(t)
            .await?;

        Ok(())
    }

    /// Returns the members that were not contacts yet. They are stored as
    /// hidden `[Unknown]` contacts, and the caller looks up their usernames
    /// after committing. Looking them up here was a network round trip under
    /// the app database's one connection, and for an account the server no
    /// longer knows, a deadlock: the API error handler marks it deleted through
    /// the pool, waiting for the connection this transaction holds. The refresh
    /// then failed after the acquire timeout and was retried on every connect.
    async fn apply_state(
        &self, t: &mut sqlx::Transaction<'_, sqlx::Sqlite>, group_id: &str, version: i64,
        group_state: &EncryptedGroupState,
    ) -> Result<Vec<i64>> {
        let local_user_id = self.ctx.user_id().await?;

        let joined = group_state.member_ids.contains(&local_user_id);

        let admin = group_state.admin_ids.contains(&local_user_id);

        UpdateGroup::builder()
            .group_id(group_id.to_string())
            .group_name(group_state.group_name.clone())
            .delete_messages_after_milliseconds(group_state.delete_messages_after_milliseconds)
            .is_group_admin(admin)
            .joined_group(joined)
            .left_group(!joined)
            .state_version_id(version as u64)
            .build()
            .execute(t)
            .await?;

        UpdateGroupMemberState::builder()
            .group_id(group_id.to_string())
            .member_state("leftGroup".into())
            .build()
            .execute(t)
            .await?;

        let mut unknown_members = Vec::new();

        for &contact_id in &group_state.member_ids {
            if contact_id == local_user_id {
                continue;
            }

            let exists = Contact::exists(t, contact_id).await?;

            if !exists {
                UpdateContact::builder()
                    .user_id(contact_id)
                    .deleted_by_user(true)
                    .build()
                    .insert_on_conflict_update(t)
                    .await?;

                unknown_members.push(contact_id);
            }

            let member_state = if group_state.admin_ids.contains(&contact_id) {
                "admin"
            } else {
                "normal"
            };

            InsertGroupMember::builder()
                .group_id(group_id.to_string())
                .contact_id(contact_id)
                .member_state(member_state.into())
                .on_conflict_update(true)
                .build()
                .execute(t)
                .await?;
        }

        protection::discard_messages_to_former_members(t, group_id).await?;

        // The server state carries member ids but no per-member keys, and a
        // member announces its own key only once, when it first learns the
        // group exists -- so nobody announces themselves to a member who joined
        // later. Asking here is what closes that gap for both sides: whoever
        // refreshes first discovers the other with an empty key and requests
        // it.
        Self::queue_missing_group_public_key_requests(t, group_id).await?;

        Ok(unknown_members)
    }
}

#[cfg(test)]
mod membership_repair_tests {

    use super::*;
    use crate::database::app::AppDatabase;

    #[tokio::test]

    async fn only_the_current_receipt_for_that_contact_and_group_can_trigger_repair() -> Result<()>
    {
        let directory = tempfile::tempdir()?;

        let db = AppDatabase::new(
            directory.path().join("app.sqlite").to_str().unwrap(),
            None,
            false,
        )
        .await?;

        db.run_migrations().await?;

        sqlx::query("INSERT INTO contacts(user_id, username) VALUES (7, 'alice'), (8, 'bob')")
            .execute(&db.pool)
            .await?;

        let mut t = db.pool.begin().await?;

        let receipt_id = queue_encrypted_content(
            &mut t,
            7,
            EncryptedContent {
                group_id: Some("chat".into()),
                group_join: Some(GroupJoin {
                    group_public_key: vec![7],
                }),
                ..Default::default()
            },
            true,
        )
        .await?;

        t.commit().await?;

        let mut t = db.pool.begin().await?;

        assert!(retry_membership_receipt(&mut t, 8, "chat", &receipt_id)
            .await?
            .is_none());

        assert!(retry_membership_receipt(&mut t, 7, "other", &receipt_id)
            .await?
            .is_none());

        assert!(retry_membership_receipt(&mut t, 7, "chat", "missing")
            .await?
            .is_none());

        assert!(retry_membership_receipt(&mut t, 7, "chat", &receipt_id)
            .await?
            .is_some());

        // A failed repair transaction leaves the original receipt repairable.
        t.rollback().await?;

        let mut t = db.pool.begin().await?;

        assert!(retry_membership_receipt(&mut t, 7, "chat", &receipt_id)
            .await?
            .is_some());

        t.commit().await?;

        let mut t = db.pool.begin().await?;

        // Distinct incoming error IDs can still refer to the same old receipt.
        // Those must not generate another invitation or rotate it again.
        for _ in 0..69 {
            assert!(retry_membership_receipt(&mut t, 7, "chat", &receipt_id)
                .await?
                .is_none());
        }

        t.commit().await?;

        let receipts: Vec<(String, i64, Option<i64>, Option<i64>)> = sqlx::query_as(
            "SELECT receipt_id, retry_count, ack_by_server_at, mark_for_retry FROM receipts",
        )
        .fetch_all(&db.pool)
        .await?;

        assert_eq!(receipts.len(), 1);

        assert_ne!(receipts[0].0, receipt_id);

        assert_eq!(receipts[0].1, 1);

        assert!(receipts[0].2.is_none());

        assert!(receipts[0].3.is_some());

        Ok(())
    }

    #[tokio::test]

    async fn a_burst_of_membership_errors_sends_one_invitation_ahead_of_the_retries(
    ) -> anyhow::Result<()> {
        let directory = tempfile::tempdir()?;

        let ctx = Context::init_for_testing(
            directory.path().join("database"),
            directory.path().join("data"),
        )
        .await?;

        crate::api::ApiRuntime::close(&ctx).await?;

        let database = ctx.app_db.read().await.clone();

        let identity =
            libsignal_protocol::IdentityKeyPair::generate(&mut rand::rngs::StdRng::from_os_rng());

        sqlx::query("INSERT INTO contacts(user_id, username) VALUES (7, 'alice')")
            .execute(&database.pool)
            .await?;

        sqlx::query(
            "INSERT INTO groups(group_id, group_name, state_encryption_key, my_group_private_key) \
             VALUES ('burst', 'Burst', ?, ?)",
        )
        .bind(vec![1_u8; 32])
        .bind(identity.serialize().to_vec())
        .execute(&database.pool)
        .await?;

        // A member row without a state, as legacy imports left them.
        sqlx::query("INSERT INTO group_members(group_id, contact_id) VALUES ('burst', 7)")
            .execute(&database.pool)
            .await?;

        // The group was refreshed moments ago, so no server is needed.
        claim_stale_membership_refresh("burst");

        let mut receipt_ids = Vec::new();

        let mut t = database.pool.begin().await?;

        for text in ["one", "two", "three"] {
            receipt_ids.push(
                queue_encrypted_content(
                    &mut t,
                    7,
                    EncryptedContent {
                        group_id: Some("burst".into()),
                        text_message: Some(encrypted_content::TextMessage {
                            sender_message_id: text.into(),
                            text: text.into(),
                            ..Default::default()
                        }),
                        ..Default::default()
                    },
                    true,
                )
                .await?,
            );
        }

        sqlx::query("UPDATE receipts SET ack_by_server_at = 1")
            .execute(&mut *t)
            .await?;

        t.commit().await?;

        let started = current_time().timestamp();

        // Each message the peer could not place is reported on its own.
        for receipt_id in receipt_ids {
            GroupService::new(&ctx)
                .handle_membership_error(7, "burst".into(), receipt_id)
                .await?;
        }

        let rows: Vec<(Vec<u8>, Option<i64>, Option<i64>)> =
            sqlx::query_as("SELECT message, ack_by_server_at, last_retry FROM receipts")
                .fetch_all(&database.pool)
                .await?;

        let mut invitations = 0;

        for (message, acknowledged, last_retry) in rows {
            let content = proto::Message::decode(message.as_slice())?
                .encrypted_content
                .map(|content| EncryptedContent::decode(content.as_slice()))
                .transpose()?
                .unwrap_or_default();

            if content.group_create.is_some() {
                invitations += 1;

                // Goes out at once.
                assert_eq!(acknowledged, None);
            } else {
                // Waits for the resend window, behind the invitation.
                assert!(acknowledged.is_some());

                assert!(last_retry.is_some_and(|at| at >= started));
            }
        }

        assert_eq!(invitations, 1);

        Ok(())
    }
}

#[cfg(test)]
mod state_apply_tests {

    use super::*;

    /// Members who are not contacts yet were looked up on the server inside
    /// the refresh transaction. For a deleted account that lookup deadlocked
    /// against the transaction, so every connect stalled the app for the
    /// acquire timeout and the refresh never committed.
    #[tokio::test]

    async fn members_who_are_not_contacts_are_stored_without_a_server_lookup() -> anyhow::Result<()>
    {
        let directory = tempfile::tempdir()?;

        let data_dir = directory.path().join("data");

        std::fs::create_dir_all(data_dir.join("keyvalue"))?;

        std::fs::write(
            data_dir.join("keyvalue/user.json"),
            serde_json::to_vec(&crate::user_config::UserConfig {
                user_id: 1,
                username: "me".into(),
                display_name: "Me".into(),
                is_user_discovery_enabled: false,
                ..Default::default()
            })?,
        )?;

        let ctx = Context::init_for_testing(directory.path().join("database"), data_dir).await?;

        crate::api::ApiRuntime::close(&ctx).await?;

        ctx.inject_test_user_id(1).await?;

        let database = ctx.app_db.read().await.clone();

        sqlx::query("INSERT INTO contacts(user_id, username) VALUES (7, 'alice')")
            .execute(&database.pool)
            .await?;

        sqlx::query("INSERT INTO groups(group_id, group_name) VALUES ('refresh', 'Old')")
            .execute(&database.pool)
            .await?;

        let state = EncryptedGroupState {
            group_name: "New".into(),
            member_ids: vec![1, 7, 9],
            admin_ids: vec![9],
            ..Default::default()
        };

        let mut t = database.pool.begin().await?;

        let unknown = tokio::time::timeout(
            Duration::from_secs(5),
            GroupService::new(&ctx).apply_state(&mut t, "refresh", 2, &state),
        )
        .await??;

        t.commit().await?;

        assert_eq!(unknown, vec![9]);

        let contact: (String, i64) =
            sqlx::query_as("SELECT username, deleted_by_user FROM contacts WHERE user_id = 9")
                .fetch_one(&database.pool)
                .await?;

        assert_eq!(contact, ("[Unknown]".into(), 1));

        let members: Vec<(i64, String)> = sqlx::query_as(
            "SELECT contact_id, member_state FROM group_members WHERE group_id = 'refresh' ORDER \
             BY contact_id",
        )
        .fetch_all(&database.pool)
        .await?;

        assert_eq!(members, vec![(7, "normal".into()), (9, "admin".into())]);

        Ok(())
    }

    /// A refresh can be started by any peer naming a group ID. For a direct
    /// chat there is no server state to apply: going ahead would read the
    /// missing state as having left the chat, or take a member list from
    /// whoever answered.
    #[tokio::test]

    async fn a_direct_chat_is_never_refreshed_from_the_group_server() -> anyhow::Result<()> {
        let directory = tempfile::tempdir()?;

        let ctx = Context::init_for_testing(
            directory.path().join("database"),
            directory.path().join("data"),
        )
        .await?;

        crate::api::ApiRuntime::close(&ctx).await?;

        let database = ctx.app_db.read().await.clone();

        sqlx::raw_sql(
            "INSERT INTO contacts(user_id, username) VALUES (7, 'alice');
             INSERT INTO groups(group_id, group_name, is_direct_chat, joined_group)
             VALUES ('direct', 'alice', 1, 1);
             INSERT INTO group_members(group_id, contact_id) VALUES ('direct', 7);",
        )
        .execute(&database.pool)
        .await?;

        // No server is reachable here; a fetch that went ahead would fail or
        // stall instead of returning.
        let updated = tokio::time::timeout(
            Duration::from_secs(5),
            GroupService::new(&ctx).fetch_group_state("direct".into()),
        )
        .await??;

        assert!(!updated);

        let group: (i64, i64) =
            sqlx::query_as("SELECT joined_group, left_group FROM groups WHERE group_id = 'direct'")
                .fetch_one(&database.pool)
                .await?;

        assert_eq!(group, (1, 0));

        let members: Vec<i64> =
            sqlx::query_scalar("SELECT contact_id FROM group_members WHERE group_id = 'direct'")
                .fetch_all(&database.pool)
                .await?;

        assert_eq!(members, vec![7]);

        Ok(())
    }

    /// The group server can hand back any state it ever held. One older than
    /// what this device already applied is refused, so a member removed since
    /// cannot be replayed back in.
    #[tokio::test]

    async fn an_older_group_state_is_never_applied() -> anyhow::Result<()> {
        let directory = tempfile::tempdir()?;

        let data_dir = directory.path().join("data");

        std::fs::create_dir_all(data_dir.join("keyvalue"))?;

        std::fs::write(
            data_dir.join("keyvalue/user.json"),
            serde_json::to_vec(&crate::user_config::UserConfig {
                user_id: 1,
                username: "me".into(),
                display_name: "Me".into(),
                is_user_discovery_enabled: false,
                ..Default::default()
            })?,
        )?;

        let ctx = Context::init_for_testing(directory.path().join("database"), data_dir).await?;

        crate::api::ApiRuntime::close(&ctx).await?;

        ctx.inject_test_user_id(1).await?;

        let database = ctx.app_db.read().await.clone();

        let key = vec![1_u8; 32];

        sqlx::query("INSERT INTO contacts(user_id, username) VALUES (7, 'alice'), (9, 'removed')")
            .execute(&database.pool)
            .await?;

        let group_key =
            libsignal_protocol::IdentityKeyPair::generate(&mut rand::rngs::StdRng::from_os_rng())
                .serialize()
                .to_vec();

        sqlx::query(
            "INSERT INTO groups(group_id, group_name, state_encryption_key, my_group_private_key, \
             state_version_id, joined_group) VALUES ('g', 'Group', ?, ?, 5, 1)",
        )
        .bind(&key)
        .bind(&group_key)
        .execute(&database.pool)
        .await?;

        sqlx::query(
            "INSERT INTO group_members(group_id, contact_id, member_state) VALUES ('g', 7, \
             'normal')",
        )
        .execute(&database.pool)
        .await?;

        let state = |version_id: u64| -> anyhow::Result<_> {
            Ok(crate::api::proto::http_requests::GroupState {
                version_id,
                encrypted_group_state: crypto::encrypt(
                    &key,
                    &EncryptedGroupState {
                        group_name: "Group".into(),
                        member_ids: vec![1, 7, 9],
                        ..Default::default()
                    }
                    .encode_to_vec(),
                )?,
                appended_group_states: vec![],
                admin_public_keys: vec![],
            })
        };

        let applied = || async {
            let version: i64 =
                sqlx::query_scalar("SELECT state_version_id FROM groups WHERE group_id = 'g'")
                    .fetch_one(&database.pool)
                    .await?;

            let members: Vec<i64> = sqlx::query_scalar(
                "SELECT contact_id FROM group_members WHERE group_id = 'g' AND member_state != \
                 'leftGroup' ORDER BY contact_id",
            )
            .fetch_all(&database.pool)
            .await?;

            anyhow::Ok((version, members))
        };

        let service = GroupService::new(&ctx);

        let mut t = database.pool.begin().await?;

        assert!(service
            .apply_fetched_group_state(&mut t, "g", Some(state(3)?))
            .await
            .is_err());

        t.rollback().await?;

        assert_eq!(applied().await?, (5, vec![7]));

        // The version it already has, or a newer one, still applies.
        for version_id in [5, 6] {
            let mut t = database.pool.begin().await?;

            service
                .apply_fetched_group_state(&mut t, "g", Some(state(version_id)?))
                .await?;

            t.commit().await?;

            assert_eq!(applied().await?, (version_id as i64, vec![7, 9]));
        }

        Ok(())
    }
}
