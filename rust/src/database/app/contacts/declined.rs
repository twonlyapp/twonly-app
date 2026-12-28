//! Declined contact requests. For [`COOLDOWN_SECONDS`] the same person cannot
//! ask again: what they send is dropped without telling them.

use crate::error::Result;
use crate::utils::current_time;
use sqlx::{Sqlite, SqliteConnection, Transaction};

pub(crate) const COOLDOWN_SECONDS: i64 = 30 * 24 * 60 * 60;

pub(crate) async fn record(t: &mut Transaction<'_, Sqlite>, contact_id: i64) -> Result<()> {
    let now = current_time().timestamp();

    let expired = now - COOLDOWN_SECONDS;

    sqlx::query!(
        "DELETE FROM declined_contact_requests WHERE declined_at <= ?",
        expired
    )
    .execute(&mut **t)
    .await?;

    sqlx::query!(
        "INSERT INTO declined_contact_requests(contact_id, declined_at) VALUES (?, ?)
         ON CONFLICT(contact_id) DO UPDATE SET declined_at = excluded.declined_at",
        contact_id,
        now
    )
    .execute(&mut **t)
    .await?;

    Ok(())
}

pub(crate) async fn clear(t: &mut Transaction<'_, Sqlite>, contact_id: i64) -> Result<()> {
    sqlx::query!(
        "DELETE FROM declined_contact_requests WHERE contact_id = ?",
        contact_id
    )
    .execute(&mut **t)
    .await?;

    Ok(())
}

/// Whether the user declined this person recently enough to ignore them.
pub(crate) async fn is_active(t: &mut Transaction<'_, Sqlite>, contact_id: i64) -> Result<bool> {
    let expired = current_time().timestamp() - COOLDOWN_SECONDS;

    Ok(sqlx::query_scalar!(
        r#"SELECT EXISTS(
            SELECT 1 FROM declined_contact_requests WHERE contact_id = ? AND declined_at > ?
        ) AS "active!: bool""#,
        contact_id,
        expired
    )
    .fetch_one(&mut **t)
    .await?)
}

/// How many people are ignored right now.
pub(crate) async fn count(connection: &mut SqliteConnection) -> Result<i64> {
    let expired = current_time().timestamp() - COOLDOWN_SECONDS;

    Ok(sqlx::query_scalar!(
        r#"SELECT COUNT(*) AS "count!" FROM declined_contact_requests WHERE declined_at > ?"#,
        expired
    )
    .fetch_one(connection)
    .await?)
}
