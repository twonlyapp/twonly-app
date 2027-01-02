/*
 * Copyright (c) 2026, Tobias Müller git@tsmr.eu
 *
 */

use crate::api::messages::incoming::{messages, recovery};
use crate::api::proto::server_to_client;
use crate::api::runtime::ApiRuntime;
use crate::api::Server;

use crate::bridge::api::ServerResult;
use crate::context::Context;
use crate::error::{Result, TwonlyError};
use crate::services::direct_media_upload::DirectMediaUploadService;
use crate::services::groups::GroupService;
use crate::services::media_upload::MediaUploadService;
use crate::services::mediafiles::MediaFileService;
use prost::Message as ProstMessage;
use std::future::Future;
use std::pin::Pin;
use std::sync::Arc;
use std::time::Duration;

pub(crate) fn response_error_code(bytes: &[u8]) -> Result<Option<i32>> {
    let response = server_to_client::ServerToClient::decode(bytes)
        .map_err(|error| TwonlyError::Generic(format!("invalid API response: {error}")))?;

    let Some(server_to_client::server_to_client::V::V0(v0)) = response.v else {
        return Err(TwonlyError::Generic(
            "API response has no V0 envelope".into(),
        ));
    };

    let Some(server_to_client::v0::Kind::Response(response)) = v0.kind else {
        return Err(TwonlyError::Generic(
            "API response has no response payload".into(),
        ));
    };

    Ok(match response.response {
        Some(server_to_client::response::Response::Error(code)) => Some(code),
        Some(server_to_client::response::Response::Ok(_)) => None,
        None => return Err(TwonlyError::Generic("empty API response".into())),
    })
}

/// True once the operation this work runs under was cancelled: the app left
/// the foreground and its database pools are being closed under it.
fn shutting_down() -> bool {
    crate::database::lifecycle::Operation::current().is_some_and(|operation| operation.cancelled())
}

/// Runs one step of the post-authentication maintenance. Once the app is
/// shutting down, every later step fails on the closed pool the same way, and
/// the next connection runs them all again anyway. The sweep then stops with a
/// single note instead of a warning for each step.
macro_rules! step {
    ($work:expr, |$error:ident| $report:expr) => {
        if let Err($error) = $work {
            if shutting_down() {
                tracing::info!(
                    error = %$error,
                    "post-authentication maintenance stopped: the app is shutting down"
                );

                return;
            }

            $report;
        }
    };
}

pub(crate) fn schedule_post_authentication(ctx: &Arc<Context>, in_background: bool) {
    // Notification workers only drain and commit the mailbox. Media downloads,
    // maintenance, and outbox replay belong to the main application runtime.
    if ctx.is_notification_runtime() {
        return;
    }

    let ctx = ctx.clone();

    crate::database::lifecycle::spawn(async move {
        // Wait a bit to let other initial state settle
        tokio::time::sleep(Duration::from_millis(100)).await;

        if ctx.is_flutter_runtime() {
            step!(
                crate::services::background::wait_for_legacy_import(&ctx).await,
                |error| {
                    tracing::warn!(%error, "post-authentication maintenance cannot read the imported store");

                    return;
                }
            );
        }

        crate::api::messages::incoming::contact::metadata::schedule(&ctx);

        let replay: Pin<Box<dyn Future<Output = Result<()>> + Send>> =
            Box::pin(ApiRuntime::replay_outbox(&ctx));

        step!(replay.await, |error| tracing::warn!(
            "failed to replay API outbox: {error}"
        ));

        step!(
            ApiRuntime::replay_legacy_raw_outbox(&ctx).await,
            |error| tracing::warn!("failed to replay legacy raw-byte outbox: {error}")
        );

        // Runs before the receipt sweep below: without a bundle on the server
        // no peer can open a session with this account, so anything they have
        // queued for us stays stuck.
        step!(
            Server::ensure_pqc_bundle_published(&ctx).await,
            |error| tracing::warn!("failed to verify this account's PQC prekey bundle: {error}")
        );

        step!(
            Server::maintain_prekeys(&ctx).await,
            |error| tracing::warn!(%error, "Signal key maintenance failed")
        );

        step!(
            crate::services::messages::MessageService::new(&ctx)
                .recover_unqueued_text()
                .await,
            |error| tracing::warn!(%error, "failed to recover text messages without an outbox entry")
        );

        // Direct-media uploads consume Rust-owned slots, so keep their cache
        // warm whenever an authenticated connection becomes available.
        step!(
            DirectMediaUploadService::new(&ctx).preload_slots().await,
            |error| tracing::warn!("failed to preload direct-media upload slots: {error}")
        );

        step!(
            messages::retransmit_queued_receipts(&ctx).await,
            |error| tracing::warn!("failed to retransmit queued receipts: {error}")
        );

        // A preparation that a terminated process left half-finished is only
        // resumed by a sweep like this one; a mid-session reconnect is just as
        // good a moment for it as a cold start, and far more frequent.
        step!(
            MediaUploadService::new(&ctx).finish_started_uploads().await,
            |error| tracing::warn!("failed to finish started media uploads: {error}")
        );

        step!(
            MediaFileService::new(&ctx).download_pending().await,
            |error| tracing::warn!("failed to download pending media: {error}")
        );

        // A save that the end of a background session aborted is only
        // finished by a sweep like this one.
        step!(
            MediaUploadService::new(&ctx)
                .store_pending_saves(None)
                .await,
            |error| tracing::warn!("failed to finish pending media saves: {error}")
        );

        // Memories the notification extension stored still owe their export.
        step!(
            MediaUploadService::new(&ctx)
                .finish_deferred_gallery_exports()
                .await,
            |error| tracing::warn!("failed to finish deferred gallery exports: {error}")
        );

        if in_background {
            return;
        }

        let uploads = ctx.clone();

        crate::database::lifecycle::spawn(async move {
            step!(
                MediaUploadService::new(&uploads).reupload_pending().await,
                |error| tracing::warn!(%error, "failed to retry pending media reuploads")
            );
        });

        let contacts = ctx.clone();

        crate::database::lifecycle::spawn(async move {
            step!(
                crate::services::contacts::refresh_banned_requests(&contacts).await,
                |error| tracing::warn!(%error, "could not check the contact requests")
            );

            step!(
                Server::refresh_contact_joined_dates(&contacts).await,
                |error| tracing::warn!(%error, "contact account-date refresh failed")
            );
        });

        step!(
            GroupService::new(&ctx).on_connected().await,
            |error| tracing::warn!("group post-connection maintenance failed: {error}")
        );

        step!(
            Server::check_for_deleted_usernames(&ctx).await,
            |error| tracing::warn!("deleted-username refresh failed: {error}")
        );

        step!(
            recovery::perform_heartbeat(&ctx).await,
            |error| tracing::warn!("passwordless recovery heartbeat failed: {error}")
        );

        step!(
            ctx.user_discovery.get().await.on_connected(&ctx).await,
            |error| tracing::warn!("user-discovery post-connection refresh failed: {error}")
        );
    });
}

pub(crate) fn decode_ok(
    bytes: Vec<u8>,
) -> Result<ServerResult<server_to_client::response::ok::Ok>> {
    let response = server_to_client::ServerToClient::decode(bytes.as_slice())
        .map_err(|error| TwonlyError::Generic(format!("invalid API response: {error}")))?;

    let Some(server_to_client::server_to_client::V::V0(v0)) = response.v else {
        return Err(TwonlyError::Generic(
            "API response has no V0 envelope".into(),
        ));
    };

    let Some(server_to_client::v0::Kind::Response(response)) = v0.kind else {
        return Err(TwonlyError::Generic(
            "API response has no response payload".into(),
        ));
    };

    match response.response {
        Some(server_to_client::response::Response::Ok(ok)) => {
            let ok_val = ok.ok.ok_or_else(|| {
                TwonlyError::Generic("successful API response has no value".into())
            })?;

            Ok(ServerResult::Ok(ok_val))
        }
        Some(server_to_client::response::Response::Error(code)) => {
            Ok(ServerResult::ErrorCode(code))
        }
        None => Err(TwonlyError::Generic("empty API response".into())),
    }
}

pub(crate) fn decode_ok_value<T>(
    bytes: Vec<u8>, extract: impl FnOnce(server_to_client::response::ok::Ok) -> Option<T>,
) -> Result<ServerResult<T>> {
    match decode_ok(bytes)? {
        ServerResult::Ok(ok) => {
            let extracted = extract(ok).ok_or_else(|| {
                TwonlyError::Generic("successful API response has an unexpected value".into())
            })?;

            Ok(ServerResult::Ok(extracted))
        }
        ServerResult::ErrorCode(code) => Ok(ServerResult::ErrorCode(code)),
    }
}

pub(crate) fn decode_empty_ok(bytes: Vec<u8>) -> Result<ServerResult<()>> {
    decode_ok_value(bytes, |value| match value {
        server_to_client::response::ok::Ok::None(_) => Some(()),
        _ => None,
    })
}

/// Purchases return the updated plan; a forced check can also return an empty
/// success when the plan has not changed. Metadata is applied by the runtime
/// before either response reaches the bridge.
pub(crate) fn decode_plan_update_ok(bytes: Vec<u8>) -> Result<ServerResult<()>> {
    decode_ok_value(bytes, |value| match value {
        server_to_client::response::ok::Ok::Authenticated(_)
        | server_to_client::response::ok::Ok::None(_) => Some(()),
        _ => None,
    })
}

#[cfg(test)]
mod tests {
    use super::*;
    use server_to_client::response::ok::Ok as ResponseOk;
    use server_to_client::response::{self};

    fn response(value: response::Response) -> Vec<u8> {
        server_to_client::ServerToClient {
            v: Some(server_to_client::server_to_client::V::V0(
                server_to_client::V0 {
                    seq: 1,
                    kind: Some(server_to_client::v0::Kind::Response(
                        server_to_client::Response {
                            response: Some(value),
                        },
                    )),
                },
            )),
        }
        .encode_to_vec()
    }

    #[test]
    fn plan_updates_accept_changed_and_unchanged_entitlements() {
        for value in [
            ResponseOk::Authenticated(server_to_client::response::Authenticated {
                plan: "premium".into(),
                ..Default::default()
            }),
            ResponseOk::None(true),
        ] {
            let bytes = response(response::Response::Ok(response::Ok { ok: Some(value) }));
            assert!(matches!(
                decode_plan_update_ok(bytes),
                Ok(ServerResult::Ok(()))
            ));
        }
    }

    #[test]
    fn plan_updates_preserve_rejections_and_reject_unrelated_successes() {
        let bytes = response(response::Response::Error(500));
        assert!(matches!(
            decode_plan_update_ok(bytes),
            Ok(ServerResult::ErrorCode(500))
        ));
        let bytes = response(response::Response::Ok(response::Ok {
            ok: Some(ResponseOk::Planballance(Default::default())),
        }));
        assert!(decode_plan_update_ok(bytes).is_err());
    }
}
