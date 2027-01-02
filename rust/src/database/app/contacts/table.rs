use flutter_rust_bridge::frb;

/*
 * Copyright (c) 2026, Tobias Müller git@tsmr.eu
 *
 */

use crate::context::Context;
use crate::error::{Result, TwonlyError};
use crate::user_config::UserConfig;
use sqlx::{Sqlite, Transaction};

#[derive(sqlx::FromRow, Debug, Clone, PartialEq, Eq)]
#[frb]

pub struct Contact {
    pub user_id: i64,
    pub username: String,
    pub display_name: Option<String>,
    pub nick_name: Option<String>,
    pub avatar_svg_compressed: Option<Vec<u8>>,
    #[frb(name = "preferPhotoAvatarFlag")]
    pub prefer_photo_avatar: Option<i64>,
    pub sender_profile_counter: i64,
    #[frb(name = "acceptedFlag")]
    pub accepted: i64,
    #[frb(name = "deletedByUserFlag")]
    pub deleted_by_user: i64,
    #[frb(name = "requestedFlag")]
    pub requested: i64,
    pub requested_by_user: i64,
    #[frb(name = "blockedFlag")]
    pub blocked: i64,
    #[frb(name = "verifiedFlag")]
    pub verified: i64,
    #[frb(name = "accountDeletedFlag")]
    pub account_deleted: i64,
    #[frb(name = "createdAtSeconds")]
    pub created_at: i64,
    #[frb(name = "signalVersionName")]
    pub signal_version: String,
    pub user_discovery_version: Option<Vec<u8>>,
    #[frb(name = "userDiscoveryExcludedFlag")]
    pub user_discovery_excluded: i64,
    #[frb(name = "userDiscoveryManualApprovedFlag")]
    pub user_discovery_manual_approved: Option<i64>,
    #[frb(name = "recoveryIsTrustedFriendFlag")]
    pub recovery_is_trusted_friend: i64,
    #[frb(name = "recoveryLastHeartbeatSeconds")]
    pub recovery_last_heartbeat: Option<i64>,
    pub recovery_secret_share: Option<Vec<u8>>,
    pub recovery_contacts_secret_share: Option<Vec<u8>>,
    #[frb(name = "recoveryContactsLastHeartbeatSeconds")]
    pub recovery_contacts_last_heartbeat: Option<i64>,
    pub recovery_contacts_threshold: Option<i64>,
    #[frb(name = "askForFriendPromotionsFlag")]
    pub ask_for_friend_promotions: Option<i64>,
    pub media_send_counter: i64,
    pub media_received_counter: i64,
    #[frb(name = "widgetSharingAllowedFlag")]
    pub widget_sharing_allowed: i64,
    #[frb(name = "widgetSharingGrantedFlag")]
    pub widget_sharing_granted: i64,
    pub twonly_score: Option<i64>,
    #[frb(name = "joinedAtSeconds")]
    pub joined_at: Option<i64>,
    /// Nothing this contact sends raises a notification on this device.
    #[frb(name = "notificationsMutedFlag")]
    pub notifications_muted: i64,
    /// The server takes no messages for this contact at the moment, see
    /// `mark_banned`. The UI only calls them unavailable.
    #[frb(name = "bannedFlag")]
    pub banned: i64,
}

#[derive(bon::Builder)]

pub struct UpdateContact {
    user_id: i64,
    username: Option<String>,
    display_name: Option<Option<String>>,
    avatar_svg_compressed: Option<Option<Vec<u8>>>,
    sender_profile_counter: Option<i64>,
    signal_version: Option<String>,
    #[builder(with = |value: bool| value as i64)]
    accepted: Option<i64>,
    #[builder(with = |value: bool| value as i64)]
    requested: Option<i64>,
    #[builder(with = |value: bool| value as i64)]
    requested_by_user: Option<i64>,
    #[builder(with = |value: bool| value as i64)]
    deleted_by_user: Option<i64>,
    #[builder(with = |value: bool| value as i64)]
    blocked: Option<i64>,
    #[builder(with = |value: bool| value as i64)]
    widget_sharing_allowed: Option<i64>,
}

impl UpdateContact {
    pub async fn update(self, tr: &mut Transaction<'_, Sqlite>) -> Result<()> {
        Contact::update(tr, self).await
    }

    pub async fn insert_on_conflict_update(self, tr: &mut Transaction<'_, Sqlite>) -> Result<()> {
        Contact::insert_on_conflict_update(tr, self).await
    }
}

impl Contact {
    pub fn get_group_name(&self) -> String {
        self.display_name
            .clone()
            .unwrap_or_else(|| self.username.clone())
    }

    pub async fn update(t: &mut Transaction<'_, Sqlite>, contact: UpdateContact) -> Result<()> {
        let update_display_name = contact.display_name.is_some();

        let display_name = contact.display_name.flatten();

        let update_avatar = contact.avatar_svg_compressed.is_some();

        let avatar_svg_compressed = contact.avatar_svg_compressed.flatten();

        sqlx::query!(
            r#"
                UPDATE contacts SET
                    username = COALESCE(?, username),
                    display_name = CASE WHEN ? THEN ? ELSE display_name END,
                    avatar_svg_compressed = CASE WHEN ? THEN ? ELSE avatar_svg_compressed END,
                    sender_profile_counter = COALESCE(?, sender_profile_counter),
                    signal_version = COALESCE(?, signal_version),
                    accepted = COALESCE(?, accepted),
                    requested = COALESCE(?, requested),
                    requested_by_user = COALESCE(?, requested_by_user),
                    deleted_by_user = COALESCE(?, deleted_by_user),
                    blocked = COALESCE(?, blocked),
                    widget_sharing_allowed = COALESCE(?, widget_sharing_allowed)
                WHERE user_id = ?
            "#,
            contact.username,
            update_display_name,
            display_name,
            update_avatar,
            avatar_svg_compressed,
            contact.sender_profile_counter,
            contact.signal_version,
            contact.accepted,
            contact.requested,
            contact.requested_by_user,
            contact.deleted_by_user,
            contact.blocked,
            contact.widget_sharing_allowed,
            contact.user_id,
        )
        .execute(&mut **t)
        .await?;

        Ok(())
    }

    pub async fn insert_on_conflict_update(
        t: &mut Transaction<'_, Sqlite>, contact: UpdateContact,
    ) -> Result<()> {
        sqlx::query!(
            r#"
                INSERT INTO contacts(user_id, username, signal_version, accepted, requested, requested_by_user,
                    deleted_by_user, blocked)
                VALUES (?, COALESCE(?, '[Unknown]'), COALESCE(?, 'v2'), COALESCE(?, 0), COALESCE(?, 0), COALESCE(?, 0),
                    COALESCE(?, 0), COALESCE(?, 0))
                ON CONFLICT(user_id) DO UPDATE SET
                    username = COALESCE(?, contacts.username),
                    signal_version = COALESCE(?, contacts.signal_version),
                    accepted = COALESCE(?, contacts.accepted),
                    requested = COALESCE(?, contacts.requested),
                    requested_by_user = COALESCE(?, contacts.requested_by_user),
                    deleted_by_user = COALESCE(?, contacts.deleted_by_user),
                    blocked = COALESCE(?, contacts.blocked)
            "#,
            contact.user_id,
            contact.username,
            contact.signal_version,
            contact.accepted,
            contact.requested,
            contact.requested_by_user,
            contact.deleted_by_user,
            contact.blocked,
            contact.username,
            contact.signal_version,
            contact.accepted,
            contact.requested,
            contact.requested_by_user,
            contact.deleted_by_user,
            contact.blocked,
        )
        .execute(&mut **t)
        .await?;

        Ok(())
    }

    pub async fn get_contact_by_id(
        t: &mut Transaction<'_, Sqlite>, user_id: i64,
    ) -> Result<Option<Self>> {
        let contact = sqlx::query_as!(
            Contact,
            r#"
                SELECT user_id AS "user_id!",
                    username AS "username!",
                    display_name AS "display_name?",
                    nick_name AS "nick_name?",
                    avatar_svg_compressed AS "avatar_svg_compressed?",
                    prefer_photo_avatar AS "prefer_photo_avatar?",
                    sender_profile_counter AS "sender_profile_counter!",
                    accepted AS "accepted!",
                    deleted_by_user AS "deleted_by_user!",
                    requested AS "requested!",
                    requested_by_user AS "requested_by_user!",
                    blocked AS "blocked!",
                    verified AS "verified!",
                    account_deleted AS "account_deleted!",
                    created_at AS "created_at!",
                    signal_version AS "signal_version!",
                    user_discovery_version AS "user_discovery_version?",
                    user_discovery_excluded AS "user_discovery_excluded!",
                    user_discovery_manual_approved AS "user_discovery_manual_approved?",
                    recovery_is_trusted_friend AS "recovery_is_trusted_friend!",
                    recovery_last_heartbeat AS "recovery_last_heartbeat?",
                    recovery_secret_share AS "recovery_secret_share?",
                    recovery_contacts_secret_share AS "recovery_contacts_secret_share?",
                    recovery_contacts_last_heartbeat AS "recovery_contacts_last_heartbeat?",
                    recovery_contacts_threshold AS "recovery_contacts_threshold?",
                    ask_for_friend_promotions AS "ask_for_friend_promotions?",
                    media_send_counter AS "media_send_counter!",
                    media_received_counter AS "media_received_counter!",
                    widget_sharing_allowed AS "widget_sharing_allowed!",
                    widget_sharing_granted AS "widget_sharing_granted!",
                    twonly_score AS "twonly_score?",
                    joined_at AS "joined_at?",
                    notifications_muted AS "notifications_muted!",
                    banned AS "banned!"
                FROM contacts WHERE user_id = ?
            "#,
            user_id,
        )
        .fetch_optional(&mut **t)
        .await?;

        Ok(contact)
    }

    pub async fn update_ask_for_friend_promotions(
        t: &mut Transaction<'_, Sqlite>, user_id: i64,
    ) -> Result<()> {
        sqlx::query!(
            r#"
                UPDATE contacts
                SET ask_for_friend_promotions = COALESCE(ask_for_friend_promotions, 1)
                WHERE user_id = ?
            "#,
            user_id,
        )
        .execute(&mut **t)
        .await?;

        Ok(())
    }

    pub async fn update_widget_sharing_allowed(
        t: &mut Transaction<'_, Sqlite>, user_id: i64, allowed: bool,
    ) -> Result<()> {
        sqlx::query!(
            "UPDATE contacts SET widget_sharing_allowed = ? WHERE user_id = ?",
            allowed,
            user_id,
        )
        .execute(&mut **t)
        .await?;

        Ok(())
    }

    pub async fn update_twonly_score(
        t: &mut Transaction<'_, Sqlite>, user_id: i64, score: Option<i64>,
    ) -> Result<()> {
        sqlx::query!(
            "UPDATE contacts SET twonly_score = ? WHERE user_id = ?",
            score,
            user_id,
        )
        .execute(&mut **t)
        .await?;

        Ok(())
    }

    pub async fn is_user_discovery_allowed(
        context: &Context, t: &mut Transaction<'_, Sqlite>, contact_id: i64,
    ) -> Result<bool> {
        let config = UserConfig::load_required_from(context)?;

        Self::is_user_discovery_allowed_with(&config, t, contact_id).await
    }

    /// [`Self::is_user_discovery_allowed`] with the configuration already
    /// loaded, for callers checking many contacts.
    pub async fn is_user_discovery_allowed_with(
        config: &UserConfig, t: &mut Transaction<'_, Sqlite>, contact_id: i64,
    ) -> Result<bool> {
        let contact = sqlx::query!(
            r#"
                SELECT accepted, blocked, media_send_counter, user_discovery_excluded,
                       user_discovery_manual_approved
                FROM contacts WHERE user_id = ?
            "#,
            contact_id,
        )
        .fetch_optional(&mut **t)
        .await?;

        Ok(contact.is_some_and(|contact| {
            contact.accepted != 0
                && contact.blocked == 0
                && contact.media_send_counter >= config.required_send_images
                && contact.user_discovery_excluded == 0
                && (!config.user_discovery_requires_manual_approval
                    || contact.user_discovery_manual_approved.unwrap_or(0) != 0)
        }))
    }

    pub async fn exists(t: &mut Transaction<'_, Sqlite>, user_id: i64) -> Result<bool> {
        let exists = sqlx::query_scalar!(
            "SELECT EXISTS(SELECT 1 FROM contacts WHERE user_id = ?)",
            user_id
        )
        .fetch_one(&mut **t)
        .await?
            != 0;

        Ok(exists)
    }

    pub async fn ensure_exists(t: &mut Transaction<'_, Sqlite>, user_id: i64) -> Result<()> {
        if !Self::exists(t, user_id).await? {
            return Err(TwonlyError::Generic(format!(
                "contact {user_id} does not exist"
            )));
        }

        Ok(())
    }
}

use crate::database::app::patch::{NullableBytes, NullableInt, NullableText};

#[derive(Debug, Clone, Default)]

pub struct ContactPatch {
    pub user_id: Option<i64>,
    pub username: Option<String>,
    pub display_name: Option<NullableText>,
    pub nick_name: Option<NullableText>,
    pub avatar_svg_compressed: Option<NullableBytes>,
    pub prefer_photo_avatar: Option<NullableInt>,
    pub sender_profile_counter: Option<i64>,
    pub accepted: Option<bool>,
    pub deleted_by_user: Option<bool>,
    pub requested: Option<bool>,
    pub blocked: Option<bool>,
    pub verified: Option<bool>,
    pub account_deleted: Option<bool>,
    pub created_at: Option<i64>,
    pub signal_version: Option<String>,
    pub user_discovery_version: Option<NullableBytes>,
    pub user_discovery_excluded: Option<bool>,
    pub user_discovery_manual_approved: Option<NullableInt>,
    pub recovery_is_trusted_friend: Option<bool>,
    pub recovery_last_heartbeat: Option<NullableInt>,
    pub recovery_secret_share: Option<NullableBytes>,
    pub recovery_contacts_secret_share: Option<NullableBytes>,
    pub recovery_contacts_last_heartbeat: Option<NullableInt>,
    pub recovery_contacts_threshold: Option<NullableInt>,
    pub ask_for_friend_promotions: Option<NullableInt>,
    pub widget_sharing_allowed: Option<bool>,
    pub widget_sharing_granted: Option<bool>,
    pub twonly_score: Option<NullableInt>,
    pub joined_at: Option<NullableInt>,
    pub media_send_counter: Option<i64>,
    pub media_received_counter: Option<i64>,
    pub notifications_muted: Option<bool>,
}

#[derive(Debug, Clone, Copy)]

pub enum ContactFilter {
    All,
    NotAccepted,
    Accepted,
    Ids,
    Usernames,
    Discovery,
}

#[derive(Debug, Clone)]
#[frb]

pub struct ContactQuery {
    pub filter: ContactFilter,
    pub ids: Vec<i64>,
    pub username: Option<String>,
    pub username2: Option<String>,
    #[frb(default = 0)]
    pub required_send_images: i64,
    #[frb(default = false)]
    pub manual_approval: bool,
}

#[derive(Debug, Clone, Copy)]

pub enum ContactCount {
    All,
    Blocked,
    Requested,
    Accepted,
}
