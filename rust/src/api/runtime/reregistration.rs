/*
 * Copyright (c) 2026, Tobias Müller git@tsmr.eu
 *
 */

//! An installation the server no longer lets log in has to be registered
//! again. Two answers to the login say so:
//!
//! - `LoginTokenNotRegistered`: the account exists but never stored a login
//!   token. Only the old challenge login could add one, and the server dropped
//!   it with app 0.8.1 as the minimum version.
//! - `UserIdNotFound`: the account does not exist (anymore).
//!
//! Like an outdated app, the decision only lives in this process: from then
//! on it does not talk to the server anymore, neither over the WebSocket nor
//! over HTTP. The local data stays readable so the user can still save their
//! media, and the UI offers a fresh registration.
//!
//! Nothing is stored on purpose. Both answers would also come back for every
//! user if a server was deployed with a wrong or empty database. Registering
//! again deletes the local data, so after such a deploy is fixed, restarting
//! the app has to be enough: the next process asks the server again.

use std::sync::atomic::{AtomicBool, Ordering};

use crate::api::proto::error::ErrorCode;
use crate::bridge::api::ApiEventKind;
use crate::error::{Result, TwonlyError};

/// Set once the server refused this account's login, for the rest of the
/// process.
static REREGISTRATION_REQUIRED: AtomicBool = AtomicBool::new(false);

/// Whether this process was told the account has to be registered again.
pub(crate) fn is_required() -> bool {
    REREGISTRATION_REQUIRED.load(Ordering::Acquire)
}

/// Refuses an authenticated HTTP request once the account is lost, the same
/// way the WebSocket stops connecting.
pub(crate) fn ensure_login_accepted() -> Result<()> {
    if is_required() {
        return Err(TwonlyError::ReregistrationRequired);
    }

    Ok(())
}

/// The event a rejected login leads to, if the rejection means the account
/// cannot be used anymore. `None` for every other answer.
pub(crate) fn login_rejection_kind(code: i32) -> Option<ApiEventKind> {
    let lost = code == ErrorCode::LoginTokenNotRegistered as i32
        || code == ErrorCode::UserIdNotFound as i32;

    lost.then_some(ApiEventKind::ReregistrationRequired)
}

/// Stops every further request of this process.
pub(crate) fn mark_required() {
    if !REREGISTRATION_REQUIRED.swap(true, Ordering::AcqRel) {
        tracing::error!("the server no longer accepts this account: it has to be registered again");
    }
}

#[cfg(test)]
mod tests {
    use super::login_rejection_kind;
    use crate::api::proto::error::ErrorCode;
    use crate::bridge::api::ApiEventKind;

    #[test]
    fn only_a_lost_account_asks_for_a_new_registration() {
        for code in [
            ErrorCode::LoginTokenNotRegistered,
            ErrorCode::UserIdNotFound,
        ] {
            assert_eq!(
                login_rejection_kind(code as i32),
                Some(ApiEventKind::ReregistrationRequired)
            );
        }

        for code in [
            ErrorCode::AuthTokenNotValid,
            ErrorCode::AppVersionOutdated,
            ErrorCode::NewDeviceRegistered,
        ] {
            assert_eq!(login_rejection_kind(code as i32), None);
        }
    }
}
