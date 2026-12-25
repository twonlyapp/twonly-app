/*
 * Copyright (c) 2026, Tobias Müller git@tsmr.eu
 *
 */

//! Handing a finished media file to the user's photo library.
//!
//! Rust decides whether an export happens and writes the metadata into the file
//! first; the platform only performs the insert, because MediaStore and Photos
//! have no Rust equivalent.

use crate::error::{Result, TwonlyError};
use crate::native::location::LocationFix;
use std::path::Path;

/// Whether this process can hand files to the photo library at all. On iOS the
/// export lives in the main app target: the notification service extension
/// runs the same Rust code but cannot reach Photos, so it has to leave the
/// export to the app.
#[cfg(target_os = "ios")]
pub(crate) fn available() -> bool {
    !unsafe { libc::dlsym(libc::RTLD_DEFAULT, c"twonly_save_to_gallery".as_ptr()) }.is_null()
}

#[cfg(target_os = "android")]
pub(crate) fn available() -> bool {
    true
}

#[cfg(not(any(target_os = "android", target_os = "ios")))]
pub(crate) fn available() -> bool {
    false
}

#[cfg(target_os = "ios")]
pub(crate) fn save(
    path: &Path, is_video: bool, _name: &str, created_at_millis: i64, location: Option<LocationFix>,
) -> Result<()> {
    use std::ffi::CString;
    use std::os::raw::c_char;

    type SaveToGallery =
        unsafe extern "C" fn(*const c_char, bool, i64, bool, f64, f64, f64) -> bool;

    let path = CString::new(path.as_os_str().as_encoded_bytes())
        .map_err(|_| TwonlyError::Generic("gallery path contains a NUL byte".into()))?;

    let symbol = c"twonly_save_to_gallery";

    let callback = unsafe { libc::dlsym(libc::RTLD_DEFAULT, symbol.as_ptr()) };

    if callback.is_null() {
        return Err(TwonlyError::Generic(
            "iOS gallery export is unavailable".into(),
        ));
    }

    // SAFETY: the Swift @_cdecl declaration has this exact stable C ABI signature.
    let callback: SaveToGallery = unsafe { std::mem::transmute(callback) };

    // SAFETY: Swift copies the string before this call returns.
    let fix = location.unwrap_or(LocationFix {
        latitude: 0.0,
        longitude: 0.0,
        accuracy: -1.0,
    });

    if unsafe {
        callback(
            path.as_ptr(),
            is_video,
            created_at_millis,
            location.is_some(),
            fix.latitude,
            fix.longitude,
            fix.accuracy,
        )
    } {
        Ok(())
    } else {
        Err(TwonlyError::Generic(
            "iOS could not save to the photo library".into(),
        ))
    }
}

#[cfg(target_os = "android")]
pub(crate) fn save(
    path: &Path, is_video: bool, name: &str, created_at_millis: i64, location: Option<LocationFix>,
) -> Result<()> {
    use crate::native::transfer::android::{gallery_class, with_env};
    use jni::objects::{JObject, JValue};

    let class = gallery_class()?;

    with_env(|env| {
        let mut string = |value: &str| {
            jni::objects::JString::from_str(env, value)
                .map_err(|error| TwonlyError::Generic(error.to_string()))
        };

        let path = JObject::from(string(&path.to_string_lossy())?);

        let name = JObject::from(string(name)?);

        let fix = location.unwrap_or(LocationFix {
            latitude: 0.0,
            longitude: 0.0,
            accuracy: -1.0,
        });

        let call = env
            .call_static_method(
                class,
                jni::jni_str!("save"),
                jni::jni_sig!("(Ljava/lang/String;ZLjava/lang/String;JZDDD)Z"),
                &[
                    JValue::Object(&path),
                    JValue::Bool(is_video),
                    JValue::Object(&name),
                    JValue::Long(created_at_millis),
                    JValue::Bool(location.is_some()),
                    JValue::Double(fix.latitude),
                    JValue::Double(fix.longitude),
                    JValue::Double(fix.accuracy),
                ],
            )
            .and_then(|value| value.z());

        if env.exception_check() {
            env.exception_describe();

            env.exception_clear();
        }

        if call.map_err(|error| TwonlyError::Generic(error.to_string()))? {
            Ok(())
        } else {
            Err(TwonlyError::Generic(
                "Android could not save to the photo library".into(),
            ))
        }
    })
}

#[cfg(not(any(target_os = "android", target_os = "ios")))]
pub(crate) fn save(
    _path: &Path, _is_video: bool, _name: &str, _created_at_millis: i64,
    _location: Option<LocationFix>,
) -> Result<()> {
    Err(TwonlyError::Generic(
        "platform gallery export is only available on Android and iOS".into(),
    ))
}
