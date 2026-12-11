/*
 * Copyright (c) 2026, Tobias Müller git@tsmr.eu
 *
 */

//! "Import your flames" lets two friends who just moved to twonly bring the
//! streak they had in another app, such as Snapchat. The number cannot be
//! verified, so the import is limited instead: once per direct chat, and only
//! while the contact is new on this device.

use sqlx::{Sqlite, Transaction};

use crate::error::Result;
use crate::utils::start_of_local_day;

use super::native::{FlameRow, Group};

const DAY: i64 = 24 * 60 * 60;

/// How long after adding a contact its streak can still be imported.
pub const CARRY_OVER_WINDOW_DAYS: i64 = 60;

/// Snapchat started in 2011, so no real streak is longer than this.
pub const MAX_CARRY_OVER_DAYS: i64 = 10_000;

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum FlameImportStatus {
    /// The streak can still be imported.
    Available,
    /// This chat already carried a streak over, from either side.
    AlreadyImported,
    /// The contact was added more than [`CARRY_OVER_WINDOW_DAYS`] days ago.
    TooOld,
}

/// One direct chat in the "Import your flames" list.
#[derive(Debug, Clone)]
pub struct FlameImportCandidate {
    pub group_id: String,
    pub contact_id: i64,
    pub name: String,
    pub status: FlameImportStatus,
    /// Whole days left to import, while the status is `Available`.
    pub days_left: Option<i64>,
    pub carried_over_days: Option<i64>,
}

fn status(created_at: i64, carried_over_days: Option<i64>, now: i64) -> FlameImportStatus {
    if carried_over_days.is_some() {
        FlameImportStatus::AlreadyImported
    } else if created_at < now - CARRY_OVER_WINDOW_DAYS * DAY {
        FlameImportStatus::TooOld
    } else {
        FlameImportStatus::Available
    }
}

impl Group {
    /// Every direct chat with a contact that still exists, newest contact
    /// first, with whether its streak can be imported.
    pub async fn flame_import_candidates(
        pool: &sqlx::Pool<Sqlite>, now: i64,
    ) -> Result<Vec<FlameImportCandidate>> {
        let rows = sqlx::query!(
            r#"SELECT g.group_id AS "group_id!",
                      c.user_id AS "contact_id!",
                      COALESCE(NULLIF(c.nick_name, ''), c.display_name, c.username) AS "name!: String",
                      c.created_at AS "created_at!",
                      g.carried_over_days
               FROM groups g
               JOIN group_members m ON m.group_id = g.group_id
               JOIN contacts c ON c.user_id = m.contact_id
               WHERE g.is_direct_chat = 1
                 AND g.left_group = 0
                 AND c.blocked = 0
                 AND c.account_deleted = 0
                 AND c.accepted = 1
               ORDER BY c.created_at DESC, g.group_id"#
        )
        .fetch_all(pool)
        .await?;

        Ok(rows
            .into_iter()
            .map(|row| {
                let status = status(row.created_at, row.carried_over_days, now);

                let days_left = (status == FlameImportStatus::Available).then(|| {
                    (row.created_at + CARRY_OVER_WINDOW_DAYS * DAY - now).div_euclid(DAY) + 1
                });

                FlameImportCandidate {
                    group_id: row.group_id,
                    contact_id: row.contact_id,
                    name: row.name,
                    status,
                    days_left,
                    carried_over_days: row.carried_over_days,
                }
            })
            .collect())
    }

    /// Sets the streak of a new direct chat to `days` and marks today as
    /// exchanged in both directions, so the value survives the next
    /// derivation. Returns `false` when the chat cannot import (anymore), or
    /// `days` is not above the streak it already has.
    pub async fn carry_over_flames(
        tr: &mut Transaction<'_, Sqlite>, group_id: &str, days: i64, now: i64,
    ) -> Result<bool> {
        if !(1..=MAX_CARRY_OVER_DAYS).contains(&days) {
            return Ok(false);
        }

        let Some(group) = sqlx::query!(
            r#"SELECT g.flame_counter,
                      g.last_message_send, g.last_message_received, g.last_flame_counter_change,
                      g.vacation_from, g.vacation_until, g.vacation_icon,
                      g.peer_vacation_from, g.peer_vacation_until, g.peer_vacation_icon,
                      g.carried_over_days,
                      c.created_at AS "created_at!"
               FROM groups g
               JOIN group_members m ON m.group_id = g.group_id
               JOIN contacts c ON c.user_id = m.contact_id
               WHERE g.group_id = ?
                 AND g.is_direct_chat = 1
                 AND g.left_group = 0
                 AND c.blocked = 0
                 AND c.account_deleted = 0
                 AND c.accepted = 1"#,
            group_id,
        )
        .fetch_optional(&mut **tr)
        .await?
        else {
            return Ok(false);
        };

        if status(group.created_at, group.carried_over_days, now) != FlameImportStatus::Available {
            return Ok(false);
        }

        let current = FlameRow {
            group_id: group_id.to_string(),
            flame_counter: group.flame_counter,
            also_best_friend: 0,
            last_message_send: group.last_message_send,
            last_message_received: group.last_message_received,
            last_flame_counter_change: group.last_flame_counter_change,
            vacation_from: group.vacation_from,
            vacation_until: group.vacation_until,
            vacation_icon: group.vacation_icon,
            peer_vacation_from: group.peer_vacation_from,
            peer_vacation_until: group.peer_vacation_until,
            peer_vacation_icon: group.peer_vacation_icon,
        }
        .derive(start_of_local_day()?, now, false)
        .counter;

        // The peer merges a forced sync by keeping the larger counter, so a
        // smaller value would only ever change this side.
        if days <= current {
            return Ok(false);
        }

        sqlx::query!(
            r#"UPDATE groups SET
                   flame_counter = ?,
                   max_flame_counter = MAX(max_flame_counter, ?),
                   max_flame_counter_from = CASE WHEN ? >= max_flame_counter
                                                 THEN ? ELSE max_flame_counter_from END,
                   last_flame_counter_change = ?,
                   last_message_send = ?,
                   last_message_received = ?,
                   carried_over_days = ?
               WHERE group_id = ?"#,
            days,
            days,
            days,
            now,
            now,
            now,
            now,
            days,
            group_id,
        )
        .execute(&mut **tr)
        .await?;

        Ok(true)
    }

    /// The streak this chat carried over from another app, if any.
    pub async fn carried_over_days(
        executor: impl sqlx::Executor<'_, Database = Sqlite>, group_id: &str,
    ) -> Result<Option<i64>> {
        Ok(sqlx::query_scalar!(
            "SELECT carried_over_days FROM groups WHERE group_id = ?",
            group_id,
        )
        .fetch_optional(executor)
        .await?
        .flatten())
    }
}

#[cfg(test)]
#[path = "carry_over_tests.rs"]
mod tests;
