use super::table::{MockGalleryItem, MockMediaMessage};
use super::writes;
use crate::database::app::groups::native::Group;
use crate::database::app::AppDatabase;

#[tokio::test]

async fn debug_batches_preserve_related_rows_and_roll_back_on_conflicts() {
    let directory = tempfile::tempdir().unwrap();

    let database = AppDatabase::new(
        directory.path().join("app.sqlite").to_str().unwrap(),
        None,
        false,
    )
    .await
    .unwrap();

    database.run_migrations().await.unwrap();

    let mut tx = database.pool.begin().await.unwrap();

    let items = || {
        (0..13)
            .map(|i| MockGalleryItem {
                media_id: format!("mock_gen_{i}"),
                created_at: i,
                month: "Januar 2024".into(),
            })
            .collect()
    };

    writes::seed_gallery(&mut tx, items()).await.unwrap();

    writes::seed_gallery(&mut tx, items()).await.unwrap();

    let stored: i64 = sqlx::query_scalar("SELECT COUNT(*) FROM media_files WHERE stored = 1")
        .fetch_one(&mut *tx)
        .await
        .unwrap();

    assert_eq!(stored, 13);

    let unrelated: (i64, i64, i64) = sqlx::query_as(
        "SELECT (SELECT COUNT(*) FROM groups), (SELECT COUNT(*) FROM contacts), (SELECT COUNT(*) \
         FROM messages)",
    )
    .fetch_one(&mut *tx)
    .await
    .unwrap();

    assert_eq!(unrelated, (0, 0, 0));

    assert!(writes::seed_gallery(
        &mut tx,
        vec![MockGalleryItem {
            media_id: "real_media".into(),
            created_at: 0,
            month: "Januar 2024".into(),
        }],
    )
    .await
    .is_err());

    sqlx::query(
        r#"
        INSERT INTO groups(group_id, group_name, is_direct_chat, joined_group)
        VALUES ('mock_group_gallery', 'Mock Gallery Group', 0, 1)
        "#,
    )
    .execute(&mut *tx)
    .await
    .unwrap();

    sqlx::query(
        r#"
        INSERT INTO contacts(user_id, username, display_name)
        VALUES (9000000, 'mock_user_0', 'Author 0'), (9000001, 'mock_user_1', 'Author 1')
        "#,
    )
    .execute(&mut *tx)
    .await
    .unwrap();

    sqlx::query(
        r#"
        INSERT INTO group_members(group_id, contact_id, member_state)
        VALUES ('mock_group_gallery', 9000000, 'normal'), ('mock_group_gallery', 9000001, 'leftGroup')
        "#,
    ).execute(&mut *tx).await.unwrap();

    assert_eq!(
        writes::seed_messages(&mut tx, "mock_group_gallery", 3, 100, "debug")
            .await
            .unwrap(),
        3
    );

    assert_eq!(
        writes::seed_messages(&mut tx, "missing", 3, 100, "empty")
            .await
            .unwrap(),
        0
    );

    let senders: Vec<i64> =
        sqlx::query_scalar("SELECT sender_id FROM messages WHERE message_id LIKE 'debug_%'")
            .fetch_all(&mut *tx)
            .await
            .unwrap();

    assert_eq!(senders, vec![9000000; 3]);

    tx.commit().await.unwrap();

    let mut tx = database.pool.begin().await.unwrap();

    assert!(
        writes::seed_messages(&mut tx, "mock_group_gallery", 4, 100, "debug")
            .await
            .is_err()
    );

    tx.rollback().await.unwrap();

    let count: i64 = sqlx::query_scalar("SELECT COUNT(*) FROM messages")
        .fetch_one(&database.pool)
        .await
        .unwrap();

    assert_eq!(count, 3);
}

#[tokio::test]

async fn debug_export_opens_without_a_key_and_preserves_source_and_metadata() {
    for key in [
        Some("00112233445566778899aabbccddeeff00112233445566778899aabbccddeeff"),
        None,
    ] {
        let directory = tempfile::tempdir().unwrap();
        let source = directory.path().join("app.sqlite");
        let target = directory.path().join("inspect'copy.sqlite");
        let database = AppDatabase::new(source.to_str().unwrap(), key, false)
            .await
            .unwrap();

        database.run_migrations().await.unwrap();

        sqlx::query("PRAGMA wal_autocheckpoint = 0")
            .execute(&database.pool)
            .await
            .unwrap();
        sqlx::query("INSERT INTO app_metadata(key, value) VALUES ('snapshot', 'committed')")
            .execute(&database.pool)
            .await
            .unwrap();
        sqlx::query("PRAGMA user_version = 77")
            .execute(&database.pool)
            .await
            .unwrap();
        sqlx::query("PRAGMA application_id = 12345")
            .execute(&database.pool)
            .await
            .unwrap();

        let schema: Vec<(String, String)> =
            sqlx::query_as("SELECT type, name FROM sqlite_schema ORDER BY name")
                .fetch_all(&database.pool)
                .await
                .unwrap();

        writes::export_debug(&database, &target).await.unwrap();

        assert_eq!(&std::fs::read(&target).unwrap()[..16], b"SQLite format 3\0");

        let copy = AppDatabase::new(target.to_str().unwrap(), None, true)
            .await
            .unwrap();
        let marker: String =
            sqlx::query_scalar("SELECT value FROM app_metadata WHERE key = 'snapshot'")
                .fetch_one(&copy.pool)
                .await
                .unwrap();
        assert_eq!(marker, "committed");

        let version: i64 = sqlx::query_scalar("PRAGMA user_version")
            .fetch_one(&copy.pool)
            .await
            .unwrap();
        assert_eq!(version, 77);

        let application_id: i64 = sqlx::query_scalar("PRAGMA application_id")
            .fetch_one(&copy.pool)
            .await
            .unwrap();
        assert_eq!(application_id, 12345);

        let copied_schema: Vec<(String, String)> =
            sqlx::query_as("SELECT type, name FROM sqlite_schema ORDER BY name")
                .fetch_all(&copy.pool)
                .await
                .unwrap();
        assert_eq!(copied_schema, schema);

        let exported_bytes = std::fs::read(&target).unwrap();
        assert!(writes::export_debug(&database, &target).await.is_err());
        assert_eq!(std::fs::read(&target).unwrap(), exported_bytes);

        copy.pool.close().await;
        database.pool.close().await;

        if key.is_some() {
            assert_ne!(&std::fs::read(&source).unwrap()[..16], b"SQLite format 3\0");
            assert!(AppDatabase::new(source.to_str().unwrap(), None, true)
                .await
                .is_err());
        }
        let original = AppDatabase::new(source.to_str().unwrap(), key, true)
            .await
            .unwrap();
        let marker: String =
            sqlx::query_scalar("SELECT value FROM app_metadata WHERE key = 'snapshot'")
                .fetch_one(&original.pool)
                .await
                .unwrap();
        assert_eq!(marker, "committed");
        original.pool.close().await;
    }
}

#[tokio::test]
async fn mock_media_arrives_in_its_own_chat_as_snaps_saved_media_and_stories() {
    let directory = tempfile::tempdir().unwrap();

    let database = AppDatabase::new(
        directory.path().join("app.sqlite").to_str().unwrap(),
        None,
        false,
    )
    .await
    .unwrap();

    database.run_migrations().await.unwrap();

    let mut tx = database.pool.begin().await.unwrap();

    sqlx::query("INSERT INTO contacts(user_id, username, accepted) VALUES (7, 'friend', 1)")
        .execute(&mut *tx)
        .await
        .unwrap();

    let item = |id: &str, is_story, stored| MockMediaMessage {
        media_id: format!("mock_gen_{id}"),
        message_id: format!("mock_message_{id}"),
        created_at: 100,
        month: "December 2026".into(),
        is_story,
        stored,
        outgoing: false,
        upload_state: None,
    };

    let group = writes::seed_media_messages(
        &mut tx,
        1,
        vec![
            item("snap", false, false),
            item("saved", false, true),
            item("story", true, false),
        ],
        200,
    )
    .await
    .unwrap();

    let sender: i64 =
        sqlx::query_scalar("SELECT user_id FROM contacts WHERE username = 'mock_media_sender'")
            .fetch_one(&mut *tx)
            .await
            .unwrap();

    // Never a real contact, nor the user.
    assert!(sender >= 1_000_000_000);

    assert_eq!(group, Group::direct_chat_id(1, sender));

    let rows: Vec<(String, String, i64, i64, i64, Option<i64>, String, i64)> = sqlx::query_as(
        r#"
        SELECT m.message_id, m.group_id, m.sender_id, m.is_story, m.media_stored, m.opened_at,
               f.download_state, f.stored
        FROM messages m JOIN media_files f USING (media_id)
        ORDER BY m.message_id
        "#,
    )
    .fetch_all(&mut *tx)
    .await
    .unwrap();

    assert_eq!(
        rows,
        vec![
            (
                "mock_message_saved".into(),
                group.clone(),
                sender,
                0,
                1,
                Some(100),
                "ready".into(),
                1
            ),
            (
                "mock_message_snap".into(),
                group.clone(),
                sender,
                0,
                0,
                None,
                "ready".into(),
                0
            ),
            (
                "mock_message_story".into(),
                group.clone(),
                sender,
                1,
                0,
                None,
                "ready".into(),
                0
            ),
        ]
    );

    // The server knows no such user, so the app marks it deleted once it sends
    // it something. A second batch lands in the same chat from the same
    // contact and shows it again.
    sqlx::query("UPDATE contacts SET account_deleted = 1 WHERE username = 'mock_media_sender'")
        .execute(&mut *tx)
        .await
        .unwrap();
    assert_eq!(
        writes::seed_media_messages(&mut tx, 1, vec![item("again", false, false)], 300)
            .await
            .unwrap(),
        group
    );

    let contacts: i64 = sqlx::query_scalar("SELECT COUNT(*) FROM contacts")
        .fetch_one(&mut *tx)
        .await
        .unwrap();

    assert_eq!(contacts, 2);

    let deleted: i64 = sqlx::query_scalar(
        "SELECT account_deleted FROM contacts WHERE username = 'mock_media_sender'",
    )
    .fetch_one(&mut *tx)
    .await
    .unwrap();

    assert_eq!(deleted, 0);

    let mut real = item("real", false, false);
    real.media_id = "real_media".into();
    assert!(writes::seed_media_messages(&mut tx, 1, vec![real], 300)
        .await
        .is_err());
}

#[tokio::test]
async fn sent_mock_media_keeps_its_upload_state_and_reaches_the_server_only_once_uploaded() {
    let directory = tempfile::tempdir().unwrap();

    let database = AppDatabase::new(
        directory.path().join("app.sqlite").to_str().unwrap(),
        None,
        false,
    )
    .await
    .unwrap();

    database.run_migrations().await.unwrap();

    let mut tx = database.pool.begin().await.unwrap();

    let item = |id: &str, is_story, upload_state: &str| MockMediaMessage {
        media_id: format!("mock_gen_{id}"),
        message_id: format!("mock_message_{id}"),
        created_at: 100,
        month: "December 2026".into(),
        is_story,
        stored: false,
        outgoing: true,
        upload_state: Some(upload_state.into()),
    };

    let group = writes::seed_media_messages(
        &mut tx,
        1,
        vec![
            item("delivered", false, "uploaded"),
            item("limited", false, "uploadLimitReached"),
            item("limited_story", true, "uploadLimitReached"),
        ],
        200,
    )
    .await
    .unwrap();

    let rows = sqlx::query!(
        r#"
        SELECT m.message_id AS "message_id!", m.group_id AS "group_id!", m.sender_id,
               m.is_story AS "is_story!: bool", m.ack_by_server, f.download_state, f.upload_state
        FROM messages m JOIN media_files f USING (media_id)
        ORDER BY m.message_id
        "#,
    )
    .fetch_all(&mut *tx)
    .await
    .unwrap();

    let rows: Vec<_> = rows
        .into_iter()
        .map(|row| {
            (
                row.message_id,
                row.group_id,
                row.sender_id,
                row.is_story,
                row.ack_by_server,
                row.download_state,
                row.upload_state,
            )
        })
        .collect();

    assert_eq!(
        rows,
        vec![
            (
                "mock_message_delivered".into(),
                group.clone(),
                None,
                false,
                Some(100),
                None,
                Some("uploaded".into())
            ),
            (
                "mock_message_limited".into(),
                group.clone(),
                None,
                false,
                None,
                None,
                Some("uploadLimitReached".into())
            ),
            (
                "mock_message_limited_story".into(),
                group.clone(),
                None,
                true,
                None,
                None,
                Some("uploadLimitReached".into())
            ),
        ]
    );

    // Nothing was received, so the chat shows no new message from the contact.
    let received = sqlx::query_scalar!(
        "SELECT last_message_received FROM groups WHERE group_id = ?",
        group
    )
    .fetch_one(&mut *tx)
    .await
    .unwrap();

    assert_eq!(received, None);

    // Received media has no upload state, sent media always has one.
    let mut received_with_state = item("received", false, "uploaded");
    received_with_state.outgoing = false;
    assert!(
        writes::seed_media_messages(&mut tx, 1, vec![received_with_state], 300)
            .await
            .is_err()
    );

    let mut sent_without_state = item("sent", false, "uploaded");
    sent_without_state.upload_state = None;
    assert!(
        writes::seed_media_messages(&mut tx, 1, vec![sent_without_state], 300)
            .await
            .is_err()
    );
}
