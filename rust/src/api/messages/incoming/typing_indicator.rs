/*
 * Copyright (c) 2026, Tobias Müller git@tsmr.eu
 *
 */

use crate::api::proto::client::encrypted_content;
use crate::error::Result;
use crate::utils::milliseconds_to_seconds;
use sqlx::{Sqlite, Transaction};

pub(crate) async fn handle_typing_indicator(
    t: &mut Transaction<'_, Sqlite>, from_user_id: i64, group_id: &str,
    indicator: encrypted_content::TypingIndicator,
) -> Result<()> {
    let created_at = milliseconds_to_seconds(indicator.created_at);

    if indicator.chat_closed {
        // A close that was overtaken by a newer open must not hide it again.
        sqlx::query!(
            r#"
            UPDATE group_members
            SET last_chat_opened = NULL, last_type_indicator = NULL, recording_audio = 0
            WHERE group_id = ? AND contact_id = ?
                AND (last_chat_opened IS NULL OR last_chat_opened <= ?)
            "#,
            group_id,
            from_user_id,
            created_at,
        )
        .execute(&mut **t)
        .await?;

        return Ok(());
    }

    let typing = indicator.is_typing.then_some(created_at);
    let recording_audio = indicator.is_typing && indicator.is_recording_audio;

    sqlx::query!(
        r#"
        UPDATE group_members
        SET last_chat_opened = ?, last_type_indicator = ?, recording_audio = ?
        WHERE group_id = ? AND contact_id = ?
        "#,
        created_at,
        typing,
        recording_audio,
        group_id,
        from_user_id,
    )
    .execute(&mut **t)
    .await?;

    Ok(())
}
