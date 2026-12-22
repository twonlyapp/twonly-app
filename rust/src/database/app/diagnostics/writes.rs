use super::table::{MockGalleryItem, MockMediaMessage};
use crate::database::app::groups::native::Group;
use crate::database::app::AppDatabase;
use crate::error::{Result, TwonlyError};
use rand::Rng;
use sqlx::{Sqlite, Transaction};
use std::path::Path;

/// Stored images only: memories read `media_files`, so no chat, group or
/// message is needed for them to show up.
pub async fn seed_gallery(
    tx: &mut Transaction<'_, Sqlite>, items: Vec<MockGalleryItem>,
) -> Result<()> {
    if items.len() > 1000 {
        return Err(TwonlyError::Generic("too many mock gallery items".into()));
    }

    for item in items {
        // The memories backup skips `mock_gen_*`, so mock images never upload.
        if !item.media_id.starts_with("mock_gen_") {
            return Err(TwonlyError::Generic(
                "mock media ids start with mock_gen_".into(),
            ));
        }

        sqlx::query!(
            r#"
                INSERT INTO media_files(media_id, type, stored, created_at, created_at_month)
                VALUES (?, 'image', 1, ?, ?)
                ON CONFLICT(media_id) DO UPDATE
                SET type = 'image', stored = 1,
                    created_at = excluded.created_at, created_at_month = excluded.created_at_month
            "#,
            item.media_id,
            item.created_at,
            item.month,
        )
        .execute(&mut **tx)
        .await?;
    }

    Ok(())
}

const SAMPLES: &[&str] = &[
    "Hey! How is everyone doing?",
    "This is a randomly generated debug message.",
    "Did anyone see this?",
    "Sounds good to me!",
    "I will check that later.",
    "That made me laugh 😄",
    "What do you think?",
    "Let’s do it!",
    "Quick update from my side.",
    "Testing a longer message to see how the chat bubble wraps across multiple lines in this \
     conversation.",
];

pub async fn seed_messages(
    tx: &mut Transaction<'_, Sqlite>, group: &str, count: i64, now: i64, prefix: &str,
) -> Result<i64> {
    if !(1..=1000).contains(&count) || prefix.is_empty() {
        return Err(TwonlyError::Generic("invalid mock message request".into()));
    }

    let members: Vec<i64> = sqlx::query_scalar!(
        r#"
            SELECT contact_id AS "value!"
            FROM group_members
            WHERE group_id = ? AND (member_state IS NULL OR member_state != 'leftGroup')
            ORDER BY contact_id
        "#,
        group,
    )
    .fetch_all(&mut **tx)
    .await?;

    if members.is_empty() {
        return Ok(0);
    }

    let rows: Vec<_> = {
        let mut random = rand::rng();

        (0..count)
            .map(|index| {
                (
                    members[random.random_range(0..members.len())],
                    format!(
                        "{} #{}",
                        SAMPLES[random.random_range(0..SAMPLES.len())],
                        index + 1
                    ),
                    format!("{prefix}_{index}"),
                    now - count + index,
                )
            })
            .collect()
    };

    for (sender, content, id, stamp) in rows {
        sqlx::query!(
            r#"
                INSERT INTO messages(message_id, group_id, sender_id, type, content, opened_at,
                    ack_by_server, ack_by_user, created_at)
                VALUES (?, ?, ?, 'text', ?, ?, ?, ?, ?)
            "#,
            id,
            group,
            sender,
            content,
            now,
            stamp,
            stamp,
            stamp,
        )
        .execute(&mut **tx)
        .await?;
    }

    sqlx::query!(
        r#"
            UPDATE groups
            SET archived = 0, deleted_content = 0, last_message_received = ?, last_message_exchange = ?
            WHERE group_id = ?
        "#,
        now,
        now,
        group,
    )
    .execute(&mut **tx)
    .await?;

    Ok(count)
}

/// The contact the mock media comes from. Mock media lives in a chat of its
/// own, so opening it sends receipts to this made-up contact instead of a
/// real one.
const MOCK_MEDIA_SENDER: &str = "mock_media_sender";

/// Media as if received from the mock media contact and downloaded: unopened
/// snaps, media saved in the chat, and story items. Or media the user sent to
/// that contact, in a given upload state, such as stopped at the upload limit.
/// Creates that contact and its direct chat the first time. Returns the chat's
/// group id.
///
/// The server does not know the contact, so the first thing sent to it, such
/// as the receipt for an opened snap, marks it as a deleted account, which
/// hides its stories. Every new batch lifts that mark again.
pub async fn seed_media_messages(
    tx: &mut Transaction<'_, Sqlite>, local_user_id: i64, items: Vec<MockMediaMessage>, now: i64,
) -> Result<String> {
    if items.is_empty() || items.len() > 100 {
        return Err(TwonlyError::Generic("invalid mock media request".into()));
    }

    let existing: Option<i64> = sqlx::query_scalar!(
        r#"SELECT user_id AS "value!" FROM contacts WHERE username = ?"#,
        MOCK_MEDIA_SENDER,
    )
    .fetch_optional(&mut **tx)
    .await?;

    let sender = match existing {
        Some(sender) => {
            sqlx::query!(
                "UPDATE contacts SET account_deleted = 0 WHERE user_id = ?",
                sender
            )
            .execute(&mut **tx)
            .await?;
            sender
        }
        None => {
            // Above every known id, so it collides with no contact and not
            // with the user's own id either.
            let highest: Option<i64> =
                sqlx::query_scalar!(r#"SELECT MAX(user_id) AS "value?: i64" FROM contacts"#)
                    .fetch_one(&mut **tx)
                    .await?;

            let sender = highest.unwrap_or(0).max(local_user_id).max(999_999_999) + 1;

            sqlx::query!(
                r#"
                    INSERT INTO contacts(user_id, username, display_name, accepted,
                        user_discovery_excluded)
                    VALUES (?, ?, 'Mock Media', 1, 1)
                "#,
                sender,
                MOCK_MEDIA_SENDER,
            )
            .execute(&mut **tx)
            .await?;

            sender
        }
    };

    let group = Group::direct_chat_id(local_user_id, sender);

    let received = items.iter().any(|item| !item.outgoing);

    sqlx::query!(
        r#"
            INSERT INTO groups(group_id, group_name, is_direct_chat, is_group_admin, joined_group)
            VALUES (?, 'Mock Media', 1, 1, 1)
            ON CONFLICT(group_id) DO UPDATE SET joined_group = 1
        "#,
        group,
    )
    .execute(&mut **tx)
    .await?;

    sqlx::query!(
        "INSERT OR IGNORE INTO group_members(group_id, contact_id) VALUES (?, ?)",
        group,
        sender,
    )
    .execute(&mut **tx)
    .await?;

    for item in items {
        // The memories backup skips `mock_gen_*`, so mock media never uploads.
        if !item.media_id.starts_with("mock_gen_") {
            return Err(TwonlyError::Generic(
                "mock media ids start with mock_gen_".into(),
            ));
        }

        // Received media was downloaded; sent media has an upload state.
        if item.outgoing != item.upload_state.is_some() {
            return Err(TwonlyError::Generic(
                "only sent mock media has an upload state".into(),
            ));
        }

        let opened_at = item.stored.then_some(item.created_at);
        let download_state = (!item.outgoing).then_some("ready");
        let sender_id = (!item.outgoing).then_some(sender);
        // Sent media reaches the server only once uploaded.
        let ack_by_server = (!item.outgoing || item.upload_state.as_deref() == Some("uploaded"))
            .then_some(item.created_at);

        sqlx::query!(
            r#"
                INSERT INTO media_files(media_id, type, download_state, upload_state, stored,
                    has_thumbnail, created_at, created_at_month)
                VALUES (?, 'image', ?, ?, ?, ?, ?, ?)
            "#,
            item.media_id,
            download_state,
            item.upload_state,
            item.stored,
            item.stored,
            item.created_at,
            item.month,
        )
        .execute(&mut **tx)
        .await?;

        sqlx::query!(
            r#"
                INSERT INTO messages(message_id, group_id, sender_id, type, media_id, is_story,
                    media_stored, opened_at, ack_by_server, created_at)
                VALUES (?, ?, ?, 'media', ?, ?, ?, ?, ?, ?)
            "#,
            item.message_id,
            group,
            sender_id,
            item.media_id,
            item.is_story,
            item.stored,
            opened_at,
            ack_by_server,
            item.created_at,
        )
        .execute(&mut **tx)
        .await?;
    }

    sqlx::query!(
        r#"
            UPDATE groups
            SET archived = 0, deleted_content = 0,
                last_message_received = CASE WHEN ? THEN ? ELSE last_message_received END,
                last_message_exchange = ?
            WHERE group_id = ?
        "#,
        received,
        now,
        now,
        group,
    )
    .execute(&mut **tx)
    .await?;

    Ok(group)
}

/// A consistent, unencrypted inspection copy preserving SQLite metadata.
/// The bound path also supports quotes; existing files are refused.
pub async fn export_debug(database: &AppDatabase, path: &Path) -> Result<()> {
    if path.try_exists()? {
        return Err(TwonlyError::Generic(
            "debug export target already exists".into(),
        ));
    }

    let pool = database.pool.clone();

    let path = path.to_owned();

    crate::database::lifecycle::run(move |operation| async move {
        crate::database::snapshot::create_plaintext(&pool, &path, &operation).await
    })
    .await
}
