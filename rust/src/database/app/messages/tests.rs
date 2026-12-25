use super::table::*;
use super::{queries, writes};
use crate::database::app::AppDatabase;
use crate::error::TwonlyError;
use std::sync::atomic::{AtomicUsize, Ordering};

async fn open(path: &str) -> AppDatabase {
    let db = AppDatabase::new(path, None, false).await.unwrap();

    db.run_migrations().await.unwrap();

    db
}

fn input(filter: MessageFilter) -> MessageQuery {
    MessageQuery {
        filter,
        group_id: None,
        ids: vec![],
        limit: 2,
        before: None,
        before_message_id: None,
        now_ms: 100000,
    }
}

async fn seed(tx: &mut sqlx::Transaction<'_, sqlx::Sqlite>) {
    sqlx::query("INSERT INTO contacts(user_id,username) VALUES (7,'alice')")
        .execute(&mut **tx)
        .await
        .unwrap();

    sqlx::query("INSERT INTO groups(group_id,group_name) VALUES ('g','G')")
        .execute(&mut **tx)
        .await
        .unwrap();

    sqlx::query(
        "INSERT INTO media_files(media_id,type,download_state) VALUES ('media','image','ready')",
    )
    .execute(&mut **tx)
    .await
    .unwrap();

    sqlx::query(
        r#"
            INSERT INTO messages(message_id,group_id,sender_id,type,content,created_at)
            VALUES ('a','g',7,'text','A',10),
                ('b','g',7,'text','B',10),
                ('c','g',7,'text','C',11)
        "#,
    )
    .execute(&mut **tx)
    .await
    .unwrap();

    sqlx::query(
        r#"
            INSERT INTO messages(message_id,group_id,sender_id,type,media_id,created_at)
            VALUES ('image','g',7,'media','media',12)
        "#,
    )
    .execute(&mut **tx)
    .await
    .unwrap();
}

#[tokio::test]

async fn message_queries_use_stable_pagination_and_native_edits_are_atomic() {
    let directory = tempfile::tempdir().unwrap();

    let path = directory.path().join("app.sqlite");

    let database = open(path.to_str().unwrap()).await;

    let mut tx = database.pool.begin().await.unwrap();

    seed(&mut tx).await;

    let mut page = input(MessageFilter::Page);

    page.group_id = Some("g".into());

    assert_eq!(
        queries::list(&mut tx, &page)
            .await
            .unwrap()
            .iter()
            .map(|r| r.message_id.as_str())
            .collect::<Vec<_>>(),
        vec!["c", "image"]
    );

    page.before = Some(11);

    page.before_message_id = Some("c".into());

    assert_eq!(
        queries::list(&mut tx, &page)
            .await
            .unwrap()
            .iter()
            .map(|r| r.message_id.as_str())
            .collect::<Vec<_>>(),
        vec!["a", "b"]
    );

    writes::edit(&mut tx, Some(8), "a", "wrong", 20)
        .await
        .unwrap();

    assert!(queries::history(&mut tx, "a").await.unwrap().is_empty());

    writes::edit(&mut tx, Some(7), "a", "new", 20)
        .await
        .unwrap();

    assert_eq!(
        queries::history(&mut tx, "a").await.unwrap()[0]
            .content
            .as_deref(),
        Some("A")
    );

    assert_eq!(
        queries::get(&mut tx, "a")
            .await
            .unwrap()
            .unwrap()
            .content
            .as_deref(),
        Some("new")
    );

    for filter in [
        MessageFilter::Unopened,
        MessageFilter::MediaUnopened,
        MessageFilter::Last,
        MessageFilter::LatestByGroup,
        MessageFilter::Ids,
        MessageFilter::MediaIds,
    ] {
        queries::list(&mut tx, &input(filter)).await.unwrap();
    }

    assert_eq!(queries::unopened_media(&mut tx).await.unwrap().len(), 1);

    queries::actions(&mut tx, "a").await.unwrap();

    queries::delivery_actions(&mut tx, &["a".into()])
        .await
        .unwrap();

    writes::purge(&mut tx, 100000).await.unwrap();

    writes::clear_chat(&mut tx, "g").await.unwrap();

    assert!(queries::get(&mut tx, "a").await.unwrap().is_none());
}

#[tokio::test]

async fn file_removal_waits_for_commit_survives_reopen_and_respects_recreated_media() {
    let directory = tempfile::tempdir().unwrap();

    let path = directory.path().join("app.sqlite");

    let database = open(path.to_str().unwrap()).await;

    let mut tx = database.pool.begin().await.unwrap();

    seed(&mut tx).await;

    tx.commit().await.unwrap();

    let calls = AtomicUsize::new(0);

    let mut tx = database.pool.begin().await.unwrap();

    writes::delete_from_sender(&mut tx, Some(8), "image")
        .await
        .unwrap();

    assert!(queries::get(&mut tx, "image")
        .await
        .unwrap()
        .unwrap()
        .media_id
        .is_some());

    writes::delete_from_sender(&mut tx, Some(7), "image")
        .await
        .unwrap();

    tx.rollback().await.unwrap();

    writes::drain_file_removals(&database, |_, _| {
        calls.fetch_add(1, Ordering::SeqCst);

        Ok(())
    })
    .await
    .unwrap();

    assert_eq!(calls.load(Ordering::SeqCst), 0);

    let mut tx = database.pool.begin().await.unwrap();

    writes::delete_from_sender(&mut tx, Some(7), "image")
        .await
        .unwrap();

    tx.commit().await.unwrap();

    database.pool.close().await;

    let database = open(path.to_str().unwrap()).await;

    assert!(
        writes::drain_file_removals(&database, |_, _| Err(TwonlyError::Generic(
            "disk error".into()
        )))
        .await
        .is_err()
    );

    assert_eq!(
        sqlx::query_scalar::<_, i64>("SELECT COUNT(*) FROM pending_media_file_removals")
            .fetch_one(&database.pool)
            .await
            .unwrap(),
        1
    );

    sqlx::query("INSERT INTO media_files(media_id,type) VALUES ('media','image')")
        .execute(&database.pool)
        .await
        .unwrap();

    writes::drain_file_removals(&database, |_, _| {
        calls.fetch_add(1, Ordering::SeqCst);

        Ok(())
    })
    .await
    .unwrap();

    assert_eq!(calls.load(Ordering::SeqCst), 0);

    assert_eq!(
        sqlx::query_scalar::<_, i64>("SELECT COUNT(*) FROM pending_media_file_removals")
            .fetch_one(&database.pool)
            .await
            .unwrap(),
        0
    );

    // A committed deletion with no replacement removes its files exactly once.
    let file = directory.path().join("removed-media.webp");

    std::fs::write(&file, [1, 2, 3]).unwrap();

    sqlx::query(
        r#"
            INSERT INTO pending_media_file_removals(media_id, media_type)
            VALUES ('removed-media', 'image')
        "#,
    )
    .execute(&database.pool)
    .await
    .unwrap();

    writes::drain_file_removals(&database, |id, media_type| {
        assert_eq!(id, "removed-media");

        assert_eq!(media_type, "image");

        calls.fetch_add(1, Ordering::SeqCst);

        std::fs::remove_file(&file).unwrap();

        Ok(())
    })
    .await
    .unwrap();

    assert!(!file.exists());

    writes::drain_file_removals(&database, |_, _| {
        panic!("successful file cleanup must not be repeated")
    })
    .await
    .unwrap();

    assert_eq!(calls.load(Ordering::SeqCst), 1);
}

// Storage regressions formerly run through the Flutter/Drift DAO suite.
#[tokio::test]

async fn removing_media_keeps_message_history_but_excludes_broken_chat_previews() {
    let directory = tempfile::tempdir().unwrap();

    let database = open(directory.path().join("app.sqlite").to_str().unwrap()).await;

    let mut tx = database.pool.begin().await.unwrap();

    seed(&mut tx).await;

    crate::database::app::mediafiles::writes::delete(&mut tx, "media")
        .await
        .unwrap();

    assert_eq!(
        queries::get(&mut tx, "image")
            .await
            .unwrap()
            .unwrap()
            .media_id,
        None
    );

    for filter in [
        MessageFilter::Unopened,
        MessageFilter::Last,
        MessageFilter::LatestByGroup,
    ] {
        let mut query = input(filter);

        query.group_id = Some("g".into());

        query.limit = 100;

        let rows = queries::list(&mut tx, &query).await.unwrap();

        assert!(!rows.is_empty());

        assert!(!rows.iter().any(|row| row.message_id == "image"));
    }

    assert!(queries::list(&mut tx, &input(MessageFilter::MediaUnopened))
        .await
        .unwrap()
        .is_empty());

    tx.commit().await.unwrap();

    database.pool.close().await;
}

#[tokio::test]

async fn retention_preserves_unopened_messages_and_inclusive_history_boundaries() {
    let directory = tempfile::tempdir().unwrap();

    let database = open(directory.path().join("app.sqlite").to_str().unwrap()).await;

    let mut tx = database.pool.begin().await.unwrap();

    for (group, hours) in [("short", 2), ("long", 4), ("direct", 2)] {
        sqlx::query(
            r#"
                INSERT INTO groups(group_id, group_name, is_direct_chat, delete_messages_after_milliseconds)
                VALUES (?, ?, ?, ?)
            "#,
        ).bind(group).bind(group).bind(group == "direct").bind(hours * 3600000)
            .execute(&mut *tx).await.unwrap();

        for kind in [
            "createdGroup",
            "removedMember",
            "addMember",
            "leftGroup",
            "promoteToAdmin",
            "demoteToMember",
            "updatedGroupName",
            "changeDisplayMaxTime",
            "updatedContactUsername",
            "updatedContactDisplayName",
        ] {
            for age in [1, 2, 3, 5] {
                sqlx::query(
                    r#"
                        INSERT INTO group_histories(group_history_id, group_id, type, action_at)
                        VALUES (?, ?, ?, ?)
                    "#,
                )
                .bind(format!("{group}-{kind}-{age}"))
                .bind(group)
                .bind(kind)
                .bind(100000 - age * 3600)
                .execute(&mut *tx)
                .await
                .unwrap();
            }
        }
    }

    sqlx::query(
        r#"
            INSERT INTO messages(message_id, group_id, type, opened_by_all, created_at, is_deleted_from_sender)
            VALUES ('unopened', 'short', 'text', NULL, 80000, 0),
                   ('expired', 'short', 'text', 80000, 80000, 0),
                   ('boundary', 'short', 'text', 92800, 80000, 0),
                   ('recent', 'short', 'text', 95000, 80000, 0),
                   ('deleted', 'short', 'text', NULL, 80000, 1)
        "#,
    ).execute(&mut *tx).await.unwrap();

    writes::purge(&mut tx, 100000000).await.unwrap();

    let remaining: Vec<String> =
        sqlx::query_scalar("SELECT message_id FROM messages ORDER BY message_id")
            .fetch_all(&mut *tx)
            .await
            .unwrap();

    assert_eq!(remaining, vec!["boundary", "recent", "unopened"]);

    for (group, expected) in [("short", 20), ("long", 30), ("direct", 20)] {
        assert_eq!(
            crate::database::app::groups::queries::history(&mut tx, group, None)
                .await
                .unwrap()
                .len(),
            expected
        );
    }

    writes::purge(&mut tx, 100000000).await.unwrap();

    assert_eq!(
        sqlx::query_scalar::<_, i64>("SELECT COUNT(*) FROM groups")
            .fetch_one(&mut *tx)
            .await
            .unwrap(),
        3
    );

    assert_eq!(
        sqlx::query_scalar::<_, i64>("SELECT COUNT(*) FROM group_histories")
            .fetch_one(&mut *tx)
            .await
            .unwrap(),
        70
    );

    tx.commit().await.unwrap();

    database.pool.close().await;
}

#[tokio::test]

async fn received_widget_images_survive_chat_retention_without_showing_expired_previews() {
    let directory = tempfile::tempdir().unwrap();

    let database = open(directory.path().join("app.sqlite").to_str().unwrap()).await;

    let mut tx = database.pool.begin().await.unwrap();

    sqlx::query("INSERT INTO contacts(user_id, username) VALUES (2, 'sender')")
        .execute(&mut *tx)
        .await
        .unwrap();

    sqlx::query(
        r#"
            INSERT INTO groups(group_id, group_name, delete_messages_after_milliseconds)
            VALUES ('widgets', 'Widgets', 7200000)
        "#,
    )
    .execute(&mut *tx)
    .await
    .unwrap();

    for (id, sender, widget, at) in [
        ("received-widget-expired", Some(2_i64), true, 80000),
        ("sent-widget-expired", None, true, 80000),
        ("received-media-expired", Some(2), false, 80000),
        ("sent-widget-recent", None, true, 95000),
        ("received-widget-recent", Some(2), true, 95000),
    ] {
        sqlx::query(
            r#"
                INSERT INTO media_files(media_id, type, is_widget_media, download_state)
                VALUES (?, 'image', ?, 'ready')
            "#,
        )
        .bind(id)
        .bind(widget)
        .execute(&mut *tx)
        .await
        .unwrap();

        sqlx::query(
            r#"
                INSERT INTO messages(message_id, group_id, sender_id, type, media_id,
                    is_widget_media, opened_at, opened_by_all, created_at)
                VALUES (?, 'widgets', ?, 'media', ?, ?, ?, ?, ?)
            "#,
        )
        .bind(id)
        .bind(sender)
        .bind(id)
        .bind(widget)
        .bind(at)
        .bind(at)
        .bind(at)
        .execute(&mut *tx)
        .await
        .unwrap();
    }

    let mut query = input(MessageFilter::Page);

    query.group_id = Some("widgets".into());

    query.limit = 100;

    query.now_ms = 100000000;

    assert_eq!(
        queries::list(&mut tx, &query)
            .await
            .unwrap()
            .iter()
            .map(|row| row.message_id.as_str())
            .collect::<Vec<_>>(),
        vec!["received-widget-recent", "sent-widget-recent"]
    );

    writes::purge(&mut tx, query.now_ms).await.unwrap();

    let ids: Vec<String> =
        sqlx::query_scalar("SELECT message_id FROM messages ORDER BY message_id")
            .fetch_all(&mut *tx)
            .await
            .unwrap();

    assert_eq!(
        ids,
        vec![
            "received-widget-expired",
            "received-widget-recent",
            "sent-widget-recent"
        ]
    );

    assert_eq!(
        sqlx::query_scalar::<_, String>(
            "SELECT download_state FROM media_files WHERE media_id = 'received-widget-expired'"
        )
        .fetch_one(&mut *tx)
        .await
        .unwrap(),
        "ready"
    );

    tx.commit().await.unwrap();

    database.pool.close().await;
}

#[tokio::test]

async fn clearing_chat_preserves_only_one_time_app_state_and_updates() {
    let directory = tempfile::tempdir().unwrap();

    let database = open(directory.path().join("app.sqlite").to_str().unwrap()).await;

    let mut tx = database.pool.begin().await.unwrap();

    for statement in [
        "INSERT INTO groups(group_id, group_name) VALUES ('chat', 'Trip')",
        r#"
            INSERT INTO messages(message_id, group_id, type)
            VALUES ('text', 'chat', 'text'), ('expenses-card', 'chat', 'webxdcApp'), ('game-card', 'chat',
                'webxdcApp')
        "#,
        r#"
            INSERT INTO webxdc_apps(app_id, version, name, bundle_sha256, bundle_bytes, cached_at, one_time)
            VALUES ('expenses', 1, 'Expenses', 'expense-hash', 1, 0, 1), ('game', 1, 'Game', 'game-hash', 1, 0, 0)
        "#,
        r#"
            INSERT INTO webxdc_instances(instance_id, group_id, app_id, version, origin_token, created_at,
                last_update_at)
            VALUES ('expenses-card', 'chat', 'expenses', 1, 'expenses-origin', 0, 0), ('game-card', 'chat', 'game',
                1, 'game-origin', 0, 0)
        "#,
        r#"
            INSERT INTO webxdc_updates(instance_id, serial, message_id, payload, received_at)
            VALUES ('expenses-card', 1, 'expense-update', '{}', 0)
        "#,
    ] {
        sqlx::query(sqlx::AssertSqlSafe(statement))
            .execute(&mut *tx)
            .await
            .unwrap();
    }

    writes::clear_chat(&mut tx, "chat").await.unwrap();

    assert_eq!(
        sqlx::query_scalar::<_, String>("SELECT message_id FROM messages")
            .fetch_all(&mut *tx)
            .await
            .unwrap(),
        vec!["expenses-card"]
    );

    assert_eq!(
        sqlx::query_scalar::<_, String>("SELECT instance_id FROM webxdc_instances")
            .fetch_all(&mut *tx)
            .await
            .unwrap(),
        vec!["expenses-card"]
    );

    assert_eq!(
        sqlx::query_scalar::<_, i64>("SELECT COUNT(*) FROM webxdc_updates")
            .fetch_one(&mut *tx)
            .await
            .unwrap(),
        1
    );

    assert!(
        crate::database::app::groups::queries::get(&mut tx, "chat")
            .await
            .unwrap()
            .unwrap()
            .deleted_content
    );

    tx.commit().await.unwrap();

    database.pool.close().await;
}

#[tokio::test]

async fn delivery_status_excludes_group_failures_but_keeps_recipient_details() {
    let directory = tempfile::tempdir().unwrap();

    let database = open(directory.path().join("app.sqlite").to_str().unwrap()).await;

    let mut tx = database.pool.begin().await.unwrap();

    for statement in [
        "INSERT INTO contacts(user_id, username) VALUES (7, 'recipient')",
        r#"
            INSERT INTO groups(group_id, group_name, is_direct_chat)
            VALUES ('direct', 'Direct', 1), ('group', 'Group', 0)
        "#,
        r#"
            INSERT INTO messages(message_id, group_id, type)
            VALUES ('direct', 'direct', 'media'), ('group', 'group', 'media')
        "#,
        r#"
            INSERT INTO message_actions(message_id, contact_id, type)
            VALUES ('direct', 7, 'sendFailed'), ('group', 7, 'sendFailed')
        "#,
    ] {
        sqlx::query(sqlx::AssertSqlSafe(statement))
            .execute(&mut *tx)
            .await
            .unwrap();
    }

    let actions = queries::delivery_actions(&mut tx, &["direct".into(), "group".into()])
        .await
        .unwrap();

    assert_eq!(
        actions
            .iter()
            .map(|row| row.message_id.as_str())
            .collect::<Vec<_>>(),
        vec!["direct"]
    );

    let details = queries::actions(&mut tx, "group").await.unwrap();

    assert_eq!(details.actions[0].r#type, "sendFailed");

    assert_eq!(details.contacts[0].user_id, 7);

    tx.commit().await.unwrap();

    database.pool.close().await;
}

#[tokio::test]

async fn delivery_status_follows_app_activity_and_reads_only_the_requested_messages() {
    use std::sync::Arc;

    let directory = tempfile::tempdir().unwrap();

    let database = open(directory.path().join("app.sqlite").to_str().unwrap()).await;

    let mut tx = database.pool.begin().await.unwrap();

    for statement in [
        "INSERT INTO contacts(user_id, username) VALUES (7, 'recipient')",
        "INSERT INTO groups(group_id, group_name, is_direct_chat) VALUES ('direct', 'Direct', 1)",
        r#"
            INSERT INTO messages(message_id, group_id, type, content)
            VALUES ('game-card', 'direct', 'webxdcApp', NULL), ('move-info', 'direct', 'text', 'moved'),
                ('plain', 'direct', 'text', 'hi')
        "#,
        r#"
            INSERT INTO webxdc_instances(instance_id, group_id, app_id, version, origin_token)
            VALUES ('game-card', 'direct', 'game', 1, 'game-origin')
        "#,
        r#"
            INSERT INTO webxdc_updates(instance_id, serial, message_id, payload, info, received_at)
            VALUES ('game-card', 1, 'move', '{}', 'moved', 5)
        "#,
        r#"
            INSERT INTO message_actions(message_id, contact_id, type)
            VALUES ('move-info', 7, 'ackByUserAt'), ('plain', 7, 'ackByUserAt'),
                ('game-card', 7, 'ackByServerAt')
        "#,
        // The history of every other chat: acknowledged messages nobody asked for.
        r#"
            WITH RECURSIVE n(i) AS (SELECT 1 UNION ALL SELECT i + 1 FROM n WHERE i < 20000)
            INSERT INTO messages(message_id, group_id, type, content)
            SELECT 'history-' || i, 'direct', 'text', 'old' FROM n
        "#,
        r#"
            INSERT INTO message_actions(message_id, contact_id, type)
            SELECT message_id, 7, 'ackByUserAt' FROM messages WHERE message_id LIKE 'history-%'
        "#,
    ] {
        sqlx::query(sqlx::AssertSqlSafe(statement))
            .execute(&mut *tx)
            .await
            .unwrap();
    }

    // Count VM instructions rather than time: the cost must follow the
    // requested ids, not the size of message_actions.
    let thousands_of_instructions = Arc::new(AtomicUsize::new(0));

    {
        let counted = thousands_of_instructions.clone();

        tx.lock_handle()
            .await
            .unwrap()
            .set_progress_handler(1_000, move || {
                counted.fetch_add(1, Ordering::Relaxed);

                true
            });
    }

    let actions = queries::delivery_actions(
        &mut tx,
        &["game-card".into(), "plain".into(), "plain".into()],
    )
    .await
    .unwrap();

    tx.lock_handle().await.unwrap().remove_progress_handler();

    // The card reports the receipt of its latest move, each message once.
    assert_eq!(
        actions
            .iter()
            .map(|row| (row.message_id.as_str(), row.r#type.as_str()))
            .collect::<Vec<_>>(),
        vec![("game-card", "ackByUserAt"), ("plain", "ackByUserAt")]
    );

    let spent = thousands_of_instructions.load(Ordering::Relaxed);

    assert!(
        spent < 100,
        "delivery status for two messages ran {spent}k instructions over 20k unrelated actions"
    );

    tx.commit().await.unwrap();

    database.pool.close().await;
}

#[tokio::test]

async fn patches_only_fire_sender_deletion_triggers_when_the_flag_is_present() {
    use crate::database::app::patch::NullableText;

    let directory = tempfile::tempdir().unwrap();

    let database = open(directory.path().join("app.sqlite").to_str().unwrap()).await;

    let mut tx = database.pool.begin().await.unwrap();

    seed(&mut tx).await;

    writes::update(
        &mut tx,
        "a",
        MessagePatch {
            is_deleted_from_sender: Some(true),
            ..Default::default()
        },
    )
    .await
    .unwrap();

    sqlx::query!(
        r#"
            INSERT INTO notification_outbox (
                event_id, notification_id, sender_id, message_id, kind, created_at
            ) VALUES ('patch-trigger', 'patch-trigger', 7, 'a', 'message', 1)
        "#
    )
    .execute(&mut *tx)
    .await
    .unwrap();

    writes::update(
        &mut tx,
        "a",
        MessagePatch {
            content: Some(NullableText {
                value: Some("updated".into()),
            }),
            ..Default::default()
        },
    )
    .await
    .unwrap();

    writes::upsert(
        &mut tx,
        MessagePatch {
            group_id: Some("g".into()),
            message_id: Some("a".into()),
            r#type: Some("text".into()),
            ..Default::default()
        },
    )
    .await
    .unwrap();

    assert_eq!(
        sqlx::query_scalar!(
            "SELECT COUNT(*) FROM notification_outbox WHERE event_id = 'patch-trigger' AND \
             cleared_at IS NULL"
        )
        .fetch_one(&mut *tx)
        .await
        .unwrap(),
        1
    );

    writes::update(
        &mut tx,
        "a",
        MessagePatch {
            is_deleted_from_sender: Some(true),
            ..Default::default()
        },
    )
    .await
    .unwrap();

    assert_eq!(
        sqlx::query_scalar!(
            "SELECT COUNT(*) FROM notification_outbox WHERE event_id = 'patch-trigger' AND \
             cleared_at IS NOT NULL"
        )
        .fetch_one(&mut *tx)
        .await
        .unwrap(),
        1
    );

    tx.rollback().await.unwrap();

    database.pool.close().await;
}

/// Own media nobody received before the server dropped its upload is a send
/// that failed for good. Anything somebody received, or that a newer upload
/// may still deliver, stays.
#[tokio::test]

async fn own_media_nobody_received_before_its_upload_expired_is_deleted() {
    let directory = tempfile::tempdir().unwrap();

    let database = open(directory.path().join("app.sqlite").to_str().unwrap()).await;

    let cutoff = 1_000_000;

    let (old, recent) = (cutoff - 10, cutoff + 10);

    let mut tx = database.pool.begin().await.unwrap();

    sqlx::raw_sql(sqlx::AssertSqlSafe(format!(
        "INSERT INTO contacts(user_id, username) VALUES (7, 'alice'), (8, 'bob');
         INSERT INTO groups(group_id, group_name) VALUES ('g', 'G');
         INSERT INTO media_files(media_id, type) VALUES
             ('lost', 'image'), ('received', 'image'), ('opened', 'image'),
             ('reuploaded', 'image'), ('recent', 'image'), ('incoming', 'image'),
             ('story', 'image');
         INSERT INTO messages(message_id, group_id, sender_id, type, media_id, is_story,
                              opened_at, created_at) VALUES
             ('lost', 'g', NULL, 'media', 'lost', 0, NULL, {old}),
             ('received', 'g', NULL, 'media', 'received', 0, NULL, {old}),
             ('opened', 'g', NULL, 'media', 'opened', 0, {old}, {old}),
             ('reuploaded', 'g', NULL, 'media', 'reuploaded', 0, NULL, {old}),
             ('recent', 'g', NULL, 'media', 'recent', 0, NULL, {recent}),
             ('incoming', 'g', 7, 'media', 'incoming', 0, NULL, {old}),
             ('story', 'g', NULL, 'media', 'story', 1, NULL, {old});
         INSERT INTO message_actions(message_id, contact_id, type) VALUES
             ('received', 7, 'ackByUserAt');
         INSERT INTO receipts(receipt_id, contact_id, message_id, message,
                              will_be_retried_by_media_upload, created_at) VALUES
             ('lost-7', 7, 'lost', x'00', 1, {old}),
             ('received-8', 8, 'received', x'00', 1, {old}),
             ('reuploaded-7', 7, 'reuploaded', x'00', 1, {recent}),
             ('recent-7', 7, 'recent', x'00', 1, {recent}),
             ('text-7', 7, NULL, x'00', 0, {old});"
    )))
    .execute(&mut *tx)
    .await
    .unwrap();

    assert_eq!(
        writes::purge_undelivered_media(&mut tx, cutoff)
            .await
            .unwrap(),
        1
    );

    tx.commit().await.unwrap();

    let messages: Vec<String> =
        sqlx::query_scalar("SELECT message_id FROM messages ORDER BY message_id")
            .fetch_all(&database.pool)
            .await
            .unwrap();

    assert_eq!(
        messages,
        vec![
            "incoming",
            "opened",
            "received",
            "recent",
            "reuploaded",
            "story"
        ]
    );

    // Bob never got the media Alice received; his envelope can deliver
    // nothing any more either. Envelopes that are not media are not this
    // purge's business.
    let receipts: Vec<String> =
        sqlx::query_scalar("SELECT receipt_id FROM receipts ORDER BY receipt_id")
            .fetch_all(&database.pool)
            .await
            .unwrap();

    assert_eq!(receipts, vec!["recent-7", "reuploaded-7", "text-7"]);

    let removals: Vec<String> =
        sqlx::query_scalar("SELECT media_id FROM pending_media_file_removals")
            .fetch_all(&database.pool)
            .await
            .unwrap();

    assert_eq!(removals, vec!["lost"]);

    let lost_media: i64 =
        sqlx::query_scalar("SELECT COUNT(*) FROM media_files WHERE media_id = 'lost'")
            .fetch_one(&database.pool)
            .await
            .unwrap();

    assert_eq!(lost_media, 0);
}

/// Lists the visible message ids of `group` at `now_ms`.
async fn visible(
    tx: &mut sqlx::Transaction<'_, sqlx::Sqlite>, group: &str, now_ms: i64,
) -> Vec<String> {
    let mut query = input(MessageFilter::Page);

    query.group_id = Some(group.into());

    query.limit = 100;

    query.now_ms = now_ms;

    queries::list(tx, &query)
        .await
        .unwrap()
        .into_iter()
        .map(|row| row.message_id)
        .collect()
}

#[tokio::test]

async fn a_late_opener_does_not_bring_back_a_message_that_already_disappeared() {
    use crate::database::app::messages::native::Message;

    let directory = tempfile::tempdir().unwrap();

    let database = open(directory.path().join("app.sqlite").to_str().unwrap()).await;

    let mut tx = database.pool.begin().await.unwrap();

    sqlx::query(
        r#"
            INSERT INTO contacts(user_id, username) VALUES (2, 'early'), (3, 'late');
            INSERT INTO groups(group_id, group_name, delete_messages_after_milliseconds)
            VALUES ('group', 'Group', 3600000);
            INSERT INTO group_members(group_id, contact_id) VALUES ('group', 2), ('group', 3);
            INSERT INTO messages(message_id, group_id, type, content, created_at)
            VALUES ('sent', 'group', 'text', 'hi', 1000);
        "#,
    )
    .execute(&mut *tx)
    .await
    .unwrap();

    Message::record_opened(&mut tx, "sent", 2, 2000)
        .await
        .unwrap();

    // An hour after the first open the message is gone from the chat, but its
    // row stays until the late member has opened it too.
    assert!(visible(&mut tx, "group", 6_000_000).await.is_empty());

    writes::purge(&mut tx, 6_000_000).await.unwrap();

    Message::record_opened(&mut tx, "sent", 3, 5900)
        .await
        .unwrap();

    let row = queries::get(&mut tx, "sent").await.unwrap().unwrap();

    assert_eq!(row.opened_at, Some(2000));

    assert_eq!(row.opened_by_all, Some(5900));

    assert!(visible(&mut tx, "group", 6_000_000).await.is_empty());

    tx.commit().await.unwrap();

    database.pool.close().await;
}

#[tokio::test]

async fn raising_the_deletion_timer_does_not_bring_back_disappeared_messages() {
    let directory = tempfile::tempdir().unwrap();

    let database = open(directory.path().join("app.sqlite").to_str().unwrap()).await;

    let mut tx = database.pool.begin().await.unwrap();

    let now = chrono::Utc::now().timestamp();

    sqlx::query(
        r#"
            INSERT INTO groups(group_id, group_name, delete_messages_after_milliseconds)
            VALUES ('group', 'Group', 3600000), ('other', 'Other', 3600000)
        "#,
    )
    .execute(&mut *tx)
    .await
    .unwrap();

    for (id, group, opened_at, opened_by_all) in [
        // Disappeared under the old timer; everyone has opened it.
        ("gone", "group", Some(now - 7200), Some(now - 7200)),
        // Disappeared, but a member has not opened it yet.
        ("gone-waiting", "group", Some(now - 7200), None),
        // Still visible under the old timer, so it stays visible longer.
        ("visible", "group", Some(now - 600), Some(now - 600)),
        ("unopened", "group", None, None),
        // Another chat keeps its timer and its messages.
        ("other-gone", "other", Some(now - 7200), Some(now - 7200)),
    ] {
        sqlx::query(
            r#"
                INSERT INTO messages(message_id, group_id, type, content, opened_at,
                    opened_by_all, created_at)
                VALUES (?, ?, 'text', 'text', ?, ?, ?)
            "#,
        )
        .bind(id)
        .bind(group)
        .bind(opened_at)
        .bind(opened_by_all)
        .bind(now - 10_000)
        .execute(&mut *tx)
        .await
        .unwrap();
    }

    let now_ms = now * 1000;

    assert_eq!(
        visible(&mut tx, "group", now_ms).await,
        vec!["unopened", "visible"]
    );

    sqlx::query(
        "UPDATE groups SET delete_messages_after_milliseconds = 86400000 WHERE group_id = 'group'",
    )
    .execute(&mut *tx)
    .await
    .unwrap();

    assert_eq!(
        visible(&mut tx, "group", now_ms).await,
        vec!["unopened", "visible"]
    );

    assert_eq!(
        queries::get(&mut tx, "other-gone")
            .await
            .unwrap()
            .unwrap()
            .opened_at,
        Some(now - 7200)
    );

    writes::purge(&mut tx, now_ms).await.unwrap();

    let ids: Vec<String> =
        sqlx::query_scalar("SELECT message_id FROM messages ORDER BY message_id")
            .fetch_all(&mut *tx)
            .await
            .unwrap();

    assert_eq!(ids, vec!["gone-waiting", "unopened", "visible"]);

    // A message that disappeared keeps waiting for the member who has not
    // opened it, and stays gone once they do.
    assert_eq!(
        queries::get(&mut tx, "gone-waiting")
            .await
            .unwrap()
            .unwrap()
            .opened_by_all,
        None
    );

    // Lowering the timer again only hides more.
    sqlx::query(
        "UPDATE groups SET delete_messages_after_milliseconds = 300000 WHERE group_id = 'group'",
    )
    .execute(&mut *tx)
    .await
    .unwrap();

    assert_eq!(visible(&mut tx, "group", now_ms).await, vec!["unopened"]);

    tx.commit().await.unwrap();

    database.pool.close().await;
}

#[tokio::test]

async fn a_chat_without_automatic_deletion_keeps_old_messages() {
    // The app's "Never" timer: 100 years, see
    // unlimitedDeleteMessagesAfterMilliseconds in lib/src/model/group_enums.dart.
    const NEVER_MS: i64 = 100 * 365 * 86_400_000;

    let directory = tempfile::tempdir().unwrap();

    let database = open(directory.path().join("app.sqlite").to_str().unwrap()).await;

    let mut tx = database.pool.begin().await.unwrap();

    let now = chrono::Utc::now().timestamp();

    let ten_years = 10 * 365 * 86_400;

    sqlx::query(
        "INSERT INTO groups(group_id, group_name, delete_messages_after_milliseconds)
            VALUES ('group', 'Group', ?)",
    )
    .bind(NEVER_MS)
    .execute(&mut *tx)
    .await
    .unwrap();

    for id in ["old", "recent"] {
        let opened_at = if id == "old" {
            now - ten_years
        } else {
            now - 60
        };

        sqlx::query(
            r#"
                INSERT INTO messages(message_id, group_id, type, content, opened_at,
                    opened_by_all, created_at)
                VALUES (?, 'group', 'text', 'text', ?, ?, ?)
            "#,
        )
        .bind(id)
        .bind(opened_at)
        .bind(opened_at)
        .bind(opened_at)
        .execute(&mut *tx)
        .await
        .unwrap();
    }

    let now_ms = now * 1000;

    writes::purge(&mut tx, now_ms).await.unwrap();

    assert_eq!(
        visible(&mut tx, "group", now_ms).await,
        vec!["old", "recent"]
    );

    // Turning a timer back on removes what is older than it.
    sqlx::query(
        "UPDATE groups SET delete_messages_after_milliseconds = 86400000 WHERE group_id = 'group'",
    )
    .execute(&mut *tx)
    .await
    .unwrap();

    writes::purge(&mut tx, now_ms).await.unwrap();

    assert_eq!(visible(&mut tx, "group", now_ms).await, vec!["recent"]);

    tx.commit().await.unwrap();

    database.pool.close().await;
}

#[tokio::test]

async fn own_media_every_recipient_failed_or_opened_leaves_after_the_chat_timer() {
    let directory = tempfile::tempdir().unwrap();

    let database = open(directory.path().join("app.sqlite").to_str().unwrap()).await;

    let now = chrono::Utc::now().timestamp();

    // The chats delete after a day; `old` is past that, `recent` is not.
    let (old, recent) = (now - 2 * 86_400, now - 60);

    let mut tx = database.pool.begin().await.unwrap();

    sqlx::raw_sql(sqlx::AssertSqlSafe(format!(
        "INSERT INTO contacts(user_id, username) VALUES (7, 'alice'), (8, 'bob');
         INSERT INTO groups(group_id, group_name, delete_messages_after_milliseconds) VALUES
             ('direct', 'Alice', 86400000), ('group', 'Friends', 86400000);
         INSERT INTO group_members(group_id, contact_id) VALUES
             ('direct', 7), ('group', 7), ('group', 8);
         INSERT INTO media_files(media_id, type, stored) VALUES
             ('failed', 'image', 0), ('failed-recently', 'image', 0), ('waiting', 'image', 0),
             ('settled', 'image', 0), ('memory', 'image', 1), ('incoming', 'image', 0);
         INSERT INTO messages(message_id, group_id, sender_id, type, media_id, ack_by_user,
                              created_at) VALUES
             ('failed', 'direct', NULL, 'media', 'failed', {old}, {old}),
             ('failed-recently', 'direct', NULL, 'media', 'failed-recently', {old}, {old}),
             ('waiting', 'group', NULL, 'media', 'waiting', {old}, {old}),
             ('settled', 'group', NULL, 'media', 'settled', {old}, {old}),
             ('memory', 'direct', NULL, 'media', 'memory', {old}, {old}),
             ('incoming', 'direct', 7, 'media', 'incoming', NULL, {old});
         INSERT INTO message_actions(message_id, contact_id, type, action_at) VALUES
             ('failed', 7, 'ackByUserAt', {old}), ('failed', 7, 'sendFailed', {old}),
             ('failed-recently', 7, 'sendFailed', {recent}),
             ('waiting', 7, 'sendFailed', {old}),
             ('settled', 7, 'sendFailed', {old}), ('settled', 8, 'openedAt', {old}),
             ('memory', 7, 'sendFailed', {old});"
    )))
    .execute(&mut *tx)
    .await
    .unwrap();

    writes::purge(&mut tx, now * 1000).await.unwrap();

    tx.commit().await.unwrap();

    let messages: Vec<String> =
        sqlx::query_scalar("SELECT message_id FROM messages ORDER BY message_id")
            .fetch_all(&database.pool)
            .await
            .unwrap();

    // A reupload whose source was gone used to stay in the chat for good.
    // Bob can still open `waiting`, and the timer for `failed-recently` only
    // started when it failed.
    assert_eq!(messages, vec!["failed-recently", "incoming", "waiting"]);

    let media: Vec<String> =
        sqlx::query_scalar("SELECT media_id FROM media_files ORDER BY media_id")
            .fetch_all(&database.pool)
            .await
            .unwrap();

    // An auto-stored send is a Memory: it outlives its message.
    assert_eq!(
        media,
        vec!["failed-recently", "incoming", "memory", "waiting"]
    );

    let removals: Vec<String> =
        sqlx::query_scalar("SELECT media_id FROM pending_media_file_removals ORDER BY media_id")
            .fetch_all(&database.pool)
            .await
            .unwrap();

    assert_eq!(removals, vec!["failed", "settled"]);
}

#[tokio::test]

async fn an_undelivered_send_that_was_auto_stored_keeps_its_memory() {
    let directory = tempfile::tempdir().unwrap();

    let database = open(directory.path().join("app.sqlite").to_str().unwrap()).await;

    let cutoff = 1_000_000;

    let old = cutoff - 10;

    let mut tx = database.pool.begin().await.unwrap();

    sqlx::raw_sql(sqlx::AssertSqlSafe(format!(
        "INSERT INTO groups(group_id, group_name) VALUES ('g', 'G');
         INSERT INTO media_files(media_id, type, stored) VALUES ('memory', 'image', 1);
         INSERT INTO messages(message_id, group_id, sender_id, type, media_id, created_at)
             VALUES ('lost', 'g', NULL, 'media', 'memory', {old});"
    )))
    .execute(&mut *tx)
    .await
    .unwrap();

    assert_eq!(
        writes::purge_undelivered_media(&mut tx, cutoff)
            .await
            .unwrap(),
        1
    );

    tx.commit().await.unwrap();

    let media: Vec<String> = sqlx::query_scalar("SELECT media_id FROM media_files")
        .fetch_all(&database.pool)
        .await
        .unwrap();

    assert_eq!(media, vec!["memory"]);

    let removals: i64 = sqlx::query_scalar("SELECT COUNT(*) FROM pending_media_file_removals")
        .fetch_one(&database.pool)
        .await
        .unwrap();

    assert_eq!(removals, 0);
}

#[tokio::test]

async fn search_finds_shown_text_messages_ignoring_case_newest_first() {
    let directory = tempfile::tempdir().unwrap();

    let path = directory.path().join("app.sqlite");

    let database = open(path.to_str().unwrap()).await;

    let mut tx = database.pool.begin().await.unwrap();

    seed(&mut tx).await;

    sqlx::query("INSERT INTO groups(group_id,group_name) VALUES ('other','O')")
        .execute(&mut *tx)
        .await
        .unwrap();

    sqlx::query(
        r#"
            INSERT INTO messages(message_id,group_id,sender_id,type,content,created_at,is_deleted_from_sender)
            VALUES ('older','g',7,'text','Über den Fluss',20,0),
                ('newer','g',7,'text','über alles',21,0),
                ('deleted','g',7,'text','über',22,1),
                ('elsewhere','other',7,'text','über',23,0)
        "#,
    )
    .execute(&mut *tx)
    .await
    .unwrap();

    assert_eq!(
        queries::search(&mut tx, "g", "ÜBER", 100000).await.unwrap(),
        vec!["newer", "older"]
    );

    assert_eq!(
        queries::search(&mut tx, "g", "  fluss ", 100000).await.unwrap(),
        vec!["older"]
    );

    assert!(queries::search(&mut tx, "g", "   ", 100000)
        .await
        .unwrap()
        .is_empty());
}

/// A recipient who lost a message never opens it, so its timer never starts.
/// Newer messages they did open tell that from somebody who was only away.
#[tokio::test]

async fn own_messages_skipped_for_newer_ones_are_deleted_after_sixty_days() {
    use crate::database::app::messages::native::Message;

    let directory = tempfile::tempdir().unwrap();

    let database = open(directory.path().join("app.sqlite").to_str().unwrap()).await;

    let day = 86_400;

    let now = chrono::Utc::now().timestamp();

    // The chats delete after a day, so a skipped message goes after 61 days.
    let (old, waiting, newer) = (now - 62 * day, now - 60 * day - 60, now - 50 * day);

    let mut tx = database.pool.begin().await.unwrap();

    sqlx::raw_sql(sqlx::AssertSqlSafe(format!(
        "INSERT INTO contacts(user_id, username) VALUES (7, 'alice'), (8, 'bob');
         INSERT INTO groups(group_id, group_name, delete_messages_after_milliseconds) VALUES
             ('active', 'Alice', 86400000), ('away', 'Bob', 86400000),
             ('forever', 'Kept', 3153600000000), ('group', 'Friends', 86400000),
             ('widget', 'Widget', 86400000);
         INSERT INTO group_members(group_id, contact_id) VALUES
             ('active', 7), ('away', 8), ('forever', 7), ('group', 7), ('group', 8),
             ('widget', 7);
         INSERT INTO media_files(media_id, type) VALUES ('image', 'image');
         INSERT INTO messages(message_id, group_id, sender_id, type, media_id, media_stored,
                              is_widget_media, created_at) VALUES
             ('active-text', 'active', NULL, 'text', NULL, 0, 0, {old}),
             ('active-image', 'active', NULL, 'media', 'image', 0, 0, {old}),
             ('active-saved', 'active', NULL, 'media', NULL, 1, 0, {old}),
             ('active-incoming', 'active', 7, 'text', NULL, 0, 0, {old}),
             ('active-waiting', 'active', NULL, 'text', NULL, 0, 0, {waiting}),
             ('active-newer', 'active', NULL, 'text', NULL, 0, 0, {newer}),
             ('active-newest', 'active', NULL, 'text', NULL, 0, 0, {now}),
             ('away-text', 'away', NULL, 'text', NULL, 0, 0, {old}),
             ('away-newer', 'away', NULL, 'text', NULL, 0, 0, {newer}),
             ('forever-text', 'forever', NULL, 'text', NULL, 0, 0, {old}),
             ('forever-newer', 'forever', NULL, 'text', NULL, 0, 0, {newer}),
             ('group-text', 'group', NULL, 'text', NULL, 0, 0, {old}),
             ('group-newer', 'group', NULL, 'text', NULL, 0, 0, {newer}),
             ('widget-text', 'widget', NULL, 'text', NULL, 0, 0, {old}),
             ('widget-newer', 'widget', NULL, 'media', NULL, 0, 1, {newer});"
    )))
    .execute(&mut *tx)
    .await
    .unwrap();

    for (message, contact) in [
        ("active-newer", 7),
        ("forever-newer", 7),
        ("group-newer", 7),
        ("widget-newer", 7),
    ] {
        Message::record_opened(&mut tx, message, contact, newer)
            .await
            .unwrap();
    }

    // The timer takes the opened message first; that must not matter.
    writes::delete(&mut tx, "active-newer").await.unwrap();

    let now_ms = now * 1000;

    assert_eq!(
        writes::purge_skipped_messages(&mut tx, now_ms)
            .await
            .unwrap(),
        2
    );

    let remaining: Vec<String> =
        sqlx::query_scalar("SELECT message_id FROM messages ORDER BY message_id")
            .fetch_all(&mut *tx)
            .await
            .unwrap();

    assert_eq!(
        remaining,
        vec![
            "active-incoming",
            "active-newest",
            "active-saved",
            "active-waiting",
            "away-newer",
            "away-text",
            "forever-newer",
            "forever-text",
            "group-newer",
            "group-text",
            "widget-newer",
            "widget-text",
        ]
    );

    let removals: Vec<String> =
        sqlx::query_scalar("SELECT media_id FROM pending_media_file_removals")
            .fetch_all(&mut *tx)
            .await
            .unwrap();

    assert_eq!(removals, vec!["image"]);

    // The group's message waits for Bob too.
    Message::record_opened(&mut tx, "group-newer", 8, newer)
        .await
        .unwrap();

    assert_eq!(
        writes::purge_skipped_messages(&mut tx, now_ms)
            .await
            .unwrap(),
        1
    );

    tx.commit().await.unwrap();

    database.pool.close().await;
}
