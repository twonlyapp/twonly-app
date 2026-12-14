/*
 * Copyright (c) 2026, Tobias Müller git@tsmr.eu
 *
 */

//! HQ images: the camera's own photo replaces the preview screenshot.
//!
//! The shutter still screenshots the preview, so the editor opens at once, and
//! asks the camera for a real photo at the same moment. That photo covers more
//! than the preview showed (the preview is cropped to the screen) and, depending
//! on platform and lens, may come out mirrored compared to the preview. It is
//! cropped to what the preview showed and compared with the screenshot, so the
//! user only ever gets the picture they saw, just sharper.

use crate::error::{Result, TwonlyError};
use image::imageops;
use image::{DynamicImage, ImageDecoder, ImageReader, RgbImage};
use std::path::Path;
use std::time::Instant;

/// Long edge of a prepared still. Flutter uploads it as one texture and an
/// edited picture is exported at this size, which every supported GPU handles.
const MAX_EDGE: u32 = 4096;

/// Correlation with the preview below which the photo is not trusted to show
/// the same picture, for example after the camera rotated it unexpectedly.
const MIN_MATCH: f64 = 0.6;

/// A preview with less contrast than this (standard deviation of its luma)
/// is too flat to tell a mirrored photo from an unmirrored one; such a photo
/// is taken as the camera delivered it.
const MIN_REFERENCE_DEVIATION: f64 = 4.0;

/// A camera photo, cropped and oriented like the preview, as straight RGBA.
#[derive(Clone, Debug, PartialEq, Eq)]

pub struct CameraStill {
    pub rgba: Vec<u8>,
    pub width: u32,
    pub height: u32,
}

/// Prepares the photo at `path` to replace the preview screenshot.
///
/// `reference` is the screenshot scaled down to `reference_width` x
/// `reference_height` as RGBA. Its aspect ratio is the crop applied to the
/// photo. Returns `None` when the photo does not match the screenshot.
pub(crate) fn prepare(
    path: &Path, reference: &[u8], reference_width: u32, reference_height: u32,
) -> Result<Option<CameraStill>> {
    let started = Instant::now();

    let expected = (reference_width as usize)
        .checked_mul(reference_height as usize)
        .and_then(|pixels| pixels.checked_mul(4));

    if reference_width < 2 || reference_height < 2 || expected != Some(reference.len()) {
        return Err(TwonlyError::Generic(format!(
            "camera still reference has {} bytes for {reference_width}x{reference_height}",
            reference.len()
        )));
    }

    let image = decode_oriented(path)?;

    let decode_ms = elapsed_ms(started);

    let (source_width, source_height) = (image.width(), image.height());

    let (x, y, width, height) = centered_crop(
        source_width,
        source_height,
        reference_width,
        reference_height,
    );

    let visible = imageops::crop_imm(&image, x, y, width, height);

    let small = imageops::thumbnail(&*visible, reference_width, reference_height);

    let reference_luma: Vec<f64> = reference
        .chunks_exact(4)
        .map(|pixel| luma(pixel[0], pixel[1], pixel[2]))
        .collect();

    let photo_luma: Vec<f64> = small
        .pixels()
        .map(|pixel| luma(pixel[0], pixel[1], pixel[2]))
        .collect();

    let mirrored_luma = mirror(&photo_luma, reference_width as usize);

    let as_is = correlation(&reference_luma, &photo_luma);

    let as_mirrored = correlation(&reference_luma, &mirrored_luma);

    let flat = deviation(&reference_luma) < MIN_REFERENCE_DEVIATION;

    let mirrored = !flat && as_mirrored > as_is;

    let score = as_is.max(as_mirrored);

    if !flat && score < MIN_MATCH {
        tracing::warn!(
            source_width,
            source_height,
            as_is,
            as_mirrored,
            "camera still does not match the preview, keeping the screenshot"
        );

        return Ok(None);
    }

    let mut still = visible.to_image();

    if mirrored {
        imageops::flip_horizontal_in_place(&mut still);
    }

    if still.width().max(still.height()) > MAX_EDGE {
        let scale = MAX_EDGE as f64 / still.width().max(still.height()) as f64;

        let target_width = ((still.width() as f64 * scale).round() as u32).max(1);

        let target_height = ((still.height() as f64 * scale).round() as u32).max(1);

        still = imageops::thumbnail(&still, target_width, target_height);
    }

    let (width, height) = (still.width(), still.height());

    let rgba = DynamicImage::ImageRgb8(still).into_rgba8().into_raw();

    tracing::info!(
        source_width,
        source_height,
        width,
        height,
        mirrored,
        flat,
        as_is,
        as_mirrored,
        decode_ms,
        total_ms = elapsed_ms(started),
        "camera still prepared"
    );

    Ok(Some(CameraStill {
        rgba,
        width,
        height,
    }))
}

/// Decodes the photo upright: cameras store it in sensor orientation and say
/// in EXIF how to turn it.
fn decode_oriented(path: &Path) -> Result<RgbImage> {
    let image_error = |error: image::ImageError| TwonlyError::Generic(error.to_string());

    let mut decoder = ImageReader::open(path)?
        .with_guessed_format()?
        .into_decoder()
        .map_err(image_error)?;

    let orientation = decoder.orientation().map_err(image_error)?;

    let mut image = DynamicImage::from_decoder(decoder).map_err(image_error)?;

    image.apply_orientation(orientation);

    Ok(image.into_rgb8())
}

/// The largest centered area of a `width` x `height` image with the aspect
/// ratio of `aspect_width` x `aspect_height`: what a cover-fitted preview of
/// that aspect ratio shows of it.
fn centered_crop(
    width: u32, height: u32, aspect_width: u32, aspect_height: u32,
) -> (u32, u32, u32, u32) {
    let (w, h) = (u64::from(width), u64::from(height));

    let (aw, ah) = (u64::from(aspect_width), u64::from(aspect_height));

    if w * ah > h * aw {
        let cropped = ((h * aw + ah / 2) / ah).clamp(1, w) as u32;

        ((width - cropped) / 2, 0, cropped, height)
    } else {
        let cropped = ((w * ah + aw / 2) / aw).clamp(1, h) as u32;

        (0, (height - cropped) / 2, width, cropped)
    }
}

fn luma(red: u8, green: u8, blue: u8) -> f64 {
    0.299 * f64::from(red) + 0.587 * f64::from(green) + 0.114 * f64::from(blue)
}

fn mirror(values: &[f64], width: usize) -> Vec<f64> {
    values
        .chunks_exact(width)
        .flat_map(|row| row.iter().rev().copied())
        .collect()
}

fn deviation(values: &[f64]) -> f64 {
    let mean = values.iter().sum::<f64>() / values.len() as f64;

    (values
        .iter()
        .map(|value| (value - mean).powi(2))
        .sum::<f64>()
        / values.len() as f64)
        .sqrt()
}

/// Pearson correlation: insensitive to the photo being brighter or more
/// contrasty than the preview, which the camera's photo processing often makes
/// it.
fn correlation(a: &[f64], b: &[f64]) -> f64 {
    let n = a.len() as f64;

    let (mean_a, mean_b) = (a.iter().sum::<f64>() / n, b.iter().sum::<f64>() / n);

    let (mut covariance, mut variance_a, mut variance_b) = (0.0, 0.0, 0.0);

    for (x, y) in a.iter().zip(b) {
        let (dx, dy) = (x - mean_a, y - mean_b);

        covariance += dx * dy;

        variance_a += dx * dx;

        variance_b += dy * dy;
    }

    if variance_a == 0.0 || variance_b == 0.0 {
        return 0.0;
    }

    covariance / (variance_a * variance_b).sqrt()
}

fn elapsed_ms(started: Instant) -> u64 {
    started.elapsed().as_millis() as u64
}

#[cfg(test)]
mod tests {

    use super::*;
    use image::codecs::jpeg::JpegEncoder;
    use image::{Rgb, RgbaImage};

    /// A landscape scene with detail that is not symmetric, so a mirrored copy
    /// looks clearly different.
    fn scene(width: u32, height: u32) -> RgbImage {
        RgbImage::from_fn(width, height, |x, y| {
            let red = (x * 255 / width) as u8;

            let green = (y * 255 / height) as u8;

            let blue = if (x / 40 + y / 25) % 3 == 0 { 220 } else { 30 };

            Rgb([red, green, blue])
        })
    }

    /// What the preview screenshot shows of `scene`: its centered crop at the
    /// reference's aspect ratio, scaled down.
    fn preview_of(scene: &RgbImage, width: u32, height: u32) -> Vec<u8> {
        let (x, y, w, h) = centered_crop(scene.width(), scene.height(), width, height);

        let visible = imageops::crop_imm(scene, x, y, w, h).to_image();

        let small = imageops::thumbnail(&visible, width, height);

        DynamicImage::ImageRgb8(small).into_rgba8().into_raw()
    }

    fn write_jpeg(path: &Path, image: &RgbImage) {
        let mut bytes = Vec::new();

        JpegEncoder::new_with_quality(&mut bytes, 95)
            .encode_image(image)
            .unwrap();

        std::fs::write(path, bytes).unwrap();
    }

    #[test]

    fn crops_the_photo_to_what_the_preview_showed() {
        let directory = tempfile::tempdir().unwrap();

        let path = directory.path().join("still.jpg");

        let photo = scene(1600, 900);

        write_jpeg(&path, &photo);

        let reference = preview_of(&photo, 18, 32);

        let still = prepare(&path, &reference, 18, 32).unwrap().unwrap();

        assert_eq!((still.width, still.height), (506, 900));

        assert_eq!(still.rgba.len(), 506 * 900 * 4);

        assert!(still.rgba.chunks_exact(4).all(|pixel| pixel[3] == 255));
    }

    #[test]

    fn a_photo_mirrored_against_the_preview_is_flipped_back() {
        let directory = tempfile::tempdir().unwrap();

        let path = directory.path().join("still.jpg");

        let photo = scene(900, 1600);

        let mirrored = imageops::flip_horizontal(&photo);

        write_jpeg(&path, &mirrored);

        let reference = preview_of(&photo, 36, 64);

        let still = prepare(&path, &reference, 36, 64).unwrap().unwrap();

        let still = RgbaImage::from_raw(still.width, still.height, still.rgba).unwrap();

        // The left edge is dark red in the preview: x maps to red.
        let left = still.get_pixel(5, 800);

        let right = still.get_pixel(still.width() - 6, 800);

        assert!(left[0] < right[0], "left {left:?} right {right:?}");
    }

    #[test]

    fn a_photo_of_something_else_is_rejected() {
        let directory = tempfile::tempdir().unwrap();

        let path = directory.path().join("still.jpg");

        let photo = scene(900, 1600);

        write_jpeg(&path, &imageops::rotate180(&photo));

        let unrelated = RgbImage::from_fn(900, 1600, |x, y| {
            let value = if (x / 100 + y / 100) % 2 == 0 { 250 } else { 5 };

            Rgb([value, value, value])
        });

        let reference = preview_of(&unrelated, 36, 64);

        assert!(prepare(&path, &reference, 36, 64).unwrap().is_none());
    }

    #[test]

    fn large_photos_are_limited_to_the_texture_size() {
        let directory = tempfile::tempdir().unwrap();

        let path = directory.path().join("still.jpg");

        let photo = scene(5000, 2800);

        write_jpeg(&path, &photo);

        let reference = preview_of(&photo, 16, 9);

        let still = prepare(&path, &reference, 16, 9).unwrap().unwrap();

        assert_eq!(still.width, MAX_EDGE);

        assert_eq!(still.height, 2304);
    }

    #[test]

    fn a_reference_of_the_wrong_size_is_an_error() {
        let directory = tempfile::tempdir().unwrap();

        let path = directory.path().join("still.jpg");

        write_jpeg(&path, &scene(100, 100));

        assert!(prepare(&path, &[0; 10], 4, 4).is_err());
    }
}
