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
//! 3. draws the picture with the [`output`] the call wrote,
//! 4. tells [`FaceFilter::spent`] how long all of that took.
//!
//! Picture positions run from 0 to 1 with y pointing down. Lengths are in
//! picture heights, so a circle stays a circle for any aspect ratio.

mod angel;
mod beard;
mod clown;
mod devil;
mod dog;
mod face_swap;
mod ffi;
mod led_visor;
mod make_up;
mod maths;
mod old_age;
pub mod output;
mod paint;
mod power;
mod rainbow;
mod solid;
mod sunglasses;
mod tracker;
mod warps;

#[cfg(test)]
mod tests;

use maths::Pose;
use output::{Layer, Output};
use power::Power;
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
    Devil,
    Angel,
    Clown,
    MakeUp,
    OldAge,
    Rainbow,
    LedVisor,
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
            7 => Self::Devil,
            8 => Self::Angel,
            9 => Self::Clown,
            10 => Self::MakeUp,
            11 => Self::OldAge,
            12 => Self::Rainbow,
            13 => Self::LedVisor,
            _ => Self::None,
        }
    }

    /// How many people it takes at least. The others are drawn on a second one
    /// too when the phone is fast enough.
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

/// Someone with a filter on.
struct Wearer {
    /// The tracker's number of the face.
    number: u32,
    /// 0 to 1: filters grow in and do not pop up.
    strength: f32,
    /// Seconds since the filter came on.
    time: f32,
    dog: dog::Dog,
    sunglasses: sunglasses::Sunglasses,
    rainbow: rainbow::Rainbow,
    led_visor: led_visor::LedVisor,
}

impl Wearer {
    fn new(number: u32) -> Self {
        Self {
            number,
            strength: 0.0,
            time: 0.0,
            dog: dog::Dog::default(),
            sunglasses: sunglasses::Sunglasses::default(),
            rainbow: rainbow::Rainbow::default(),
            led_visor: led_visor::LedVisor::default(),
        }
    }

    fn grow(&mut self, elapsed: f32) -> f32 {
        self.time += elapsed;
        self.strength = (self.strength + elapsed / 0.22).min(1.0);
        // Overshoots a little at the end, so filters land with a small bounce.
        let t = self.strength - 1.0;

        1.0 + 2.2 * t * t * t + 1.2 * t * t
    }
}

pub struct FaceFilter {
    tracker: Tracker,
    power: Power,
    filter: Filter,
    /// In the order of the tracker's faces.
    wearers: Vec<Wearer>,
    last_time: Option<f64>,
}

impl FaceFilter {
    pub fn new() -> Result<Self, String> {
        Ok(Self {
            tracker: Tracker::new()?,
            power: Power::default(),
            filter: Filter::None,
            wearers: Vec::new(),
            last_time: None,
        })
    }

    /// `aspect` is the picture's width divided by its height, `time` the
    /// frame's time in seconds.
    pub fn next_crop(&mut self, aspect: f32, time: f64) -> Crop {
        self.tracker.next_crop(aspect, time)
    }

    /// How long the last frame kept the renderer busy, in seconds.
    pub fn spent(&mut self, seconds: f64) {
        self.power.spent(seconds, self.wearers.len());
    }

    pub fn process(
        &mut self, rgba: &[u8], filter: Filter, time: f64, output: &mut Output<'_>,
    ) -> Result<Step, String> {
        output.clear();

        if filter != self.filter {
            self.filter = filter;
            self.wearers.clear();
            // Each filter takes its own time.
            self.power = Power::default();
        }

        let two = filter.people() == 2 || self.power.is_enough_for_two();
        self.tracker.want(if two { 2 } else { 1 });

        if self.tracker.process(rgba, time)? == Step::CropAgain {
            return Ok(Step::CropAgain);
        }

        let elapsed = self
            .last_time
            .map_or(0.0, |last| (time - last).clamp(0.0, 0.1) as f32);
        self.last_time = Some(time);

        let faces: Vec<_> = self.tracker.faces().collect();
        output.set_people(faces.len());

        if faces.len() < filter.people() || filter == Filter::None {
            // The next face gets its filter from the start.
            self.wearers.clear();

            return Ok(Step::Done);
        }

        self.wearers = faces
            .iter()
            .map(|(number, _)| {
                self.wearers
                    .iter()
                    .position(|wearer| wearer.number == *number)
                    .map_or_else(|| Wearer::new(*number), |at| self.wearers.remove(at))
            })
            .collect();

        let grown: Vec<f32> = self
            .wearers
            .iter_mut()
            .map(|wearer| wearer.grow(elapsed))
            .collect();

        if filter == Filter::FaceSwap {
            output.add_person(faces[0].1, Layer::Only);
            face_swap::draw([faces[0].1, faces[1].1], grown[0].min(grown[1]), output);

            return Ok(Step::Done);
        }

        let poses: Vec<Pose> = faces.iter().map(|(_, face)| Pose::fit(face)).collect();
        // The larger head is the closer one.
        let front = usize::from(poses.len() > 1 && poses[1].scale > poses[0].scale);

        for (i, wearer) in self.wearers.iter_mut().enumerate() {
            let (face, pose, grown) = (faces[i].1, &poses[i], grown[i]);
            let layer = match (poses.len(), i == front) {
                (1, _) => Layer::Only,
                (_, true) => Layer::Front,
                (_, false) => Layer::Back,
            };
            output.add_person(face, layer);

            match filter {
                Filter::None | Filter::FaceSwap => {}
                Filter::Dog => wearer.dog.draw(face, pose, grown, elapsed, output),
                Filter::BigEyes => warps::big_eyes(face, grown, output),
                Filter::BigMouth => warps::big_mouth(face, grown, output),
                Filter::Beard => beard::draw(face, pose, grown, output),
                Filter::Sunglasses => {
                    wearer.sunglasses.draw(face, pose, grown, elapsed, output);
                }
                Filter::Devil => devil::draw(face, pose, grown, output),
                Filter::Angel => angel::draw(face, pose, grown, wearer.time, output),
                Filter::Clown => clown::draw(face, pose, grown, output),
                Filter::MakeUp => {
                    solid::occluder(face, pose, output);
                    make_up::draw(face, pose, grown, output);
                }
                Filter::OldAge => old_age::draw(face, pose, grown, output),
                Filter::Rainbow => {
                    let time = wearer.time;
                    wearer
                        .rainbow
                        .draw(face, pose, grown, elapsed, time, output);
                }
                Filter::LedVisor => {
                    let time = wearer.time;
                    wearer
                        .led_visor
                        .draw(face, pose, grown, elapsed, time, output);
                }
            }
        }

        Ok(Step::Done)
    }
}
