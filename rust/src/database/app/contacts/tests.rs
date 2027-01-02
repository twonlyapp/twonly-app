use super::table::*;
use super::{queries, writes};
use crate::database::app::patch::{NullableInt, NullableText};
use crate::database::app::AppDatabase;

async fn open() -> (tempfile::TempDir, AppDatabase) {
    let directory = tempfile::tempdir().unwrap();

    let database = AppDatabase::new(
        directory.path().join("app.sqlite").to_str().unwrap(),
        None,
        false,
    )
    .await
    .unwrap();

    database.run_migrations().await.unwrap();

    (directory, database)
}

fn input(id: i64, username: &str) -> ContactPatch {
    ContactPatch {
        user_id: Some(id),
        username: Some(username.into()),
        ..Default::default()
    }
}

fn query(filter: ContactFilter) -> ContactQuery {
    ContactQuery {
        filter,
        ids: vec![],
        username: None,
        username2: None,
        required_send_images: 0,
        manual_approval: false,
    }
}

#[tokio::test]
async fn direct_chat_acceptance_migration_repairs_existing_contacts() {
    let (_directory, database) = open().await;
    sqlx::raw_sql(
        "INSERT INTO contacts(user_id, username, accepted, requested, requested_by_user,
                              blocked, deleted_by_user, account_deleted) VALUES
         (1, 'friend', 0, 1, 1, 0, 0, 0), (2, 'group-only', 0, 1, 0, 0, 0, 0),
         (3, 'blocked', 0, 1, 0, 1, 0, 0), (4, 'removed', 0, 1, 0, 0, 1, 0),
         (5, 'deleted-account', 0, 1, 0, 0, 0, 1), (6, 'outgoing', 0, 0, 1, 0, 0, 0),
         (7, 'stale-request', 1, 1, 1, 0, 0, 0), (8, 'incidental', 0, 0, 0, 0, 0, 0);
         INSERT INTO groups(group_id, group_name, is_direct_chat) VALUES
         ('direct', 'Direct', 1), ('group', 'Group', 0);
         INSERT INTO group_members(group_id, contact_id) VALUES
         ('direct', 1), ('direct', 3), ('direct', 4), ('direct', 5), ('direct', 7), ('group', 2);",
    )
    .execute(&database.pool)
    .await
    .unwrap();
    sqlx::raw_sql(include_str!(
        "../migrations/0059_direct_chat_contact_acceptance.sql"
    ))
    .execute(&database.pool)
    .await
    .unwrap();

    let states: Vec<(i64, i64, i64)> = sqlx::query_as(
        "SELECT accepted, requested, requested_by_user FROM contacts ORDER BY user_id",
    )
    .fetch_all(&database.pool)
    .await
    .unwrap();
    assert_eq!(
        states,
        vec![
            (1, 0, 0),
            (0, 1, 0),
            (0, 1, 0),
            (0, 1, 0),
            (0, 1, 0),
            (0, 0, 1),
            (1, 0, 0),
            (0, 0, 0),
        ]
    );
}

#[tokio::test]
async fn direct_chat_repair_restores_friends_without_reviving_removed_contacts() {
    let (_directory, database) = open().await;
    for statement in [
        "INSERT INTO contacts(user_id, username, requested, requested_by_user, blocked, \
         deleted_by_user, account_deleted) VALUES
         (1, 'friend', 1, 1, 0, 0, 0), (2, 'group-only', 1, 0, 0, 0, 0),
         (3, 'blocked', 1, 0, 1, 0, 0), (4, 'removed', 1, 0, 0, 1, 0),
         (5, 'deleted-account', 1, 0, 0, 0, 1), (6, 'outgoing', 0, 1, 0, 0, 0),
         (7, 'incidental-contact', 0, 0, 0, 0, 0)",
        "INSERT INTO groups(group_id, group_name, is_direct_chat, flame_counter) VALUES \
         ('direct', 'Friend', 1, 65), ('group', 'Group', 0, 0)",
        "INSERT INTO group_members(group_id, contact_id) VALUES ('direct', 1), ('direct', 3), \
         ('direct', 4), ('direct', 5), ('group', 2)",
        "INSERT INTO receipts(receipt_id, contact_id, message, mark_for_retry_after_accepted) \
         VALUES ('friend', 1, x'00', 1), ('blocked', 3, x'00', 1)",
    ] {
        sqlx::query(statement)
            .execute(&database.pool)
            .await
            .unwrap();
    }
    database.repair_direct_chat_contacts().await.unwrap();
    database.repair_direct_chat_contacts().await.unwrap();
    let mut tx = database.pool.begin().await.unwrap();
    let friend = queries::get(&mut tx, 1).await.unwrap().unwrap();
    assert_eq!(
        (friend.accepted, friend.requested, friend.requested_by_user),
        (1, 0, 0)
    );
    for id in 2..=7 {
        assert_eq!(
            queries::get(&mut tx, id).await.unwrap().unwrap().accepted,
            0
        );
    }
    let visible = queries::list(&mut tx, &query(ContactFilter::NotAccepted))
        .await
        .unwrap();
    assert_eq!(
        visible.iter().map(|c| c.user_id).collect::<Vec<_>>(),
        vec![2, 6]
    );
    assert_eq!(
        queries::count(&mut tx, ContactCount::Requested)
            .await
            .unwrap(),
        1
    );
    let parked: Vec<String> = sqlx::query_scalar(
        "SELECT receipt_id FROM receipts WHERE mark_for_retry_after_accepted IS NOT NULL",
    )
    .fetch_all(&mut *tx)
    .await
    .unwrap();
    assert_eq!(parked, vec!["blocked"]);
    let flames: i64 =
        sqlx::query_scalar("SELECT flame_counter FROM groups WHERE group_id = 'direct'")
            .fetch_one(&mut *tx)
            .await
            .unwrap();
    assert_eq!(flames, 65);
}

#[tokio::test]

async fn native_upsert_preserves_defaults_null_patches_and_photo_preference() {
    let (_directory, database) = open().await;

    let mut tx = database.pool.begin().await.unwrap();

    assert_eq!(writes::upsert(&mut tx, input(7, "alice")).await.unwrap(), 7);

    writes::update(
        &mut tx,
        7,
        ContactPatch {
            display_name: Some(NullableText {
                value: Some("Alice".into()),
            }),
            prefer_photo_avatar: Some(NullableInt { value: Some(0) }),
            accepted: Some(true),
            ..Default::default()
        },
    )
    .await
    .unwrap();

    let row = queries::get(&mut tx, 7).await.unwrap().unwrap();

    assert_eq!(
        (
            row.display_name.as_deref(),
            row.prefer_photo_avatar,
            row.accepted
        ),
        (Some("Alice"), Some(0), 1)
    );

    writes::upsert(&mut tx, input(7, "updated")).await.unwrap();

    writes::update(
        &mut tx,
        7,
        ContactPatch {
            display_name: Some(NullableText { value: None }),
            ..Default::default()
        },
    )
    .await
    .unwrap();

    let row = queries::get(&mut tx, 7).await.unwrap().unwrap();

    assert_eq!(
        (row.username.as_str(), row.display_name, row.accepted),
        ("updated", None, 1)
    );

    writes::update(&mut tx, 7, ContactPatch::default())
        .await
        .unwrap();
}

#[tokio::test]

async fn filters_counts_and_direct_chat_name_are_computed_in_rust() {
    let (_directory, database) = open().await;

    let mut tx = database.pool.begin().await.unwrap();

    writes::upsert(&mut tx, input(7, "alice")).await.unwrap();

    writes::upsert(&mut tx, input(8, "bob")).await.unwrap();

    sqlx::query!(
        r#"
            INSERT INTO groups(group_id, group_name, is_direct_chat)
            VALUES ('g', 'old', 1)
        "#
    )
    .execute(&mut *tx)
    .await
    .unwrap();

    sqlx::query!(
        r#"
            INSERT INTO group_members(group_id, contact_id)
            VALUES ('g', 7)
        "#
    )
    .execute(&mut *tx)
    .await
    .unwrap();

    writes::update(
        &mut tx,
        7,
        ContactPatch {
            nick_name: Some(NullableText {
                value: Some("Nickname".into()),
            }),
            ..Default::default()
        },
    )
    .await
    .unwrap();

    let name = sqlx::query_scalar!(
        "SELECT group_name AS \"group_name!\" FROM groups WHERE group_id = 'g'"
    )
    .fetch_one(&mut *tx)
    .await
    .unwrap();

    assert_eq!(name, "Nickname");

    for id in [7, 8] {
        writes::update(
            &mut tx,
            id,
            ContactPatch {
                requested: Some(true),
                ..Default::default()
            },
        )
        .await
        .unwrap();
    }

    assert_eq!(
        queries::count(&mut tx, ContactCount::Requested)
            .await
            .unwrap(),
        2
    );

    writes::update(
        &mut tx,
        7,
        ContactPatch {
            blocked: Some(true),
            ..Default::default()
        },
    )
    .await
    .unwrap();

    assert_eq!(
        queries::count(&mut tx, ContactCount::Requested)
            .await
            .unwrap(),
        1
    );

    assert_eq!(
        queries::count(&mut tx, ContactCount::Blocked)
            .await
            .unwrap(),
        1
    );

    assert_eq!(
        queries::list(&mut tx, &query(ContactFilter::NotAccepted))
            .await
            .unwrap()
            .len(),
        1
    );

    let mut ids = query(ContactFilter::Ids);

    ids.ids = (0..2000).collect();

    assert_eq!(queries::list(&mut tx, &ids).await.unwrap().len(), 2);

    writes::update(
        &mut tx,
        8,
        ContactPatch {
            accepted: Some(true),
            ..Default::default()
        },
    )
    .await
    .unwrap();

    assert_eq!(
        queries::count(&mut tx, ContactCount::Requested)
            .await
            .unwrap(),
        0
    );

    writes::reset_recovery(&mut tx).await.unwrap();

    tx.rollback().await.unwrap();
}

#[tokio::test]
async fn deleting_a_contact_removes_the_chat_and_hides_group_members() {
    let (_directory, database) = open().await;
    sqlx::raw_sql(
        "INSERT INTO contacts(user_id, username, accepted, recovery_is_trusted_friend) VALUES
         (1, 'direct-only', 1, 0), (2, 'group-member', 1, 1), (3, 'former-member', 1, 0),
         (4, 'other', 1, 0);
         INSERT INTO groups(group_id, group_name, is_direct_chat) VALUES
         ('d1', 'One', 1), ('d2', 'Two', 1), ('d3', 'Three', 1), ('d4', 'Four', 1),
         ('group', 'Group', 0);
         INSERT INTO group_members(group_id, contact_id, member_state) VALUES
         ('d1', 1, NULL), ('d2', 2, NULL), ('d3', 3, NULL), ('d4', 4, NULL),
         ('group', 2, 'normal'), ('group', 3, 'leftGroup');
         INSERT INTO messages(group_id, message_id, sender_id, type) VALUES
         ('d1', 'm1', 1, 'text'), ('d2', 'm2', 2, 'text'), ('d4', 'm4', 4, 'text'),
         ('group', 'g2', 2, 'text'), ('group', 'g3', 3, 'text');
         INSERT INTO contact_groups(id, name, text_color, background_color) VALUES
         (1, 'Friends', 0, 0);
         INSERT INTO contact_group_members(contact_group_id, user_id) VALUES (1, 2), (1, 4);",
    )
    .execute(&database.pool)
    .await
    .unwrap();

    let mut tx = database.pool.begin().await.unwrap();
    for id in [1, 2, 3] {
        writes::delete(&mut tx, id).await.unwrap();
    }
    // The foreign keys are only guaranteed to hold once this commits.
    tx.commit().await.unwrap();

    let mut tx = database.pool.begin().await.unwrap();
    assert!(queries::get(&mut tx, 1).await.unwrap().is_none());
    for id in [2, 3] {
        let hidden = queries::get(&mut tx, id).await.unwrap().unwrap();
        assert_eq!((hidden.accepted, hidden.deleted_by_user), (0, 1));
        assert_eq!(hidden.recovery_is_trusted_friend, 0);
    }

    let accepted = queries::list(&mut tx, &query(ContactFilter::Accepted))
        .await
        .unwrap();
    assert_eq!(
        accepted.iter().map(|c| c.user_id).collect::<Vec<_>>(),
        vec![4]
    );
    assert!(queries::list(&mut tx, &query(ContactFilter::NotAccepted))
        .await
        .unwrap()
        .is_empty());

    let groups: Vec<String> = sqlx::query_scalar("SELECT group_id FROM groups ORDER BY group_id")
        .fetch_all(&mut *tx)
        .await
        .unwrap();
    assert_eq!(groups, vec!["d4", "group"]);

    let messages: Vec<String> =
        sqlx::query_scalar("SELECT message_id FROM messages ORDER BY message_id")
            .fetch_all(&mut *tx)
            .await
            .unwrap();
    assert_eq!(messages, vec!["g2", "g3", "m4"]);

    let members: Vec<i64> = sqlx::query_scalar("SELECT user_id FROM contact_group_members")
        .fetch_all(&mut *tx)
        .await
        .unwrap();
    assert_eq!(members, vec![4]);
}

#[tokio::test]
async fn deleting_a_chat_releases_only_media_nothing_else_needs() {
    // Removing the contact and clearing the chat history free the same media.
    for remove_contact in [true, false] {
        let (_directory, database) = open().await;
        sqlx::raw_sql(
            "INSERT INTO contacts(user_id, username, accepted) VALUES (1, 'alice', 1);
             INSERT INTO groups(group_id, group_name, is_direct_chat) VALUES
             ('direct', 'alice', 1), ('group', 'Group', 0);
             INSERT INTO group_members(group_id, contact_id) VALUES ('direct', 1), ('group', 1);
             INSERT INTO media_files(media_id, type, stored, cloud_state, is_draft_media, \
             upload_state) VALUES
             ('unsaved', 'image', 0, 'none', 0, NULL), ('voice', 'audio', 0, 'none', 0, NULL),
             ('sent', 'image', 0, 'none', 0, 'uploaded'),
             ('memory', 'image', 1, 'none', 0, NULL), ('cloud', 'image', 0, 'uploaded', 0, NULL),
             ('draft', 'image', 0, 'none', 1, NULL), ('shared', 'image', 0, 'none', 0, NULL),
             ('uploading', 'image', 0, 'none', 0, 'uploading'),
             ('unrelated', 'image', 0, 'none', 0, NULL);
             INSERT INTO messages(group_id, message_id, sender_id, type, media_id)
             SELECT 'direct', 'd-' || media_id, 1, 'media', media_id FROM media_files
             WHERE media_id != 'unrelated';
             INSERT INTO messages(group_id, message_id, sender_id, type, media_id) VALUES
             ('group', 'g-shared', 1, 'media', 'shared');",
        )
        .execute(&database.pool)
        .await
        .unwrap();

        let mut tx = database.pool.begin().await.unwrap();
        if remove_contact {
            writes::delete(&mut tx, 1).await.unwrap();
        } else {
            crate::database::app::messages::writes::clear_chat(&mut tx, "direct")
                .await
                .unwrap();
        }
        tx.commit().await.unwrap();

        let kept: Vec<String> =
            sqlx::query_scalar("SELECT media_id FROM media_files ORDER BY media_id")
                .fetch_all(&database.pool)
                .await
                .unwrap();
        assert_eq!(
            kept,
            [
                "cloud",
                "draft",
                "memory",
                "shared",
                "unrelated",
                "uploading"
            ]
        );

        let removed: Vec<String> = sqlx::query_scalar(
            "SELECT media_id FROM pending_media_file_removals ORDER BY media_id",
        )
        .fetch_all(&database.pool)
        .await
        .unwrap();
        assert_eq!(removed, ["sent", "unsaved", "voice"]);
    }
}

#[tokio::test]
async fn a_banned_user_s_request_is_hidden_but_not_one_we_sent() {
    let (_directory, database) = open().await;
    sqlx::raw_sql(
        "INSERT INTO contacts(user_id, username, requested, requested_by_user, banned) VALUES
         (1, 'open', 1, 0, 0), (2, 'banned', 1, 0, 1), (3, 'we-asked', 0, 1, 1);",
    )
    .execute(&database.pool)
    .await
    .unwrap();
    let mut connection = database.pool.acquire().await.unwrap();

    let mut listed: Vec<i64> = queries::list(&mut connection, &query(ContactFilter::NotAccepted))
        .await
        .unwrap()
        .iter()
        .map(|contact| contact.user_id)
        .collect();
    listed.sort_unstable();

    assert_eq!(listed, vec![1, 3]);
    assert_eq!(
        queries::count(&mut connection, ContactCount::Requested)
            .await
            .unwrap(),
        1
    );
}
