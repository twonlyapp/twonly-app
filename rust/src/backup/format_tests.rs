//! Tests for the production v3 writer. The existing v1/v2 regression tests
//! remain unchanged and continue exercising their historical archive format.

use super::*;
use sqlx::Executor;

async fn context() -> (tempfile::TempDir, Arc<Context>) {
    let directory = tempfile::tempdir().unwrap();
    let ctx = Context::init_for_testing(
        directory.path().join("database"),
        directory.path().join("data"),
    )
    .await
    .unwrap();
    (directory, ctx)
}

async fn close(ctx: &Arc<Context>) {
    crate::api::runtime::ApiRuntime::close(ctx).await.unwrap();
    ctx.app_db.read().await.close().await;
    ctx.rust_db.read().await.pool.close().await;
}

async fn decrypt(ctx: &Context, path: &Path) -> Vec<u8> {
    ctx.key_manager
        .lock()
        .await
        .main_key
        .decrypt_backup(&std::fs::read(path).unwrap())
        .unwrap()
}

#[tokio::test]
async fn production_backup_compresses_rows_rebuilds_indexes_and_preserves_database_semantics() {
    let (directory, ctx) = context().await;
    let app = ctx.app_db.read().await.clone();
    app.pool
        .execute(
            "CREATE TABLE backup_types (id INTEGER PRIMARY KEY AUTOINCREMENT, rowid TEXT, payload \
             TEXT NOT NULL, binary BLOB, number REAL, optional TEXT, computed INTEGER GENERATED \
             ALWAYS AS (length(payload)) STORED);
         CREATE INDEX backup_large_index ON backup_types(payload);
         CREATE UNIQUE INDEX backup_partial_index ON backup_types(rowid) WHERE optional IS NOT \
             NULL;
         CREATE TABLE backup_audit (message TEXT);
         CREATE TRIGGER backup_insert AFTER INSERT ON backup_types BEGIN INSERT INTO backup_audit \
             VALUES ('inserted'); END;
         CREATE VIEW backup_view AS SELECT id, computed FROM backup_types;
         INSERT INTO backup_types(id, rowid, payload, binary, number) VALUES (1, 'first', 'hello', \
             x'0001ff', 1.25), (4, 'fourth', 'world', x'', NULL), (900, 'deleted', 'gone', NULL, \
             NULL);
         DELETE FROM backup_types WHERE id = 900;
         CREATE TABLE backup_without_rowid (a TEXT, b INTEGER, payload BLOB, PRIMARY KEY(a,b)) \
             WITHOUT ROWID;
         INSERT INTO backup_without_rowid VALUES ('key', 9223372036854775807, x'00ff');",
        )
        .await
        .unwrap();
    // Embedded NUL and non-ASCII text must survive; SQL quote()/text dumps
    // would truncate the NUL-containing value.
    sqlx::query("UPDATE backup_types SET optional = ? WHERE id = 1")
        .bind("before\0after 😀")
        .execute(&app.pool)
        .await
        .unwrap();
    let payload = "repeated backup content ".repeat(200);
    for id in 1000..1200 {
        sqlx::query("INSERT INTO backup_types(id, payload) VALUES (?, ?)")
            .bind(id)
            .bind(&payload)
            .execute(&app.pool)
            .await
            .unwrap();
    }
    // Preserve the high-water mark even though its last row was deleted.
    app.pool
        .execute(
            "INSERT INTO backup_types(id, payload) VALUES (9000, 'deleted'); DELETE FROM \
             backup_types WHERE id = 9000;",
        )
        .await
        .unwrap();
    let schema_before: Vec<(String, String, Option<String>)> =
        sqlx::query_as("SELECT type, name, sql FROM sqlite_schema ORDER BY type, name")
            .fetch_all(&app.pool)
            .await
            .unwrap();
    let audit_before: i64 = sqlx::query_scalar("SELECT COUNT(*) FROM backup_audit")
        .fetch_one(&app.pool)
        .await
        .unwrap();
    let live = ctx.rust_db.read().await.clone();
    live.pool
        .execute(
            "INSERT INTO signal_sessions VALUES ('peer', 1, zeroblob(262144)); INSERT INTO \
             signal_pre_keys(pre_key_id, record_bytes) VALUES (1, x'010203'); INSERT INTO signal_identities VALUES ('peer', \
             x'040506', 1);",
        )
        .await
        .unwrap();

    let legacy_path = BackupArchive::create_backup(&ctx).await.unwrap();
    let legacy_size = legacy_path.metadata().unwrap().len();
    let (_, path) = BackupArchive::create_backup_with_token(&ctx).await.unwrap();
    let encrypted = std::fs::read(&path).unwrap();
    assert!(!encrypted.starts_with(b"PK"));
    eprintln!(
        "Indexed fixture backup: {legacy_size} bytes (v2) -> {} bytes (v3)",
        encrypted.len()
    );
    assert!((encrypted.len() as u64) < legacy_size / 5);
    let source_size = directory
        .path()
        .join("database/app_db.sqlite")
        .metadata()
        .unwrap()
        .len();
    assert!(
        (encrypted.len() as u64) < source_size / 5,
        "compressible indexed source: {source_size}, encrypted archive: {}",
        encrypted.len()
    );
    let decrypted = decrypt(&ctx, &path).await;
    let mut archive = ZipArchive::new(Cursor::new(decrypted)).unwrap();
    assert!(archive.by_name("app_db.sqlite").is_err());
    assert!(archive.by_name("rust_db.sqlite").is_err());
    assert!(archive.by_name("app_db.dump").unwrap().size() > 0);
    assert!(archive.by_name("rust_db.dump").unwrap().size() > 0);
    let manifest: BackupManifest =
        serde_json::from_reader(archive.by_name(BACKUP_MANIFEST_FILE).unwrap()).unwrap();
    assert_eq!(manifest.format_version, 3);
    assert_eq!(
        sqlx::query_scalar::<_, i64>("SELECT COUNT(*) FROM signal_sessions")
            .fetch_one(&live.pool)
            .await
            .unwrap(),
        1
    );

    app.pool
        .execute("DELETE FROM backup_types; DELETE FROM backup_without_rowid;")
        .await
        .unwrap();
    BackupArchive::restore_from_backup(&ctx, &path)
        .await
        .unwrap();
    let restored = ctx.app_db.read().await.clone();
    let row = sqlx::query(
        "SELECT id, rowid, payload, binary, number, optional, computed FROM backup_types WHERE id \
         = 1",
    )
    .fetch_one(&restored.pool)
    .await
    .unwrap();
    assert_eq!(row.get::<i64, _>("id"), 1);
    assert_eq!(row.get::<String, _>("rowid"), "first");
    assert_eq!(row.get::<Vec<u8>, _>("binary"), vec![0, 1, 255]);
    assert_eq!(row.get::<f64, _>("number"), 1.25);
    assert_eq!(row.get::<String, _>("optional"), "before\0after 😀");
    assert_eq!(row.get::<i64, _>("computed"), 5);
    assert_eq!(
        sqlx::query_scalar::<_, Vec<u8>>("SELECT binary FROM backup_types WHERE id = 4")
            .fetch_one(&restored.pool)
            .await
            .unwrap(),
        Vec::<u8>::new()
    );
    assert_eq!(
        sqlx::query_scalar::<_, i64>("SELECT b FROM backup_without_rowid")
            .fetch_one(&restored.pool)
            .await
            .unwrap(),
        i64::MAX
    );
    let schema_after: Vec<(String, String, Option<String>)> =
        sqlx::query_as("SELECT type, name, sql FROM sqlite_schema ORDER BY type, name")
            .fetch_all(&restored.pool)
            .await
            .unwrap();
    assert_eq!(schema_after, schema_before);
    assert_eq!(
        sqlx::query_scalar::<_, i64>("SELECT COUNT(*) FROM backup_audit")
            .fetch_one(&restored.pool)
            .await
            .unwrap(),
        audit_before,
        "triggers must not fire while replaying rows"
    );
    assert!(
        sqlx::query(
            "INSERT INTO backup_types(rowid,payload,optional) VALUES \
             ('first','duplicate','present')"
        )
        .execute(&restored.pool)
        .await
        .is_err(),
        "partial unique index must be rebuilt"
    );
    let id: i64 =
        sqlx::query_scalar("INSERT INTO backup_types(payload) VALUES ('next') RETURNING id")
            .fetch_one(&restored.pool)
            .await
            .unwrap();
    assert_eq!(id, 9001);
    assert_eq!(
        sqlx::query_scalar::<_, i64>("SELECT COUNT(*) FROM backup_audit")
            .fetch_one(&restored.pool)
            .await
            .unwrap(),
        audit_before + 1
    );
    let signal = ctx.rust_db.read().await.clone();
    assert_eq!(
        sqlx::query_scalar::<_, i64>("SELECT COUNT(*) FROM signal_sessions")
            .fetch_one(&signal.pool)
            .await
            .unwrap(),
        0
    );
    assert_eq!(
        sqlx::query_scalar::<_, Vec<u8>>(
            "SELECT record_bytes FROM signal_pre_keys WHERE pre_key_id = 1"
        )
        .fetch_one(&signal.pool)
        .await
        .unwrap(),
        vec![1, 2, 3]
    );
    for file in ["app_db.sqlite", "rust_db.sqlite"] {
        assert!(!std::fs::read(directory.path().join("database").join(file))
            .unwrap()
            .starts_with(b"SQLite format 3\0"));
    }
    assert!(!std::fs::read_dir(directory.path().join("data"))
        .unwrap()
        .any(|entry| entry
            .unwrap()
            .file_name()
            .to_string_lossy()
            .starts_with(".backup-")));
    close(&ctx).await;
}

#[tokio::test]
async fn corrupt_logical_payload_is_rejected_before_touching_live_databases() {
    let (_directory, ctx) = context().await;
    let (_, path) = BackupArchive::create_backup_with_token(&ctx).await.unwrap();
    let mut archive = ZipArchive::new(Cursor::new(decrypt(&ctx, &path).await)).unwrap();
    let mut rebuilt = Vec::new();
    {
        let mut writer = ZipWriter::new(Cursor::new(&mut rebuilt));
        for index in 0..archive.len() {
            let mut file = archive.by_index(index).unwrap();
            let name = file.name().unwrap().into_owned();
            writer
                .start_file(
                    &name,
                    SimpleFileOptions::default().compression_method(CompressionMethod::Deflated),
                )
                .unwrap();
            if name == "app_db.dump" {
                std::io::Write::write_all(&mut writer, b"corrupt payload").unwrap();
            } else {
                copy(&mut file, &mut writer).unwrap();
            }
        }
        writer.finish().unwrap();
    }
    let bytes = ctx
        .key_manager
        .lock()
        .await
        .main_key
        .encrypt_backup(&rebuilt);
    std::fs::write(&path, bytes).unwrap();
    let app = ctx.app_db.read().await.clone();
    app.pool
        .execute("INSERT INTO app_metadata(key,value) VALUES ('preserved','yes')")
        .await
        .unwrap();
    let error = BackupArchive::restore_from_backup(&ctx, &path)
        .await
        .unwrap_err();
    assert!(error.to_string().contains("checksum"), "{error}");
    assert_eq!(
        sqlx::query_scalar::<_, String>("SELECT value FROM app_metadata WHERE key = 'preserved'")
            .fetch_one(&app.pool)
            .await
            .unwrap(),
        "yes"
    );
    close(&ctx).await;
}

#[tokio::test]
async fn failed_production_backup_preserves_previous_archive_and_removes_staging() {
    let (directory, ctx) = context().await;
    let (_, path) = BackupArchive::create_backup_with_token(&ctx).await.unwrap();
    let previous = std::fs::read(&path).unwrap();
    ctx.rust_db.read().await.pool.close().await;
    std::fs::remove_file(directory.path().join("database/rust_db.sqlite")).unwrap();
    assert!(BackupArchive::create_backup_with_token(&ctx).await.is_err());
    assert_eq!(std::fs::read(&path).unwrap(), previous);
    assert!(!std::fs::read_dir(directory.path().join("data"))
        .unwrap()
        .any(|entry| entry
            .unwrap()
            .file_name()
            .to_string_lossy()
            .starts_with(".backup-")));
    close(&ctx).await;
}

#[test]
fn newer_backup_format_requires_an_app_update() {
    let directory = tempfile::tempdir().unwrap();
    std::fs::write(
        directory.path().join(BACKUP_MANIFEST_FILE),
        serde_json::to_vec(&BackupManifest {
            format_version: BACKUP_FORMAT_VERSION + 1,
            drift_schema_version: 25,
            app_schema_version: crate::database::app::APP_SCHEMA_VERSION,
            files: BTreeMap::new(),
        })
        .unwrap(),
    )
    .unwrap();
    let error = BackupArchive::validate_manifest(directory.path(), &BTreeMap::new()).unwrap_err();
    assert!(
        matches!(error, crate::error::TwonlyError::RequiresAppUpdate(_)),
        "{error}"
    );
}

#[tokio::test]
async fn backup_with_unknown_migration_requires_an_app_update_and_preserves_live_data() {
    let (_directory, ctx) = context().await;
    let app = ctx.app_db.read().await.clone();
    // A newer app applied a migration this build does not ship.
    app.pool
        .execute(
            "INSERT INTO _sqlx_migrations(version, description, success, checksum, \
             execution_time) VALUES (999999, 'from the future', 1, x'00', 0)",
        )
        .await
        .unwrap();
    let (_, path) = BackupArchive::create_backup_with_token(&ctx).await.unwrap();
    app.pool
        .execute(
            "DELETE FROM _sqlx_migrations WHERE version = 999999; INSERT INTO \
             app_metadata(key,value) VALUES ('preserved','yes')",
        )
        .await
        .unwrap();
    let error = BackupArchive::restore_from_backup(&ctx, &path)
        .await
        .unwrap_err();
    assert!(
        matches!(error, crate::error::TwonlyError::RequiresAppUpdate(_)),
        "{error}"
    );
    let app = ctx.app_db.read().await.clone();
    assert_eq!(
        sqlx::query_scalar::<_, String>("SELECT value FROM app_metadata WHERE key = 'preserved'")
            .fetch_one(&app.pool)
            .await
            .unwrap(),
        "yes"
    );
    close(&ctx).await;
}

/// Backups made before prekeys were retired must keep every private key: other
/// users may still send messages that need them.
#[tokio::test]
async fn backup_from_before_prekey_retirement_restores_with_all_its_keys() {
    let (directory, ctx) = context().await;
    let live = ctx.rust_db.read().await.clone();
    // Take the database back to how the previous app version left it.
    live.pool
        .execute(
            "DROP TABLE signal_kyber_base_keys;
             ALTER TABLE signal_kyber_pre_keys DROP COLUMN one_time;
             ALTER TABLE signal_kyber_pre_keys DROP COLUMN retired_at;
             ALTER TABLE signal_signed_pre_keys DROP COLUMN retired_at;
             ALTER TABLE signal_pre_keys DROP COLUMN retired_at;
             DELETE FROM _sqlx_migrations WHERE version = 5;
             INSERT INTO signal_pre_keys VALUES (1, x'01');
             INSERT INTO signal_signed_pre_keys VALUES (2, x'02');
             INSERT INTO signal_kyber_pre_keys VALUES (3, x'03');",
        )
        .await
        .unwrap();
    // Keep a copy, the next backup may replace this one.
    let sqlite_format = directory.path().join("sqlite-format");
    std::fs::copy(
        BackupArchive::create_backup(&ctx).await.unwrap(),
        &sqlite_format,
    )
    .unwrap();
    let (_, dump_format) = BackupArchive::create_backup_with_token(&ctx).await.unwrap();
    for path in [&sqlite_format, &dump_format] {
        BackupArchive::restore_from_backup(&ctx, path)
            .await
            .unwrap();
        let restored = ctx.rust_db.read().await.clone();
        let one_time =
            sqlx::query!("SELECT pre_key_id, record_bytes, retired_at FROM signal_pre_keys")
                .fetch_one(&restored.pool)
                .await
                .unwrap();
        assert_eq!((one_time.pre_key_id, one_time.retired_at), (1, None));
        assert_eq!(one_time.record_bytes, [1]);
        let signed = sqlx::query!(
            "SELECT signed_pre_key_id, record_bytes, retired_at FROM signal_signed_pre_keys"
        )
        .fetch_one(&restored.pool)
        .await
        .unwrap();
        assert_eq!((signed.signed_pre_key_id, signed.retired_at), (2, None));
        assert_eq!(signed.record_bytes, [2]);
        let kyber = sqlx::query!(
            "SELECT kyber_pre_key_id, record_bytes, retired_at, one_time FROM signal_kyber_pre_keys"
        )
        .fetch_one(&restored.pool)
        .await
        .unwrap();
        assert_eq!((kyber.kyber_pre_key_id, kyber.retired_at), (3, None));
        assert_eq!((kyber.record_bytes, kyber.one_time), (vec![3], 0));
    }
    close(&ctx).await;
}

/// Retired prekeys made up most of an archive. Only those replaced long ago
/// are left out, and a message that needs one leads to a new session instead.
#[tokio::test]
async fn backup_leaves_out_long_retired_prekeys_and_their_messages_recover() {
    use crate::signal::engine::RustSignalEngine;
    use rand::SeedableRng;

    let (_directory, ctx) = context().await;
    let (_sender_directory, sender_ctx) = context().await;
    let live = ctx.rust_db.read().await.clone();
    let mut rng = rand::rngs::StdRng::from_os_rng();
    let identity = libsignal_protocol::IdentityKeyPair::generate(&mut rng)
        .serialize()
        .to_vec();
    let sender_identity = libsignal_protocol::IdentityKeyPair::generate(&mut rng)
        .serialize()
        .to_vec();
    let receiver =
        RustSignalEngine::new_with_pool(live.pool.clone(), identity.clone(), 1, "7".into())
            .unwrap();
    let sender = RustSignalEngine::new_with_pool(
        sender_ctx.rust_db.read().await.pool.clone(),
        sender_identity,
        2,
        "42".into(),
    )
    .unwrap();

    let now = crate::utils::current_time().timestamp();
    let mut ciphertexts = Vec::new();
    // One bundle that is past the limit, one just within it and the current one.
    for (name, retired_at) in [
        ("old", Some(now - BACKUP_RETIRED_PREKEY_SECONDS - 60)),
        ("recent", Some(now - BACKUP_RETIRED_PREKEY_SECONDS + 3600)),
        ("current", None),
    ] {
        let bundle = receiver.generate_bundle().await.unwrap();
        let pre_key_id = bundle.pre_key_id.unwrap();
        sqlx::query!(
            "UPDATE signal_pre_keys SET retired_at = ? WHERE pre_key_id = ?",
            retired_at,
            pre_key_id
        )
        .execute(&live.pool)
        .await
        .unwrap();
        sqlx::query!(
            "UPDATE signal_signed_pre_keys SET retired_at = ? WHERE signed_pre_key_id = ?",
            retired_at,
            bundle.signed_pre_key_id
        )
        .execute(&live.pool)
        .await
        .unwrap();
        sqlx::query!(
            "UPDATE signal_kyber_pre_keys SET retired_at = ? WHERE kyber_pre_key_id = ?",
            retired_at,
            bundle.kyber_pre_key_id
        )
        .execute(&live.pool)
        .await
        .unwrap();
        sqlx::query!(
            "INSERT INTO signal_kyber_base_keys(kyber_pre_key_id, signed_pre_key_id, base_key, \
             name) VALUES (?, ?, x'01', 'peer')",
            bundle.kyber_pre_key_id,
            bundle.signed_pre_key_id
        )
        .execute(&live.pool)
        .await
        .unwrap();
        sender.reset_session("7", 1, false).await.unwrap();
        sender
            .process_prekey_bundle("7".into(), 1, bundle)
            .await
            .unwrap();
        ciphertexts.push(
            sender
                .encrypt_message("7".into(), 1, name.as_bytes().to_vec())
                .await
                .unwrap(),
        );
    }

    async fn key_counts(pool: &sqlx::SqlitePool) -> [i64; 4] {
        let row = sqlx::query!(
            r#"SELECT (SELECT COUNT(*) FROM signal_pre_keys) AS "ecc!: i64",
                      (SELECT COUNT(*) FROM signal_signed_pre_keys) AS "signed!: i64",
                      (SELECT COUNT(*) FROM signal_kyber_pre_keys) AS "kyber!: i64",
                      (SELECT COUNT(*) FROM signal_kyber_base_keys) AS "base!: i64""#
        )
        .fetch_one(pool)
        .await
        .unwrap();
        [row.ecc, row.signed, row.kyber, row.base]
    }

    let (_, path) = BackupArchive::create_backup_with_token(&ctx).await.unwrap();
    assert_eq!(
        key_counts(&live.pool).await,
        [3; 4],
        "a backup must not touch the keys of the running app"
    );
    drop(receiver);
    drop(live);

    BackupArchive::restore_from_backup(&ctx, &path)
        .await
        .unwrap();
    let restored = ctx.rust_db.read().await.clone();
    assert_eq!(key_counts(&restored.pool).await, [2; 4]);

    let receiver =
        RustSignalEngine::new_with_pool(restored.pool.clone(), identity, 1, "7".into()).unwrap();
    let mut ciphertexts = ciphertexts.into_iter();
    // This error makes the app ask the sender for a new session.
    assert!(matches!(
        receiver
            .decrypt_message("42".into(), 1, ciphertexts.next().unwrap())
            .await,
        Err(crate::error::TwonlyError::SignalPreKeyUnavailable(_))
    ));
    for expected in ["recent", "current"] {
        assert_eq!(
            receiver
                .decrypt_message("42".into(), 1, ciphertexts.next().unwrap())
                .await
                .unwrap(),
            expected.as_bytes()
        );
    }

    // The sender still has the message and sends it again on a new session.
    sender.reset_session("7", 1, false).await.unwrap();
    sender
        .process_prekey_bundle("7".into(), 1, receiver.generate_bundle().await.unwrap())
        .await
        .unwrap();
    let resent = sender
        .encrypt_message("7".into(), 1, b"old".to_vec())
        .await
        .unwrap();
    assert_eq!(
        receiver
            .decrypt_message("42".into(), 1, resent)
            .await
            .unwrap(),
        b"old"
    );
    close(&sender_ctx).await;
    close(&ctx).await;
}
