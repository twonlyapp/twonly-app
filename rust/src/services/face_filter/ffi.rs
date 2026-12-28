//! Entry points for the platform renderers. They run on the camera's own
//! thread for every frame, without the Flutter engine in between.

use super::output::{Output, CAPACITY};
use super::{FaceFilter, Filter, Step};
use std::panic::{catch_unwind, AssertUnwindSafe};

/// The renderer draws what was written to the output.
const DONE: i32 = 0;
/// The renderer reads the next crop of the same frame.
const CROP_AGAIN: i32 = 1;
const FAILED: i32 = -1;

fn create() -> *mut FaceFilter {
    match catch_unwind(FaceFilter::new) {
        Ok(Ok(filter)) => Box::into_raw(Box::new(filter)),
        Ok(Err(error)) => {
            tracing::error!(error, "could not start the face filters");
            std::ptr::null_mut()
        }
        Err(_) => std::ptr::null_mut(),
    }
}

/// Writes the crop's matrix and returns its edge length, 0 for no crop.
fn next_crop(filter: &mut FaceFilter, aspect: f32, time: f64, matrix: &mut [f32]) -> i32 {
    let crop = filter.next_crop(aspect, time);
    matrix.copy_from_slice(&crop.matrix);

    crop.size as i32
}

fn process(filter: &mut FaceFilter, rgba: &[u8], id: i32, time: f64, output: &mut [f32]) -> i32 {
    let step = catch_unwind(AssertUnwindSafe(|| {
        filter.process(rgba, Filter::from_id(id), time, &mut Output::new(output))
    }));

    match step {
        Ok(Ok(Step::Done)) => DONE,
        Ok(Ok(Step::CropAgain)) => CROP_AGAIN,
        Ok(Err(error)) => {
            tracing::warn!(error, "face filter frame failed");
            FAILED
        }
        Err(_) => FAILED,
    }
}

#[cfg(not(target_os = "android"))]
mod c {
    use super::{create, next_crop, process, FaceFilter, CAPACITY, FAILED};

    #[unsafe(no_mangle)]
    pub extern "C" fn twonly_face_filter_output_capacity() -> i32 {
        CAPACITY as i32
    }

    #[unsafe(no_mangle)]
    pub extern "C" fn twonly_face_filter_create() -> *mut FaceFilter {
        create()
    }

    /// # Safety
    /// `filter` comes from `twonly_face_filter_create` and is not used again.
    #[unsafe(no_mangle)]
    pub unsafe extern "C" fn twonly_face_filter_destroy(filter: *mut FaceFilter) {
        if !filter.is_null() {
            drop(unsafe { Box::from_raw(filter) });
        }
    }

    /// # Safety
    /// `filter` is alive and used by one thread at a time; `matrix` has room
    /// for 6 values.
    #[unsafe(no_mangle)]
    pub unsafe extern "C" fn twonly_face_filter_next_crop(
        filter: *mut FaceFilter, aspect: f32, time: f64, matrix: *mut f32,
    ) -> i32 {
        if filter.is_null() || matrix.is_null() {
            return 0;
        }

        unsafe {
            next_crop(
                &mut *filter,
                aspect,
                time,
                std::slice::from_raw_parts_mut(matrix, 6),
            )
        }
    }

    /// # Safety
    /// As above.
    #[unsafe(no_mangle)]
    pub unsafe extern "C" fn twonly_face_filter_spent(filter: *mut FaceFilter, seconds: f64) {
        if !filter.is_null() {
            unsafe { (*filter).spent(seconds) };
        }
    }

    /// # Safety
    /// As above; `rgba` has `length` bytes and `output` has room for
    /// `twonly_face_filter_output_capacity` values.
    #[unsafe(no_mangle)]
    pub unsafe extern "C" fn twonly_face_filter_process(
        filter: *mut FaceFilter, rgba: *const u8, length: usize, id: i32, time: f64,
        output: *mut f32,
    ) -> i32 {
        if filter.is_null() || output.is_null() || (rgba.is_null() && length > 0) {
            return FAILED;
        }

        unsafe {
            let rgba = if length == 0 {
                &[]
            } else {
                std::slice::from_raw_parts(rgba, length)
            };

            process(
                &mut *filter,
                rgba,
                id,
                time,
                std::slice::from_raw_parts_mut(output, CAPACITY),
            )
        }
    }
}

#[cfg(target_os = "android")]
mod android {
    use super::{create, next_crop, process, FaceFilter, CAPACITY, FAILED};
    use jni::objects::{JByteBuffer, JClass};
    use jni::sys::{jdouble, jfloat, jint, jlong};
    use jni::EnvUnowned;

    #[unsafe(no_mangle)]
    pub extern "system" fn Java_eu_twonly_camera_FaceFilterCore_outputCapacity(
        _env: EnvUnowned<'_>, _class: JClass<'_>,
    ) -> jint {
        CAPACITY as jint
    }

    #[unsafe(no_mangle)]
    pub extern "system" fn Java_eu_twonly_camera_FaceFilterCore_create(
        _env: EnvUnowned<'_>, _class: JClass<'_>,
    ) -> jlong {
        create() as jlong
    }

    #[unsafe(no_mangle)]
    pub extern "system" fn Java_eu_twonly_camera_FaceFilterCore_destroy(
        _env: EnvUnowned<'_>, _class: JClass<'_>, filter: jlong,
    ) {
        if filter != 0 {
            // SAFETY: Kotlin passes the pointer from `create` exactly once.
            drop(unsafe { Box::from_raw(filter as *mut FaceFilter) });
        }
    }

    #[unsafe(no_mangle)]
    pub extern "system" fn Java_eu_twonly_camera_FaceFilterCore_spent(
        _env: EnvUnowned<'_>, _class: JClass<'_>, filter: jlong, seconds: jdouble,
    ) {
        if filter != 0 {
            // SAFETY: Kotlin uses a filter on one thread only.
            unsafe { (*(filter as *mut FaceFilter)).spent(seconds) };
        }
    }

    /// The buffer's memory, if it is direct and large enough.
    fn memory(env: &mut EnvUnowned<'_>, buffer: &JByteBuffer<'_>, bytes: usize) -> Option<*mut u8> {
        let address = env
            .with_env(|env| {
                let address = env.get_direct_buffer_address(buffer)? as usize;
                let capacity = env.get_direct_buffer_capacity(buffer)?;

                Ok::<_, jni::errors::Error>(if capacity >= bytes && address % 4 == 0 {
                    address
                } else {
                    0
                })
            })
            .resolve::<jni::errors::LogErrorAndDefault>();

        (address != 0).then_some(address as *mut u8)
    }

    #[unsafe(no_mangle)]
    pub extern "system" fn Java_eu_twonly_camera_FaceFilterCore_nextCrop(
        mut env: EnvUnowned<'_>, _class: JClass<'_>, filter: jlong, aspect: jfloat, time: jdouble,
        matrix: JByteBuffer<'_>,
    ) -> jint {
        let Some(matrix) = memory(&mut env, &matrix, 24).filter(|_| filter != 0) else {
            return 0;
        };

        // SAFETY: checked above; Kotlin uses a filter on one thread only.
        unsafe {
            next_crop(
                &mut *(filter as *mut FaceFilter),
                aspect,
                time,
                std::slice::from_raw_parts_mut(matrix.cast(), 6),
            )
        }
    }

    #[unsafe(no_mangle)]
    pub extern "system" fn Java_eu_twonly_camera_FaceFilterCore_process(
        mut env: EnvUnowned<'_>, _class: JClass<'_>, filter: jlong, rgba: JByteBuffer<'_>,
        length: jint, id: jint, time: jdouble, output: JByteBuffer<'_>,
    ) -> jint {
        let length = length.max(0) as usize;
        let rgba = memory(&mut env, &rgba, length);
        let output = memory(&mut env, &output, CAPACITY * 4);
        let (Some(rgba), Some(output), true) = (rgba, output, filter != 0) else {
            return FAILED;
        };

        // SAFETY: checked above; Kotlin uses a filter on one thread only.
        unsafe {
            process(
                &mut *(filter as *mut FaceFilter),
                std::slice::from_raw_parts(rgba, length),
                id,
                time,
                std::slice::from_raw_parts_mut(output.cast(), CAPACITY),
            )
        }
    }
}
