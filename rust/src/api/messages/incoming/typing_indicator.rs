/*
 * Copyright (c) 2026, Tobias Müller git@tsmr.eu
 *
 */

use crate::api::proto::client::encrypted_content;
use crate::error::Result;
use crate::utils::milliseconds_to_seconds;
use sqlx::{Sqlite, Transaction};

/// Records a member's chat-open, typing, app-open or chat-closed announcement.
///
/// How long an announcement is shown is measured from the time stored here.
/// An online-only announcement (`sent_online_only`) reached this device within
/// seconds of being sent, so its arrival is used: the sender's clock may be off
/// by more than the indicator lives, which hid it here completely. Older
/// senders queue their announcements, which may arrive long after they were
/// true, so for them the sender's own timestamp still decides.
///
/// The sender's timestamp is kept as well, only to order its announcements
/// against each other.
pub(crate) async fn handle_typing_indicator(
    t: &mut Transaction<'_, Sqlite>, from_user_id: i64, group_id: &str,
    indicator: encrypted_content::TypingIndicator, sent_online_only: bool,
) -> Result<()> {
    let sent_at_ms = indicator.created_at;

    let shown_from = if sent_online_only {
        chrono::Utc::now().timestamp()
    } else {
        milliseconds_to_seconds(sent_at_ms)
    };

    if indicator.chat_closed {
        // A close that was overtaken by a newer open must not hide it again.
        // Both timestamps come from the sender's clock.
        sqlx::query!(
            r#"
            UPDATE group_members
            SET last_chat_opened = NULL, last_type_indicator = NULL, recording_audio = 0,
                last_presence_sent_at = NULL, open_webxdc_instance = NULL
            WHERE group_id = ? AND contact_id = ?
                AND (last_presence_sent_at IS NULL OR last_presence_sent_at <= ?)
            "#,
            group_id,
            from_user_id,
            sent_at_ms,
        )
        .execute(&mut **t)
        .await?;

        return Ok(());
    }

    let typing = indicator.is_typing.then_some(shown_from);
    let recording_audio = indicator.is_typing && indicator.is_recording_audio;

    sqlx::query!(
        r#"
        UPDATE group_members
        SET last_chat_opened = ?, last_type_indicator = ?, recording_audio = ?,
            last_presence_sent_at = ?, open_webxdc_instance = ?
        WHERE group_id = ? AND contact_id = ?
        "#,
        shown_from,
        typing,
        recording_audio,
        sent_at_ms,
        indicator.open_webxdc_instance,
        group_id,
        from_user_id,
    )
    .execute(&mut **t)
    .await?;

    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::database::app::AppDatabase;

    const HOUR_MS: i64 = 60 * 60 * 1000;

    async fn database() -> anyhow::Result<(tempfile::TempDir, AppDatabase)> {
        let temp = tempfile::tempdir()?;

        let db = AppDatabase::new(
            temp.path().join("app.sqlite").to_str().unwrap(),
            None,
            false,
        )
        .await?;

        db.run_migrations().await?;

        sqlx::query!("INSERT INTO contacts(user_id, username) VALUES (7, 'sender')")
            .execute(&db.pool)
            .await?;

        sqlx::query!(
            "INSERT INTO groups(group_id, group_name, is_direct_chat) VALUES ('chat', 'Sender', 1)"
        )
        .execute(&db.pool)
        .await?;

        sqlx::query!("INSERT INTO group_members(group_id, contact_id) VALUES ('chat', 7)")
            .execute(&db.pool)
            .await?;

        Ok((temp, db))
    }

    async fn announce(
        db: &AppDatabase, created_at: i64, is_typing: bool, chat_closed: bool,
        sent_online_only: bool,
    ) -> anyhow::Result<()> {
        receive(
            db,
            encrypted_content::TypingIndicator {
                is_typing,
                created_at,
                chat_closed,
                is_recording_audio: false,
                open_webxdc_instance: None,
            },
            sent_online_only,
        )
        .await
    }

    async fn receive(
        db: &AppDatabase, indicator: encrypted_content::TypingIndicator, sent_online_only: bool,
    ) -> anyhow::Result<()> {
        let mut t = db.pool.begin().await?;

        handle_typing_indicator(&mut t, 7, "chat", indicator, sent_online_only).await?;

        t.commit().await?;

        Ok(())
    }

    async fn announce_app(db: &AppDatabase, created_at: i64, app: &str) -> anyhow::Result<()> {
        receive(
            db,
            encrypted_content::TypingIndicator {
                is_typing: false,
                created_at,
                chat_closed: false,
                is_recording_audio: false,
                open_webxdc_instance: Some(app.to_owned()),
            },
            true,
        )
        .await
    }

    /// The app the member has open, as the Flutter side reads it.
    async fn open_app(db: &AppDatabase) -> anyhow::Result<Option<String>> {
        let mut connection = db.pool.acquire().await?;

        let members = crate::database::app::groups::queries::members(
            &mut connection,
            &crate::database::app::groups::table::GroupMembersQuery {
                group_id: Some("chat".to_owned()),
                contact_id: None,
                active_only: true,
                typing_only: false,
                order_for_chats: false,
            },
        )
        .await?;

        Ok(members
            .into_iter()
            .next()
            .and_then(|member| member.open_webxdc_instance))
    }

    async fn presence(db: &AppDatabase) -> anyhow::Result<(Option<i64>, Option<i64>)> {
        let row = sqlx::query!(
            "SELECT last_chat_opened, last_type_indicator FROM group_members \
             WHERE group_id = 'chat' AND contact_id = 7"
        )
        .fetch_one(&db.pool)
        .await?;

        Ok((row.last_chat_opened, row.last_type_indicator))
    }

    #[tokio::test]
    async fn an_online_only_announcement_counts_from_its_arrival() -> anyhow::Result<()> {
        let (_temp, db) = database().await?;

        // The sender's clock is an hour behind: counted from it, the
        // indicator would be an hour old and never shown.
        let now = chrono::Utc::now().timestamp();
        announce(&db, now * 1000 - HOUR_MS, true, false, true).await?;

        let (opened, typing) = presence(&db).await?;

        for value in [opened, typing] {
            let value = value.expect("the announcement was not stored");
            assert!((value - now).abs() <= 5, "stored {value}, arrived at {now}");
        }

        Ok(())
    }

    #[tokio::test]
    async fn a_queued_announcement_still_counts_from_the_senders_clock() -> anyhow::Result<()> {
        let (_temp, db) = database().await?;

        // An older sender queues it, so it may arrive long after it was true.
        let sent_at = chrono::Utc::now().timestamp_millis() - HOUR_MS;
        announce(&db, sent_at, true, false, false).await?;

        assert_eq!(
            presence(&db).await?,
            (Some(sent_at / 1000), Some(sent_at / 1000))
        );

        Ok(())
    }

    #[tokio::test]
    async fn a_close_overtaken_by_a_newer_open_does_not_hide_it() -> anyhow::Result<()> {
        let (_temp, db) = database().await?;

        // Both within one second: only the milliseconds tell them apart.
        let second = chrono::Utc::now().timestamp() * 1000;
        announce(&db, second + 800, true, false, true).await?;
        announce(&db, second + 200, false, true, true).await?;

        let (opened, typing) = presence(&db).await?;
        assert!(opened.is_some() && typing.is_some());

        // A close sent after the open still hides it.
        announce(&db, second + 900, false, true, true).await?;
        assert_eq!(presence(&db).await?, (None, None));

        Ok(())
    }

    #[tokio::test]
    async fn an_open_app_is_named_until_the_member_is_back_in_the_chat() -> anyhow::Result<()> {
        let (_temp, db) = database().await?;
        let now = chrono::Utc::now().timestamp_millis();

        announce_app(&db, now, "game-a").await?;
        assert_eq!(open_app(&db).await?.as_deref(), Some("game-a"));
        // Shown for as long as the announcement counts, like an open chat.
        assert!(matches!(presence(&db).await?, (Some(_), None)));

        announce_app(&db, now + 1, "game-b").await?;
        assert_eq!(open_app(&db).await?.as_deref(), Some("game-b"));

        // What an app that knows nothing of webxdc presence sends, too.
        announce(&db, now + 2, false, false, true).await?;
        assert_eq!(open_app(&db).await?, None);
        assert!(presence(&db).await?.0.is_some());

        Ok(())
    }

    #[tokio::test]
    async fn closing_an_app_clears_it_unless_it_was_opened_again() -> anyhow::Result<()> {
        let (_temp, db) = database().await?;
        let now = chrono::Utc::now().timestamp_millis();

        announce_app(&db, now + 800, "game").await?;
        announce(&db, now + 200, false, true, true).await?;
        assert_eq!(open_app(&db).await?.as_deref(), Some("game"));

        announce(&db, now + 900, false, true, true).await?;
        assert_eq!(open_app(&db).await?, None);
        assert_eq!(presence(&db).await?, (None, None));

        Ok(())
    }
}
