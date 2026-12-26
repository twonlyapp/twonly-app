/*
 * Copyright (c) 2026, Tobias Müller git@tsmr.eu
 *
 */

//! Live face filters for the camera, computed on the device only.
//!
//! This module finds the face and decides what a filter looks like. It never
//! touches the camera or the GPU: the platform renderer (OpenGL on Android,
//! Metal on iOS) hands in one small square crop of each frame and gets back a
//! flat list of numbers to draw. Both renderers therefore show the same thing.
//!
//! Per frame the renderer
//! 1. asks [`FaceFilter::next_crop`] which part of the picture to read back,
//! 2. passes those pixels to [`FaceFilter::process`], and repeats both while
//!    it answers [`Step::CropAgain`] (a face was found, now look closer),
//! 3. draws the picture with the [`output`] the call wrote.
//!
//! Picture positions run from 0 to 1 with y pointing down. Lengths are in
//! picture heights, so a circle stays a circle for any aspect ratio.

mod beard;
mod dog;
mod face_swap;
mod ffi;
mod maths;
pub mod output;
mod solid;
mod sunglasses;
mod tracker;
mod warps;

#[cfg(test)]
mod tests;

use maths::Pose;
use output::Output;
use tracker::Tracker;

/// The filters, numbered like `FaceFilterType` in Dart.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Filter {
    None,
    Dog,
    BigEyes,
    BigMouth,
    Beard,
    Sunglasses,
    FaceSwap,
}

impl Filter {
    pub fn from_id(id: i32) -> Self {
        match id {
            1 => Self::Dog,
            2 => Self::BigEyes,
            3 => Self::BigMouth,
            4 => Self::Beard,
            5 => Self::Sunglasses,
            6 => Self::FaceSwap,
            _ => Self::None,
        }
    }

    /// How many people it takes.
    fn people(self) -> usize {
        if self == Self::FaceSwap {
            2
        } else {
            1
        }
    }
}

/// The square part of the picture to read back, as RGBA bytes.
#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Crop {
    /// Edge length in pixels, or 0 when this frame needs no crop.
    pub size: usize,
    /// Maps a position (x, y) in the crop, each 0 to 1, to the picture:
    /// `u = m[0] * x + m[1] * y + m[2]`, `v = m[3] * x + m[4] * y + m[5]`.
    pub matrix: [f32; 6],
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Step {
    /// The output is complete.
    Done,
    /// There is more to look at, such as a face found in the whole picture:
    /// read back the next crop of the same frame.
    CropAgain,
}

pub struct FaceFilter {
    tracker: Tracker,
    dog: dog::Dog,
    sunglasses: sunglasses::Sunglasses,
    filter: Filter,
    /// 0 to 1: filters grow in and do not pop up.
    strength: f32,
    last_time: Option<f64>,
}

impl FaceFilter {
    pub fn new() -> Result<Self, String> {
        Ok(Self {
            tracker: Tracker::new()?,
            dog: dog::Dog::default(),
            sunglasses: sunglasses::Sunglasses::default(),
            filter: Filter::None,
            strength: 0.0,
            last_time: None,
        })
    }

    /// `aspect` is the picture's width divided by its height, `time` the
    /// frame's time in seconds.
    pub fn next_crop(&mut self, aspect: f32, time: f64) -> Crop {
        self.tracker.next_crop(aspect, time)
    }

    pub fn process(
        &mut self, rgba: &[u8], filter: Filter, time: f64, output: &mut Output<'_>,
    ) -> Result<Step, String> {
        output.clear();
        self.tracker.want(filter.people());

        if self.tracker.process(rgba, time)? == Step::CropAgain {
            return Ok(Step::CropAgain);
        }

        let elapsed = self
            .last_time
            .map_or(0.0, |last| (time - last).clamp(0.0, 0.1) as f32);
        self.last_time = Some(time);

        if filter != self.filter {
            self.filter = filter;
            self.start_again();
        }

        let faces: Vec<_> = self.tracker.faces().take(filter.people()).collect();
        output.set_people(faces.len());

        if faces.len() < filter.people() {
            self.start_again();

            return Ok(Step::Done);
        }

        let face = faces[0];

        self.strength = (self.strength + elapsed / 0.22).min(1.0);
        // Overshoots a little at the end, so filters land with a small bounce.
        let t = self.strength - 1.0;
        let grown = 1.0 + 2.2 * t * t * t + 1.2 * t * t;

        output.set_face(face);

        match filter {
            Filter::None => {}
            Filter::Dog => {
                let pose = Pose::fit(face);
                self.dog.draw(face, &pose, grown, elapsed, output);
            }
            Filter::BigEyes => warps::big_eyes(face, grown, output),
            Filter::BigMouth => warps::big_mouth(face, grown, output),
            Filter::Beard => beard::draw(face, &Pose::fit(face), grown, output),
            Filter::Sunglasses => {
                let pose = Pose::fit(face);
                self.sunglasses.draw(face, &pose, grown, elapsed, output);
            }
            Filter::FaceSwap => face_swap::draw([face, faces[1]], grown, output),
        }

        Ok(Step::Done)
    }

    /// The next face gets its filter from the start.
    fn start_again(&mut self) {
        self.strength = 0.0;
        self.dog = dog::Dog::default();
        self.sunglasses = sunglasses::Sunglasses::default();
    }
}
