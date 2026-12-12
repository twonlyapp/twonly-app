/*
 * Copyright (c) 2026, Tobias Müller git@tsmr.eu
 *
 */

#![allow(unexpected_cfgs)]

pub mod api;
pub mod callbacks;
pub mod database;
pub mod groups;
pub mod live_location;
pub mod logging;
pub mod memory_importer;
pub mod performance;
pub mod stories;
pub mod user_config;
pub mod webxdc;
pub mod wrapper;

use crate::context::Context;
use crate::error::Result;
use flutter_rust_bridge::frb;

pub use crate::database::app::groups::carry_over::{FlameImportCandidate, FlameImportStatus};
pub use crate::database::app::groups::native::FlameState;
pub use crate::database::app::groups::vacation::VacationWindow;
pub use crate::user_discovery::{AnnouncedUser, OtherPromotion};

pub struct InitConfig {
    pub database_dir: String,
    pub data_dir: String,
}

#[frb(mirror(OtherPromotion))]

pub struct _OtherPromotion {
    pub promotion_id: u32,
    pub public_id: i64,
    pub from_contact_id: i64,
    pub threshold: u8,
    pub announcement_share: Vec<u8>,
    pub public_key_verified_timestamp: Option<i64>,
}

#[frb(mirror(AnnouncedUser))]

pub struct _AnnouncedUser {
    pub user_id: i64,
    pub public_key: Vec<u8>,
    pub public_id: i64,
}

#[frb(mirror(FlameState))]

pub struct _FlameState {
    pub counter: i64,
    pub is_expiring: bool,
    pub is_best_friend: bool,
    pub vacation_icon: Option<String>,
}

#[frb(mirror(FlameImportStatus))]

pub enum _FlameImportStatus {
    Available,
    AlreadyImported,
    TooOld,
}

#[frb(mirror(FlameImportCandidate))]

pub struct _FlameImportCandidate {
    pub group_id: String,
    pub contact_id: i64,
    pub name: String,
    pub status: FlameImportStatus,
    pub days_left: Option<i64>,
    pub carried_over_days: Option<i64>,
}

#[frb(mirror(VacationWindow))]

pub struct _VacationWindow {
    pub from: i64,
    pub until: i64,
    pub icon: String,
}

pub(super) fn get_twonly_flutter() -> Result<&'static Context> {
    let ctx = Context::get_static()?;

    Ok(&**ctx)
}

pub async fn initialize_twonly_flutter(config: InitConfig) -> Result<()> {
    // Before the first initialization the subscriber is not installed yet and
    // this record is dropped. In a process a push already started, it shows
    // whether Flutter reached Rust at all.
    tracing::info!("Flutter initialization requested");

    let started = std::time::Instant::now();

    let result = Context::init_flutter(config).await;

    tracing::info!(
        elapsed_ms = started.elapsed().as_millis() as u64,
        ok = result.is_ok(),
        "Flutter initialization returned"
    );

    result
}

/// Initializes the complete Rust runtime without Flutter or callback setup.
/// Background executables should call this before using `RustApi`.
pub async fn initialize_twonly_standalone(config: InitConfig) -> Result<()> {
    Context::init_standalone(config).await
}

/// Initializes a short-lived background runtime which authenticates without
/// replacing an active foreground session.
#[frb(ignore)]

pub async fn initialize_twonly_notification(config: InitConfig) -> Result<()> {
    Context::init_notification(config).await
}
