/*
 * Copyright (c) 2026, Tobias Müller git@tsmr.eu
 *
 */

//! Video composition and transcoding, in one hardware pass per platform.
//!
//! iOS uses AVFoundation (VideoToolbox underneath) and Android uses Media3
//! `Transformer` (MediaCodec plus an OpenGL overlay stage). Neither involves
//! ffmpeg or the Flutter engine, so a send can finish while the app is in the
//! background or was relaunched without its UI.

use crate::error::{Result, TwonlyError};
use std::collections::HashMap;
use std::path::{Path, PathBuf};
use std::sync::{LazyLock, Mutex};

/// One render request. The overlay is a pre-rasterised PNG the size of the
/// video frame; the editor draws it once when the user hits send. Owned so the
/// whole request can move onto the blocking pool.
// Only the mobile implementations read these; the desktop stub cannot render.
#[cfg_attr(not(any(target_os = "android", target_os = "ios")), allow(dead_code))]
#[derive(Clone)]
pub(crate) struct RenderRequest {
    pub media_id: String,
    pub input: PathBuf,
    pub overlay: Option<PathBuf>,
    pub output: PathBuf,
    pub remove_audio: bool,
    /// Where the editor's cutter placed the two ends, in milliseconds into the
    /// recording. `None` keeps that end. Both platforms take the cut as part of
    /// the same pass that composites and encodes, so trimming costs nothing on
    /// top of a render that was going to happen anyway.
    pub trim_start_ms: Option<i64>,
    pub trim_end_ms: Option<i64>,
}

/// Publish a complete container, never the file a codec is still writing.
/// A unique staging name also isolates a cancelled blocking render from its
/// successor. Its database operation must still be active at publication.
pub(crate) fn publish_output(
    output: &Path, producer: impl FnOnce(&Path) -> Result<()>,
) -> Result<()> {
    let parent = output
        .parent()
        .ok_or_else(|| TwonlyError::Generic("video output has no parent".into()))?;
    std::fs::create_dir_all(parent)?;
    let stem = output.file_stem().unwrap_or_default().to_string_lossy();
    let staging = parent.join(format!("{stem}.rendering-{}.mp4", uuid::Uuid::new_v4()));
    struct Cleanup(PathBuf);
    impl Drop for Cleanup {
        fn drop(&mut self) {
            let _ = std::fs::remove_file(&self.0);
        }
    }
    let _cleanup = Cleanup(staging.clone());
    producer(&staging)?;
    if let Some(operation) = crate::database::lifecycle::Operation::current() {
        operation.check()?;
    }
    validate_file(&staging)?;
    if let Some(operation) = crate::database::lifecycle::Operation::current() {
        operation.check()?;
    }
    std::fs::rename(staging, output)?;
    Ok(())
}

pub(crate) fn render(request: &RenderRequest) -> Result<()> {
    publish_output(&request.output, |output| {
        let staged = RenderRequest {
            output: output.to_owned(),
            ..request.clone()
        };
        render_platform(&staged)
    })
}

/// MP4/MOV writers may create the path before writing any frames or the final
/// movie metadata. Existence and a nonzero file size are not proof of a
/// finished render. Walk top-level boxes without loading the video into RAM.
pub(crate) fn validate_file(path: &Path) -> Result<()> {
    use std::io::{Read, Seek, SeekFrom};
    let invalid = || TwonlyError::Generic("video container is empty or incomplete".into());
    let mut file = std::fs::File::open(path)?;
    let length = file.metadata()?.len();
    let mut offset = 0_u64;
    let mut movie = false;
    let mut frames = false;
    while offset < length {
        if length - offset < 8 {
            return Err(invalid());
        }
        file.seek(SeekFrom::Start(offset))?;
        let mut header = [0_u8; 8];
        file.read_exact(&mut header)?;
        let size = u32::from_be_bytes(header[..4].try_into().unwrap());
        let (size, header_size) = match size {
            0 => (length - offset, 8),
            1 => {
                if length - offset < 16 {
                    return Err(invalid());
                }
                let mut extended = [0_u8; 8];
                file.read_exact(&mut extended)?;
                (u64::from_be_bytes(extended), 16)
            }
            size => (u64::from(size), 8),
        };
        if size < header_size || size > length - offset {
            return Err(invalid());
        }
        if &header[4..] == b"moov" && size > header_size {
            movie = true;
        }
        if &header[4..] == b"mdat" && size > header_size {
            frames = true;
        }
        offset += size;
    }
    if !movie || !frames {
        return Err(invalid());
    }
    Ok(())
}

#[cfg(test)]
pub(crate) fn test_video_bytes() -> Vec<u8> {
    // Container-only fixture; this does not exercise hardware decoding.
    let mut bytes = Vec::new();
    for (kind, payload) in [
        (b"ftyp", b"isom".as_slice()),
        (b"mdat", b"frame".as_slice()),
        (b"moov", b"metadata".as_slice()),
    ] {
        bytes.extend_from_slice(&((payload.len() + 8) as u32).to_be_bytes());
        bytes.extend_from_slice(kind);
        bytes.extend_from_slice(payload);
    }
    bytes
}

/// The bounds as the platform entry points take them: milliseconds, with a
/// negative value standing for "not cut on this end". Keeping the C and JNI
/// signatures to plain integers avoids an optional across either boundary.
#[cfg_attr(not(any(target_os = "android", target_os = "ios")), allow(dead_code))]
impl RenderRequest {
    fn trim_start_or_negative(&self) -> i64 {
        self.trim_start_ms.unwrap_or(-1)
    }

    fn trim_end_or_negative(&self) -> i64 {
        self.trim_end_ms.unwrap_or(-1)
    }
}

/// The platform reports progress from its own thread — Android's main looper,
/// a GCD timer on iOS — which is not inside the async runtime. Keep the runtime
/// for each active render only. A process-wide `OnceLock<Handle>` used to
/// retain the first WorkManager runtime forever, even after that runtime was
/// destroyed.
#[cfg_attr(not(any(target_os = "android", target_os = "ios")), allow(dead_code))]
static PROGRESS_RUNTIMES: LazyLock<Mutex<HashMap<String, ProgressOwner>>> =
    LazyLock::new(|| Mutex::new(HashMap::new()));

#[derive(Clone)]

struct ProgressOwner {
    media_id: String,
    runtime: tokio::runtime::Handle,
    operation: Option<crate::database::lifecycle::Operation>,
}

#[cfg_attr(not(any(target_os = "android", target_os = "ios")), allow(dead_code))]
struct ProgressRuntimeGuard {
    id: String,
}

#[cfg_attr(not(any(target_os = "android", target_os = "ios")), allow(dead_code))]
impl Drop for ProgressRuntimeGuard {
    fn drop(&mut self) {
        if let Ok(mut runtimes) = PROGRESS_RUNTIMES.lock() {
            runtimes.remove(&self.id);
        }
    }
}

#[cfg_attr(not(any(target_os = "android", target_os = "ios")), allow(dead_code))]
fn remember_runtime(media_id: &str) -> Option<ProgressRuntimeGuard> {
    let handle = tokio::runtime::Handle::try_current().ok()?;

    let id = uuid::Uuid::new_v4().to_string();

    PROGRESS_RUNTIMES.lock().ok()?.insert(
        id.clone(),
        ProgressOwner {
            media_id: media_id.to_owned(),
            runtime: handle,
            operation: crate::database::lifecycle::Operation::inherited(),
        },
    );

    Some(ProgressRuntimeGuard { id })
}

fn is_cancelled(id: &str) -> bool {
    PROGRESS_RUNTIMES
        .lock()
        .ok()
        .and_then(|jobs| jobs.get(id).cloned())
        .is_none_or(|owner| {
            owner
                .operation
                .as_ref()
                .is_some_and(|operation| operation.cancelled())
        })
}

/// Pollable from codec threads without Flutter or the originating runtime.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn twonly_video_is_cancelled(id: *const std::ffi::c_char) -> bool {
    std::panic::catch_unwind(|| {
        if id.is_null() {
            return true;
        }

        unsafe { std::ffi::CStr::from_ptr(id) }
            .to_str()
            .map_or(true, is_cancelled)
    })
    .unwrap_or(true)
}

/// Reports transcoding progress back into the media row so the send state in
/// chat can show it. Called by the platform while a render is running.
#[cfg_attr(not(any(target_os = "android", target_os = "ios")), allow(dead_code))]
fn report_progress(media_id: &str, percent: i64) {
    let Ok(ctx) = crate::context::Context::get_static() else {
        return;
    };

    let Some(owner) = PROGRESS_RUNTIMES
        .lock()
        .ok()
        .and_then(|runtimes| runtimes.get(media_id).cloned())
    else {
        return;
    };

    let ctx = ctx.clone();

    if owner
        .operation
        .as_ref()
        .is_some_and(|operation| operation.cancelled())
    {
        return;
    }

    let media_id = owner.media_id.clone();

    let work = async move {
        let database = ctx.app_db.read().await.clone();

        if let Err(error) = sqlx::query!(
            r#"
                UPDATE media_files
                SET pre_progressing_process = ?
                WHERE media_id = ?
                "#,
            percent.clamp(0, 100),
            media_id,
        )
        .execute(&database.pool)
        .await
        {
            tracing::warn!(media_id, %error, "could not store video render progress");
        }
    };

    if let Some(operation) = owner.operation {
        operation.scope_sync(|| crate::database::lifecycle::spawn_on(&owner.runtime, work));
    } else {
        crate::database::lifecycle::spawn_on(&owner.runtime, work);
    }
}

#[cfg(target_os = "ios")]
fn render_platform(request: &RenderRequest) -> Result<()> {
    let progress_runtime = remember_runtime(&request.media_id)
        .ok_or_else(|| TwonlyError::Generic("Video rendering requires an owned runtime".into()))?;

    use std::ffi::{CStr, CString};
    use std::os::raw::{c_char, c_int};

    type ProgressCallback = unsafe extern "C" fn(*const c_char, c_int);

    type RenderVideo = unsafe extern "C" fn(
        *const c_char,
        *const c_char,
        *const c_char,
        bool,
        i64,
        i64,
        *const c_char,
        ProgressCallback,
    ) -> bool;

    unsafe extern "C" fn progress(media_id: *const c_char, percent: c_int) {
        // Unwinding back into Swift would abort the process, so a panic here
        // can only cost this one progress update.
        let _ = std::panic::catch_unwind(|| {
            if media_id.is_null() {
                return;
            }

            // SAFETY: Swift passes the same NUL-terminated string it was handed.
            let media_id = unsafe { CStr::from_ptr(media_id) };

            if let Ok(media_id) = media_id.to_str() {
                report_progress(media_id, i64::from(percent));
            }
        });
    }

    let to_c = |path: &PathBuf| {
        CString::new(path.as_os_str().as_encoded_bytes())
            .map_err(|_| TwonlyError::Generic("video path contains a NUL byte".into()))
    };

    let input = to_c(&request.input)?;

    let output = to_c(&request.output)?;

    let overlay = request.overlay.as_ref().map(to_c).transpose()?;

    let media_id = CString::new(progress_runtime.id.as_str())
        .map_err(|_| TwonlyError::Generic("media id contains a NUL byte".into()))?;

    let symbol = c"twonly_render_video";

    // The implementation lives in the app executable, so it is resolved at
    // runtime instead of being required when the cdylib is linked.
    let callback = unsafe { libc::dlsym(libc::RTLD_DEFAULT, symbol.as_ptr()) };

    if callback.is_null() {
        return Err(TwonlyError::Generic(
            "iOS video rendering is unavailable".into(),
        ));
    }

    // SAFETY: the Swift @_cdecl declaration has this exact stable C ABI signature.
    let callback: RenderVideo = unsafe { std::mem::transmute(callback) };

    // SAFETY: Swift copies every string before returning, and the progress
    // function pointer is only called for the duration of this call.
    let rendered = unsafe {
        callback(
            input.as_ptr(),
            overlay
                .as_ref()
                .map_or(std::ptr::null(), |path| path.as_ptr()),
            output.as_ptr(),
            request.remove_audio,
            request.trim_start_or_negative(),
            request.trim_end_or_negative(),
            media_id.as_ptr(),
            progress,
        )
    };

    if rendered {
        Ok(())
    } else {
        Err(TwonlyError::Generic(
            "iOS could not render the video".into(),
        ))
    }
}

#[cfg(target_os = "android")]
fn render_platform(request: &RenderRequest) -> Result<()> {
    let progress_runtime = remember_runtime(&request.media_id)
        .ok_or_else(|| TwonlyError::Generic("Video rendering requires an owned runtime".into()))?;

    use crate::native::transfer::android::{video_codec_class, with_env};
    use jni::objects::{JObject, JValue};

    let class = video_codec_class()?;

    with_env(|env| {
        let mut string = |value: &str| {
            jni::objects::JString::from_str(env, value)
                .map_err(|error| TwonlyError::Generic(error.to_string()))
        };

        let input = JObject::from(string(&request.input.to_string_lossy())?);

        let output = JObject::from(string(&request.output.to_string_lossy())?);

        let media_id = JObject::from(string(&progress_runtime.id)?);

        let overlay = match request.overlay.as_ref() {
            Some(path) => JObject::from(string(&path.to_string_lossy())?),
            None => JObject::null(),
        };

        let call = env
            .call_static_method(
                class,
                jni::jni_str!("render"),
                jni::jni_sig!(
                    "(Ljava/lang/String;Ljava/lang/String;Ljava/lang/String;ZJJLjava/lang/String;\
                     )Z"
                ),
                &[
                    JValue::Object(&input),
                    JValue::Object(&overlay),
                    JValue::Object(&output),
                    JValue::Bool(request.remove_audio),
                    JValue::Long(request.trim_start_or_negative()),
                    JValue::Long(request.trim_end_or_negative()),
                    JValue::Object(&media_id),
                ],
            )
            .and_then(|value| value.z());

        // A pending Java exception would abort the process once this thread returns
        // to the VM, so it is cleared and reported as a plain error instead.
        if env.exception_check() {
            env.exception_describe();

            env.exception_clear();
        }

        if call.map_err(|error| TwonlyError::Generic(error.to_string()))? {
            Ok(())
        } else {
            Err(TwonlyError::Generic(
                "Android could not render the video".into(),
            ))
        }
    })
}

/// Progress reported by the Android renderer while `render` is blocked.
#[cfg(target_os = "android")]
#[unsafe(no_mangle)]
pub extern "system" fn Java_eu_twonly_media_NativeVideoCodec_isCancelled(
    mut unowned_env: jni::EnvUnowned, _class: jni::objects::JClass, job_id: jni::objects::JString,
) -> jni::sys::jboolean {
    unowned_env
        .with_env(|env| {
            Ok::<_, jni::errors::Error>({
                std::panic::catch_unwind(std::panic::AssertUnwindSafe(|| {
                    job_id
                        .try_to_string(env)
                        .map_or(true, |id| is_cancelled(&id))
                }))
                .unwrap_or(true)
            })
        })
        .resolve::<jni::errors::LogErrorAndDefault>()
}

#[cfg(target_os = "android")]
#[unsafe(no_mangle)]
pub extern "system" fn Java_eu_twonly_media_NativeVideoCodec_reportProgress(
    mut unowned_env: jni::EnvUnowned, _class: jni::objects::JClass,
    media_id: jni::objects::JString, percent: jni::sys::jint,
) {
    unowned_env
        .with_env(|env| {
            // This runs on Android's main looper. Unwinding back into the VM would
            // abort the process, so a panic can only cost this one progress update.
            let _ = std::panic::catch_unwind(std::panic::AssertUnwindSafe(|| {
                let Ok(media_id) = media_id.try_to_string(env) else {
                    return;
                };

                report_progress(&media_id, i64::from(percent));
            }));
            Ok::<_, jni::errors::Error>(())
        })
        .resolve::<jni::errors::LogErrorAndDefault>()
}

#[cfg(not(any(target_os = "android", target_os = "ios")))]
fn render_platform(_request: &RenderRequest) -> Result<()> {
    Err(TwonlyError::Generic(
        "platform video rendering is only available on Android and iOS".into(),
    ))
}

/// Whether this process can grab video frames. On iOS the decoder lives in the
/// main app target, which the notification service extension does not have.
#[cfg(target_os = "ios")]
pub(crate) fn frame_extraction_available() -> bool {
    !unsafe { libc::dlsym(libc::RTLD_DEFAULT, c"twonly_extract_video_frame".as_ptr()) }.is_null()
}

#[cfg(target_os = "android")]
pub(crate) fn frame_extraction_available() -> bool {
    true
}

#[cfg(not(any(target_os = "android", target_os = "ios")))]
pub(crate) fn frame_extraction_available() -> bool {
    false
}

/// Extracts a frame as PNG so Rust can encode the thumbnail itself. The frame
/// grab needs the platform's video decoder; everything after it does not.
#[cfg(target_os = "ios")]
pub(crate) fn extract_frame(input: &Path, output: &Path) -> Result<()> {
    use std::ffi::CString;
    use std::os::raw::c_char;

    type ExtractFrame = unsafe extern "C" fn(*const c_char, *const c_char) -> bool;

    let to_c = |path: &Path| {
        CString::new(path.as_os_str().as_encoded_bytes())
            .map_err(|_| TwonlyError::Generic("video path contains a NUL byte".into()))
    };

    let input = to_c(input)?;

    let output = to_c(output)?;

    let symbol = c"twonly_extract_video_frame";

    let callback = unsafe { libc::dlsym(libc::RTLD_DEFAULT, symbol.as_ptr()) };

    if callback.is_null() {
        return Err(TwonlyError::Generic(
            "iOS frame extraction is unavailable".into(),
        ));
    }

    // SAFETY: the Swift @_cdecl declaration has this exact stable C ABI signature.
    let callback: ExtractFrame = unsafe { std::mem::transmute(callback) };

    // SAFETY: Swift copies both strings before this call returns.
    if unsafe { callback(input.as_ptr(), output.as_ptr()) } {
        Ok(())
    } else {
        Err(TwonlyError::Generic(
            "iOS could not extract a video frame".into(),
        ))
    }
}

#[cfg(target_os = "android")]
pub(crate) fn extract_frame(input: &Path, output: &Path) -> Result<()> {
    use crate::native::transfer::android::{video_codec_class, with_env};
    use jni::objects::{JObject, JValue};

    let class = video_codec_class()?;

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
                jni::jni_str!("extractFrame"),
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
                "Android could not extract a video frame".into(),
            ))
        }
    })
}

#[cfg(not(any(target_os = "android", target_os = "ios")))]
pub(crate) fn extract_frame(_input: &Path, _output: &Path) -> Result<()> {
    Err(TwonlyError::Generic(
        "platform frame extraction is only available on Android and iOS".into(),
    ))
}

#[cfg(test)]
mod cancellation_tests {

    use super::*;
    use crate::database::lifecycle::Operation;

    #[test]
    fn incomplete_renders_never_replace_a_complete_video() -> Result<()> {
        let directory = tempfile::tempdir()?;
        let output = directory.path().join("clip.mp4");
        let complete = test_video_bytes();
        std::fs::write(&output, &complete)?;
        for interrupted in [true, false] {
            let result = publish_output(&output, |staging| {
                std::fs::write(staging, &complete[..complete.len() - 3])?;
                if interrupted {
                    return Err(TwonlyError::Generic("interrupted".into()));
                }
                Ok(())
            });
            assert!(result.is_err());
            assert_eq!(std::fs::read(&output)?, complete);
            assert_eq!(std::fs::read_dir(directory.path())?.count(), 1);
        }
        assert!(publish_output(&output, |staging| {
            std::fs::write(staging, [])?;
            Ok(())
        })
        .is_err());
        Ok(())
    }

    #[tokio::test]
    async fn cancelled_render_cannot_publish_over_its_successor() -> Result<()> {
        let directory = tempfile::tempdir()?;
        let output = directory.path().join("clip.mp4");
        let operation = Operation::foreground();
        let result = operation.scope_sync(|| {
            publish_output(&output, |staging| {
                std::fs::write(staging, test_video_bytes())?;
                operation.cancel();
                Ok(())
            })
        });
        assert!(result.is_err());
        assert!(!output.exists());
        publish_output(&output, |staging| {
            std::fs::write(staging, test_video_bytes())?;
            Ok(())
        })?;
        validate_file(&output)?;
        assert_eq!(std::fs::read_dir(directory.path())?.count(), 1);
        Ok(())
    }

    #[test]
    fn unfinished_and_empty_movie_containers_are_rejected() -> Result<()> {
        let directory = tempfile::tempdir()?;
        let file = directory.path().join("clip.mp4");
        let complete = test_video_bytes();
        for end in 0..complete.len() {
            std::fs::write(&file, &complete[..end])?;
            assert!(
                validate_file(&file).is_err(),
                "accepted truncated video at {end}"
            );
        }
        std::fs::write(&file, &complete)?;
        validate_file(&file)?;
        Ok(())
    }

    #[tokio::test]

    async fn render_generations_keep_cancellation_and_cleanup_separate() {
        let first = Operation::foreground();

        let next = Operation::foreground();

        let old = first.scope_sync(|| remember_runtime("same-media").unwrap());

        let new = next.scope_sync(|| remember_runtime("same-media").unwrap());

        assert!(!is_cancelled(&old.id));

        assert!(!is_cancelled(&new.id));

        first.cancel();

        assert!(is_cancelled(&old.id));

        assert!(!is_cancelled(&new.id));

        let old_id = old.id.clone();

        drop(old);

        assert!(is_cancelled(&old_id));

        assert!(!is_cancelled(&new.id));

        next.cancel();

        assert!(is_cancelled(&new.id));

        drop(new);
    }
}
