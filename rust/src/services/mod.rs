/*
 * Copyright (c) 2026, Tobias Müller git@tsmr.eu
 *
 */

pub mod avatars;
pub mod background;
pub mod camera_still;
pub mod contacts;
pub mod direct_media_upload;
#[cfg(any(target_os = "android", target_os = "ios", test))]
pub mod face_filter;
pub mod groups;
pub mod home_widget;
pub mod live_location;
pub mod location_metadata;
pub mod media_codec;
pub mod media_exif;
pub mod media_upload;
pub mod mediafiles;
pub mod memory_import_progress;
pub mod memory_importer;
pub mod mentions;
pub mod messages;
pub mod notifications;
pub mod outbox_dispatch;
pub mod stickers;
pub mod stories;
pub(crate) mod temp_media_cleanup;
pub mod webxdc;
