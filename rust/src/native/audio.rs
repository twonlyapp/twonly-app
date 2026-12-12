/*
 * Copyright (c) 2026, Tobias Müller git@tsmr.eu
 *
 */

//! Waveforms of voice messages.
//!
//! Decoding AAC needs the platform's decoder: it reports the loudness of the
//! recording in short, evenly spaced windows. Turning those levels into the
//! bars a chat bubble draws happens here, the same way on both platforms.

use crate::error::{Result, TwonlyError};
use std::path::Path;

/// How many bars a stored waveform has. The chat bubble resamples them to the
/// width it has room for.
pub(crate) const WAVEFORM_POINTS: usize = 100;

/// Decodes `input` and returns its waveform: [`WAVEFORM_POINTS`] bars from 0
/// (silence) to 255 (the loudest part of the message). `scratch` is where the
/// platform leaves the raw levels; it is removed again before this returns.
pub(crate) fn extract_waveform(input: &Path, scratch: &Path) -> Result<Vec<u8>> {
    let extracted = extract_levels(input, scratch);

    let bytes = extracted.and_then(|()| Ok(std::fs::read(scratch)?));

    let _ = std::fs::remove_file(scratch);

    let levels = parse_levels(&bytes?);

    if levels.is_empty() {
        return Err(TwonlyError::Generic(
            "the voice message contains no audio".into(),
        ));
    }

    Ok(waveform_from_levels(&levels, WAVEFORM_POINTS))
}

/// The platform writes the levels as little-endian `f32`s.
fn parse_levels(bytes: &[u8]) -> Vec<f32> {
    bytes
        .chunks_exact(4)
        .map(|chunk| f32::from_le_bytes([chunk[0], chunk[1], chunk[2], chunk[3]]))
        .filter(|level| level.is_finite())
        .map(|level| level.max(0.0))
        .collect()
}

/// Groups `levels` into `points` bars, keeping the loudest window of each, and
/// scales them so the loudest bar is 255. A message shorter than `points`
/// windows repeats windows rather than leaving gaps.
fn waveform_from_levels(levels: &[f32], points: usize) -> Vec<u8> {
    if levels.is_empty() || points == 0 {
        return vec![0; points];
    }

    let bars: Vec<f32> = (0..points)
        .map(|bar| {
            let start = (bar * levels.len() / points).min(levels.len() - 1);

            let end = ((bar + 1) * levels.len() / points).clamp(start + 1, levels.len());

            levels[start..end].iter().copied().fold(0.0, f32::max)
        })
        .collect();

    let loudest = bars.iter().copied().fold(0.0, f32::max);

    if loudest <= 0.0 {
        return vec![0; points];
    }

    bars.iter()
        .map(|bar| ((bar / loudest) * 255.0).round().clamp(0.0, 255.0) as u8)
        .collect()
}

#[cfg(target_os = "ios")]
fn extract_levels(input: &Path, output: &Path) -> Result<()> {
    use std::ffi::CString;
    use std::os::raw::c_char;

    type ExtractLevels = unsafe extern "C" fn(*const c_char, *const c_char) -> bool;

    let to_c = |path: &Path| {
        CString::new(path.as_os_str().as_encoded_bytes())
            .map_err(|_| TwonlyError::Generic("audio path contains a NUL byte".into()))
    };

    let input = to_c(input)?;

    let output = to_c(output)?;

    let symbol = c"twonly_extract_audio_levels";

    // Only the app links the Swift side; the notification service extension
    // does not, so the waveform is extracted once the app shows the message.
    let callback = unsafe { libc::dlsym(libc::RTLD_DEFAULT, symbol.as_ptr()) };

    if callback.is_null() {
        return Err(TwonlyError::Generic(
            "iOS audio level extraction is unavailable".into(),
        ));
    }

    // SAFETY: the Swift @_cdecl declaration has this exact stable C ABI signature.
    let callback: ExtractLevels = unsafe { std::mem::transmute(callback) };

    // SAFETY: Swift copies both strings before this call returns.
    if unsafe { callback(input.as_ptr(), output.as_ptr()) } {
        Ok(())
    } else {
        Err(TwonlyError::Generic(
            "iOS could not decode the voice message".into(),
        ))
    }
}

#[cfg(target_os = "android")]
fn extract_levels(input: &Path, output: &Path) -> Result<()> {
    use crate::native::transfer::android::{audio_codec_class, with_env};
    use jni::objects::{JObject, JValue};

    let class = audio_codec_class()?;

    with_env(|env| {
        let mut string = |value: &str| {
            jni::objects::JString::from_str(env, value)
                .map_err(|error| TwonlyError::Generic(error.to_string()))
        };

        let input = JObject::from(string(&input.to_string_lossy())?);

        let output = JObject::from(string(&output.to_string_lossy())?);

        let call = env
            .call_static_method(
                class,
                jni::jni_str!("extractLevels"),
                jni::jni_sig!("(Ljava/lang/String;Ljava/lang/String;)Z"),
                &[JValue::Object(&input), JValue::Object(&output)],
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
                "Android could not decode the voice message".into(),
            ))
        }
    })
}

#[cfg(not(any(target_os = "android", target_os = "ios")))]
fn extract_levels(_input: &Path, _output: &Path) -> Result<()> {
    Err(TwonlyError::Generic(
        "audio level extraction is only available on Android and iOS".into(),
    ))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn loudest_bar_is_full_scale() {
        let levels: Vec<f32> = (0..1000).map(|i| i as f32 / 1000.0).collect();

        let waveform = waveform_from_levels(&levels, WAVEFORM_POINTS);

        assert_eq!(waveform.len(), WAVEFORM_POINTS);
        assert_eq!(waveform.last(), Some(&255));
        assert!(waveform.windows(2).all(|pair| pair[0] <= pair[1]));
    }

    #[test]
    fn a_short_message_still_fills_every_bar() {
        let waveform = waveform_from_levels(&[0.1, 0.4, 0.2], WAVEFORM_POINTS);

        assert_eq!(waveform.len(), WAVEFORM_POINTS);
        assert!(waveform.iter().all(|bar| *bar > 0));
        assert!(waveform.contains(&255));
    }

    #[test]
    fn a_bar_keeps_its_loudest_window() {
        let mut levels = vec![0.1; 200];
        levels[3] = 0.8;

        let waveform = waveform_from_levels(&levels, 100);

        assert_eq!(waveform[1], 255);
        assert_eq!(waveform[0], 32);
    }

    #[test]
    fn silence_stays_flat() {
        assert_eq!(waveform_from_levels(&[0.0; 50], 10), vec![0; 10]);
    }

    #[test]
    fn broken_levels_are_dropped() {
        let bytes: Vec<u8> = [0.5f32, f32::NAN, -1.0, f32::INFINITY]
            .iter()
            .flat_map(|level| level.to_le_bytes())
            .chain([1, 2])
            .collect();

        assert_eq!(parse_levels(&bytes), vec![0.5, 0.0]);
    }
}
