use super::*;
use crate::services::media_upload::MediaUploadService;

const HOUR: i64 = 60 * 60;
const DAY: i64 = 24 * HOUR;

struct Fixture {
    _directory: tempfile::TempDir,
    ctx: Arc<Context>,
    now: i64,
}

/// One received image, opened a year ago without being saved.
#[derive(Clone, Copy)]
struct Received {
    id: &'static str,
    kind: &'static str,
    download_state: &'static str,
    timed: bool,
    stored: bool,
    draft: bool,
    widget: bool,
    cloud: &'static str,
    message: Option<Message>,
}

#[derive(Clone, Copy)]
struct Message {
    opened_ago: Option<i64>,
    saved: bool,
    story: bool,
    sent_ago: i64,
}

const OPENED: Message = Message {
    opened_ago: Some(365 * DAY),
    saved: false,
    story: false,
    sent_ago: 365 * DAY,
};

const RECEIVED: Received = Received {
    id: "",
    kind: "image",
    download_state: "ready",
    timed: false,
    stored: false,
    draft: false,
    widget: false,
    cloud: "none",
    message: Some(OPENED),
};

/// A real image: a saved file that cannot be read is never trusted.
fn saved_copy() -> Vec<u8> {
    let mut bytes = std::io::Cursor::new(Vec::new());
    image::DynamicImage::ImageRgb8(image::RgbImage::from_fn(32, 32, |x, y| {
        image::Rgb([x as u8 * 7, y as u8 * 5, 90])
    }))
    .write_to(&mut bytes, image::ImageFormat::Png)
    .unwrap();
    bytes.into_inner()
}

fn truncated_copy() -> Vec<u8> {
    let copy = saved_copy();
    copy[..copy.len() / 2].to_vec()
}

fn corrupt_copy() -> Vec<u8> {
    let mut copy = saved_copy();
    let middle = copy.len() / 2;
    copy[middle] ^= 0xff;
    copy
}

impl Fixture {
    async fn new() -> Result<Self> {
        let directory = tempfile::tempdir()?;
        let ctx =
            Context::init_for_testing(directory.path().join("db"), directory.path().join("data"))
                .await?;
        crate::api::ApiRuntime::close(&ctx).await?;
        let database = ctx.app_db.read().await.clone();
        sqlx::query!("INSERT INTO contacts(user_id, username, accepted) VALUES (7, 'sender', 1)")
            .execute(&database.pool)
            .await?;
        sqlx::query!(
            "INSERT INTO groups(group_id, group_name, is_direct_chat) VALUES ('chat', 'Chat', 1)"
        )
        .execute(&database.pool)
        .await?;
        Ok(Self {
            _directory: directory,
            ctx,
            now: chrono::Utc::now().timestamp(),
        })
    }

    fn files(&self) -> MediaFileService {
        MediaFileService::new(&self.ctx)
    }

    async fn add(&self, media: Received) -> Result<()> {
        let database = self.ctx.app_db.read().await.clone();
        let temp = self.files().temp_path(media.id, media.kind);
        MediaFileService::ensure_parent(&temp)?;
        std::fs::write(&temp, b"received")?;
        let (mut size, mut hash) = (None, None);
        if media.stored {
            let stored = self.files().stored_path(media.id, media.kind);
            MediaFileService::ensure_parent(&stored)?;
            std::fs::write(&stored, saved_copy())?;
            size = Some(saved_copy().len() as i64);
            hash = Some(Sha256::digest(saved_copy()).to_vec());
        }
        let limit = media.timed.then_some(5000_i64);
        sqlx::query!(
            "INSERT INTO media_files(media_id, type, download_state, stored, is_draft_media,
                 is_widget_media, cloud_state, display_limit_in_milliseconds, size_in_bytes,
                 stored_file_hash)
             VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)",
            media.id,
            media.kind,
            media.download_state,
            media.stored,
            media.draft,
            media.widget,
            media.cloud,
            limit,
            size,
            hash,
        )
        .execute(&database.pool)
        .await?;
        if let Some(message) = media.message {
            let opened = message.opened_ago.map(|ago| self.now - ago);
            let created = self.now - message.sent_ago;
            sqlx::query!(
                "INSERT INTO messages(message_id, group_id, sender_id, type, media_id, opened_at,
                     media_stored, is_story, created_at)
                 VALUES (?, 'chat', 7, 'media', ?, ?, ?, ?, ?)",
                media.id,
                media.id,
                opened,
                message.saved,
                message.story,
                created,
            )
            .execute(&database.pool)
            .await?;
        }
        Ok(())
    }

    async fn purge(&self) -> Result<()> {
        MediaUploadService::new(&self.ctx).purge_temp_folder().await
    }

    fn has_temp(&self, media: Received) -> bool {
        self.files().temp_path(media.id, media.kind).exists()
    }

    async fn has_row(&self, id: &str) -> Result<bool> {
        let database = self.ctx.app_db.read().await.clone();
        Ok(sqlx::query_scalar!(
            r#"SELECT EXISTS(SELECT 1 FROM media_files WHERE media_id = ?) AS "value!: bool""#,
            id
        )
        .fetch_one(&database.pool)
        .await?)
    }
}

#[tokio::test]
async fn media_that_is_still_needed_is_kept() -> Result<()> {
    let fixture = Fixture::new().await?;
    let unopened = Message {
        opened_ago: None,
        ..OPENED
    };
    let cases = [
        Received {
            id: "unopened",
            message: Some(unopened),
            ..RECEIVED
        },
        Received {
            id: "unopened-timed",
            timed: true,
            message: Some(unopened),
            ..RECEIVED
        },
        Received {
            id: "unopened-video",
            kind: "video",
            message: Some(unopened),
            ..RECEIVED
        },
        Received {
            id: "unopened-saved",
            stored: true,
            message: Some(Message {
                saved: true,
                ..unopened
            }),
            ..RECEIVED
        },
        Received {
            id: "just-opened",
            timed: true,
            message: Some(Message {
                opened_ago: Some(10 * 60),
                ..OPENED
            }),
            ..RECEIVED
        },
        Received {
            id: "reopenable",
            ..RECEIVED
        },
        Received {
            id: "unfinished-save",
            timed: true,
            message: Some(Message {
                saved: true,
                ..OPENED
            }),
            ..RECEIVED
        },
        Received {
            id: "voice",
            kind: "audio",
            ..RECEIVED
        },
        Received {
            id: "active-story",
            timed: true,
            stored: true,
            message: Some(Message {
                saved: true,
                story: true,
                sent_ago: HOUR,
                ..OPENED
            }),
            ..RECEIVED
        },
        Received {
            id: "draft",
            draft: true,
            message: None,
            ..RECEIVED
        },
        Received {
            id: "widget",
            widget: true,
            message: None,
            ..RECEIVED
        },
        Received {
            id: "pending",
            download_state: "pending",
            message: None,
            ..RECEIVED
        },
        Received {
            id: "downloading",
            download_state: "downloading",
            message: None,
            ..RECEIVED
        },
        Received {
            id: "reupload",
            download_state: "reuploadRequested",
            message: None,
            ..RECEIVED
        },
    ];
    for case in cases {
        fixture.add(case).await?;
    }

    fixture.purge().await?;

    for case in cases {
        assert!(fixture.has_temp(case), "{} lost its file", case.id);
        assert!(fixture.has_row(case.id).await?, "{} lost its row", case.id);
        if case.stored {
            let stored = fixture.files().stored_path(case.id, case.kind);
            assert_eq!(std::fs::read(stored)?, saved_copy(), "{}", case.id);
        }
    }
    Ok(())
}

#[tokio::test]
async fn finished_media_is_removed_with_its_row() -> Result<()> {
    let fixture = Fixture::new().await?;
    let orphans = [
        Received {
            id: "image",
            message: None,
            ..RECEIVED
        },
        Received {
            id: "video",
            kind: "video",
            message: None,
            ..RECEIVED
        },
        Received {
            id: "voice",
            kind: "audio",
            message: None,
            ..RECEIVED
        },
    ];
    for case in orphans {
        fixture.add(case).await?;
    }
    // The viewer deletes timed media itself; this one was interrupted.
    let timed = Received {
        id: "timed",
        timed: true,
        ..RECEIVED
    };
    fixture.add(timed).await?;

    fixture.purge().await?;

    for case in orphans {
        assert!(!fixture.has_temp(case), "{} kept its file", case.id);
        assert!(!fixture.has_row(case.id).await?, "{} kept its row", case.id);
    }
    assert!(!fixture.has_temp(timed));
    // The message is still in the chat and refers to the row.
    assert!(fixture.has_row("timed").await?);
    Ok(())
}

#[tokio::test]
async fn saved_media_only_loses_its_duplicate() -> Result<()> {
    let fixture = Fixture::new().await?;
    let cases = [
        Received {
            id: "saved",
            stored: true,
            message: Some(Message {
                saved: true,
                ..OPENED
            }),
            ..RECEIVED
        },
        Received {
            id: "saved-chat-deleted",
            stored: true,
            message: None,
            ..RECEIVED
        },
    ];
    for case in cases {
        fixture.add(case).await?;
    }

    fixture.purge().await?;

    for case in cases {
        assert!(!fixture.has_temp(case), "{} kept its duplicate", case.id);
        assert!(fixture.has_row(case.id).await?);
        let stored = fixture.files().stored_path(case.id, case.kind);
        assert_eq!(std::fs::read(stored)?, saved_copy());
    }
    Ok(())
}

#[tokio::test]
async fn the_temporary_copy_stays_when_the_saved_one_is_not_intact() -> Result<()> {
    let fixture = Fixture::new().await?;
    // Each outcome for a received item and for one this device sent.
    let (truncated, corrupt) = (truncated_copy(), corrupt_copy());
    let ids = [
        ("missing", None),
        ("empty", Some(&b""[..])),
        ("truncated", Some(&truncated[..])),
        ("corrupt", Some(&corrupt[..])),
        ("sent-missing", None),
        ("sent-corrupt", Some(&corrupt[..])),
    ];
    let database = fixture.ctx.app_db.read().await.clone();
    for (id, content) in ids {
        fixture
            .add(Received {
                id,
                stored: true,
                message: None,
                ..RECEIVED
            })
            .await?;
        let stored = fixture.files().stored_path(id, "image");
        match content {
            Some(content) => std::fs::write(stored, content)?,
            None => std::fs::remove_file(stored)?,
        }
        if id.starts_with("sent-") {
            sqlx::query!(
                "UPDATE media_files SET upload_state = 'uploaded', download_state = NULL
                 WHERE media_id = ?",
                id
            )
            .execute(&database.pool)
            .await?;
        }
    }

    fixture.purge().await?;

    for (id, content) in ids {
        assert!(fixture.files().temp_path(id, "image").exists(), "{id}");
        assert!(fixture.has_row(id).await?, "{id}");
        let stored = fixture.files().stored_path(id, "image");
        assert_eq!(std::fs::read(stored).ok().as_deref(), content, "{id}");
    }
    Ok(())
}

#[tokio::test]
async fn a_stored_file_without_its_mark_is_left_alone() -> Result<()> {
    let fixture = Fixture::new().await?;
    let media = Received {
        id: "saving",
        message: None,
        ..RECEIVED
    };
    fixture.add(media).await?;
    let stored = fixture.files().stored_path("saving", "image");
    MediaFileService::ensure_parent(&stored)?;
    std::fs::write(&stored, b"half written")?;

    fixture.purge().await?;

    assert!(fixture.has_temp(media));
    assert!(stored.exists());
    assert!(fixture.has_row("saving").await?);
    Ok(())
}

#[tokio::test]
async fn a_cloud_only_memory_keeps_its_row() -> Result<()> {
    let fixture = Fixture::new().await?;
    fixture
        .add(Received {
            id: "cloud",
            cloud: "uploaded",
            message: None,
            ..RECEIVED
        })
        .await?;

    fixture.purge().await?;

    assert!(fixture.has_row("cloud").await?);
    Ok(())
}

#[tokio::test]
async fn reopening_media_protects_it_again() -> Result<()> {
    let fixture = Fixture::new().await?;
    let media = Received {
        id: "reopened",
        timed: true,
        ..RECEIVED
    };
    fixture.add(media).await?;
    let temp = fixture.files().temp_path("reopened", "image");
    let database = fixture.ctx.app_db.read().await.clone();
    sqlx::query!("UPDATE messages SET opened_at = NULL WHERE message_id = 'reopened'")
        .execute(&database.pool)
        .await?;

    let paths = std::slice::from_ref(&temp);
    assert!(!purge_temp_files(&fixture.ctx, "reopened", TempOwner::Received, paths).await?);
    assert!(temp.exists());
    Ok(())
}

/// What saving in the editor leaves behind: the stored copy, and the capture
/// and its overlay in the temporary folder.
async fn add_memory(fixture: &Fixture, id: &str, state: Option<&str>) -> Result<Vec<PathBuf>> {
    let files = fixture.files();
    let stored = files.stored_path(id, "image");
    let paths = vec![
        files.original_path(id, "image"),
        files.overlay_image_path(id),
        files.temp_path(id, "image"),
    ];
    MediaFileService::ensure_parent(&stored)?;
    MediaFileService::ensure_parent(&paths[0])?;
    std::fs::write(&stored, saved_copy())?;
    for path in &paths {
        std::fs::write(path, b"capture")?;
        std::fs::File::options()
            .write(true)
            .open(path)?
            .set_modified(std::time::SystemTime::now() - Duration::from_secs(2 * 60 * 60))?;
    }
    let hash = Sha256::digest(saved_copy()).to_vec();
    let size = saved_copy().len() as i64;
    let database = fixture.ctx.app_db.read().await.clone();
    sqlx::query!(
        "INSERT INTO media_files(media_id, type, upload_state, stored, size_in_bytes,
             stored_file_hash) VALUES (?, 'image', ?, 1, ?, ?)",
        id,
        state,
        size,
        hash,
    )
    .execute(&database.pool)
    .await?;
    Ok(paths)
}

#[tokio::test]
async fn a_memory_that_was_never_sent_only_loses_its_temporary_files() -> Result<()> {
    let fixture = Fixture::new().await?;
    let mut memories = Vec::new();
    for (id, state) in [("editor", None), ("send-gone", Some("storedOnly"))] {
        memories.push((id, add_memory(&fixture, id, state).await?));
    }

    fixture.purge().await?;

    for (id, paths) in memories {
        assert!(paths.iter().all(|path| !path.exists()), "{id}");
        assert!(fixture.has_row(id).await?, "{id}");
        let stored = fixture.files().stored_path(id, "image");
        assert_eq!(std::fs::read(stored)?, saved_copy(), "{id}");
    }
    Ok(())
}

#[tokio::test]
async fn an_unsent_memory_keeps_temporary_files_that_are_still_needed() -> Result<()> {
    let fixture = Fixture::new().await?;
    let database = fixture.ctx.app_db.read().await.clone();
    let mut kept = Vec::new();
    for id in [
        "missing", "corrupt", "unmarked", "draft", "export", "message", "recent",
    ] {
        kept.push((id, add_memory(&fixture, id, Some("storedOnly")).await?));
    }
    std::fs::remove_file(fixture.files().stored_path("missing", "image"))?;
    std::fs::write(
        fixture.files().stored_path("corrupt", "image"),
        corrupt_copy(),
    )?;
    std::fs::write(&kept[6].1[0], b"edited just now")?;
    sqlx::query!("UPDATE media_files SET stored = 0 WHERE media_id = 'unmarked'")
        .execute(&database.pool)
        .await?;
    sqlx::query!("UPDATE media_files SET is_draft_media = 1 WHERE media_id = 'draft'")
        .execute(&database.pool)
        .await?;
    sqlx::query!("UPDATE media_files SET gallery_export_pending = 1 WHERE media_id = 'export'")
        .execute(&database.pool)
        .await?;
    sqlx::query!(
        "INSERT INTO messages(message_id, group_id, type, media_id, is_story, media_stored,
             opened_at, created_at) VALUES ('story', 'chat', 'media', 'message', 1, 1, 1, 1)"
    )
    .execute(&database.pool)
    .await?;

    fixture.purge().await?;

    for (id, paths) in kept {
        assert!(paths.iter().all(|path| path.exists()), "{id}");
        assert!(fixture.has_row(id).await?, "{id}");
    }
    for id in [
        "corrupt", "unmarked", "draft", "export", "message", "recent",
    ] {
        assert!(fixture.files().stored_path(id, "image").exists(), "{id}");
    }
    Ok(())
}

#[tokio::test]
async fn a_reopened_message_outlives_the_chat_timer_until_it_is_viewed() -> Result<()> {
    let fixture = Fixture::new().await?;
    let reopened = Received {
        id: "reopened",
        ..RECEIVED
    };
    let viewed = Received {
        id: "viewed",
        ..RECEIVED
    };
    let retracted = Received {
        id: "retracted",
        ..RECEIVED
    };
    for media in [reopened, viewed, retracted] {
        fixture.add(media).await?;
    }
    let database = fixture.ctx.app_db.read().await.clone();
    sqlx::query!("UPDATE messages SET opened_by_all = opened_at")
        .execute(&database.pool)
        .await?;
    sqlx::query!("UPDATE messages SET opened_at = NULL WHERE message_id != 'viewed'")
        .execute(&database.pool)
        .await?;
    sqlx::query!("UPDATE messages SET is_deleted_from_sender = 1 WHERE message_id = 'retracted'")
        .execute(&database.pool)
        .await?;

    let expire = async || -> Result<Vec<String>> {
        let mut tx = database.pool.begin().await?;
        crate::database::app::messages::writes::purge(&mut tx, fixture.now * 1000).await?;
        tx.commit().await?;
        fixture.purge().await?;
        Ok(sqlx::query_scalar!("SELECT message_id FROM messages")
            .fetch_all(&database.pool)
            .await?)
    };

    assert_eq!(expire().await?, ["reopened"]);
    assert!(fixture.has_temp(reopened));
    assert!(!fixture.has_temp(viewed));

    // Viewing it again starts the timer from that moment.
    let recently = fixture.now - 2 * HOUR;
    sqlx::query!(
        "UPDATE messages SET opened_at = ?, opened_by_all = ?",
        recently,
        recently
    )
    .execute(&database.pool)
    .await?;
    assert_eq!(expire().await?, ["reopened"]);

    let long_ago = fixture.now - 2 * DAY;
    sqlx::query!(
        "UPDATE messages SET opened_at = ?, opened_by_all = ?",
        long_ago,
        long_ago
    )
    .execute(&database.pool)
    .await?;
    assert!(expire().await?.is_empty());
    assert!(!fixture.has_temp(reopened));
    Ok(())
}

#[tokio::test]
async fn refreshing_a_damaged_memory_never_costs_its_last_good_copy() -> Result<()> {
    let damages = [
        ("short", b"x".to_vec()),
        ("half", truncated_copy()),
        ("flip", corrupt_copy()),
    ];
    for (name, damaged) in damages {
        // What the row still knows about the file that was saved.
        for (known, has_size, has_hash) in [
            ("all", true, true),
            ("hash", false, true),
            ("none", false, false),
        ] {
            let fixture = Fixture::new().await?;
            let media = Received {
                id: "memory",
                stored: true,
                message: Some(Message {
                    saved: true,
                    ..OPENED
                }),
                ..RECEIVED
            };
            fixture.add(media).await?;
            let stored = fixture.files().stored_path(media.id, media.kind);
            std::fs::write(&stored, &damaged)?;
            let database = fixture.ctx.app_db.read().await.clone();
            sqlx::query!(
                "UPDATE media_files SET size_in_bytes = CASE WHEN ? THEN size_in_bytes END,
                     stored_file_hash = CASE WHEN ? THEN stored_file_hash END",
                has_size,
                has_hash,
            )
            .execute(&database.pool)
            .await?;

            // The Memories migration runs these in this order.
            let service = MediaUploadService::new(&fixture.ctx);
            service.media_step_finished(media.id, "stored").await?;
            service.crop_transparent_borders(media.id).await?;
            service.media_step_finished(media.id, "stored").await?;
            fixture.purge().await?;

            assert!(fixture.has_temp(media), "{name}, known: {known}");
            assert!(stored.exists(), "{name}, known: {known}");
            assert!(fixture.has_row(media.id).await?, "{name}, known: {known}");
        }
    }
    Ok(())
}

#[tokio::test]
async fn an_intact_memory_without_metadata_still_gets_it() -> Result<()> {
    let fixture = Fixture::new().await?;
    let media = Received {
        id: "memory",
        stored: true,
        message: Some(Message {
            saved: true,
            ..OPENED
        }),
        ..RECEIVED
    };
    fixture.add(media).await?;
    let database = fixture.ctx.app_db.read().await.clone();
    sqlx::query!("UPDATE media_files SET size_in_bytes = NULL, stored_file_hash = NULL")
        .execute(&database.pool)
        .await?;

    MediaUploadService::new(&fixture.ctx)
        .media_step_finished(media.id, "stored")
        .await?;
    fixture.purge().await?;

    assert!(!fixture.has_temp(media));
    let stored = fixture.files().stored_path(media.id, media.kind);
    assert_eq!(std::fs::read(stored)?, saved_copy());
    Ok(())
}

#[tokio::test]
async fn the_migration_only_deletes_memories_that_are_really_lost() -> Result<()> {
    let fixture = Fixture::new().await?;
    let saved = Message {
        saved: true,
        ..OPENED
    };
    let unopened = Message {
        opened_ago: None,
        ..saved
    };
    // Whether the temporary file is still there, and whether the row stays.
    let cases = [
        ("unopened", unopened, true, true),
        ("unopened-no-file", unopened, false, true),
        ("opened-with-file", saved, true, true),
        ("lost", saved, false, false),
    ];
    let database = fixture.ctx.app_db.read().await.clone();
    for (id, message, has_temp, _) in cases {
        fixture
            .add(Received {
                id,
                stored: true,
                message: Some(message),
                ..RECEIVED
            })
            .await?;
        std::fs::remove_file(fixture.files().stored_path(id, "image"))?;
        if !has_temp {
            std::fs::remove_file(fixture.files().temp_path(id, "image"))?;
        }
    }
    sqlx::query!("UPDATE media_files SET created_at = 1, stored_file_hash = NULL")
        .execute(&database.pool)
        .await?;

    for (id, _, has_temp, stays) in cases {
        MediaUploadService::new(&fixture.ctx)
            .media_step_finished(id, "stored")
            .await?;
        fixture.purge().await?;
        assert_eq!(
            fixture.files().temp_path(id, "image").exists(),
            has_temp,
            "{id}"
        );
        assert_eq!(fixture.has_row(id).await?, stays, "{id}");
    }
    Ok(())
}

#[tokio::test]
async fn a_short_chat_timer_does_not_end_the_grace_period() -> Result<()> {
    let fixture = Fixture::new().await?;
    let media = Received {
        id: "viewer",
        message: Some(Message {
            opened_ago: Some(3 * 60),
            ..OPENED
        }),
        ..RECEIVED
    };
    fixture.add(media).await?;
    let database = fixture.ctx.app_db.read().await.clone();
    sqlx::query!("UPDATE groups SET delete_messages_after_milliseconds = 120000")
        .execute(&database.pool)
        .await?;
    sqlx::query!("UPDATE messages SET opened_by_all = opened_at")
        .execute(&database.pool)
        .await?;

    for (passed, stays) in [(0, true), (50 * 60, true), (HOUR, false)] {
        let mut tx = database.pool.begin().await?;
        let now_ms = (fixture.now + passed) * 1000;
        crate::database::app::messages::writes::purge(&mut tx, now_ms).await?;
        tx.commit().await?;
        fixture.purge().await?;
        assert_eq!(fixture.has_temp(media), stays, "after {passed} s");
    }
    Ok(())
}

#[tokio::test]
async fn sent_group_media_stays_until_everyone_opened_it() -> Result<()> {
    let fixture = Fixture::new().await?;
    let media = Received {
        id: "sent",
        timed: true,
        ..RECEIVED
    };
    fixture.add(media).await?;
    let database = fixture.ctx.app_db.read().await.clone();
    sqlx::query!("UPDATE groups SET is_direct_chat = 0")
        .execute(&database.pool)
        .await?;
    sqlx::query!("UPDATE messages SET sender_id = NULL, opened_by_all = NULL")
        .execute(&database.pool)
        .await?;
    sqlx::query!("UPDATE media_files SET upload_state = 'uploaded', download_state = NULL")
        .execute(&database.pool)
        .await?;

    fixture.purge().await?;
    assert!(fixture.has_temp(media));

    sqlx::query!("UPDATE messages SET opened_by_all = opened_at")
        .execute(&database.pool)
        .await?;
    fixture.purge().await?;
    assert!(!fixture.has_temp(media));
    Ok(())
}
