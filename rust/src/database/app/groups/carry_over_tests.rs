use super::*;
use crate::database::app::AppDatabase;
use crate::utils::current_time;

async fn open_database(contact_age_days: i64) -> (tempfile::TempDir, AppDatabase) {
    let directory = tempfile::tempdir().unwrap();

    let path = directory.path().join("app.sqlite");

    let database = AppDatabase::new(path.to_str().unwrap(), None, false)
        .await
        .unwrap();

    database.run_migrations().await.unwrap();

    let created_at = current_time().timestamp() - contact_age_days * DAY;

    sqlx::query(
        "INSERT INTO contacts(user_id, username, accepted, created_at) VALUES (7, 'alice', 1, ?)",
    )
    .bind(created_at)
    .execute(&database.pool)
    .await
    .unwrap();

    sqlx::query(
        "INSERT INTO groups(group_id, group_name, is_direct_chat) VALUES ('chat', 'Alice', 1)",
    )
    .execute(&database.pool)
    .await
    .unwrap();

    sqlx::query("INSERT INTO group_members(group_id, contact_id) VALUES ('chat', 7)")
        .execute(&database.pool)
        .await
        .unwrap();

    (directory, database)
}

async fn carry_over(database: &AppDatabase, days: i64) -> bool {
    let mut transaction = database.pool.begin().await.unwrap();

    let done = Group::carry_over_flames(&mut transaction, "chat", days, current_time().timestamp())
        .await
        .unwrap();

    transaction.commit().await.unwrap();

    done
}

async fn candidate(database: &AppDatabase) -> FlameImportCandidate {
    Group::flame_import_candidates(&database.pool, current_time().timestamp())
        .await
        .unwrap()
        .remove(0)
}

#[tokio::test]
async fn a_new_contact_can_import_once_and_the_streak_shows() {
    let (_directory, database) = open_database(3).await;

    let before = candidate(&database).await;
    assert_eq!(before.status, FlameImportStatus::Available);
    assert_eq!(before.name, "alice");
    assert_eq!(before.days_left, Some(58));

    assert!(carry_over(&database, 1523).await);

    assert_eq!(
        Group::flame_state(&database.pool, "chat")
            .await
            .unwrap()
            .counter,
        1523
    );
    assert_eq!(
        Group::carried_over_days(&database.pool, "chat")
            .await
            .unwrap(),
        Some(1523)
    );

    let after = candidate(&database).await;
    assert_eq!(after.status, FlameImportStatus::AlreadyImported);
    assert_eq!(after.carried_over_days, Some(1523));

    assert!(!carry_over(&database, 2000).await);
    assert_eq!(
        Group::flame_state(&database.pool, "chat")
            .await
            .unwrap()
            .counter,
        1523
    );
}

#[tokio::test]
async fn contacts_older_than_sixty_days_cannot_import() {
    let (_directory, database) = open_database(61).await;

    assert_eq!(candidate(&database).await.status, FlameImportStatus::TooOld);
    assert!(!carry_over(&database, 1523).await);
    assert_eq!(
        Group::carried_over_days(&database.pool, "chat")
            .await
            .unwrap(),
        None
    );
}

#[tokio::test]
async fn out_of_range_values_are_refused() {
    let (_directory, database) = open_database(1).await;

    assert!(!carry_over(&database, 0).await);
    assert!(!carry_over(&database, MAX_CARRY_OVER_DAYS + 1).await);
    assert_eq!(
        candidate(&database).await.status,
        FlameImportStatus::Available
    );
}
