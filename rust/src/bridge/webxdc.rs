/*
 * Copyright (c) 2026, Tobias Müller git@tsmr.eu
 *
 */

//! What the Flutter layer may ask of the webxdc runtime.
//!
//! Everything the webview says arrives here. None of it is trusted: the
//! instance an update belongs to, the limits it has to fit in and the text it
//! may put in front of the user are all decided on this side, because
//! `webxdc.js` is code the app can replace.

use crate::error::{Result, TwonlyError};
use crate::services::webxdc::store::WebxdcStore;
use crate::services::webxdc::{bundle, WebxdcService};
use std::future::Future;
use std::time::Duration;

/// Coming back from the background closes the pools of the background run and
/// reopens them for Flutter. A page that reads in that window waits for the
/// reopen instead of getting an error. Bounded, so a call while the app is
/// really suspended still fails. Only for reads: a retried write could repeat
/// a step that already happened.
async fn read_after_reopen<T, F, Fut>(read: F) -> Result<T>
where
    F: Fn() -> Fut,
    Fut: Future<Output = Result<T>>,
{
    for _ in 0..20 {
        match read().await {
            Err(TwonlyError::SqliteError(sqlx::Error::PoolClosed)) => {
                tokio::time::sleep(Duration::from_millis(100)).await;
            }
            result => return result,
        }
    }

    read().await
}

/// Marks the instance currently visible in the foreground, or clears it.
#[flutter_rust_bridge::frb(sync)]

pub fn set_visible_instance(instance_id: Option<String>) -> Result<()> {
    let ctx = crate::context::Context::get_static()?;

    ctx.webxdc_visibility.set(
        std::path::Path::new(&ctx.config.data_dir),
        instance_id.as_deref(),
    )?;

    Ok(())
}

pub struct WebxdcStoreApp {
    pub app_id: String,
    pub version: i64,
    /// Already in the reader's language, like the description.
    pub name: String,
    /// One line about the app, already in the reader's language.
    pub description: Option<String>,
    pub source_code_url: Option<String>,
    pub icon: Option<Vec<u8>>,
    pub bundle_bytes: i64,
    pub pro_only: bool,
    pub one_time: bool,
    /// The existing instance in this chat when a one-time app was already
    /// placed.
    pub instance_id: Option<String>,
}

pub struct WebxdcOneTimeInstance {
    pub instance_id: String,
    pub name: String,
    pub icon: Option<Vec<u8>>,
    pub summary: Option<String>,
    pub document: Option<String>,
}

pub struct WebxdcInstanceInfo {
    pub instance_id: String,
    pub group_id: String,
    pub app_id: String,
    pub version: i64,
    /// The webview host this instance is served from. Unique per instance, so
    /// the browser's own origin model keeps one app's stored data out of reach
    /// of every other app.
    pub origin_token: String,
    pub summary: Option<String>,
    pub document: Option<String>,
}

pub struct WebxdcUpdateEntry {
    pub serial: i64,
    pub payload: String,
    pub info: Option<String>,
    pub href: Option<String>,
    /// `None` when this device sent it.
    pub sender_id: Option<i64>,
}

pub struct WebxdcResponse {
    pub status: u16,
    pub mime: String,
    pub header_names: Vec<String>,
    pub header_values: Vec<String>,
    pub body: Vec<u8>,
}

/// Refreshes the store listing. Metadata only; no bundle is fetched.
pub async fn refresh_catalog() -> Result<()> {
    let ctx = crate::context::Context::get_static()?;

    WebxdcStore::new(ctx).refresh_catalog().await
}

/// What the in-app store offers, newest version of each app only.
///
/// `languages` is what the UI prefers, most preferred first. Names and
/// descriptions are cached in every language the catalog carries and picked
/// here, so which language a user reads is never sent anywhere.
pub async fn catalog(group_id: String, languages: Vec<String>) -> Result<Vec<WebxdcStoreApp>> {
    let ctx = crate::context::Context::get_static()?;

    ctx.foreground_database_call(|| catalog_for_context(ctx, &group_id, &languages))
        .await
}

async fn catalog_for_context(
    ctx: &std::sync::Arc<crate::context::Context>, group_id: &str, languages: &[String],
) -> Result<Vec<WebxdcStoreApp>> {
    let database = ctx.app_db.read().await.clone();

    let rows = sqlx::query!(
        r#"SELECT app_id AS "app_id!: String", version AS "version!: i64",
                  name AS "name!: String",
                  pro_only AS "pro_only!: bool",
                  one_time AS "one_time!: bool",
                  (SELECT instance_id FROM webxdc_instances
                   WHERE webxdc_instances.group_id = ?
                     AND webxdc_instances.app_id = webxdc_apps.app_id
                   ORDER BY created_at ASC LIMIT 1) AS "instance_id: String",
                  name_translations AS "name_translations!: String",
                  source_code_url AS "source_code_url: String",
                  description AS "description!: String",
                  icon AS "icon: Vec<u8>", bundle_bytes AS "bundle_bytes!: i64"
           FROM webxdc_apps
           WHERE published = 1
             AND (direct_chat_only = 0 OR EXISTS (
                 SELECT 1 FROM groups WHERE group_id = ? AND is_direct_chat = 1
             ))
             AND version = (SELECT MAX(version) FROM webxdc_apps AS newer
                            WHERE newer.app_id = webxdc_apps.app_id AND newer.published = 1)
           ORDER BY sort_order ASC, name ASC, app_id ASC"#,
        group_id,
        group_id,
    )
    .fetch_all(&database.pool)
    .await?;

    let apps: Vec<WebxdcStoreApp> = rows
        .into_iter()
        .map(|row| WebxdcStoreApp {
            app_id: row.app_id,
            version: row.version,
            // The untranslated name is what an app translated into no language
            // the reader has is still called.
            name: crate::services::webxdc::store::pick_localized(&row.name_translations, languages)
                .unwrap_or(row.name),
            description: crate::services::webxdc::store::pick_localized(
                &row.description,
                languages,
            ),
            source_code_url: row.source_code_url,
            icon: row.icon,
            bundle_bytes: row.bundle_bytes,
            pro_only: row.pro_only,
            one_time: row.one_time,
            instance_id: row.instance_id,
        })
        .collect();

    // Keep the server order even when names are localized for the reader.
    Ok(apps)
}

/// One-time apps already placed into a chat, for the profile shortcut.
pub async fn one_time_instances(
    group_id: String, languages: Vec<String>,
) -> Result<Vec<WebxdcOneTimeInstance>> {
    let ctx = crate::context::Context::get_static()?;

    let rows = ctx
        .foreground_database_call(|| async {
            let database = ctx.app_db.read().await.clone();

            Ok(sqlx::query!(
                r#"SELECT instance.instance_id AS "instance_id!: String",
                  app.name AS "name!: String",
                  app.name_translations AS "name_translations!: String",
                  app.icon AS "icon: Vec<u8>",
                  instance.summary AS "summary: String",
                  instance.document AS "document: String"
           FROM webxdc_instances AS instance
           JOIN webxdc_apps AS app
             ON app.app_id = instance.app_id AND app.version = instance.version
           WHERE instance.group_id = ? AND app.one_time = 1
           ORDER BY instance.last_update_at DESC, instance.created_at DESC"#,
                group_id,
            )
            .fetch_all(&database.pool)
            .await?)
        })
        .await?;

    Ok(rows
        .into_iter()
        .map(|row| WebxdcOneTimeInstance {
            instance_id: row.instance_id,
            name: crate::services::webxdc::store::pick_localized(
                &row.name_translations,
                &languages,
            )
            .unwrap_or(row.name),
            icon: row.icon,
            summary: row.summary,
            document: row.document,
        })
        .collect())
}

/// Places an app into a chat and returns the id of the message that carries it.
pub async fn create_instance(group_id: String, app_id: String, version: i64) -> Result<String> {
    let ctx = crate::context::Context::get_static()?;

    WebxdcService::new(ctx)
        .create_instance(group_id, app_id, version)
        .await
}

pub async fn instance(instance_id: String) -> Result<Option<WebxdcInstanceInfo>> {
    let ctx = crate::context::Context::get_static()?;

    Ok(WebxdcService::new(ctx)
        .instance(&instance_id)
        .await?
        .map(|instance| WebxdcInstanceInfo {
            instance_id: instance.instance_id,
            group_id: instance.group_id,
            app_id: instance.app_id,
            version: instance.version,
            origin_token: instance.origin_token,
            summary: instance.summary,
            document: instance.document,
        }))
}

/// Opens cached code, adopting an update only if already downloaded.
/// Downloads and verifies the pinned bundle only when it is missing. Called
/// when the user starts an app, never on message arrival: a message must not be
/// able to make a device fetch anything.
pub async fn prepare_bundle(instance_id: String) -> Result<String> {
    let ctx = crate::context::Context::get_static()?;

    let path = WebxdcService::new(ctx).prepare_bundle(&instance_id).await?;

    Ok(path.display().to_string())
}

/// Background update check after a webxdc app closes. Downloads only; the
/// running version changes on a later prepare_bundle call, never mid-session.
pub async fn cache_update(instance_id: String) -> Result<()> {
    let ctx = crate::context::Context::get_static()?;

    WebxdcService::new(ctx).cache_update(&instance_id).await
}

/// Answers one request the webview made for a file inside the bundle.
///
/// The platform shim has already established that the request came from this
/// instance's own origin; everything after that is decided here.
pub async fn serve(instance_id: String, request_path: String) -> Result<WebxdcResponse> {
    let ctx = crate::context::Context::get_static()?;

    let service = WebxdcService::new(ctx);

    // The bundle the instance is pinned to, not whatever the store offers now:
    // every file of one run comes out of the same `.xdc`, and the store was
    // never changed by a background update check.
    let path = read_after_reopen(|| service.pinned_bundle(&instance_id)).await?;

    let init = service.init_script_values(&instance_id).await?;

    let response = bundle::serve(&path, &request_path, &init);

    let (header_names, header_values) = response.headers.into_iter().unzip();

    Ok(WebxdcResponse {
        status: response.status,
        mime: response.mime,
        header_names,
        header_values,
        body: response.body,
    })
}

pub async fn updates_after(instance_id: String, serial: i64) -> Result<Vec<WebxdcUpdateEntry>> {
    let ctx = crate::context::Context::get_static()?;

    let service = WebxdcService::new(ctx);

    Ok(
        read_after_reopen(|| service.updates_after(&instance_id, serial))
            .await?
            .into_iter()
            .map(|update| WebxdcUpdateEntry {
                serial: update.serial,
                payload: update.payload,
                info: update.info,
                href: update.href,
                sender_id: update.sender_id,
            })
            .collect(),
    )
}

pub async fn send_update(
    instance_id: String, payload: String, info: Option<String>, href: Option<String>,
    summary: Option<String>, document: Option<String>, notify: Option<String>,
    game_status: Option<String>,
) -> Result<()> {
    let ctx = crate::context::Context::get_static()?;

    WebxdcService::new(ctx)
        .send_update(
            instance_id,
            payload,
            info,
            href,
            summary,
            document,
            notify,
            game_status,
        )
        .await
}

/// The address the running app sees for a participant. Stable inside one
/// instance and unrelated to the same user's address in any other.
pub fn address_for(instance_id: String, user_id: i64) -> String {
    WebxdcService::address_for(&instance_id, user_id)
}

/// Drops an instance and its whole update log, returning the origin whose web
/// storage the platform layer still has to clear. The log is only half the
/// state: an app is free to keep everything in `localStorage`, which no
/// database delete reaches.
pub async fn delete_instance(instance_id: String) -> Result<Option<String>> {
    let ctx = crate::context::Context::get_static()?;

    WebxdcService::new(ctx).delete_instance(&instance_id).await
}

/// Origins of deleted instances whose web storage the platform layer still has
/// to clear, including instances deleted while Flutter was not running.
pub async fn pending_origin_cleanups() -> Result<Vec<String>> {
    let ctx = crate::context::Context::get_static()?;

    WebxdcService::new(ctx).pending_origin_cleanups().await
}

/// Marks an origin from [`pending_origin_cleanups`] as cleared.
pub async fn origin_cleaned(origin: String) -> Result<()> {
    let ctx = crate::context::Context::get_static()?;

    WebxdcService::new(ctx).origin_cleaned(&origin).await
}

/// Current members of the instance's chat; no account identifiers leave Rust.
pub async fn members(instance_id: String) -> Result<String> {
    let ctx = crate::context::Context::get_static()?;

    let service = WebxdcService::new(ctx);

    read_after_reopen(|| service.members(&instance_id)).await
}

#[cfg(test)]
mod tests {

    use super::*;

    #[tokio::test]
    async fn a_read_waits_for_the_pools_to_reopen() -> Result<()> {
        let attempts = std::sync::atomic::AtomicUsize::new(0);

        let members = read_after_reopen(|| async {
            if attempts.fetch_add(1, std::sync::atomic::Ordering::SeqCst) < 2 {
                Err(TwonlyError::SqliteError(sqlx::Error::PoolClosed))
            } else {
                Ok("members")
            }
        })
        .await?;

        assert_eq!(members, "members");
        assert_eq!(attempts.load(std::sync::atomic::Ordering::SeqCst), 3);

        let other: Result<()> =
            read_after_reopen(|| async { Err(TwonlyError::Generic("unknown".into())) }).await;
        assert!(other.is_err(), "other errors are not retried");

        Ok(())
    }

    #[tokio::test]

    async fn catalog_hides_direct_chat_games_only_in_groups() -> Result<()> {
        let directory = tempfile::tempdir()?;

        let ctx = crate::context::Context::init_for_testing(
            directory.path().join("db"),
            directory.path().join("data"),
        )
        .await?;

        let database = ctx.app_db.read().await.clone();

        sqlx::raw_sql(
            "INSERT INTO groups(group_id, group_name, is_direct_chat)
             VALUES ('direct', 'Alice', 1), ('group', 'Friends', 0);
             INSERT INTO webxdc_apps(app_id, version, name, bundle_sha256, bundle_bytes, \
             cached_at, direct_chat_only)
             VALUES ('chess', 1, 'Chess', 'hash', 10, 0, 1),
                    ('shared', 1, 'Shared game', 'hash', 10, 0, 0),
                    ('chess', 2, 'Chess 2', 'hash', 10, 0, 1);",
        )
        .execute(&database.pool)
        .await?;

        let languages = vec!["en".to_owned()];

        let direct = catalog_for_context(&ctx, "direct", &languages).await?;

        assert_eq!(direct.len(), 2);

        assert_eq!(direct[0].app_id, "chess");

        assert_eq!(direct[0].version, 2);

        let group = catalog_for_context(&ctx, "group", &languages).await?;

        assert_eq!(group.len(), 1);

        assert_eq!(group[0].app_id, "shared");

        sqlx::query("UPDATE webxdc_apps SET direct_chat_only = 0 WHERE app_id = 'chess'")
            .execute(&database.pool)
            .await?;

        assert_eq!(
            catalog_for_context(&ctx, "group", &languages).await?.len(),
            2
        );

        Ok(())
    }
}
