/*
 * Copyright (c) 2026, Tobias Müller git@tsmr.eu
 *
 */

mod additional_data;
pub(crate) mod contact;
pub(crate) mod errors;
mod groups;
mod media;
pub mod messages;
mod reaction;
pub mod recovery;
pub(crate) mod story;
mod text_message;
mod typing_indicator;
mod user_discovery;
mod verification;

use crate::api::messages::incoming::messages::{
    ensure_contact_exists, handle_plaintext_content, handle_sender_delivery_receipt,
    process_encrypted_or_queue_error, queue_decryption_error, queue_sender_delivery_receipt,
    release_deferred_receipts, retransmit_queued_receipts, spawn_receipt_delivery, FlushGuard,
    SessionRepair,
};
use crate::api::messages::{content_type_kind, mailbox_sync};
use crate::api::proto::{client as proto, client_to_server, server_to_client};
use crate::context::Context;
use crate::database::app::contacts::declined;
use crate::database::app::contacts::table::Contact;
use crate::database::app::groups::native::Group;
use crate::database::app::receipts::table::Receipt;
use crate::error::{Result, TwonlyError};
use crate::services::contacts::ContactService;
use crate::services::groups::GroupService;
use crate::signal::reset::SessionResetLimiter;
use client_to_server::response::{ok, Response};
use prost::Message as _;
use proto::message::Type;
use proto::plaintext_content::decryption_error_message::Type as DecryptionErrorType;
use server_to_client::v0::Kind;
use sqlx::{Sqlite, Transaction};
use std::collections::HashMap;
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::{Arc, LazyLock, Mutex, PoisonError, Weak};

/// Serialises the handling of one receipt ID against itself.
///
/// The server resends a mailbox page whose acknowledgement timed out, so a
/// message can arrive again while the first copy is still being handled. Both
/// copies would open their own transaction on the single app-database
/// connection, and the second could only ever find the claim the first is
/// about to write. Waiting here keeps the duplicate off that connection until
/// the first copy has committed, after which it takes the ordinary
/// already-claimed path.
static IN_FLIGHT_RECEIPTS: LazyLock<Mutex<HashMap<String, Weak<tokio::sync::Mutex<()>>>>> =
    LazyLock::new(|| Mutex::new(HashMap::new()));

/// The registry entry for one in-flight receipt. It keeps the only strong
/// reference held by a handler that is not waiting, so dropping it once no
/// other copy is queued takes the entry out of the registry again.
struct InFlightReceipt {
    receipt_id: String,
    lock: Arc<tokio::sync::Mutex<()>>,
}

impl InFlightReceipt {
    fn claim(receipt_id: &str) -> Self {
        let mut in_flight = IN_FLIGHT_RECEIPTS
            .lock()
            .unwrap_or_else(PoisonError::into_inner);

        let lock = in_flight
            .get(receipt_id)
            .and_then(Weak::upgrade)
            .unwrap_or_else(|| {
                let lock = Arc::new(tokio::sync::Mutex::new(()));

                in_flight.insert(receipt_id.to_owned(), Arc::downgrade(&lock));

                lock
            });

        Self {
            receipt_id: receipt_id.to_owned(),
            lock,
        }
    }
}

impl Drop for InFlightReceipt {
    fn drop(&mut self) {
        let mut in_flight = IN_FLIGHT_RECEIPTS
            .lock()
            .unwrap_or_else(PoisonError::into_inner);

        // Every other copy of this receipt holds a strong reference of its
        // own, and both taking one and removing the entry happen under this
        // lock, so being the last holder means nothing is queued behind us.
        if Arc::strong_count(&self.lock) == 1 {
            in_flight.remove(&self.receipt_id);
        }
    }
}

pub(crate) async fn handle_server_message(
    ctx: &Arc<Context>, kind: server_to_client::v0::Kind,
) -> Result<client_to_server::Response> {
    let ok = match kind {
        Kind::RequestNewPqcPreKeys(_) => match handle_request_new_pqc_prekeys(ctx).await {
            Ok(response) => response,
            Err(error) => {
                tracing::warn!("failed to generate requested PQC prekeys: {error}");

                ok::Ok::None(true)
            }
        },
        Kind::PendingMessagesV2(batch) => {
            return Ok(acknowledge_pending_messages(ctx, batch).await);
        }
        Kind::MailboxDrained(_) => {
            ctx.mark_mailbox_drained();

            mailbox_sync::finish();

            spawn_parked_message_retry(ctx);

            ok::Ok::None(true)
        }
        Kind::MemoriesImported(_) => {
            // Acknowledge at once; discovery downloads thumbnails and must not
            // hold the websocket reader.
            crate::services::memory_import_progress::note_announcement();
            crate::services::memory_importer::spawn_reconcile(ctx);

            ok::Ok::None(true)
        }
        other => {
            // Dart logged unknown unsolicited messages but still acknowledged
            // their envelope, preventing an infinite server redelivery loop.
            tracing::warn!("unsupported unsolicited server message: {other:?}");

            ok::Ok::None(true)
        }
    };

    Ok(client_to_server::Response {
        response: Some(Response::Ok(client_to_server::response::Ok {
            ok: Some(ok),
        })),
    })
}

/// Processes a reliable-mailbox batch and reports back exactly which delivery
/// IDs are now durable locally. The server deletes only those rows, so anything
/// left out is redelivered on the next drain.
///
/// Deduplication is the `received_receipts` claim inside
/// [`handle_decoded_server_message`]: it is keyed on the end-to-end receipt ID
/// and is never purged, so a redelivered envelope is recognised before it is
/// decrypted, whichever transport carried it. An encrypted message commits its
/// claim together with its plaintext one step ahead of the message itself,
/// because the ratchet step decryption spends cannot be rolled back; a retry
/// that finds that plaintext resumes from it instead of decrypting again.
///
/// Once that plaintext is parked, the message counts as durable here even if
/// handling it failed or has to wait for its sender to be accepted: it is
/// retried from this device, see [`retry_parked_messages`], so it cannot hold
/// its place at the front of the mailbox.
async fn acknowledge_pending_messages(
    ctx: &Arc<Context>, batch: server_to_client::PendingMessagesV2,
) -> client_to_server::Response {
    let mut delivery_ids = Vec::with_capacity(batch.messages.len());

    let page_size = batch.messages.len();

    let pending_count = batch.pending_count;

    mailbox_sync::record_page(pending_count, 0);

    for (index, message) in batch.messages.into_iter().enumerate() {
        let delivery_id = message.delivery_id;

        let from_user_id = message.from_user_id;

        let result = handle_new_server_message(ctx, from_user_id, &message.body).await;

        match result {
            // Committed, or recognised as a duplicate. Either way it is
            // durable.
            Ok(()) => delivery_ids.push(delivery_id),
            // An envelope that cannot be decoded, or content this client will
            // never be able to act on, stays broken however often it is
            // redelivered. Acknowledge it so one poisoned row cannot be
            // redelivered forever.
            Err(
                error @ (TwonlyError::ProtobufDecode(_)
                | TwonlyError::UnknownProtobufEnumValue(_)
                | TwonlyError::UnprocessableContent(_)),
            ) => {
                tracing::warn!(
                    delivery_id,
                    from_user_id,
                    "dropping an unprocessable mailbox message: {error}"
                );

                delivery_ids.push(delivery_id);
            }
            // Anything else (storage, network, Signal state) may succeed later.
            // Leaving the ID out keeps the row on the server for a retry.
            Err(error) => {
                tracing::warn!(
                    delivery_id,
                    from_user_id,
                    "mailbox message not persisted, will retry: {error}"
                );
            }
        }

        mailbox_sync::record_page(pending_count, index + 1);
    }

    // A page acknowledged only in part ends the server's drain until the next
    // trigger. During a catch-up, ask again straight away rather than wait for
    // the next poll -- but only after a page that moved forward, so rows that
    // keep failing cannot turn this into a loop.
    if mailbox_sync::is_active() && !delivery_ids.is_empty() && delivery_ids.len() < page_size {
        if let Ok(client) = crate::api::ApiRuntime::client(ctx).await {
            client.request_catch_up().await;
        }
    }

    client_to_server::Response {
        response: Some(Response::Ok(client_to_server::response::Ok {
            ok: Some(ok::Ok::AcknowledgedPendingMessages(
                client_to_server::response::AcknowledgedPendingMessages { delivery_ids },
            )),
        })),
    }
}

pub(crate) async fn handle_new_server_message(
    ctx: &Arc<Context>, from_user_id: i64, body: &[u8],
) -> Result<()> {
    let message = proto::Message::decode(body)?;

    handle_decoded_server_message(ctx, from_user_id, message).await
}

pub(crate) async fn handle_request_new_pqc_prekeys(
    ctx: &Arc<Context>,
) -> Result<client_to_server::response::ok::Ok> {
    let engine = ctx.signal_engine.lock().await;

    let prekeys = engine
        .as_ref()
        .ok_or(TwonlyError::SignalIdentityNotFound)?
        .generate_pqc_prekeys()
        .await?
        .into_iter()
        .map(|key| client_to_server::application_data::PqcPreKey {
            ecc_pre_key_id: i64::from(key.ecc_pre_key_id),
            ecc_pre_key: key.ecc_pre_key,
            kyber_pre_key_id: i64::from(key.kyber_pre_key_id),
            kyber_pre_key: key.kyber_pre_key,
            kyber_pre_key_signature: key.kyber_pre_key_signature,
        })
        .collect();

    Ok(client_to_server::response::ok::Ok::PrekeysPqc(
        client_to_server::response::PqcPrekeys { prekeys },
    ))
}

/// Retires our session with a peer when it can no longer open what they send,
/// and picks the error type the peer is answered with.
///
/// A session whose ratchet has diverged -- the usual cause is one side
/// restoring a backup, which rewinds its record behind the peer's -- never
/// recovers by decrypting the same ciphertext again. Retiring it locally is
/// only half the repair: the peer holds the matching half and has to open a
/// new session, which `SESSION_RESET_REQUIRED` asks them to do. Anything else
/// (a duplicate, an identity change, a storage failure) keeps the plain
/// `UNKNOWN` error, whose retry the peer already knows how to handle.
///
/// A refused rate-limit claim leaves the session untouched. Diverged sessions
/// fall back to `UNKNOWN`; a missing private prekey keeps requesting a new
/// session, since retrying that same prekey message cannot recover the key.
async fn reset_unusable_session(
    ctx: &Arc<Context>, from_user_id: i64, error: &TwonlyError,
) -> DecryptionErrorType {
    if !matches!(
        error,
        TwonlyError::SignalSessionUnusable(_) | TwonlyError::SignalPreKeyUnavailable(_)
    ) {
        return DecryptionErrorType::Unknown;
    }

    let name = from_user_id.to_string();

    let rust_database = ctx.rust_db.read().await.clone();

    match SessionResetLimiter::claim(&rust_database.pool, &name, 1).await {
        Ok(false) => {
            // An unavailable private key cannot be recovered by retrying the
            // old ciphertext. Keep asking for a fresh peer session without
            // repeatedly archiving our session or spending reset budget.
            return if matches!(error, TwonlyError::SignalPreKeyUnavailable(_)) {
                DecryptionErrorType::SessionResetRequired
            } else {
                DecryptionErrorType::Unknown
            };
        }
        Ok(true) => {}
        Err(error) => {
            tracing::warn!(from_user_id, "could not claim a session reset: {error}");

            return DecryptionErrorType::Unknown;
        }
    }

    let engine = ctx.signal_engine.lock().await;

    let Some(engine) = engine.as_ref() else {
        return DecryptionErrorType::Unknown;
    };

    match engine.reset_session(&name, 1, false).await {
        Ok(_) => {
            tracing::warn!(
                from_user_id,
                "signal session could not decrypt and was reset; asking the peer for a new one"
            );

            DecryptionErrorType::SessionResetRequired
        }
        Err(error) => {
            tracing::warn!(from_user_id, "could not reset the signal session: {error}");

            DecryptionErrorType::Unknown
        }
    }
}

/// Rebuilds a v2 Signal session for a peer that still speaks the legacy
/// protocol, so what we send them next already goes out as v2. The decryption
/// error answering their legacy message is plaintext and does not use it; see
/// [`claim_legacy_upgrade_request`] for how the peer itself is moved to v2.
///
/// Runs before the inbound transaction opens: it awaits a server round-trip and
/// `establish_signal_session` writes through the pool, and the app database
/// allows a single connection, so doing this under an open transaction would
/// deadlock until the acquire timeout.
async fn upgrade_legacy_session_to_v2(
    ctx: &Arc<Context>, database: &Arc<crate::database::app::AppDatabase>, from_user_id: i64,
) -> Result<()> {
    tracing::info!("Received legacy signal message; rejecting and upgrading session to v2");

    let has_v2_session = ContactService::new(ctx)
        .has_v2_session(from_user_id)
        .await?;

    let is_v2_contact = sqlx::query_scalar!(
        "SELECT signal_version FROM contacts WHERE user_id = ?",
        from_user_id,
    )
    .fetch_optional(&database.pool)
    .await?
    .is_some_and(|version| version == "v2");

    if has_v2_session && is_v2_contact {
        return Ok(());
    }

    if let Err(error) = ContactService::new(ctx)
        .establish_signal_session(from_user_id, None)
        .await
    {
        tracing::warn!(
            from_user_id,
            "failed to establish v2 signal session from server: {error}"
        );
    }

    sqlx::query!(
        "UPDATE contacts SET signal_version = 'v2' WHERE user_id = ?",
        from_user_id,
    )
    .execute(&database.pool)
    .await?;

    Ok(())
}

/// How long a legacy peer is given to move to v2 before it is asked again.
const LEGACY_UPGRADE_REQUEST_INTERVAL_SECS: i64 = 60 * 60;

/// Claims the right to ask a legacy peer to move to v2, at most once per
/// [`LEGACY_UPGRADE_REQUEST_INTERVAL_SECS`].
///
/// Clients before 0.6.0 fetch a fresh prekey bundle only for a
/// `PREKEY_UNKNOWN` decryption error, and that bundle is what switches the
/// contact to v2 on their side. They answer every decryption error by resending
/// the same queued message, still encrypted as v1, so answering each of those
/// resends would never end and would spend one of our one-time prekeys per
/// round. Leaving the resends unanswered stops the loop: without a reply the
/// old client does not send the message again.
async fn claim_legacy_upgrade_request(
    t: &mut Transaction<'_, Sqlite>, contact_id: i64,
) -> Result<bool> {
    let now = crate::utils::current_time().timestamp();

    let asked_before = now - LEGACY_UPGRADE_REQUEST_INTERVAL_SECS;

    let claimed = sqlx::query!(
        r#"
        INSERT INTO legacy_upgrade_requests(contact_id, requested_at)
        VALUES (?, ?)
        ON CONFLICT(contact_id) DO UPDATE SET requested_at = excluded.requested_at
        WHERE legacy_upgrade_requests.requested_at <= ?
        "#,
        contact_id,
        now,
        asked_before,
    )
    .execute(&mut **t)
    .await?
    .rows_affected()
        > 0;

    Ok(claimed)
}

#[tracing::instrument(
    skip_all,
    fields(
        receipt_id = tracing::field::Empty,
        user = tracing::field::Empty,
        kind = tracing::field::Empty,
        group_id = tracing::field::Empty
    )
)]
/// Entry point for one inbound server message, whichever transport carried it.
/// Public so tests can deliver the same message twice and prove a redelivery is
/// handled rather than dropped.
pub async fn handle_decoded_server_message(
    ctx: &Arc<Context>, from_user_id: i64, message: proto::Message,
) -> Result<()> {
    crate::performance::measure("message.receive", "message.process", async {
        tracing::Span::current().record("receipt_id", &message.receipt_id);

        tracing::Span::current().record("user", from_user_id);

        if message.receipt_id.is_empty() {
            return Err(TwonlyError::UnprocessableContent(
                "client message has no receipt ID".into(),
            ));
        }

        // A redelivery of a message still being handled waits here instead of
        // racing the copy in flight for the single app-database connection. The
        // registry entry outlives the lock guard, so the receipt stays
        // registered for as long as anything is queued on it.
        let in_flight = InFlightReceipt::claim(&message.receipt_id);

        let _in_flight = in_flight.lock.lock().await;

        let receipt_id = message.receipt_id.clone();

        let parked = AtomicBool::new(false);

        // Boxed: the handler's state machine is large, and every caller, the
        // retry of parked messages among them, would otherwise carry it inline.
        match Box::pin(handle_message(ctx, from_user_id, message, &parked)).await {
            Err(error) if parked.load(Ordering::Acquire) => {
                retry_parked_later(ctx, &receipt_id, from_user_id, error).await
            }
            result => result,
        }
    })
    .await
}

/// First wait before a parked message that failed is tried again. It doubles
/// with every failure, up to [`PARKED_RETRY_MAX_BACKOFF_SECS`].
const PARKED_RETRY_FIRST_BACKOFF_SECS: i64 = 60;

const PARKED_RETRY_MAX_BACKOFF_SECS: i64 = 24 * 60 * 60;

/// Failed attempts after which a parked message is dropped.
const MAX_PARKED_ATTEMPTS: i64 = 10;

/// How long a message stays parked at most, whatever it waits for. The server
/// keeps a mailbox row as long, and a parked message stands in for that row.
const PARKED_MESSAGE_LIFETIME_SECS: i64 = 60 * 24 * 60 * 60;

/// Takes over the retry of a message whose plaintext is parked here but whose
/// handling failed, so that the mailbox can acknowledge it.
///
/// The server serves a mailbox oldest first and keeps every row the client
/// leaves out of its acknowledgement. A message that kept failing stayed at
/// the front, and a page of them, which anyone can send, kept everything
/// behind them from being delivered again. Once the plaintext is parked this
/// device holds all the message needs, so it is retried from here with a
/// backoff: dropped at once when it can never be handled, and after
/// [`MAX_PARKED_ATTEMPTS`] otherwise.
///
/// Only when the failure cannot be recorded is the original error returned,
/// which leaves the row on the server as before.
async fn retry_parked_later(
    ctx: &Arc<Context>, receipt_id: &str, from_user_id: i64, error: TwonlyError,
) -> Result<()> {
    let permanent = matches!(
        error,
        TwonlyError::UnprocessableContent(_)
            | TwonlyError::ProtobufDecode(_)
            | TwonlyError::UnknownProtobufEnumValue(_)
    );

    let recorded = async {
        let database = ctx.app_db.read().await.clone();

        let mut t = database.pool.begin().await?;

        let attempts = if permanent {
            None
        } else {
            Receipt::record_parked_failure(
                &mut t,
                receipt_id,
                from_user_id,
                crate::utils::current_time().timestamp(),
                PARKED_RETRY_FIRST_BACKOFF_SECS,
                PARKED_RETRY_MAX_BACKOFF_SECS,
            )
            .await?
        };

        let give_up = permanent || attempts.is_some_and(|count| count >= MAX_PARKED_ATTEMPTS);

        if give_up {
            Receipt::clear_pending_plaintext(&mut t, receipt_id).await?;
        }

        t.commit().await?;

        Ok::<_, TwonlyError>((attempts, give_up))
    }
    .await;

    match recorded {
        Ok((attempts, true)) => {
            tracing::warn!(
                receipt_id,
                from_user_id,
                attempts,
                "dropping a parked message that cannot be handled: {error}"
            );

            Ok(())
        }
        Ok((attempts, false)) => {
            tracing::warn!(
                receipt_id,
                from_user_id,
                attempts,
                "parked message failed; retrying it from this device: {error}"
            );

            Ok(())
        }
        Err(record_error) => {
            tracing::warn!(
                receipt_id,
                "could not schedule the retry of a parked message: {record_error}"
            );

            Err(error)
        }
    }
}

/// Tries again every message parked on this device whose next attempt is due,
/// see [`Receipt::due_parked`].
///
/// Runs after each mailbox drain, by which point a sender accepted through
/// their own message (an accept, a QR proof) has been handled, and after the
/// user accepts a request. A trigger that arrives while a run is underway
/// makes it look once more instead of starting a second one.
pub(crate) async fn retry_parked_messages(ctx: &Arc<Context>) -> Result<()> {
    let Some(mut guard) = FlushGuard::claim(&ctx.parked_message_retry) else {
        return Ok(());
    };

    loop {
        let database = ctx.app_db.read().await.clone();

        let now = crate::utils::current_time().timestamp();

        let expired =
            Receipt::drop_expired_parked(&database.pool, now - PARKED_MESSAGE_LIFETIME_SECS)
                .await?;

        if expired > 0 {
            tracing::info!(
                expired,
                "dropped messages parked for longer than a mailbox keeps them"
            );
        }

        let due = Receipt::due_parked(&database.pool, now).await?;

        drop(database);

        for parked in due {
            let message = proto::Message {
                receipt_id: parked.receipt_id,
                r#type: Type::CiphertextV2 as i32,
                encrypted_content: None,
                plaintext_content: None,
            };

            if let Err(error) =
                handle_decoded_server_message(ctx, parked.from_user_id, message).await
            {
                tracing::warn!(
                    from_user_id = parked.from_user_id,
                    "could not retry a parked message: {error}"
                );
            }
        }

        if !guard.release_or_take_dirty() {
            return Ok(());
        }
    }
}

pub(crate) fn spawn_parked_message_retry(ctx: &Arc<Context>) {
    let ctx = ctx.clone();

    crate::database::lifecycle::spawn(async move {
        if let Err(error) = retry_parked_messages(&ctx).await {
            tracing::warn!("could not retry parked messages: {error}");
        }
    });
}

/// The body of [`handle_decoded_server_message`], run while the receipt's
/// in-flight lock is held. Sets `parked` once the message's plaintext is
/// parked on this device, from which point a failure is retried from here.
async fn handle_message(
    ctx: &Arc<Context>, from_user_id: i64, message: proto::Message, parked: &AtomicBool,
) -> Result<()> {
    let message_type = Type::try_from(message.r#type)?;

    let is_encrypted_message = matches!(
        message_type,
        Type::Ciphertext | Type::PrekeyBundle | Type::CiphertextV2
    );

    tracing::info!(
        is_encrypted_message,
        ?message_type,
        "Parsed incoming message type"
    );

    if is_encrypted_message {
        ensure_contact_exists(ctx, from_user_id).await?;
    }

    let database = ctx.app_db.read().await.clone();

    // Upgrading a legacy peer to a v2 session needs a server round-trip and
    // writes through the pool itself, so it has to finish before the
    // transaction below claims the single app-database connection.
    if matches!(message_type, Type::Ciphertext | Type::PrekeyBundle) {
        upgrade_legacy_session_to_v2(ctx, &database, from_user_id).await?;
    }

    let mut t = database.pool.begin().await?;

    let claimed = Receipt::claim_received(&mut t, &message.receipt_id).await?;

    // A claim that was committed with a plaintext still parked on it belongs to
    // a message whose handling did not commit. Its ratchet step is spent, so
    // the redelivery has to resume from that plaintext instead of decrypting
    // again.
    let resumed_plaintext = if claimed || message_type != Type::CiphertextV2 {
        None
    } else {
        match Receipt::pending_plaintext(&mut t, &message.receipt_id).await? {
            // Only the server names the sender of an envelope, so a copy
            // naming someone else is the server passing one account's
            // message off as another's. Resuming it would apply the
            // content as theirs. The parked plaintext stays for its sender.
            Some(resumed)
                if resumed
                    .from_user_id
                    .is_some_and(|sender| sender != from_user_id) =>
            {
                tracing::warn!(
                    parked_for = resumed.from_user_id,
                    "ignoring a redelivery that names another sender than its parked message"
                );

                return Ok(());
            }
            resumed => resumed.map(|resumed| resumed.plaintext),
        }
    };

    if resumed_plaintext.is_some() {
        tracing::info!("Resuming a redelivered message from its parked plaintext");

        parked.store(true, Ordering::Release);
    }

    // A claim with no plaintext parked on it says nothing about whether the
    // message was handled: a decryption that failed leaves exactly the same
    // trace as one that succeeded and committed. Dropping the redelivery on
    // that ambiguity is what left a peer whose session had broken with no way
    // back to the decrypt path -- and no answer at all, so they resent the same
    // receipt forever. Decrypt again and let the outcome say which it was: a
    // message that opens was never handled, and one the ratchet has already
    // consumed comes back as a duplicate and is acknowledged below.
    let retry_decryption = !claimed && resumed_plaintext.is_none() && is_encrypted_message;

    // The outcome of decrypting again stops telling the two apart once the
    // peer opens a new session: it re-encrypts its queue under the same receipt
    // IDs, and every copy opens. Only the mark says a copy was handled, and
    // handling it again repeats everything it did -- a reupload request
    // answered with another full reupload.
    let already_handled =
        retry_decryption && Receipt::was_handled(&mut t, &message.receipt_id).await?;

    if already_handled {
        tracing::info!("Decrypting a redelivered message that was already handled");
    } else if retry_decryption {
        tracing::info!("Decrypting a redelivered message that was claimed but not handled");
    }

    if !claimed && resumed_plaintext.is_none() && !retry_decryption {
        // Delivery receipts are terminal messages and must never themselves be
        // acknowledged. For regular messages Dart retries the delivery receipt
        // after ten days, atomically claiming the retry by moving created_at.
        let should_resend = message_type != Type::SenderDeliveryReceipt
            && Receipt::claim_received_retry(&mut t, &message.receipt_id).await?;

        // A claim does not prove the receipt this one acknowledges is gone.
        // Our own receipt IDs share the claim table: a peer's decryption
        // error arrives under the ID of the receipt it failed on. Once such
        // an ID is claimed, every later acknowledgement of that receipt
        // lands here, and skipping it kept the receipt in the queue, resent
        // on each message from the peer and acknowledged again each time.
        // Clearing it is idempotent; a receipt already gone matches nothing.
        if message_type == Type::SenderDeliveryReceipt {
            handle_sender_delivery_receipt(&mut t, from_user_id, &message.receipt_id).await?;
        }

        if should_resend {
            tracing::info!("Queueing sender delivery receipt for retry");

            queue_sender_delivery_receipt(&mut t, from_user_id, &message.receipt_id).await?;
        }

        t.commit().await?;

        if should_resend {
            tracing::info!("Spawning receipt delivery for retry");

            spawn_receipt_delivery(ctx, message.receipt_id);
        }

        tracing::info!("Returning early because receipt was already claimed");

        return Ok(());
    }

    let mut withhold_delivery_receipt = false;
    let mut defer_until_accepted = false;
    let mut handled = false;

    let mut session_repair = SessionRepair::None;

    match message_type {
        Type::SenderDeliveryReceipt => {
            tracing::info!("Received sender delivery receipt");

            handle_sender_delivery_receipt(&mut t, from_user_id, &message.receipt_id).await?;
        }
        Type::Ciphertext | Type::PrekeyBundle => {
            if claim_legacy_upgrade_request(&mut t, from_user_id).await? {
                tracing::info!("Asking the legacy peer to fetch our v2 prekey bundle");

                queue_decryption_error(
                    &mut t,
                    from_user_id,
                    &message.receipt_id,
                    DecryptionErrorType::PrekeyUnknown as i32,
                )
                .await?;
            } else {
                tracing::info!(
                    "Leaving a legacy message unanswered; the peer was already asked to upgrade"
                );
            }

            // Never acknowledged: the message was not read, so the sender must
            // not be told it was delivered.
            withhold_delivery_receipt = true;
        }
        Type::CiphertextV2 => {
            let decrypted = match resumed_plaintext {
                Some(plaintext) => Ok(plaintext),
                None => {
                    let ciphertext = message.encrypted_content.ok_or_else(|| {
                        TwonlyError::UnprocessableContent(
                            "V2 encrypted client message has no ciphertext".into(),
                        )
                    })?;

                    let engine = ctx.signal_engine.lock().await;

                    engine
                        .as_ref()
                        .ok_or(TwonlyError::SignalIdentityNotFound)?
                        .decrypt_message(from_user_id.to_string(), 1, ciphertext)
                        .await
                }
            };

            match decrypted {
                // Decrypting kept the session in step; the content itself was
                // handled the first time. Falling through queues the sender
                // delivery receipt the peer keeps resending for.
                Ok(_) if already_handled => {
                    tracing::info!(
                        receipt_id = message.receipt_id,
                        "acknowledging a redelivered message without handling it again"
                    );
                }
                Ok(plaintext) => {
                    // Decryption consumed a ratchet step in the signal
                    // database, which this transaction cannot roll back. Commit
                    // the plaintext with the claim first, so a rollback further
                    // down leaves a retry something to resume from instead of a
                    // session that can no longer decrypt the message.
                    Receipt::store_pending_plaintext(
                        &mut t,
                        &message.receipt_id,
                        from_user_id,
                        &plaintext,
                    )
                    .await?;

                    t.commit().await?;

                    parked.store(true, Ordering::Release);

                    let mut content = proto::EncryptedContent::decode(plaintext.as_slice())
                        .map_err(|error| {
                            TwonlyError::UnprocessableContent(format!(
                                "invalid decrypted client content: {error}"
                            ))
                        })?;

                    contact::prepare_contact_request(ctx, from_user_id, &content).await?;

                    contact::verify_claimed_username(ctx, from_user_id, &mut content).await?;

                    t = database.pool.begin().await?;

                    // Decrypting proves the peer speaks v2, so drop any 'v1'
                    // marking left by a contact lookup that ran before the peer
                    // published a prekey bundle. Otherwise every receipt back
                    // to them would keep fetching a bundle the server does not
                    // have.
                    sqlx::query!(
                        "UPDATE contacts SET signal_version = 'v2' WHERE user_id = ? AND \
                         signal_version != 'v2'",
                        from_user_id,
                    )
                    .execute(&mut *t)
                    .await?;

                    // The account just wrote to us, so it exists after all: a
                    // deleted mark on it was wrong, and would keep every reply
                    // from being queued.
                    sqlx::query!(
                        "UPDATE contacts SET account_deleted = 0 WHERE user_id = ? AND \
                         account_deleted = 1",
                        from_user_id,
                    )
                    .execute(&mut *t)
                    .await?;

                    // Nor can a banned user write. This may still be a message
                    // from before the ban; then the next refusal says so again.
                    sqlx::query!(
                        "UPDATE contacts SET banned = 0 WHERE user_id = ? AND banned = 1",
                        from_user_id,
                    )
                    .execute(&mut *t)
                    .await?;

                    sqlx::query!(
                        "UPDATE user_discovery_announced_users SET account_deleted = 0 WHERE \
                         announced_user_id = ? AND account_deleted = 1",
                        from_user_id,
                    )
                    .execute(&mut *t)
                    .await?;

                    // Decrypting means a session now exists, so anything parked
                    // for want of one can go out again.
                    sqlx::query!(
                        "UPDATE receipts SET deferred_until_session = NULL WHERE contact_id = ? \
                         AND deferred_until_session IS NOT NULL",
                        from_user_id,
                    )
                    .execute(&mut *t)
                    .await?;

                    let delivery = process_encrypted_or_queue_error(
                        ctx,
                        &mut t,
                        from_user_id,
                        &message.receipt_id,
                        content,
                    )
                    .await?;
                    withhold_delivery_receipt = delivery != Delivery::Ack;
                    defer_until_accepted = delivery == Delivery::Deferred;
                    handled = matches!(delivery, Delivery::Ack | Delivery::HandledWithoutReceipt);
                }
                // The ratchet has already consumed this message, so it was
                // handled and the peer is only missing the answer. Falling
                // through without an error response queues the sender delivery
                // receipt below, which is the terminal message that stops them
                // resending it.
                Err(TwonlyError::SignalDuplicateMessage(reason)) => {
                    tracing::info!(
                        receipt_id = message.receipt_id,
                        "acknowledging a message this session already handled: {reason}"
                    );
                }
                Err(error @ TwonlyError::SignalStorage(_)) => return Err(error),
                // The content of a handled message is already ours, so a copy
                // that no longer opens costs nothing: the session may have
                // moved on or been restored from a backup since. Resetting over
                // it would archive a session that may still work and spend the
                // reset budget a message that is not handled yet may need.
                // Acknowledge it like any other handled redelivery; if the
                // session is really broken, the next new message resets it.
                Err(error) if already_handled => {
                    tracing::info!(
                        receipt_id = message.receipt_id,
                        "acknowledging a handled message that no longer decrypts: {error}"
                    );
                }
                Err(error) => {
                    tracing::warn!(
                        receipt_id = message.receipt_id,
                        "V2 decryption failed: {error}"
                    );

                    if matches!(error, TwonlyError::SignalPreKeyUnavailable(_)) {
                        // Do not pin the app writer while checking/publishing
                        // keys over the network. The per-receipt lock still
                        // excludes another handler for this same envelope.
                        t.rollback().await?;
                        crate::api::Server::repair_pqc_bundle(ctx).await?;
                        t = database.pool.begin().await?;
                        Receipt::claim_received(&mut t, &message.receipt_id).await?;
                    }

                    let error_type = reset_unusable_session(ctx, from_user_id, &error).await;

                    queue_decryption_error(
                        &mut t,
                        from_user_id,
                        &message.receipt_id,
                        error_type as i32,
                    )
                    .await?;

                    withhold_delivery_receipt = true;
                }
            }
        }
        Type::PlaintextContent => {
            tracing::info!("Handling plaintext content");

            let plaintext = message.plaintext_content.ok_or_else(|| {
                TwonlyError::UnprocessableContent("plaintext client message has no content".into())
            })?;

            session_repair =
                handle_plaintext_content(ctx, &mut t, from_user_id, &message.receipt_id, plaintext)
                    .await?;
        }
        Type::TestNotification => {}
    }

    if is_encrypted_message & !withhold_delivery_receipt {
        queue_sender_delivery_receipt(&mut t, from_user_id, &message.receipt_id).await?;
    }

    // The message is about to become durable, so the plaintext parked for a
    // retry that is no longer needed can go. One that waits for its sender
    // to be accepted stays parked here instead of on the server, where it
    // would hold its place at the front of the mailbox until then.
    if defer_until_accepted {
        tracing::info!("Keeping a message on this device until its sender is accepted");

        Receipt::park_until_accepted(&mut t, &message.receipt_id, from_user_id).await?;
    } else {
        Receipt::clear_pending_plaintext(&mut t, &message.receipt_id).await?;
    }

    if handled {
        Receipt::mark_handled(&mut t, &message.receipt_id).await?;
    }

    // Anything the server held back because their mailbox was full can go out
    // with the flush below: they are online, so they are fetching it now.
    crate::api::messages::send_backoff::retry_now(&mut t, from_user_id).await?;

    t.commit().await?;

    if let Err(error) = crate::user_config::UserConfig::update(ctx, |user| {
        user.last_server_message_at = Some(crate::utils::current_time().timestamp());
    }) {
        tracing::warn!(%error, "could not record the last server-message timestamp");
    }

    let ctx = ctx.clone();

    crate::database::lifecycle::spawn(async move {
        // The peer reset their session, or keeps failing to open ours, so the
        // parked receipt has to wait for a session built from a fresh prekey
        // bundle. `establish_signal_session` releases it, and the flush below
        // then sends it as a prekey message the peer can open without any
        // prior state.
        if session_repair != SessionRepair::None {
            if let Err(error) =
                rebuild_session_and_release(&ctx, from_user_id, session_repair).await
            {
                tracing::warn!(
                    from_user_id,
                    ?session_repair,
                    "could not rebuild the signal session: {error}"
                );
            }
        }

        if let Err(error) = retransmit_queued_receipts(&ctx).await {
            tracing::warn!("failed to flush messages queued during inbound handling: {error}");
        }
    });

    Ok(())
}

/// Opens a new session with a peer that reset theirs or cannot open ours.
///
/// Our own record is retired first: keeping it as the current state would
/// only encrypt more messages the peer cannot read. `establish_signal_session`
/// then installs a session built from their current prekey bundle and
/// releases everything parked for it.
async fn rebuild_session_and_release(
    ctx: &Arc<Context>, from_user_id: i64, repair: SessionRepair,
) -> Result<()> {
    let outcome = rebuild_session(ctx, from_user_id, repair).await;

    // `handle_plaintext_content` parked the receipt for this rebuild, and
    // nothing else is coming to free it. A refused claim means a rebuild is
    // already in flight or just finished, and a failed one leaves the send path
    // to park the receipt again for the reason it actually failed on -- both
    // are better than a receipt that waits for a peer who may never write
    // again.
    let database = ctx.app_db.read().await.clone();

    release_deferred_receipts(&database, from_user_id).await?;

    outcome
}

async fn rebuild_session(
    ctx: &Arc<Context>, from_user_id: i64, repair: SessionRepair,
) -> Result<()> {
    let name = from_user_id.to_string();

    let rust_database = ctx.rust_db.read().await.clone();

    // The same budget the receiving side spends, so a pair of clients that
    // cannot agree on a session stops trading rebuilds instead of looping.
    if !SessionResetLimiter::claim(&rust_database.pool, &name, 1).await? {
        // A refused claim mostly means a rebuild just ran. A message the
        // server took before it was encrypted on the session it replaced, and
        // its error can arrive after the rebuild already freed the others:
        // two messages in flight on a broken session fail one after the
        // other. Holding that one back as suspect would delay it for the whole
        // resend suppression window, though the new session can carry it now.
        // One that failed on the new session keeps its hold.
        if let Some(last_reset_at) =
            SessionResetLimiter::last_reset_at(&rust_database.pool, &name, 1).await?
        {
            let database = ctx.app_db.read().await.clone();

            sqlx::query!(
                "UPDATE receipts SET ack_by_server_at = NULL, last_retry = NULL, \
                 deferred_until_session = NULL WHERE contact_id = ? AND decryption_failures > 0 \
                 AND ack_by_server_at <= ?",
                from_user_id,
                last_reset_at,
            )
            .execute(&database.pool)
            .await?;
        }

        return Ok(());
    }

    {
        let engine = ctx.signal_engine.lock().await;

        let engine = engine.as_ref().ok_or(TwonlyError::SignalIdentityNotFound)?;

        engine.reset_session(&name, 1, false).await?;
    }

    ContactService::new(ctx)
        .establish_signal_session(from_user_id, None)
        .await?;

    // A fresh bundle lets us retry the peer's retained plaintext immediately;
    // keeping the old server acknowledgement would suppress it for two minutes.
    // Do not clear reset budget here: a fetch does not prove the peer can
    // decrypt. The Signal engine clears it on successful authenticated traffic.
    if repair == SessionRepair::PeerReset {
        let database = ctx.app_db.read().await.clone();
        sqlx::query!(
            "UPDATE receipts SET ack_by_server_at = NULL, last_retry = NULL, \
             deferred_until_session = NULL WHERE contact_id = ? AND decryption_failures > 0",
            from_user_id,
        )
        .execute(&database.pool)
        .await?;
    }

    tracing::info!(from_user_id, ?repair, "rebuilt the signal session");

    Ok(())
}

/// Whether the sender learns that a handled message arrived.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]

pub(crate) enum Delivery {
    /// Queue the sender delivery receipt, which ends the sender's retries.
    Ack,
    /// Tell the sender nothing, either because an error response goes back
    /// instead or because the content is ignored outright.
    Withhold,
    /// Keep decrypted content and retry it after the friendship is accepted.
    Deferred,
    /// Handled, but the sender expects no delivery receipt: it sent the
    /// content online-only and kept no copy to stop retrying.
    HandledWithoutReceipt,
}

/// Dispatches already-decrypted client-to-client content to its concrete
/// feature module. Transport decoding and Signal decryption do not belong in
/// this dispatcher.
pub(crate) async fn handle_encrypted(
    ctx: &Arc<Context>, t: &mut Transaction<'_, Sqlite>, from_user_id: i64, receipt_id: &str,
    content: proto::EncryptedContent,
) -> Result<Delivery> {
    // A story that arrives after its 24 hours is ignored whole: no row, no
    // notification and no receipt. The sender drops its receipt when the story
    // expires there, which is what ends its retransmissions.
    if content.story.as_ref().is_some_and(story::is_expired) {
        tracing::info!("Ignoring a story that arrived after it expired");

        return Ok(Delivery::Withhold);
    }

    let notification_content = content.clone();
    // Error replies are removed by their sender on server acceptance and do
    // not expect an end-to-end receipt. Replying anyway can trigger another
    // mailbox drain of the message that is still waiting for acceptance.
    let terminal_error = content.error_messages.is_some();

    // Sent online-only: the sender kept no copy, so a delivery receipt would
    // find nothing to stop, and content kept back for later would be stale by
    // then.
    let online_only = content.sent_online_only == Some(true);

    // A peer that sends a message again -- after a session reset it resends
    // its queue under new receipt IDs -- finds the chat row already there, and
    // the chat shows nothing new. Alerting for it would announce a message the
    // user cannot find.
    let already_held = already_held(t, from_user_id, &content).await?;

    match handle_encrypted_inner(ctx, t, from_user_id, receipt_id, content).await {
        Err(TwonlyError::ContactAcceptancePending) if online_only => {
            return Ok(Delivery::Withhold);
        }
        Err(TwonlyError::ContactAcceptancePending) => return Ok(Delivery::Deferred),
        result => result?,
    }

    if already_held {
        tracing::info!("Not alerting for a message this device already holds");
    } else {
        crate::services::notifications::record_incoming_event(
            ctx,
            t,
            from_user_id,
            receipt_id,
            &notification_content,
        )
        .await?;
    }

    Ok(if terminal_error {
        Delivery::Withhold
    } else if online_only {
        Delivery::HandledWithoutReceipt
    } else {
        Delivery::Ack
    })
}

/// Whether the text, media or reaction in `content` is already stored here,
/// so handling it again shows the user nothing new.
async fn already_held(
    t: &mut Transaction<'_, Sqlite>, from_user_id: i64, content: &proto::EncryptedContent,
) -> Result<bool> {
    if let Some(reaction) = content.reaction.as_ref().filter(|value| !value.remove) {
        return Ok(sqlx::query_scalar!(
            r#"SELECT EXISTS(
                SELECT 1 FROM reactions WHERE message_id = ? AND sender_id = ? AND emoji = ?
            ) AS "held!: bool""#,
            reaction.target_message_id,
            from_user_id,
            reaction.emoji,
        )
        .fetch_one(&mut **t)
        .await?);
    }

    let message_id = if let Some(message) = content.text_message.as_ref() {
        &message.sender_message_id
    } else if let Some(media) = content
        .media
        .as_ref()
        .filter(|media| media.r#type != proto::encrypted_content::media::Type::Reupload as i32)
    {
        &media.sender_message_id
    } else {
        return Ok(false);
    };

    Ok(sqlx::query_scalar!(
        r#"SELECT EXISTS(SELECT 1 FROM messages WHERE message_id = ?) AS "held!: bool""#,
        message_id,
    )
    .fetch_one(&mut **t)
    .await?)
}

async fn handle_encrypted_inner(
    ctx: &Arc<Context>, t: &mut Transaction<'_, Sqlite>, from_user_id: i64, receipt_id: &str,
    content: proto::EncryptedContent,
) -> Result<()> {
    Receipt::mark_all_for_retry(t, from_user_id).await?;

    ctx.user_discovery
        .get()
        .await
        .refresh_session_identity(from_user_id, t)
        .await?;

    if let Some(version) = content.sender_user_discovery_version.clone() {
        user_discovery::check_sender_version(ctx, t, from_user_id, version).await?;
    }

    // A block ends the profile exchange both ways: a blocked sender is neither
    // answered with our name and avatar nor asked for theirs. Their group
    // messages still show, so the rest of their content is handled below.
    let blocked = Contact::get_contact_by_id(t, from_user_id)
        .await?
        .is_some_and(|contact| contact.blocked != 0);

    if !blocked {
        contact::check_for_profile_update(t, from_user_id, &content).await?;

        contact::check_for_custom_avatar_update(t, from_user_id, &content).await?;
    }

    if content.ask_for_friend_promotions == Some(true) {
        Contact::update_ask_for_friend_promotions(t, from_user_id).await?;
    }

    if let Some(allowed) = content.widget_sharing_allowed {
        Contact::update_widget_sharing_allowed(t, from_user_id, allowed).await?;
    }

    let type_kind = content_type_kind(&content);

    tracing::Span::current().record("kind", type_kind);

    if let Some(group_id) = content.group_id.as_deref() {
        tracing::Span::current().record("group_id", group_id);
    }

    tracing::info!("Handling incoming message: {type_kind}");

    if let Some(request) = content.contact_request {
        return contact::handle_contact_request(ctx, t, from_user_id, request).await;
    }

    // A sender that stopped sharing sends zero. A missing score says nothing:
    // protocol replies queued straight from a handler are not decorated.
    if let Some(score) = content.sender_twonly_score {
        Contact::update_twonly_score(t, from_user_id, Some(score)).await?;
    }

    if let Some(update) = content.contact_update {
        if blocked {
            tracing::info!("Ignoring a profile exchange with a blocked contact");

            return Ok(());
        }

        return contact::handle_contact_update(
            ctx,
            t,
            from_user_id,
            content.sender_profile_counter,
            update,
        )
        .await;
    }

    if let Some(update) = content.message_update {
        return text_message::handle_message_update(ctx, t, from_user_id, update).await;
    }

    if let Some(update) = content.media_update {
        return media::handle_media_update(ctx, t, from_user_id, update).await;
    }

    if let Some(item) = content.story {
        return story::handle_story(ctx, t, from_user_id, item).await;
    }

    if let Some(error) = content.error_messages {
        return errors::handle_error_message(
            ctx,
            t,
            from_user_id,
            content.group_id.as_deref(),
            error,
        )
        .await;
    }

    if let Some(update) = content.user_discovery_update {
        return user_discovery::handle_user_discovery_update(ctx, t, from_user_id, update).await;
    }

    if let Some(request) = content.user_discovery_request {
        return user_discovery::handle_user_discovery_request(ctx, t, from_user_id, request).await;
    }

    if let Some(proof) = content.key_verification_proof {
        return verification::handle_key_verification_proof(ctx, t, from_user_id, proof).await;
    }

    if let Some(recovery) = content.passwordless_recovery {
        return recovery::handle_passwordless_recovery(t, from_user_id, recovery).await;
    }

    if let Some(heartbeat) = content.passwordless_recovery_heartbeat {
        return recovery::handle_passwordless_recovery_heartbeat(t, from_user_id, heartbeat).await;
    }

    let Some(group_id) = content.group_id else {
        // Everything below is group-scoped. Reaching here without a group ID is
        // normal for a content that only carries sender metadata (a profile
        // counter, a user-discovery version, a friend-promotion request), all
        // of which has already been applied above. Failing it would only make
        // the server redeliver a message there is nothing left to do with.
        tracing::info!("Incoming message carried sender metadata only");

        return Ok(());
    };

    // A direct chat has no group state or keys: its two people are fixed by
    // its ID. The ID's shape counts as much as the stored flag, so nobody can
    // create a group under the ID of a direct chat that does not exist yet and
    // have the real chat inherit it.
    let manages_group = content.group_create.is_some()
        || content.group_join.is_some()
        || content.resend_group_public_key.is_some();

    if manages_group
        && (Group::is_direct_chat(t, &group_id).await?
            || Group::is_direct_chat_id(&group_id, ctx.user_id().await?))
    {
        tracing::warn!(
            group_id,
            kind = type_kind,
            "ignored group management content for a direct chat"
        );

        return Ok(());
    }

    if let Some(create) = content.group_create {
        return groups::handle_group_create(ctx, t, from_user_id, &group_id, create).await;
    }

    if let Some(join) = content.group_join {
        match groups::handle_group_join(t, from_user_id, &group_id, join).await? {
            groups::JoinOutcome::Stored => {}
            groups::JoinOutcome::AdminKeyChanged => {
                GroupService::spawn_admin_key_refresh(ctx, group_id, from_user_id);
            }
            groups::JoinOutcome::NotAMember => {
                GroupService::spawn_unknown_member_refresh(ctx, group_id, from_user_id);
            }
        }

        return Ok(());
    }

    let is_member = sqlx::query_scalar!(
        "SELECT EXISTS(SELECT 1 FROM group_members WHERE group_id = ? AND contact_id = ?)",
        group_id,
        from_user_id,
    )
    .fetch_one(&mut **t)
    .await?
        != 0;

    if Group::direct_chat_id(ctx.user_id().await?, from_user_id) == group_id {
        let contact = Contact::get_contact_by_id(t, from_user_id).await?;

        // A deliberate block is terminal, rather than a friendship waiting
        // for acceptance. Do not create a request or retain its mailbox row.
        // It holds for a chat that already exists too, and the sender is
        // still a member of it: the block promises they can no longer write.
        if contact.as_ref().is_some_and(|value| value.blocked != 0) {
            return Ok(());
        }

        if !is_member {
            if let Some(contact) =
                contact.filter(|value| value.accepted != 0 && value.deleted_by_user == 0)
            {
                Group::create_direct_chat(ctx, t, contact).await?;
            } else if declined::is_active(t, from_user_id).await? {
                // Writing counts as asking again, so it is dropped like the
                // request itself.
                tracing::info!("Ignoring a message from someone declined recently");

                return Ok(());
            } else {
                sqlx::query!(
                    "UPDATE contacts SET requested = 1, deleted_by_user = 0 WHERE user_id = ?",
                    from_user_id,
                )
                .execute(&mut **t)
                .await?;

                errors::queue_contact_acceptance_error(t, from_user_id, receipt_id).await?;

                return Err(TwonlyError::ContactAcceptancePending);
            }
        }
    }

    // Someone writing to a group this device has joined, but whom it does not
    // list. Membership comes only from the group server, through a refresh
    // that runs after an invitation is accepted, so a new member regularly
    // gets the invitation and the first messages in one mailbox page, before
    // that refresh. Refusing such a message bounced it back to the sender,
    // who re-invited us and resent it only after their resend window, hours
    // later if they had gone offline meanwhile. It is parked here instead,
    // and the refresh that lists the sender retries it at once. A sender the
    // server does not list either is no member: their message is retried
    // with the usual backoff and dropped after the last attempt. A group this
    // device does not have still answers with the membership error below,
    // which makes the sender invite us again.
    if !is_member && is_joined_group(t, &group_id).await? {
        GroupService::spawn_unlisted_sender_refresh(ctx, group_id.clone(), from_user_id);

        return Err(TwonlyError::Generic(format!(
            "user {from_user_id} is not yet listed in group {group_id}"
        )));
    }

    groups::ensure_group_member(t, from_user_id, &group_id).await?;

    // A member who left, or was removed, no longer writes to the group. Their
    // row is kept, so `ensure_group_member` still finds them. The row can be
    // stale, though (a restored backup that predates their rejoining, or a
    // membership update lost while their session was broken), so the group
    // server is asked, and the message stays parked here and is retried. It
    // goes through once the refresh restores them, and is dropped after the
    // last retry if it does not. It is not answered with a membership error:
    // that makes their device invite us again and resend, over and over.
    // The refresh is scheduled, not awaited: it is a network round trip and
    // this transaction holds the app database's one connection.
    if Group::has_member_left(t, &group_id, from_user_id).await? {
        GroupService::spawn_stale_membership_refresh(ctx, group_id.clone(), from_user_id);

        // Leaving is announced after the group server has taken it, so the
        // announcement can arrive after a refresh already recorded it.
        if !announces_own_departure(content.group_update.as_ref(), from_user_id) {
            return Err(TwonlyError::Generic(format!(
                "user {from_user_id} has left group {group_id}"
            )));
        }
    }

    if content.resend_group_public_key.is_some() {
        return groups::handle_resend_group_public_key(t, from_user_id, &group_id).await;
    }

    if let Some(update) = content.group_update {
        return groups::handle_group_update(ctx, t, from_user_id, &group_id, update).await;
    }

    if let Some(flame) = content.flame_sync {
        return groups::handle_flame_sync(t, &group_id, flame).await;
    }

    if let Some(message) = content.text_message {
        return text_message::handle_text_message(t, from_user_id, &group_id, message).await;
    }

    if let Some(message) = content.additional_data_message {
        return additional_data::handle_additional_data_message(
            ctx,
            t,
            from_user_id,
            &group_id,
            message,
        )
        .await;
    }

    if let Some(media) = content.media {
        return media::handle_media(ctx, t, from_user_id, &group_id, media, false).await;
    }

    if let Some(reaction) = content.reaction {
        return reaction::handle_reaction(t, from_user_id, &group_id, reaction).await;
    }

    if let Some(indicator) = content.typing_indicator {
        return typing_indicator::handle_typing_indicator(
            t,
            from_user_id,
            &group_id,
            indicator,
            content.sent_online_only == Some(true),
        )
        .await;
    }

    Err(TwonlyError::UnprocessableContent(format!(
        "client2client content in receipt {receipt_id} is not implemented in Rust"
    )))
}

/// Whether this device holds `group_id` as a group it has not left. A group
/// still waiting for its first state refresh counts: that refresh is what
/// lists the other members.
async fn is_joined_group(t: &mut Transaction<'_, Sqlite>, group_id: &str) -> Result<bool> {
    Ok(sqlx::query_scalar::<_, i64>(
        "SELECT EXISTS(SELECT 1 FROM groups WHERE group_id = ? AND is_direct_chat = 0 AND \
         left_group = 0)",
    )
    .bind(group_id)
    .fetch_one(&mut **t)
    .await?
        != 0)
}

/// Whether `update` is its sender telling the group that they left: a member
/// leaving, or an admin removing themselves.
fn announces_own_departure(
    update: Option<&proto::encrypted_content::GroupUpdate>, from_user_id: i64,
) -> bool {
    update.is_some_and(|update| {
        update.group_action_type == "leftGroup"
            || (update.group_action_type == "removedMember"
                && update.affected_contact_id == Some(from_user_id))
    })
}

#[cfg(test)]
mod recovery_tests;

#[cfg(test)]
mod tests {

    use super::*;

    fn group_text(group_id: &str, message_id: &str) -> proto::EncryptedContent {
        proto::EncryptedContent {
            group_id: Some(group_id.into()),
            text_message: Some(proto::encrypted_content::TextMessage {
                sender_message_id: message_id.into(),
                text: "hello".into(),
                timestamp: chrono::Utc::now().timestamp_millis(),
                ..Default::default()
            }),
            ..Default::default()
        }
    }

    #[tokio::test]
    async fn a_sender_the_group_does_not_list_yet_is_parked_not_refused() -> Result<()> {
        let directory = tempfile::tempdir()?;
        let ctx =
            Context::init_for_testing(directory.path().join("db"), directory.path().join("data"))
                .await?;
        crate::api::ApiRuntime::close(&ctx).await?;
        ctx.key_manager.lock().await.user_id = Some(42);
        let database = ctx.app_db.read().await.clone();
        for statement in [
            "INSERT INTO contacts(user_id, username, accepted) VALUES (7, 'alice', 1), (9, 'bob', \
             1)",
            "INSERT INTO groups(group_id, group_name, is_direct_chat) VALUES ('new', 'New', 0)",
            "INSERT INTO group_members(group_id, contact_id) VALUES ('new', 7)",
        ] {
            sqlx::query(statement).execute(&database.pool).await?;
        }

        // A group this device has joined but whose state does not list the
        // sender yet: held for the refresh, with nothing sent back.
        let mut t = database.pool.begin().await?;
        let error = process_encrypted_or_queue_error(
            &ctx,
            &mut t,
            9,
            "unlisted",
            group_text("new", "unlisted-text"),
        )
        .await
        .expect_err("an unlisted sender's message must be parked");
        assert!(error.to_string().contains("not yet listed"), "{error}");
        let replies: i64 = sqlx::query_scalar("SELECT COUNT(*) FROM receipts")
            .fetch_one(&mut *t)
            .await?;
        assert_eq!(replies, 0, "no membership error goes back to the sender");
        t.rollback().await?;

        // A group this device does not have still answers with the membership
        // error, which makes the sender invite us again.
        let mut t = database.pool.begin().await?;
        let delivery = process_encrypted_or_queue_error(
            &ctx,
            &mut t,
            9,
            "missing",
            group_text("missing", "missing-text"),
        )
        .await?;
        assert_eq!(delivery, Delivery::Withhold);
        let replies: i64 = sqlx::query_scalar("SELECT COUNT(*) FROM receipts WHERE contact_id = 9")
            .fetch_one(&mut *t)
            .await?;
        assert_eq!(replies, 1);
        t.rollback().await?;

        // A listed member's message is stored as before.
        let mut t = database.pool.begin().await?;
        process_encrypted_or_queue_error(&ctx, &mut t, 7, "listed", group_text("new", "ok"))
            .await?;
        let stored: i64 =
            sqlx::query_scalar("SELECT COUNT(*) FROM messages WHERE message_id = 'ok'")
                .fetch_one(&mut *t)
                .await?;
        assert_eq!(stored, 1);
        Ok(())
    }

    #[tokio::test]
    async fn releasing_a_sender_makes_only_their_failed_parked_messages_due() -> Result<()> {
        let directory = tempfile::tempdir()?;
        let ctx =
            Context::init_for_testing(directory.path().join("db"), directory.path().join("data"))
                .await?;
        let database = ctx.app_db.read().await.clone();
        // Bob is not accepted yet, so his message that waits for that stays
        // waiting whatever its retry time says.
        sqlx::query(
            "INSERT INTO contacts(user_id, username, accepted) VALUES (7, 'alice', 1), (9, 'bob', \
             0)",
        )
        .execute(&database.pool)
        .await?;
        let now = 1_000_000;
        for (receipt_id, from, waits_for_acceptance) in [
            ("bob-failed", 9, 0),
            ("bob-unaccepted", 9, 1),
            ("alice-failed", 7, 0),
        ] {
            sqlx::query(
                "INSERT INTO received_receipts(receipt_id, created_at, pending_plaintext, \
                 pending_from_user_id, pending_attempts, pending_retry_at, \
                 pending_waits_for_acceptance) VALUES (?, ?, x'00', ?, 1, ?, ?)",
            )
            .bind(receipt_id)
            .bind(now)
            .bind(from)
            .bind(now + 60)
            .bind(waits_for_acceptance)
            .execute(&database.pool)
            .await?;
        }

        assert_eq!(
            Receipt::release_parked_from(&database.pool, 9, now).await?,
            1
        );

        let due: Vec<String> = Receipt::due_parked(&database.pool, now)
            .await?
            .into_iter()
            .map(|parked| parked.receipt_id)
            .collect();
        assert_eq!(due, ["bob-failed"]);

        let attempts: i64 = sqlx::query_scalar(
            "SELECT pending_attempts FROM received_receipts WHERE receipt_id = 'bob-failed'",
        )
        .fetch_one(&database.pool)
        .await?;
        assert_eq!(attempts, 1, "releasing is not another failed attempt");
        Ok(())
    }

    #[tokio::test]
    async fn blocked_media_does_not_create_a_request_or_wait_for_acceptance() -> Result<()> {
        let directory = tempfile::tempdir()?;
        let ctx =
            Context::init_for_testing(directory.path().join("db"), directory.path().join("data"))
                .await?;
        ctx.key_manager.lock().await.user_id = Some(42);
        let database = ctx.app_db.read().await.clone();
        sqlx::query(
            "INSERT INTO contacts(user_id, username, blocked, deleted_by_user) VALUES (7, \
             'blocked', 1, 1)",
        )
        .execute(&database.pool)
        .await?;
        let mut t = database.pool.begin().await?;
        let delivery = handle_encrypted(
            &ctx,
            &mut t,
            7,
            "blocked-image",
            proto::EncryptedContent {
                group_id: Some(Group::direct_chat_id(42, 7)),
                media: Some(proto::encrypted_content::Media {
                    r#type: proto::encrypted_content::media::Type::Image as i32,
                    sender_message_id: "blocked-image".into(),
                    ..Default::default()
                }),
                ..Default::default()
            },
        )
        .await?;
        assert_eq!(delivery, Delivery::Ack);
        let contact = Contact::get_contact_by_id(&mut t, 7).await?.unwrap();
        assert_eq!(
            (
                contact.accepted,
                contact.requested,
                contact.blocked,
                contact.deleted_by_user
            ),
            (0, 0, 1, 1)
        );
        let pending: i64 = sqlx::query_scalar("SELECT COUNT(*) FROM receipts")
            .fetch_one(&mut *t)
            .await?;
        assert_eq!(pending, 0);
        Ok(())
    }

    /// The delivery IDs a mailbox page is acknowledged with.
    async fn acknowledged(
        ctx: &Arc<Context>, messages: Vec<server_to_client::PendingMessageV2>,
    ) -> Vec<i64> {
        let response = acknowledge_pending_messages(
            ctx,
            server_to_client::PendingMessagesV2 {
                messages,
                pending_count: None,
            },
        )
        .await;

        let Some(Response::Ok(response)) = response.response else {
            panic!("expected mailbox response")
        };

        let Some(ok::Ok::AcknowledgedPendingMessages(ack)) = response.ok else {
            panic!("expected delivery IDs")
        };

        ack.delivery_ids
    }

    /// A mailbox row for `receipt_id`, whose plaintext is already parked.
    fn parked_row(
        delivery_id: i64, from_user_id: i64, receipt_id: &str,
    ) -> server_to_client::PendingMessageV2 {
        server_to_client::PendingMessageV2 {
            delivery_id,
            from_user_id,
            body: proto::Message {
                receipt_id: receipt_id.into(),
                r#type: Type::CiphertextV2 as i32,
                ..Default::default()
            }
            .encode_to_vec(),
        }
    }

    async fn park(
        database: &crate::database::app::AppDatabase, receipt_id: &str, from_user_id: i64,
        plaintext: &[u8],
    ) -> Result<()> {
        let mut t = database.pool.begin().await?;

        Receipt::claim_received(&mut t, receipt_id).await?;

        Receipt::store_pending_plaintext(&mut t, receipt_id, from_user_id, plaintext).await?;

        t.commit().await?;

        Ok(())
    }

    async fn parked_plaintext(
        database: &crate::database::app::AppDatabase, receipt_id: &str,
    ) -> Result<Option<Vec<u8>>> {
        let mut t = database.pool.begin().await?;

        let parked = Receipt::pending_plaintext(&mut t, receipt_id).await?;

        t.rollback().await?;

        Ok(parked.map(|parked| parked.plaintext))
    }

    /// Neither a new request nor a message gets somebody back in front of the
    /// user who declined them, until the cooldown is over.
    #[tokio::test]
    async fn somebody_declined_cannot_ask_again_for_a_while() -> Result<()> {
        let directory = tempfile::tempdir()?;
        let ctx = Context::init_for_testing(
            directory.path().join("database"),
            directory.path().join("data"),
        )
        .await?;
        ctx.key_manager.lock().await.user_id = Some(42);
        crate::user_config::UserConfig::save_json(
            &ctx,
            r#"{"userId":42,"username":"me","displayName":"Me"}"#,
        )?;
        let database = ctx.app_db.read().await.clone();
        sqlx::query!(
            "INSERT INTO contacts(user_id, username, deleted_by_user) VALUES (7, 'stranger', 1)"
        )
        .execute(&database.pool)
        .await?;

        let request = proto::EncryptedContent {
            contact_request: Some(proto::encrypted_content::ContactRequest {
                r#type: proto::encrypted_content::contact_request::Type::Request as i32,
            }),
            ..Default::default()
        };
        let text = proto::EncryptedContent {
            group_id: Some(Group::direct_chat_id(42, 7)),
            text_message: Some(proto::encrypted_content::TextMessage {
                sender_message_id: "text".into(),
                text: "why?".into(),
                timestamp: chrono::Utc::now().timestamp_millis(),
                ..Default::default()
            }),
            ..Default::default()
        };

        let mut t = database.pool.begin().await?;
        declined::record(&mut t, 7).await?;
        assert_eq!(declined::count(&mut t).await?, 1);

        for (receipt, content) in [("request", &request), ("text", &text)] {
            let delivery = handle_encrypted(&ctx, &mut t, 7, receipt, content.clone()).await?;
            // Answered like any other, so the sender does not learn of it.
            assert_eq!(delivery, Delivery::Ack);
        }
        let contact = Contact::get_contact_by_id(&mut t, 7).await?.unwrap();
        assert_eq!((contact.requested, contact.deleted_by_user), (0, 1));
        let shown = sqlx::query_scalar!(
            r#"SELECT (SELECT COUNT(*) FROM notification_outbox)
                    + (SELECT COUNT(*) FROM messages) AS "count!: i64""#
        )
        .fetch_one(&mut *t)
        .await?;
        assert_eq!(shown, 0);

        sqlx::query!(
            "UPDATE declined_contact_requests SET declined_at = declined_at - ?",
            declined::COOLDOWN_SECONDS
        )
        .execute(&mut *t)
        .await?;
        assert_eq!(declined::count(&mut t).await?, 0);
        handle_encrypted(&ctx, &mut t, 7, "later", request).await?;
        let contact = Contact::get_contact_by_id(&mut t, 7).await?.unwrap();
        assert_eq!((contact.requested, contact.deleted_by_user), (1, 0));
        let alerts = sqlx::query_scalar!(
            r#"SELECT COUNT(*) AS "count!" FROM notification_outbox WHERE kind = 'contact_request'"#
        )
        .fetch_one(&mut *t)
        .await?;
        assert_eq!(alerts, 1);

        Ok(())
    }

    /// A message waiting for its sender to be accepted is kept on this device,
    /// not at the front of the mailbox, and handled once they are.
    #[tokio::test]
    async fn media_waiting_for_acceptance_is_kept_here_until_the_sender_is_accepted() -> Result<()>
    {
        let directory = tempfile::tempdir()?;
        let ctx = Context::init_for_testing(
            directory.path().join("database"),
            directory.path().join("data"),
        )
        .await?;
        ctx.key_manager.lock().await.user_id = Some(42);
        crate::user_config::UserConfig::save_json(
            &ctx,
            r#"{"userId":42,"username":"me","displayName":"Me"}"#,
        )?;
        let database = ctx.app_db.read().await.clone();
        sqlx::query("INSERT INTO contacts(user_id, username) VALUES (7, 'friend')")
            .execute(&database.pool)
            .await?;
        let group_id = Group::direct_chat_id(42, 7);
        let content = proto::EncryptedContent {
            group_id: Some(group_id.clone()),
            media: Some(proto::encrypted_content::Media {
                r#type: proto::encrypted_content::media::Type::Image as i32,
                sender_message_id: "new-image".into(),
                timestamp: chrono::Utc::now().timestamp_millis(),
                ..Default::default()
            }),
            ..Default::default()
        };
        park(&database, "image-receipt", 7, &content.encode_to_vec()).await?;
        // Keep background delivery offline while exercising the real inbound
        // path.
        let client = crate::api::ApiRuntime::client(&ctx).await?;
        let _transport = client.ws_client.lock().await;
        // A redelivery, as after an acknowledgement the server did not get,
        // interleaved with new contact requests must neither accept the
        // friendship nor create another error reply.
        for attempt in 0..5 {
            if attempt > 0 {
                let mut t = database.pool.begin().await?;
                contact::handle_contact_request(
                    &ctx,
                    &mut t,
                    7,
                    proto::encrypted_content::ContactRequest {
                        r#type: proto::encrypted_content::contact_request::Type::Request as i32,
                    },
                )
                .await?;
                let contact = Contact::get_contact_by_id(&mut t, 7).await?.unwrap();
                assert_eq!(contact.accepted, 0);
                assert_eq!(contact.requested, 1);
                t.commit().await?;
            }

            assert_eq!(
                acknowledged(&ctx, vec![parked_row(1, 7, "image-receipt")]).await,
                vec![1],
                "the mailbox must not hold the image until the sender is accepted"
            );
            // Nothing is due while the sender is still waiting.
            retry_parked_messages(&ctx).await?;
            assert_eq!(
                parked_plaintext(&database, "image-receipt").await?,
                Some(content.encode_to_vec())
            );
            let acked: bool = sqlx::query_scalar(
                "SELECT EXISTS(SELECT 1 FROM receipts WHERE receipt_id = 'image-receipt')",
            )
            .fetch_one(&database.pool)
            .await?;
            assert!(!acked, "no success receipt before the image is stored");
            let count: i64 = sqlx::query_scalar("SELECT COUNT(*) FROM messages")
                .fetch_one(&database.pool)
                .await?;
            assert_eq!(count, 0);
            let notices: i64 = sqlx::query_scalar(
                "SELECT COUNT(*) FROM receipts WHERE contact_id = 7 AND \
                 contact_will_sends_receipt = 0",
            )
            .fetch_one(&database.pool)
            .await?;
            assert_eq!(
                notices,
                if attempt == 0 { 1 } else { 0 },
                "redelivery must not generate another contact error after the first was sent"
            );
            // Simulate the terminal error being removed after server
            // acceptance.
            sqlx::query(
                "DELETE FROM receipts WHERE contact_id = 7 AND contact_will_sends_receipt = 0",
            )
            .execute(&database.pool)
            .await?;
        }
        let mut t = database.pool.begin().await?;
        sqlx::query("UPDATE contacts SET accepted = 1, requested = 0 WHERE user_id = 7")
            .execute(&mut *t)
            .await?;
        let contact = Contact::get_contact_by_id(&mut t, 7).await?.unwrap();
        Group::create_direct_chat(&ctx, &mut t, contact).await?;
        t.commit().await?;
        // The image is handled from this device, with no server copy left.
        retry_parked_messages(&ctx).await?;
        assert!(parked_plaintext(&database, "image-receipt")
            .await?
            .is_none());
        let copies: i64 = sqlx::query_scalar(
            "SELECT COUNT(*) FROM messages WHERE message_id = 'new-image' AND media_id IS NOT NULL",
        )
        .fetch_one(&database.pool)
        .await?;
        assert_eq!(copies, 1);
        let acked: bool = sqlx::query_scalar(
            "SELECT EXISTS(SELECT 1 FROM receipts WHERE receipt_id = 'image-receipt')",
        )
        .fetch_one(&database.pool)
        .await?;
        assert!(acked);
        Ok(())
    }

    /// A page of messages that keep failing, which anyone can send, used to
    /// stay at the front of the mailbox and stop everything behind it. Each is
    /// acknowledged now, retried from here with a backoff, and finally dropped.
    #[tokio::test]
    async fn a_message_that_keeps_failing_is_acknowledged_and_retried_from_here() -> Result<()> {
        let directory = tempfile::tempdir()?;
        let ctx = Context::init_for_testing(
            directory.path().join("database"),
            directory.path().join("data"),
        )
        .await?;
        crate::api::ApiRuntime::close(&ctx).await?;
        crate::user_config::UserConfig::save_json(
            &ctx,
            r#"{"userId":42,"username":"me","displayName":"Me"}"#,
        )?;
        ctx.inject_test_user_id(42).await?;
        let database = ctx.app_db.read().await.clone();
        // Blocking the sender changes nothing: a group key is handled first.
        sqlx::query("INSERT INTO contacts(user_id, username, blocked) VALUES (8, 'stranger', 1)")
            .execute(&database.pool)
            .await?;
        let join = proto::EncryptedContent {
            group_id: Some("no-such-group".into()),
            group_join: Some(proto::encrypted_content::GroupJoin {
                group_public_key: vec![1; 33],
            }),
            ..Default::default()
        }
        .encode_to_vec();
        let mut page = Vec::new();
        for index in 0..100 {
            let receipt_id = format!("join-{index}");
            park(&database, &receipt_id, 8, &join).await?;
            page.push(parked_row(index, 8, &receipt_id));
        }
        // Undecodable content is dropped at once rather than retried.
        park(&database, "garbage", 8, &[0xff, 0xff, 0xff]).await?;
        page.push(parked_row(100, 8, "garbage"));

        assert_eq!(
            acknowledged(&ctx, page).await,
            (0..=100).collect::<Vec<_>>()
        );
        assert!(parked_plaintext(&database, "garbage").await?.is_none());

        let schedule = || async {
            sqlx::query_as::<_, (i64, i64)>(
                "SELECT pending_attempts, pending_retry_at - CAST(strftime('%s', 'now') AS                  INTEGER) FROM received_receipts WHERE receipt_id = 'join-0'",
            )
            .fetch_one(&database.pool)
            .await
        };
        let (attempts, wait) = schedule().await?;
        assert_eq!(attempts, 1);
        assert!(
            (55..=60).contains(&wait),
            "first retry after a minute, not {wait}"
        );

        // Not due yet, so a drain does not try again.
        retry_parked_messages(&ctx).await?;
        assert_eq!(schedule().await?.0, 1);

        // Once due it is tried again, and the wait doubles.
        sqlx::query(
            "UPDATE received_receipts SET pending_retry_at = 0 WHERE receipt_id = 'join-0'",
        )
        .execute(&database.pool)
        .await?;
        retry_parked_messages(&ctx).await?;
        let (attempts, wait) = schedule().await?;
        assert_eq!(attempts, 2);
        assert!(
            (115..=120).contains(&wait),
            "second retry after two minutes, not {wait}"
        );

        // The last attempt gives up on it.
        sqlx::query(
            "UPDATE received_receipts SET pending_retry_at = 0, pending_attempts = ? WHERE              receipt_id = 'join-0'",
        )
        .bind(MAX_PARKED_ATTEMPTS - 1)
        .execute(&database.pool)
        .await?;
        retry_parked_messages(&ctx).await?;
        assert!(parked_plaintext(&database, "join-0").await?.is_none());
        assert!(parked_plaintext(&database, "join-1").await?.is_some());

        // Nothing stays parked for longer than the mailbox would have kept it.
        sqlx::query("UPDATE received_receipts SET pending_since = 0")
            .execute(&database.pool)
            .await?;
        retry_parked_messages(&ctx).await?;
        let parked: i64 = sqlx::query_scalar(
            "SELECT COUNT(*) FROM received_receipts WHERE pending_plaintext IS NOT NULL",
        )
        .fetch_one(&database.pool)
        .await?;
        assert_eq!(parked, 0);

        Ok(())
    }

    /// Only the server names an envelope's sender. A copy of a parked message
    /// naming someone else is not resumed, so one account's content is never
    /// applied as another's.
    #[tokio::test]
    async fn a_parked_message_is_never_resumed_under_another_sender() -> Result<()> {
        let directory = tempfile::tempdir()?;
        let ctx = Context::init_for_testing(
            directory.path().join("database"),
            directory.path().join("data"),
        )
        .await?;
        crate::api::ApiRuntime::close(&ctx).await?;
        crate::user_config::UserConfig::save_json(
            &ctx,
            r#"{"userId":42,"username":"me","displayName":"Me"}"#,
        )?;
        ctx.inject_test_user_id(42).await?;
        let database = ctx.app_db.read().await.clone();
        sqlx::query(
            "INSERT INTO contacts(user_id, username, accepted) VALUES (7, 'friend', 1),              (8, 'stranger', 0)",
        )
        .execute(&database.pool)
        .await?;
        let content = proto::EncryptedContent {
            group_id: Some(Group::direct_chat_id(42, 8)),
            sender_twonly_score: Some(999_999),
            text_message: Some(proto::encrypted_content::TextMessage {
                sender_message_id: "stranger-text".into(),
                text: "hello".into(),
                timestamp: chrono::Utc::now().timestamp_millis(),
                ..Default::default()
            }),
            ..Default::default()
        };
        park(&database, "parked", 8, &content.encode_to_vec()).await?;

        // Waits for the stranger to be accepted, on this device.
        assert_eq!(
            acknowledged(&ctx, vec![parked_row(1, 8, "parked")]).await,
            vec![1]
        );

        // The same receipt, now said to come from the friend.
        assert_eq!(
            acknowledged(&ctx, vec![parked_row(2, 7, "parked")]).await,
            vec![2]
        );

        let score: Option<i64> =
            sqlx::query_scalar("SELECT twonly_score FROM contacts WHERE user_id = 7")
                .fetch_one(&database.pool)
                .await?;
        assert_eq!(
            score, None,
            "the stranger's content was applied as the friend's"
        );
        assert_eq!(
            parked_plaintext(&database, "parked").await?,
            Some(content.encode_to_vec()),
            "the stranger's message stays parked for the stranger"
        );

        Ok(())
    }

    /// An envelope that names no receipt can never be handled. Leaving it out
    /// of the acknowledgement kept it in the mailbox for good.
    #[tokio::test]
    async fn an_envelope_without_a_receipt_id_is_acknowledged() -> Result<()> {
        let directory = tempfile::tempdir()?;
        let ctx = Context::init_for_testing(
            directory.path().join("database"),
            directory.path().join("data"),
        )
        .await?;
        crate::api::ApiRuntime::close(&ctx).await?;

        assert_eq!(
            acknowledged(&ctx, vec![parked_row(1, 8, "")]).await,
            vec![1]
        );

        Ok(())
    }

    /// As user 42: contact 7 is a friend with a direct chat, 8 a stranger,
    /// and 9 shares group `g` with us and 7. The direct chat holds an image
    /// from 7, and a text and an image of ours; the group holds an image from
    /// 7. Our text still waits in the outbox for 7's receipt.
    async fn chats() -> Result<(tempfile::TempDir, Arc<Context>)> {
        let directory = tempfile::tempdir()?;
        let ctx = Context::init_for_testing(
            directory.path().join("database"),
            directory.path().join("data"),
        )
        .await?;
        crate::api::ApiRuntime::close(&ctx).await?;
        crate::user_config::UserConfig::save_json(
            &ctx,
            r#"{"userId":42,"username":"me","displayName":"Me","storeMediaFilesInGallery":false}"#,
        )?;
        ctx.inject_test_user_id(42).await?;
        let database = ctx.app_db.read().await.clone();
        let direct = Group::direct_chat_id(42, 7);
        for statement in [
            "INSERT INTO contacts(user_id, username, accepted) VALUES (7, 'alice', 1), (9, 'bob', \
             1)",
            "INSERT INTO contacts(user_id, username, deleted_by_user) VALUES (8, 'mallory', 1)",
            "INSERT INTO groups(group_id, group_name, is_direct_chat, joined_group) VALUES (?1, \
             'Alice', 1, 1), ('g', 'G', 0, 1)",
            "INSERT INTO group_members(group_id, contact_id) VALUES (?1, 7), ('g', 7), ('g', 9)",
            "INSERT INTO media_files(media_id, type, download_state) VALUES ('alice-file', \
             'image', 'ready'), ('my-file', 'image', NULL), ('group-file', 'image', 'ready')",
            "INSERT INTO messages(message_id, group_id, sender_id, type, media_id, content) \
             VALUES ('alice-media', ?1, 7, 'media', 'alice-file', NULL), ('my-text', ?1, NULL, \
             'text', NULL, 'hi'), ('my-media', ?1, NULL, 'media', 'my-file', NULL), \
             ('group-media', 'g', 7, 'media', 'group-file', NULL)",
            "INSERT INTO receipts(receipt_id, contact_id, message, message_id) VALUES \
             ('my-text-receipt', 7, x'00', 'my-text')",
        ] {
            sqlx::query(statement)
                .bind(&direct)
                .execute(&database.pool)
                .await?;
        }
        Ok((directory, ctx))
    }

    async fn from(ctx: &Arc<Context>, sender: i64, content: proto::EncryptedContent) -> Result<()> {
        let database = ctx.app_db.read().await.clone();
        let mut t = database.pool.begin().await?;
        handle_encrypted(ctx, &mut t, sender, &crate::utils::new_uuid_v4(), content).await?;
        t.commit().await?;
        Ok(())
    }

    fn opened(message_ids: &[&str]) -> proto::EncryptedContent {
        proto::EncryptedContent {
            message_update: Some(proto::encrypted_content::MessageUpdate {
                r#type: proto::encrypted_content::message_update::Type::Opened as i32,
                multiple_target_message_ids: message_ids.iter().map(|id| id.to_string()).collect(),
                timestamp: chrono::Utc::now().timestamp_millis(),
                ..Default::default()
            }),
            ..Default::default()
        }
    }

    fn deleted(message_id: &str) -> proto::EncryptedContent {
        proto::EncryptedContent {
            message_update: Some(proto::encrypted_content::MessageUpdate {
                r#type: proto::encrypted_content::message_update::Type::Delete as i32,
                sender_message_id: Some(message_id.into()),
                timestamp: chrono::Utc::now().timestamp_millis(),
                ..Default::default()
            }),
            ..Default::default()
        }
    }

    fn media_update(
        kind: proto::encrypted_content::media_update::Type, message_id: &str,
    ) -> proto::EncryptedContent {
        proto::EncryptedContent {
            media_update: Some(proto::encrypted_content::MediaUpdate {
                r#type: kind as i32,
                target_message_id: message_id.into(),
            }),
            ..Default::default()
        }
    }

    /// `opened_at`, `media_stored`, `media_reopened`, `is_deleted_from_sender`.
    async fn message_flags(
        ctx: &Arc<Context>, message_id: &str,
    ) -> Result<(Option<i64>, i64, i64, i64)> {
        let database = ctx.app_db.read().await.clone();
        Ok(sqlx::query_as(
            "SELECT opened_at, media_stored, media_reopened, is_deleted_from_sender FROM messages \
             WHERE message_id = ?",
        )
        .bind(message_id)
        .fetch_one(&database.pool)
        .await?)
    }

    /// An opened mark, a reopen and a delete count only from the person they
    /// concern, and a stored mark only from someone in the media's chat.
    #[tokio::test]
    async fn read_store_and_delete_updates_count_only_from_the_people_they_concern() -> Result<()> {
        use proto::encrypted_content::media_update::Type as MediaUpdateType;

        let (_directory, ctx) = chats().await?;

        // Opened: a stranger cannot hide Alice's image from us, and someone
        // outside our chat with Alice cannot mark what we sent her.
        from(&ctx, 8, opened(&["alice-media", "my-text"])).await?;
        from(&ctx, 9, opened(&["my-text"])).await?;
        assert_eq!(message_flags(&ctx, "alice-media").await?.0, None);
        assert_eq!(message_flags(&ctx, "my-text").await?.0, None);
        from(&ctx, 7, opened(&["my-text"])).await?;
        assert!(message_flags(&ctx, "my-text").await?.0.is_some());

        // Reopened: only the person our media went to.
        from(&ctx, 9, media_update(MediaUpdateType::Reopened, "my-media")).await?;
        assert_eq!(message_flags(&ctx, "my-media").await?.2, 0);
        from(&ctx, 7, media_update(MediaUpdateType::Reopened, "my-media")).await?;
        assert_eq!(message_flags(&ctx, "my-media").await?.2, 1);

        // Stored: anyone in the media's chat, but nobody outside it.
        from(
            &ctx,
            8,
            media_update(MediaUpdateType::Stored, "alice-media"),
        )
        .await?;
        from(
            &ctx,
            9,
            media_update(MediaUpdateType::Stored, "alice-media"),
        )
        .await?;
        assert_eq!(message_flags(&ctx, "alice-media").await?.1, 0);
        from(
            &ctx,
            9,
            media_update(MediaUpdateType::Stored, "group-media"),
        )
        .await?;
        assert_eq!(message_flags(&ctx, "group-media").await?.1, 1);

        // Delete: a stranger cannot drop our queued text, and only its sender
        // takes a message back.
        from(&ctx, 8, deleted("my-text")).await?;
        from(&ctx, 8, deleted("alice-media")).await?;
        let database = ctx.app_db.read().await.clone();
        let queued: i64 = sqlx::query_scalar(
            "SELECT COUNT(*) FROM receipts WHERE receipt_id = 'my-text-receipt'",
        )
        .fetch_one(&database.pool)
        .await?;
        assert_eq!(queued, 1);
        assert_eq!(message_flags(&ctx, "alice-media").await?.3, 0);
        from(&ctx, 7, deleted("alice-media")).await?;
        assert_eq!(message_flags(&ctx, "alice-media").await?.3, 1);

        Ok(())
    }

    /// A reaction counts only on a message in the chat it was sent to, and
    /// proves our media arrived only when it comes from someone it went to.
    #[tokio::test]
    async fn a_reaction_counts_only_on_a_message_in_its_own_chat() -> Result<()> {
        let (_directory, ctx) = chats().await?;
        let database = ctx.app_db.read().await.clone();
        let react = |chat: String, message_id: &str| proto::EncryptedContent {
            group_id: Some(chat),
            reaction: Some(proto::encrypted_content::Reaction {
                target_message_id: message_id.into(),
                emoji: "👍".into(),
                remove: false,
            }),
            ..Default::default()
        };
        let reactions = |message_id: &'static str| {
            let database = database.clone();
            async move {
                sqlx::query_scalar::<_, i64>("SELECT COUNT(*) FROM reactions WHERE message_id = ?")
                    .bind(message_id)
                    .fetch_one(&database.pool)
                    .await
            }
        };
        let upload_state = |media_id: &'static str| {
            let database = database.clone();
            async move {
                sqlx::query_scalar::<_, Option<String>>(
                    "SELECT upload_state FROM media_files WHERE media_id = ?",
                )
                .bind(media_id)
                .fetch_one(&database.pool)
                .await
            }
        };

        // A member of the group, reacting through it to our chat with Alice,
        // touches neither her image nor ours.
        from(&ctx, 9, react("g".into(), "alice-media")).await?;
        from(&ctx, 9, react("g".into(), "my-media")).await?;
        assert_eq!(reactions("alice-media").await?, 0);
        assert_eq!(reactions("my-media").await?, 0);
        assert_eq!(upload_state("my-file").await?, None);

        // In its own chat it counts, but a reaction to someone else's media
        // says nothing about how ours was delivered.
        from(&ctx, 9, react("g".into(), "group-media")).await?;
        assert_eq!(reactions("group-media").await?, 1);
        assert_eq!(upload_state("group-file").await?, None);

        // Alice reacting to the image we sent her proves it arrived.
        from(&ctx, 7, react(Group::direct_chat_id(42, 7), "my-media")).await?;
        assert_eq!(reactions("my-media").await?, 1);
        assert_eq!(upload_state("my-file").await?.as_deref(), Some("uploaded"));

        Ok(())
    }

    /// A reaction to the user's story stays with the story: it is stored, but
    /// does not move the chat it came through up the list.
    #[tokio::test]
    async fn a_story_reaction_does_not_move_its_chat_up() -> Result<()> {
        let (_directory, ctx) = chats().await?;
        let database = ctx.app_db.read().await.clone();
        let direct = Group::direct_chat_id(42, 7);
        sqlx::query(
            "INSERT INTO messages(message_id, group_id, sender_id, type, media_id, is_story) \
             VALUES ('my-story', ?1, NULL, 'media', 'my-file', 1)",
        )
        .bind(&direct)
        .execute(&database.pool)
        .await?;
        sqlx::query("UPDATE groups SET last_message_exchange = 1")
            .execute(&database.pool)
            .await?;
        let react = |message_id: &str| proto::EncryptedContent {
            group_id: Some(direct.clone()),
            reaction: Some(proto::encrypted_content::Reaction {
                target_message_id: message_id.into(),
                emoji: "🔥".into(),
                remove: false,
            }),
            ..Default::default()
        };
        let last_exchange = || {
            let database = database.clone();
            let direct = direct.clone();
            async move {
                sqlx::query_scalar::<_, i64>(
                    "SELECT last_message_exchange FROM groups WHERE group_id = ?",
                )
                .bind(direct)
                .fetch_one(&database.pool)
                .await
            }
        };

        from(&ctx, 7, react("my-story")).await?;
        let stored: i64 = sqlx::query_scalar(
            "SELECT COUNT(*) FROM reactions WHERE message_id = 'my-story' AND sender_id = 7",
        )
        .fetch_one(&database.pool)
        .await?;
        assert_eq!(stored, 1);
        assert_eq!(last_exchange().await?, 1);

        // A reaction to a chat message still does.
        from(&ctx, 7, react("my-text")).await?;
        assert!(last_exchange().await? > 1);

        Ok(())
    }

    /// A member the group server has taken out no longer posts into the group.
    /// Their message waits here instead, and goes through once a refresh shows
    /// that our record of them was stale. Their own leaving still shows.
    #[tokio::test]
    async fn a_member_who_left_no_longer_posts_into_the_group() -> Result<()> {
        let (_directory, ctx) = chats().await?;
        let database = ctx.app_db.read().await.clone();
        sqlx::query(
            "UPDATE group_members SET member_state = 'leftGroup' WHERE group_id = 'g' AND \
             contact_id = 9",
        )
        .execute(&database.pool)
        .await?;

        let text = proto::EncryptedContent {
            group_id: Some("g".into()),
            text_message: Some(proto::encrypted_content::TextMessage {
                sender_message_id: "after-leaving".into(),
                text: "still here".into(),
                timestamp: chrono::Utc::now().timestamp_millis(),
                ..Default::default()
            }),
            ..Default::default()
        };
        park(&database, "left-text", 9, &text.encode_to_vec()).await?;
        assert_eq!(
            acknowledged(&ctx, vec![parked_row(1, 9, "left-text")]).await,
            vec![1]
        );
        let stored = || async {
            sqlx::query_scalar::<_, i64>(
                "SELECT COUNT(*) FROM messages WHERE message_id = 'after-leaving'",
            )
            .fetch_one(&database.pool)
            .await
        };
        assert_eq!(
            stored().await?,
            0,
            "a member who left posted into the group"
        );
        assert!(parked_plaintext(&database, "left-text").await?.is_some());

        // Announcing that they left still records it.
        from(
            &ctx,
            9,
            proto::EncryptedContent {
                group_id: Some("g".into()),
                group_update: Some(proto::encrypted_content::GroupUpdate {
                    group_action_type: "leftGroup".into(),
                    state_version: Some(12),
                    ..Default::default()
                }),
                ..Default::default()
            },
        )
        .await?;
        let left_in_version: Option<i64> = sqlx::query_scalar(
            "SELECT left_in_version FROM group_members WHERE group_id = 'g' AND contact_id = 9",
        )
        .fetch_one(&database.pool)
        .await?;
        assert_eq!(left_in_version, Some(12));
        let departures: i64 = sqlx::query_scalar(
            "SELECT COUNT(*) FROM group_histories WHERE group_id = 'g' AND contact_id = 9 AND \
             type = 'leftGroup'",
        )
        .fetch_one(&database.pool)
        .await?;
        assert_eq!(departures, 1);

        // A refresh finds that our record was stale, and the retry delivers.
        sqlx::query(
            "UPDATE group_members SET member_state = 'normal' WHERE group_id = 'g' AND contact_id \
             = 9",
        )
        .execute(&database.pool)
        .await?;
        sqlx::query("UPDATE received_receipts SET pending_retry_at = 0")
            .execute(&database.pool)
            .await?;
        retry_parked_messages(&ctx).await?;
        assert_eq!(stored().await?, 1);

        Ok(())
    }

    /// Blocking someone we already chat with keeps them out of that chat,
    /// although they are still its member. Groups are not touched.
    #[tokio::test]
    async fn a_blocked_contact_no_longer_writes_into_their_direct_chat() -> Result<()> {
        let (_directory, ctx) = chats().await?;
        let database = ctx.app_db.read().await.clone();
        let direct = Group::direct_chat_id(42, 7);
        sqlx::query(
            "INSERT INTO messages(message_id, group_id, sender_id, type, content) VALUES \
             ('alice-text', ?, 7, 'text', 'before')",
        )
        .bind(&direct)
        .execute(&database.pool)
        .await?;
        sqlx::query("UPDATE contacts SET blocked = 1 WHERE user_id = 7")
            .execute(&database.pool)
            .await?;

        let text = |group_id: &str, message_id: &str| proto::EncryptedContent {
            group_id: Some(group_id.into()),
            text_message: Some(proto::encrypted_content::TextMessage {
                sender_message_id: message_id.into(),
                text: "after".into(),
                timestamp: chrono::Utc::now().timestamp_millis(),
                ..Default::default()
            }),
            ..Default::default()
        };
        from(&ctx, 7, text(&direct, "direct-after-block")).await?;
        from(&ctx, 7, text("g", "group-after-block")).await?;
        from(
            &ctx,
            7,
            proto::EncryptedContent {
                message_update: Some(proto::encrypted_content::MessageUpdate {
                    r#type: proto::encrypted_content::message_update::Type::EditText as i32,
                    sender_message_id: Some("alice-text".into()),
                    text: Some("rewritten".into()),
                    timestamp: chrono::Utc::now().timestamp_millis(),
                    ..Default::default()
                }),
                ..Default::default()
            },
        )
        .await?;

        let messages: Vec<(String, String)> = sqlx::query_as(
            "SELECT message_id, content FROM messages WHERE sender_id = 7 AND type = 'text' ORDER \
             BY message_id",
        )
        .fetch_all(&database.pool)
        .await?;
        assert_eq!(
            messages,
            vec![
                ("alice-text".to_owned(), "before".to_owned()),
                ("group-after-block".to_owned(), "after".to_owned()),
            ]
        );

        Ok(())
    }

    /// A block promises the contact learns nothing more about us, so asking
    /// for our profile gets no answer, and a newer profile of theirs is not
    /// asked for either.
    #[tokio::test]
    async fn a_blocked_contact_gets_no_profile_back() -> Result<()> {
        let (_directory, ctx) = chats().await?;
        let database = ctx.app_db.read().await.clone();
        sqlx::query("UPDATE contacts SET blocked = 1 WHERE user_id = 7")
            .execute(&database.pool)
            .await?;

        from(
            &ctx,
            7,
            proto::EncryptedContent {
                contact_update: Some(proto::encrypted_content::ContactUpdate {
                    r#type: proto::encrypted_content::contact_update::Type::Request as i32,
                    custom_avatar_requested: Some(true),
                    ..Default::default()
                }),
                ..Default::default()
            },
        )
        .await?;
        from(
            &ctx,
            7,
            proto::EncryptedContent {
                sender_profile_counter: Some(5),
                sender_custom_avatar_counter: Some(5),
                custom_avatar_protocol_version: Some(
                    crate::services::avatars::CUSTOM_AVATAR_PROTOCOL_VERSION,
                ),
                ..Default::default()
            },
        )
        .await?;

        let queued: i64 = sqlx::query_scalar(
            "SELECT COUNT(*) FROM receipts WHERE contact_id = 7 AND receipt_id != \
             'my-text-receipt'",
        )
        .fetch_one(&database.pool)
        .await?;
        assert_eq!(queued, 0);

        // The same request from a contact who is not blocked is answered.
        sqlx::query("UPDATE contacts SET blocked = 0 WHERE user_id = 7")
            .execute(&database.pool)
            .await?;
        from(
            &ctx,
            7,
            proto::EncryptedContent {
                contact_update: Some(proto::encrypted_content::ContactUpdate {
                    r#type: proto::encrypted_content::contact_update::Type::Request as i32,
                    ..Default::default()
                }),
                ..Default::default()
            },
        )
        .await?;
        let queued: i64 = sqlx::query_scalar(
            "SELECT COUNT(*) FROM receipts WHERE contact_id = 7 AND receipt_id != \
             'my-text-receipt'",
        )
        .fetch_one(&database.pool)
        .await?;
        assert_eq!(queued, 1);

        Ok(())
    }

    /// History rows are shown as written, under their sender's name, so only
    /// actions the sender could have taken are recorded.
    #[tokio::test]
    async fn group_history_only_takes_actions_their_sender_could_have_made() -> Result<()> {
        let (_directory, ctx) = chats().await?;
        let database = ctx.app_db.read().await.clone();
        let direct = Group::direct_chat_id(42, 7);
        sqlx::query(
            "UPDATE group_members SET member_state = 'admin' WHERE group_id = 'g' AND contact_id \
             = 9",
        )
        .execute(&database.pool)
        .await?;

        let update = |group_id: &str, action: &str, affected: Option<i64>, name: Option<&str>| {
            proto::EncryptedContent {
                group_id: Some(group_id.into()),
                group_update: Some(proto::encrypted_content::GroupUpdate {
                    group_action_type: action.into(),
                    affected_contact_id: affected,
                    new_group_name: name.map(str::to_owned),
                    new_delete_messages_after_milliseconds: Some(60_000),
                    state_version: None,
                }),
                ..Default::default()
            }
        };

        // Nothing a member could not have done: an unknown action, one only
        // ever recorded locally, or a state change without being an admin.
        from(&ctx, 7, update("g", "notAnAction", None, None)).await?;
        from(
            &ctx,
            7,
            update("g", "updatedContactUsername", Some(9), Some("x")),
        )
        .await?;
        from(&ctx, 7, update("g", "promoteToAdmin", Some(7), None)).await?;
        from(
            &ctx,
            7,
            update("g", "updatedGroupName", None, Some("Taken")),
        )
        .await?;
        // In a direct chat, only its timer changes.
        from(&ctx, 7, update(&direct, "removedMember", Some(42), None)).await?;
        from(
            &ctx,
            7,
            update(&direct, "updatedGroupName", None, Some("Taken")),
        )
        .await?;

        from(&ctx, 7, update(&direct, "changeDisplayMaxTime", None, None)).await?;
        from(&ctx, 9, update("g", "updatedGroupName", None, Some("New"))).await?;
        from(&ctx, 7, update("g", "leftGroup", None, None)).await?;

        let history: Vec<(String, i64, String)> =
            sqlx::query_as("SELECT group_id, contact_id, type FROM group_histories ORDER BY rowid")
                .fetch_all(&database.pool)
                .await?;
        assert_eq!(
            history,
            vec![
                (direct.clone(), 7, "changeDisplayMaxTime".to_owned()),
                ("g".to_owned(), 9, "updatedGroupName".to_owned()),
                ("g".to_owned(), 7, "leftGroup".to_owned()),
            ]
        );

        let names: Vec<(String, String)> =
            sqlx::query_as("SELECT group_id, group_name FROM groups ORDER BY group_id")
                .fetch_all(&database.pool)
                .await?;
        assert_eq!(
            names,
            vec![
                (direct, "Alice".to_owned()),
                ("g".to_owned(), "New".to_owned())
            ]
        );

        Ok(())
    }

    async fn signal_engine(
        pool: sqlx::SqlitePool, name: &str,
    ) -> Result<crate::signal::engine::RustSignalEngine> {
        use rand::SeedableRng as _;

        let identity =
            libsignal_protocol::IdentityKeyPair::generate(&mut rand::rngs::StdRng::from_os_rng());

        crate::signal::engine::RustSignalEngine::new_with_pool(
            pool,
            identity.serialize().to_vec(),
            rand::random::<u32>() & 0x3fff,
            name.into(),
        )
    }

    /// The peer from the log: on every wake-up it opens a new session and
    /// resends its queue under the same receipt IDs. Each copy decrypts, so
    /// only the handled mark keeps it from being handled once per resend.
    #[tokio::test]

    async fn a_handled_message_resent_under_a_new_session_is_acknowledged_not_handled_again(
    ) -> Result<()> {
        let directory = tempfile::tempdir()?;

        let ctx = Context::init_for_testing(
            directory.path().join("database"),
            directory.path().join("data"),
        )
        .await?;

        ctx.key_manager.lock().await.user_id = Some(42);

        crate::user_config::UserConfig::save_json(
            &ctx,
            r#"{"userId":42,"username":"me","displayName":"Me"}"#,
        )?;

        let rust_database = ctx.rust_db.read().await.clone();

        *ctx.signal_engine.lock().await =
            Some(signal_engine(rust_database.pool.clone(), "42").await?);

        let peer_path = directory.path().join("peer.db");

        std::fs::File::create(&peer_path)?;

        let peer_database =
            crate::database::signal::Database::new(&peer_path.display().to_string(), None, false)
                .await?;

        peer_database.run_migrations().await?;

        let peer = signal_engine(peer_database.pool.clone(), "7").await?;

        let database = ctx.app_db.read().await.clone();

        sqlx::query("INSERT INTO contacts(user_id, username, accepted) VALUES (7, 'friend', 1)")
            .execute(&database.pool)
            .await?;

        let mut t = database.pool.begin().await?;

        let contact = Contact::get_contact_by_id(&mut t, 7).await?.unwrap();

        Group::create_direct_chat(&ctx, &mut t, contact).await?;

        t.commit().await?;

        // Keep receipt delivery offline while exercising the real inbound path.
        let client = crate::api::ApiRuntime::client(&ctx).await?;

        let _transport = client.ws_client.lock().await;

        let content = proto::EncryptedContent {
            group_id: Some(Group::direct_chat_id(42, 7)),
            text_message: Some(proto::encrypted_content::TextMessage {
                sender_message_id: "resent-text".into(),
                text: "hello".into(),
                timestamp: chrono::Utc::now().timestamp_millis(),
                ..Default::default()
            }),
            ..Default::default()
        };

        // Opens a session from a fresh bundle, the way the peer does after a
        // reset, and encrypts the same content under the same receipt ID.
        let deliver = || async {
            let bundle = ctx
                .signal_engine
                .lock()
                .await
                .as_ref()
                .unwrap()
                .generate_bundle()
                .await?;

            peer.reset_session("42", 1, false).await?;

            peer.process_prekey_bundle("42".into(), 1, bundle).await?;

            let ciphertext = peer
                .encrypt_message("42".into(), 1, content.encode_to_vec())
                .await?;

            handle_decoded_server_message(
                &ctx,
                7,
                proto::Message {
                    receipt_id: "resent-receipt".into(),
                    r#type: Type::CiphertextV2 as i32,
                    encrypted_content: Some(ciphertext),
                    plaintext_content: None,
                },
            )
            .await
        };

        let stored = || async {
            sqlx::query_scalar::<_, i64>(
                "SELECT COUNT(*) FROM messages WHERE message_id = 'resent-text'",
            )
            .fetch_one(&database.pool)
            .await
        };

        deliver().await?;

        assert_eq!(stored().await?, 1);

        // The chat row is gone, as it is once its timer runs out. A copy that
        // was handled again would put it back.
        sqlx::query("DELETE FROM messages WHERE message_id = 'resent-text'")
            .execute(&database.pool)
            .await?;

        deliver().await?;

        assert_eq!(
            stored().await?,
            0,
            "a handled message must not be handled again"
        );

        let acknowledged: bool = sqlx::query_scalar(
            "SELECT EXISTS(SELECT 1 FROM receipts WHERE receipt_id = 'resent-receipt')",
        )
        .fetch_one(&database.pool)
        .await?;

        assert!(acknowledged, "the resend is answered so the peer can stop");

        // A claim without the mark -- left by a failed decryption, or older
        // than the mark -- is still decrypted and handled.
        sqlx::query("UPDATE received_receipts SET handled_at = NULL")
            .execute(&database.pool)
            .await?;

        deliver().await?;

        assert_eq!(stored().await?, 1);

        Ok(())
    }

    #[tokio::test]

    async fn an_acknowledgement_under_a_claimed_id_still_clears_its_receipt() -> anyhow::Result<()>
    {
        let directory = tempfile::tempdir()?;

        let ctx = Context::init_for_testing(
            directory.path().join("database"),
            directory.path().join("data"),
        )
        .await?;

        crate::api::ApiRuntime::close(&ctx).await?;

        let database = ctx.app_db.read().await.clone();

        sqlx::raw_sql(
            "INSERT INTO contacts(user_id, username) VALUES (7, 'alice'), (8, 'bob');
             INSERT INTO receipts(receipt_id, contact_id, message, ack_by_server_at)
             VALUES ('stuck', 7, x'00', 1);",
        )
        .execute(&database.pool)
        .await?;

        // The peer's decryption error for this receipt claimed its ID.
        let mut t = database.pool.begin().await?;

        Receipt::claim_received(&mut t, "stuck").await?;

        t.commit().await?;

        let acknowledgement = proto::Message {
            receipt_id: "stuck".into(),
            r#type: Type::SenderDeliveryReceipt as i32,
            ..Default::default()
        };

        let pending = || async {
            sqlx::query_scalar::<_, i64>("SELECT COUNT(*) FROM receipts WHERE receipt_id = 'stuck'")
                .fetch_one(&database.pool)
                .await
        };

        // Someone else's acknowledgement cannot clear it.
        handle_decoded_server_message(&ctx, 8, acknowledgement.clone()).await?;

        assert_eq!(pending().await?, 1);

        handle_decoded_server_message(&ctx, 7, acknowledgement.clone()).await?;

        assert_eq!(pending().await?, 0);

        // A further copy finds nothing left to clear.
        handle_decoded_server_message(&ctx, 7, acknowledgement).await?;

        assert_eq!(pending().await?, 0);

        Ok(())
    }

    #[tokio::test]

    async fn contact_request_metadata_does_not_hold_the_mailbox_or_app_connection(
    ) -> anyhow::Result<()> {
        let directory = tempfile::tempdir()?;

        let ctx = Context::init_for_testing(
            directory.path().join("database"),
            directory.path().join("data"),
        )
        .await?;

        crate::api::ApiRuntime::close(&ctx).await?;

        let database = ctx.app_db.read().await.clone();

        sqlx::query("INSERT INTO contacts(user_id, username) VALUES (7, 'alice')")
            .execute(&database.pool)
            .await?;

        let content = proto::EncryptedContent {
            contact_request: Some(proto::encrypted_content::ContactRequest {
                r#type: proto::encrypted_content::contact_request::Type::Request as i32,
            }),
            ..Default::default()
        };

        // Resume after decryption, without needing a Signal session or server.
        let mut t = database.pool.begin().await?;

        Receipt::claim_received(&mut t, "contact-request").await?;

        Receipt::store_pending_plaintext(&mut t, "contact-request", 7, &content.encode_to_vec())
            .await?;

        t.commit().await?;

        let client = crate::api::ApiRuntime::client(&ctx).await?;

        let _transport = client.ws_client.lock().await;

        let message = proto::Message {
            receipt_id: "contact-request".into(),
            r#type: Type::CiphertextV2 as i32,
            ..Default::default()
        };

        // The transport is deliberately stalled, but metadata is independent
        // of the mailbox message and must not prevent it from committing.
        tokio::time::timeout(
            std::time::Duration::from_secs(1),
            handle_decoded_server_message(&ctx, 7, message),
        )
        .await??;

        let rows = tokio::time::timeout(
            std::time::Duration::from_secs(1),
            database.raw_select(
                "SELECT username FROM contacts WHERE user_id = 7".into(),
                vec![],
            ),
        )
        .await??;

        assert_eq!(rows.rows[0].values[0].text_value.as_deref(), Some("alice"));

        let mut t = database.pool.begin().await?;

        assert!(Receipt::pending_plaintext(&mut t, "contact-request")
            .await?
            .is_none());

        let pending: i64 = sqlx::query_scalar(
            "SELECT pending FROM contact_metadata_refreshes WHERE contact_id = 7",
        )
        .fetch_one(&mut *t)
        .await?;

        assert_eq!(pending, 1, "only the metadata refresh remains pending");

        t.rollback().await?;

        Ok(())
    }

    #[tokio::test]

    async fn reactions_to_expired_messages_are_acknowledged_without_blocking_valid_reactions(
    ) -> Result<()> {
        let directory = tempfile::tempdir()?;

        let ctx = Context::init_for_testing(
            directory.path().join("database"),
            directory.path().join("data"),
        )
        .await?;

        crate::user_config::UserConfig::save_json(
            &ctx,
            r#"{"userId":42,"username":"me","displayName":"Me"}"#,
        )?;

        ctx.inject_test_user_id(42).await?;

        let database = ctx.app_db.read().await.clone();

        for statement in [
            "INSERT INTO contacts(user_id, username) VALUES (7, 'alice')",
            "INSERT INTO groups(group_id, group_name) VALUES ('chat', 'Chat')",
            "INSERT INTO group_members(group_id, contact_id) VALUES ('chat', 7)",
            "INSERT INTO messages(message_id, group_id, type) VALUES ('expired', 'chat', 'text'), \
             ('present', 'chat', 'text')",
            "DELETE FROM messages WHERE message_id = 'expired'",
        ] {
            sqlx::query(statement).execute(&database.pool).await?;
        }

        let mut messages = Vec::new();

        for (delivery_id, message_id) in [(1, "expired"), (2, "present")] {
            let receipt_id = format!("reaction-{message_id}");

            let content = proto::EncryptedContent {
                group_id: Some("chat".into()),
                reaction: Some(proto::encrypted_content::Reaction {
                    target_message_id: message_id.into(),
                    emoji: "👍".into(),
                    remove: false,
                }),
                ..Default::default()
            };

            // Resume plaintext left by an earlier attempt, as happens when a
            // database error rolls back handling after decryption committed.
            let mut t = database.pool.begin().await?;

            Receipt::claim_received(&mut t, &receipt_id).await?;

            Receipt::store_pending_plaintext(&mut t, &receipt_id, 7, &content.encode_to_vec())
                .await?;

            t.commit().await?;

            messages.push(server_to_client::PendingMessageV2 {
                delivery_id,
                from_user_id: 7,
                body: proto::Message {
                    receipt_id,
                    r#type: Type::CiphertextV2 as i32,
                    ..Default::default()
                }
                .encode_to_vec(),
            });
        }

        let response = acknowledge_pending_messages(
            &ctx,
            server_to_client::PendingMessagesV2 {
                messages,
                pending_count: None,
            },
        )
        .await;

        let Some(Response::Ok(response)) = response.response else {
            panic!("expected a mailbox acknowledgement");
        };

        let Some(ok::Ok::AcknowledgedPendingMessages(ack)) = response.ok else {
            panic!("expected acknowledged delivery IDs");
        };

        assert_eq!(ack.delivery_ids, vec![1, 2]);

        let reactions: Vec<String> = sqlx::query_scalar("SELECT message_id FROM reactions")
            .fetch_all(&database.pool)
            .await?;

        assert_eq!(reactions, vec!["present"]);

        let pending: i64 = sqlx::query_scalar(
            "SELECT COUNT(*) FROM received_receipts WHERE pending_plaintext IS NOT NULL",
        )
        .fetch_one(&database.pool)
        .await?;

        assert_eq!(pending, 0);

        Ok(())
    }

    #[tokio::test]

    async fn incoming_twonly_score_is_stored_and_a_missing_one_keeps_it() -> Result<()> {
        let directory = tempfile::tempdir()?;

        let ctx = Context::init_for_testing(
            directory.path().join("database"),
            directory.path().join("data"),
        )
        .await?;

        let database = ctx.app_db.read().await.clone();

        sqlx::query("INSERT INTO contacts(user_id, username) VALUES (7, 'alice')")
            .execute(&database.pool)
            .await?;

        let mut transaction = database.pool.begin().await?;

        handle_encrypted_inner(
            &ctx,
            &mut transaction,
            7,
            "score-present",
            proto::EncryptedContent {
                sender_twonly_score: Some(23),
                ..Default::default()
            },
        )
        .await?;

        transaction.commit().await?;

        let score: Option<i64> =
            sqlx::query_scalar("SELECT twonly_score FROM contacts WHERE user_id = 7")
                .fetch_one(&database.pool)
                .await?;

        assert_eq!(score, Some(23));

        // A protocol reply queued straight from a handler is not decorated.
        let mut transaction = database.pool.begin().await?;

        handle_encrypted_inner(
            &ctx,
            &mut transaction,
            7,
            "undecorated-reply",
            proto::EncryptedContent {
                message_update: Some(proto::encrypted_content::MessageUpdate {
                    r#type: proto::encrypted_content::message_update::Type::Opened as i32,
                    multiple_target_message_ids: vec!["widget-image".into()],
                    ..Default::default()
                }),
                ..Default::default()
            },
        )
        .await?;

        transaction.commit().await?;

        let score: Option<i64> =
            sqlx::query_scalar("SELECT twonly_score FROM contacts WHERE user_id = 7")
                .fetch_one(&database.pool)
                .await?;

        assert_eq!(score, Some(23), "an undecorated reply keeps the score");

        let mut transaction = database.pool.begin().await?;

        handle_encrypted_inner(
            &ctx,
            &mut transaction,
            7,
            "score-hidden",
            proto::EncryptedContent {
                sender_twonly_score: Some(0),
                ..Default::default()
            },
        )
        .await?;

        transaction.commit().await?;

        let score: Option<i64> =
            sqlx::query_scalar("SELECT twonly_score FROM contacts WHERE user_id = 7")
                .fetch_one(&database.pool)
                .await?;

        assert_eq!(score, Some(0), "a sender that stopped sharing sends zero");

        Ok(())
    }

    #[test]

    fn copies_of_one_receipt_share_a_lock_until_the_last_one_goes() {
        let receipt_id = "in-flight-registry-test";

        let first = InFlightReceipt::claim(receipt_id);

        let second = InFlightReceipt::claim(receipt_id);

        assert!(Arc::ptr_eq(&first.lock, &second.lock));

        // One copy leaving must not unregister a receipt another still holds.
        drop(second);

        let third = InFlightReceipt::claim(receipt_id);

        assert!(Arc::ptr_eq(&third.lock, &first.lock));

        drop(third);

        drop(first);

        assert!(!IN_FLIGHT_RECEIPTS
            .lock()
            .unwrap_or_else(PoisonError::into_inner)
            .contains_key(receipt_id));
    }

    /// An old client resends the same v1 message for every decryption error,
    /// so only the first one in an interval may be answered.
    #[tokio::test]

    async fn a_legacy_peer_is_asked_to_upgrade_once_per_interval() {
        let directory = tempfile::tempdir().unwrap();

        let path = directory.path().join("app.sqlite");

        let database = crate::database::app::AppDatabase::new(path.to_str().unwrap(), None, false)
            .await
            .unwrap();

        database.run_migrations().await.unwrap();

        sqlx::query("INSERT INTO contacts(user_id, username) VALUES (7, 'alice')")
            .execute(&database.pool)
            .await
            .unwrap();

        let mut t = database.pool.begin().await.unwrap();

        assert!(claim_legacy_upgrade_request(&mut t, 7).await.unwrap());

        assert!(!claim_legacy_upgrade_request(&mut t, 7).await.unwrap());

        t.commit().await.unwrap();

        // Once the interval has passed without the peer upgrading, it is asked
        // again, for example because its bundle fetch failed.
        sqlx::query("UPDATE legacy_upgrade_requests SET requested_at = requested_at - ?")
            .bind(LEGACY_UPGRADE_REQUEST_INTERVAL_SECS)
            .execute(&database.pool)
            .await
            .unwrap();

        let mut t = database.pool.begin().await.unwrap();

        assert!(claim_legacy_upgrade_request(&mut t, 7).await.unwrap());

        assert!(!claim_legacy_upgrade_request(&mut t, 7).await.unwrap());

        t.commit().await.unwrap();
    }

    /// A direct chat's ID is built from the two user IDs, so anyone who knew
    /// them could name it. A group public key for it used to add its sender as
    /// a member, and every later message in the chat was sent to them too.
    #[tokio::test]

    async fn a_stranger_naming_a_direct_chat_does_not_receive_its_messages() -> Result<()> {
        let directory = tempfile::tempdir()?;

        let ctx = Context::init_for_testing(
            directory.path().join("database"),
            directory.path().join("data"),
        )
        .await?;

        crate::api::ApiRuntime::close(&ctx).await?;

        crate::user_config::UserConfig::save_json(
            &ctx,
            r#"{"userId":42,"username":"me","displayName":"Me"}"#,
        )?;

        let database = ctx.app_db.read().await.clone();

        let chat = Group::direct_chat_id(42, 7);

        // 99 is a stranger, stored the way `ensure_contact_exists` leaves one.
        sqlx::query(
            "INSERT INTO contacts(user_id, username, accepted, deleted_by_user)
             VALUES (7, 'friend', 1, 0), (99, 'stranger', 0, 1)",
        )
        .execute(&database.pool)
        .await?;

        sqlx::query(
            "INSERT INTO groups(group_id, group_name, is_direct_chat, joined_group)
             VALUES (?, 'friend', 1, 1)",
        )
        .bind(&chat)
        .execute(&database.pool)
        .await?;

        sqlx::query("INSERT INTO group_members(group_id, contact_id) VALUES (?, 7)")
            .bind(&chat)
            .execute(&database.pool)
            .await?;

        let content = proto::EncryptedContent {
            group_id: Some(chat.clone()),
            group_join: Some(proto::encrypted_content::GroupJoin {
                group_public_key: vec![5; 33],
            }),
            ..Default::default()
        };

        let mut t = database.pool.begin().await?;

        Receipt::claim_received(&mut t, "join").await?;

        Receipt::store_pending_plaintext(&mut t, "join", 99, &content.encode_to_vec()).await?;

        t.commit().await?;

        handle_decoded_server_message(
            &ctx,
            99,
            proto::Message {
                receipt_id: "join".into(),
                r#type: Type::CiphertextV2 as i32,
                ..Default::default()
            },
        )
        .await?;

        let members: Vec<i64> =
            sqlx::query_scalar("SELECT contact_id FROM group_members WHERE group_id = ?")
                .bind(&chat)
                .fetch_all(&database.pool)
                .await?;

        assert_eq!(members, vec![7]);

        crate::services::messages::MessageService::new(&ctx)
            .insert_and_send_text(chat.clone(), "for 7 only".into(), None, None, None, None)
            .await?;

        let recipients: Vec<i64> =
            sqlx::query_scalar("SELECT contact_id FROM receipts WHERE message_id IS NOT NULL")
                .fetch_all(&database.pool)
                .await?;

        assert_eq!(recipients, vec![7]);

        Ok(())
    }

    async fn deliver_plaintext(
        ctx: &Arc<Context>, from_user_id: i64, receipt_id: &str, content: proto::EncryptedContent,
    ) -> Result<()> {
        let database = ctx.app_db.read().await.clone();

        let mut t = database.pool.begin().await?;

        Receipt::claim_received(&mut t, receipt_id).await?;

        Receipt::store_pending_plaintext(
            &mut t,
            receipt_id,
            from_user_id,
            &content.encode_to_vec(),
        )
        .await?;

        t.commit().await?;

        handle_decoded_server_message(
            ctx,
            from_user_id,
            proto::Message {
                receipt_id: receipt_id.into(),
                r#type: Type::CiphertextV2 as i32,
                ..Default::default()
            },
        )
        .await
    }

    /// An invitation naming a direct chat would give it a state key chosen by
    /// its sender. One naming a direct chat that does not exist yet would leave
    /// a group under its ID for the real chat to inherit later.
    #[tokio::test]

    async fn an_invitation_never_touches_a_direct_chat_even_one_not_created_yet() -> Result<()> {
        let directory = tempfile::tempdir()?;

        let ctx = Context::init_for_testing(
            directory.path().join("database"),
            directory.path().join("data"),
        )
        .await?;

        crate::api::ApiRuntime::close(&ctx).await?;

        crate::user_config::UserConfig::save_json(
            &ctx,
            r#"{"userId":42,"username":"me","displayName":"Me"}"#,
        )?;

        ctx.inject_test_user_id(42).await?;

        let database = ctx.app_db.read().await.clone();

        let existing = Group::direct_chat_id(42, 7);

        let future = Group::direct_chat_id(42, 8);

        sqlx::query(
            "INSERT INTO contacts(user_id, username, accepted, deleted_by_user)
             VALUES (7, 'friend', 1, 0), (99, 'stranger', 0, 1)",
        )
        .execute(&database.pool)
        .await?;

        sqlx::query(
            "INSERT INTO groups(group_id, group_name, is_direct_chat, joined_group)
             VALUES (?, 'friend', 1, 1)",
        )
        .bind(&existing)
        .execute(&database.pool)
        .await?;

        sqlx::query("INSERT INTO group_members(group_id, contact_id) VALUES (?, 7)")
            .bind(&existing)
            .execute(&database.pool)
            .await?;

        for (receipt_id, group_id) in [("existing", &existing), ("future", &future)] {
            deliver_plaintext(
                &ctx,
                99,
                receipt_id,
                proto::EncryptedContent {
                    group_id: Some(group_id.clone()),
                    group_create: Some(proto::encrypted_content::GroupCreate {
                        state_key: vec![0xEE; 32],
                        group_public_key: vec![5; 33],
                        group_name: Some("Group".into()),
                        is_repair: None,
                    }),
                    ..Default::default()
                },
            )
            .await?;
        }

        let groups: Vec<(String, Option<Vec<u8>>)> =
            sqlx::query_as("SELECT group_id, state_encryption_key FROM groups")
                .fetch_all(&database.pool)
                .await?;

        assert_eq!(groups, vec![(existing.clone(), None)]);

        let members: Vec<i64> = sqlx::query_scalar("SELECT contact_id FROM group_members")
            .fetch_all(&database.pool)
            .await?;

        assert_eq!(members, vec![7]);

        Ok(())
    }

    #[tokio::test]

    async fn a_direct_chat_message_goes_only_to_the_person_the_chat_is_with() -> Result<()> {
        let directory = tempfile::tempdir()?;

        let ctx = Context::init_for_testing(
            directory.path().join("database"),
            directory.path().join("data"),
        )
        .await?;

        crate::api::ApiRuntime::close(&ctx).await?;

        crate::user_config::UserConfig::save_json(
            &ctx,
            r#"{"userId":42,"username":"me","displayName":"Me"}"#,
        )?;

        let database = ctx.app_db.read().await.clone();

        let chat = Group::direct_chat_id(42, 7);

        sqlx::query(
            "INSERT INTO contacts(user_id, username, accepted) VALUES (7, 'friend', 1), (99, \
             'stranger', 0)",
        )
        .execute(&database.pool)
        .await?;

        sqlx::query(
            "INSERT INTO groups(group_id, group_name, is_direct_chat, joined_group)
             VALUES (?, 'friend', 1, 1)",
        )
        .bind(&chat)
        .execute(&database.pool)
        .await?;

        sqlx::query("INSERT INTO group_members(group_id, contact_id) VALUES (?, 7), (?, 99)")
            .bind(&chat)
            .bind(&chat)
            .execute(&database.pool)
            .await?;

        let service = crate::services::messages::MessageService::new(&ctx);

        service
            .insert_and_send_text(chat.clone(), "for 7 only".into(), None, None, None, None)
            .await?;

        // The pool-based fan-out, which reactions and app updates go through.
        service
            .send_to_group(
                chat.clone(),
                proto::EncryptedContent {
                    reaction: Some(proto::encrypted_content::Reaction {
                        target_message_id: "any".into(),
                        emoji: "👍".into(),
                        remove: false,
                    }),
                    ..Default::default()
                }
                .encode_to_vec(),
                None,
                false,
            )
            .await?;

        let recipients: Vec<i64> = sqlx::query_scalar("SELECT DISTINCT contact_id FROM receipts")
            .fetch_all(&database.pool)
            .await?;

        assert_eq!(recipients, vec![7]);

        Ok(())
    }
}
