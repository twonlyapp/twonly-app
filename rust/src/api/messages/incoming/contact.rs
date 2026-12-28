/*
 * Copyright (c) 2026, Tobias Müller git@tsmr.eu
 *
 */

use super::messages::queue_encrypted_content;
use crate::api::proto::client::{encrypted_content, EncryptedContent};
use crate::context::Context;
use crate::database::app::contacts::declined;
use crate::database::app::contacts::table::{Contact, UpdateContact};
use crate::database::app::groups::history::{GroupHistoryType, InsertGroupHistories};
use crate::database::app::groups::native::Group;
use crate::error::{Result, TwonlyError};
use crate::user_config::UserConfig;
use encrypted_content::contact_request::Type;
use sqlx::{Sqlite, Transaction};
use std::collections::HashMap;
use std::io::Write as _;
use std::sync::{Arc, Mutex, OnceLock};

static REQUESTED_PROFILES: OnceLock<Mutex<HashMap<i64, i64>>> = OnceLock::new();

static REQUESTED_CUSTOM_AVATARS: OnceLock<Mutex<HashMap<i64, (i64, std::time::Instant)>>> =
    OnceLock::new();

pub(crate) mod metadata;

#[cfg(test)]
mod metadata_tests;

pub(crate) async fn check_for_custom_avatar_update(
    t: &mut Transaction<'_, Sqlite>, from_user_id: i64, content: &EncryptedContent,
) -> Result<()> {
    if content.custom_avatar_protocol_version.unwrap_or_default()
        < crate::services::avatars::CUSTOM_AVATAR_PROTOCOL_VERSION
        || content
            .contact_update
            .as_ref()
            .is_some_and(|update| update.custom_avatar.is_some())
    {
        return Ok(());
    }

    let Some(counter) = content.sender_custom_avatar_counter else {
        return Ok(());
    };

    if counter <= crate::services::avatars::applied_counter(t, from_user_id).await? {
        return Ok(());
    }

    let should_request = {
        let mut requested = REQUESTED_CUSTOM_AVATARS
            .get_or_init(|| Mutex::new(HashMap::new()))
            .lock()
            .unwrap();

        requested.retain(|_, (_, requested_at)| {
            requested_at.elapsed() < std::time::Duration::from_secs(120)
        });

        let previous = requested
            .get(&from_user_id)
            .map(|(counter, _)| *counter)
            .unwrap_or(-1);

        if counter > previous {
            requested.insert(from_user_id, (counter, std::time::Instant::now()));

            true
        } else {
            false
        }
    };

    if should_request {
        queue_encrypted_content(
            t,
            from_user_id,
            EncryptedContent {
                contact_update: Some(encrypted_content::ContactUpdate {
                    r#type: encrypted_content::contact_update::Type::Request as i32,
                    username: None,
                    display_name: None,
                    avatar_svg_compressed: None,
                    custom_avatar_requested: Some(true),
                    custom_avatar: None,
                }),
                custom_avatar_protocol_version: Some(
                    crate::services::avatars::CUSTOM_AVATAR_PROTOCOL_VERSION,
                ),
                ..Default::default()
            },
            true,
        )
        .await?;
    }

    Ok(())
}

pub(crate) async fn check_for_profile_update(
    t: &mut Transaction<'_, Sqlite>, from_user_id: i64, content: &EncryptedContent,
) -> Result<()> {
    let Some(sender_profile_counter) = content.sender_profile_counter else {
        return Ok(());
    };

    let current_counter = sqlx::query_scalar!(
        "SELECT sender_profile_counter FROM contacts WHERE user_id = ?",
        from_user_id,
    )
    .fetch_optional(&mut **t)
    .await?
    .unwrap_or(0);

    if content.contact_update.is_some() || sender_profile_counter <= current_counter {
        return Ok(());
    }

    let should_request = {
        let mut requested = REQUESTED_PROFILES
            .get_or_init(|| Mutex::new(HashMap::new()))
            .lock()
            .unwrap();

        let last_requested = requested.get(&from_user_id).copied().unwrap_or(0);

        if sender_profile_counter > last_requested {
            requested.insert(from_user_id, sender_profile_counter);

            true
        } else {
            false
        }
    };

    if should_request {
        queue_encrypted_content(
            t,
            from_user_id,
            EncryptedContent {
                contact_update: Some(encrypted_content::ContactUpdate {
                    r#type: encrypted_content::contact_update::Type::Request as i32,
                    username: None,
                    display_name: None,
                    avatar_svg_compressed: None,
                    custom_avatar_requested: None,
                    custom_avatar: None,
                }),
                ..Default::default()
            },
            true,
        )
        .await?;
    }

    Ok(())
}

/// Schedules request metadata without awaiting a server lookup in the mailbox.
pub(crate) async fn prepare_contact_request(
    ctx: &Arc<Context>, from_user_id: i64, content: &EncryptedContent,
) -> Result<()> {
    if !content
        .contact_request
        .as_ref()
        .is_some_and(|request| request.r#type == Type::Request as i32)
    {
        return Ok(());
    }

    let database = ctx.app_db.read().await.clone();

    let auto_accept = sqlx::query_scalar!(
        r#"SELECT blocked = 0 AND (accepted != 0 OR requested_by_user != 0) AS "auto_accept!: bool"
           FROM contacts WHERE user_id = ?"#,
        from_user_id
    )
    .fetch_optional(&database.pool)
    .await?
    .unwrap_or(false);

    if auto_accept {
        return Ok(());
    }

    metadata::queue(ctx, from_user_id).await
}

/// Discards peer-supplied usernames and schedules bounded verification when
/// the claim differs from the stored, server-confirmed name. Removing even a
/// matching claim prevents a concurrent refresh from being overwritten with
/// the name this handler read before its transaction opened.
pub(crate) async fn verify_claimed_username(
    ctx: &Arc<Context>, from_user_id: i64, content: &mut EncryptedContent,
) -> Result<()> {
    let Some(claimed) = content
        .contact_update
        .as_mut()
        .filter(|update| update.r#type == encrypted_content::contact_update::Type::Update as i32)
        .and_then(|update| update.username.take())
    else {
        return Ok(());
    };

    let database = ctx.app_db.read().await.clone();

    let stored = sqlx::query_scalar!(
        "SELECT username FROM contacts WHERE user_id = ?",
        from_user_id
    )
    .fetch_optional(&database.pool)
    .await?;

    drop(database);

    if stored.as_deref() == Some(claimed.as_str()) {
        return Ok(());
    }

    metadata::queue(ctx, from_user_id).await
}

pub(crate) async fn handle_contact_request(
    ctx: &Arc<Context>, tr: &mut Transaction<'_, Sqlite>, from_user_id: i64,
    request: encrypted_content::ContactRequest,
) -> Result<()> {
    match Type::try_from(request.r#type)? {
        Type::Request => {
            let contact = Contact::get_contact_by_id(tr, from_user_id).await?;

            // Either the contact has accepted the fromUserId already: Then just blindly
            // accept the request. Or the user has also requested fromUserId.
            // This means that both user have requested each other (while been
            // offline for example): In this case the contact can also be accepted blindly.
            let auto_accept = contact.as_ref().is_some_and(|contact| {
                contact.blocked == 0 && (contact.accepted != 0 || contact.requested_by_user != 0)
            });

            if auto_accept {
                UpdateContact::builder()
                    .user_id(from_user_id)
                    .requested(false)
                    .requested_by_user(false)
                    .accepted(true)
                    .deleted_by_user(false)
                    .build()
                    .update(tr)
                    .await?;

                if let Some(contact) = contact {
                    Group::create_direct_chat(ctx, tr, contact).await?;
                }

                super::errors::release_after_contact_acceptance(tr, from_user_id).await?;

                queue_encrypted_content(
                    tr,
                    from_user_id,
                    EncryptedContent {
                        contact_request: Some(encrypted_content::ContactRequest {
                            r#type: Type::Accept as i32,
                        }),
                        ..Default::default()
                    },
                    true,
                )
                .await?;
            } else if declined::is_active(tr, from_user_id).await? {
                tracing::info!("Ignoring a contact request from someone declined recently");
            } else {
                // The sender already exists with server-confirmed metadata.
                // A scheduled refresh can update it independently of this request.
                UpdateContact::builder()
                    .user_id(from_user_id)
                    .requested(true)
                    .deleted_by_user(false)
                    .build()
                    .insert_on_conflict_update(tr)
                    .await?;
            }
        }
        Type::Accept => {
            let Some(contact) = Contact::get_contact_by_id(tr, from_user_id).await? else {
                return Ok(());
            };

            // An accept is only ours to honour if we actually asked. Keying
            // that off `requested`/`deleted_by_user` instead -- both routine
            // for someone met in a shared group -- dropped real accepts and
            // left the two sides permanently out of step.
            if contact.blocked != 0 || (contact.requested_by_user == 0 && contact.accepted == 0) {
                return Ok(());
            }

            UpdateContact::builder()
                .user_id(from_user_id)
                .requested(false)
                .requested_by_user(false)
                .accepted(true)
                .deleted_by_user(false)
                .build()
                .update(tr)
                .await?;

            Group::create_direct_chat(ctx, tr, contact).await?;

            super::errors::release_after_contact_acceptance(tr, from_user_id).await?;
        }
        Type::Reject => {
            UpdateContact::builder()
                .user_id(from_user_id)
                .requested(false)
                .requested_by_user(false)
                .accepted(false)
                .deleted_by_user(true)
                .build()
                .update(tr)
                .await?;
        }
    }

    Ok(())
}

pub(crate) async fn handle_contact_update(
    ctx: &Arc<Context>, tr: &mut Transaction<'_, Sqlite>, from_user_id: i64,
    sender_profile_counter: Option<i64>, update: encrypted_content::ContactUpdate,
) -> Result<()> {
    if update.r#type == encrypted_content::contact_update::Type::Request as i32 {
        let user = UserConfig::load_required_from(ctx)?;

        let avatar_svg_compressed = user
            .avatar_svg
            .as_deref()
            .map(|avatar| {
                let mut encoder =
                    flate2::write::GzEncoder::new(Vec::new(), flate2::Compression::default());

                encoder.write_all(avatar.as_bytes())?;

                encoder.finish()
            })
            .transpose()?;

        let custom_avatar = if update.custom_avatar_requested == Some(true) {
            Some(crate::services::avatars::publication_payload(tr, from_user_id).await?)
        } else {
            None
        };

        queue_encrypted_content(
            tr,
            from_user_id,
            EncryptedContent {
                contact_update: Some(encrypted_content::ContactUpdate {
                    r#type: encrypted_content::contact_update::Type::Update as i32,
                    username: Some(user.username),
                    display_name: Some(user.display_name),
                    avatar_svg_compressed,
                    custom_avatar_requested: None,
                    custom_avatar: custom_avatar.clone(),
                }),
                sender_profile_counter: Some(user.avatar_counter),
                sender_custom_avatar_counter: custom_avatar
                    .as_ref()
                    .map(|avatar| avatar.publication_counter),
                custom_avatar_protocol_version: Some(
                    crate::services::avatars::CUSTOM_AVATAR_PROTOCOL_VERSION,
                ),
                ..Default::default()
            },
            true,
        )
        .await?;

        return Ok(());
    }

    if update.r#type != encrypted_content::contact_update::Type::Update as i32 {
        return Err(TwonlyError::Generic("invalid contact update".into()));
    }

    let avatar_svg_compressed = update.avatar_svg_compressed.clone();

    if let Some(custom_avatar) = update.custom_avatar.clone() {
        match crate::services::avatars::apply_received(tr, from_user_id, custom_avatar).await {
            Ok(_) => {
                if let Some(requested) = REQUESTED_CUSTOM_AVATARS.get() {
                    requested.lock().unwrap().remove(&from_user_id);
                }
            }
            Err(error) => {
                // A malformed optional avatar must not keep an otherwise valid
                // reliable-mailbox profile response retrying forever. The
                // advertised counter stays stale and can be requested again.
                tracing::warn!(from_user_id, %error, "discarding invalid custom avatar");
            }
        }
    }

    let previous = sqlx::query!(
        "SELECT username, display_name FROM contacts WHERE user_id = ?",
        from_user_id,
    )
    .fetch_optional(&mut **tr)
    .await?;

    if let (Some(previous), Some(display_name), Some(_)) = (
        previous,
        update.display_name.as_ref(),
        sender_profile_counter,
    ) {
        let old_display = previous
            .display_name
            .unwrap_or_else(|| previous.username.clone());

        if old_display != *display_name {
            InsertGroupHistories::new(
                from_user_id,
                &old_display,
                display_name,
                GroupHistoryType::UpdatedContactDisplayName,
            )
            .insert(tr)
            .await?;
        }
    }

    UpdateContact::builder()
        .user_id(from_user_id)
        .display_name(update.display_name)
        .avatar_svg_compressed(update.avatar_svg_compressed)
        .maybe_sender_profile_counter(sender_profile_counter)
        .build()
        .update(tr)
        .await?;

    if let (Some(profile_counter), Some(avatar)) =
        (sender_profile_counter, avatar_svg_compressed.as_deref())
    {
        if let Err(error) = crate::services::notifications::notification_avatar_path(
            ctx,
            from_user_id,
            profile_counter,
            Some(avatar),
        ) {
            tracing::warn!(from_user_id, %error, "failed to render updated contact avatar");
        }
    }

    Ok(())
}

#[cfg(test)]
mod tests {

    use super::*;

    #[tokio::test]

    async fn contact_request_transaction_preserves_metadata_and_rolls_back() -> anyhow::Result<()> {
        let directory = tempfile::tempdir()?;

        let ctx = Context::init_for_testing(
            directory.path().join("database"),
            directory.path().join("data"),
        )
        .await?;

        crate::api::ApiRuntime::close(&ctx).await?;

        let database = ctx.app_db.read().await.clone();

        sqlx::query(
            "INSERT INTO contacts(user_id, username, joined_at, deleted_by_user) VALUES (7, \
             'alice', 123, 1)",
        )
        .execute(&database.pool)
        .await?;

        let client = crate::api::ApiRuntime::client(&ctx).await?;

        let _transport = client.ws_client.lock().await;

        for commit in [false, true] {
            let mut t = database.pool.begin().await?;

            tokio::time::timeout(
                std::time::Duration::from_secs(1),
                handle_contact_request(
                    &ctx,
                    &mut t,
                    7,
                    encrypted_content::ContactRequest {
                        r#type: Type::Request as i32,
                    },
                ),
            )
            .await??;

            let contact = Contact::get_contact_by_id(&mut t, 7).await?.unwrap();

            assert_eq!(contact.username, "alice");

            assert_eq!(contact.joined_at, Some(123));

            assert_eq!(contact.requested, 1);

            assert_eq!(contact.deleted_by_user, 0);

            if commit {
                t.commit().await?;
            } else {
                t.rollback().await?;
            }

            let requested: i64 =
                sqlx::query_scalar("SELECT requested FROM contacts WHERE user_id = 7")
                    .fetch_one(&database.pool)
                    .await?;

            assert_eq!(requested, i64::from(commit));
        }

        Ok(())
    }
}
