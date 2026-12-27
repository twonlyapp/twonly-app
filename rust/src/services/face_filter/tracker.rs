//! Finds one or two faces and follows their 468 landmarks.
//!
//! The detector (BlazeFace) looks at the whole picture until it finds as many
//! faces as wanted. The mesh model then runs for each of them, on a crop around
//! the landmarks of the frame before, until it no longer sees a face there.

use super::{Crop, Step};
use sha2::{Digest, Sha256};
use std::collections::VecDeque;
use std::f32::consts::PI;
use std::io::Cursor;
use std::sync::{Arc, OnceLock};
use tract_nnef::prelude::*;

const DETECTOR: &[u8] = include_bytes!("../../../models/face_detector.nnef.tar");
const DETECTOR_SHA256: &str = "f01e9cd760706f34c5efb7bb867c9e762d7e7f45ba8a160174ce8229438139ec";
const DETECTOR_EDGE: usize = 128;

const MESH: &[u8] = include_bytes!("../../../models/face_mesh.nnef.tar");
const MESH_SHA256: &str = "9707682bfdef20c5b7a39fd472f9b01cf238ac2498dd79163d096a75676f929a";
const MESH_EDGE: usize = 192;

const CANONICAL: &[u8] = include_bytes!("../../../models/canonical_face.bin");

pub const LANDMARKS: usize = 468;

/// How sure the models have to be that there is a face.
const DETECTION_SCORE: f32 = 0.55;
const PRESENCE_SCORE: f32 = 0.5;

/// Without a face, the whole picture is only searched this often (seconds).
const SEARCH_INTERVAL: f64 = 0.09;
/// While one face is followed and another one is still wanted.
const SECOND_SEARCH_INTERVAL: f64 = 0.3;

/// Bare skin on every side of the face, where its color is measured.
pub const SKIN: [usize; 9] = [151, 108, 337, 50, 280, 205, 425, 199, 195];

type Model = Arc<TypedRunnableModel>;

/// The average face the landmarks are numbered on, in centimeters.
pub struct Canonical {
    pub vertices: Vec<[f32; 3]>,
    pub triangles: Vec<[u16; 3]>,
}

pub fn canonical() -> &'static Canonical {
    static CANONICAL_FACE: OnceLock<Canonical> = OnceLock::new();

    CANONICAL_FACE.get_or_init(|| {
        let (vertices, triangles) = CANONICAL.split_at(LANDMARKS * 12);
        let float = |b: &[u8]| f32::from_le_bytes([b[0], b[1], b[2], b[3]]);
        let index = |b: &[u8]| u16::from_le_bytes([b[0], b[1]]);

        Canonical {
            vertices: vertices
                .chunks_exact(12)
                .map(|v| [float(v), float(&v[4..]), float(&v[8..])])
                .collect(),
            triangles: triangles
                .chunks_exact(6)
                .map(|t| [index(t), index(&t[2..]), index(&t[4..])])
                .collect(),
        }
    })
}

fn load(
    name: &str, bytes: &'static [u8], sha256: &str, slot: &'static OnceLock<Result<Model, String>>,
) -> Result<Model, String> {
    slot.get_or_init(|| {
        if hex::encode(Sha256::digest(bytes)) != sha256 {
            return Err(format!("the bundled {name} model is damaged"));
        }

        tract_nnef::nnef()
            .model_for_read(&mut Cursor::new(bytes))
            .and_then(|model| model.into_optimized())
            .and_then(|model| model.into_runnable())
            .map_err(|error| format!("could not load the bundled {name} model: {error}"))
    })
    .clone()
}

/// A followed face. Positions are in picture heights with y pointing down;
/// z has the same unit and grows away from the viewer.
pub struct Face {
    pub landmarks: Vec<[f32; 3]>,
    pub aspect: f32,
    /// Color of the light on the face, about 1 in normal light.
    pub light: [f32; 3],
    pub light_direction: [f32; 3],
    /// Colors at the places of [`SKIN`], each 0 to 1.
    pub skin: [[f32; 3]; SKIN.len()],
}

/// A turned square in the picture, in picture heights.
#[derive(Clone, Copy, Debug)]
struct Region {
    center: [f32; 2],
    size: f32,
    angle: f32,
}

impl Region {
    fn to_picture(self, x: f32, y: f32) -> [f32; 2] {
        let (sin, cos) = self.angle.sin_cos();
        let (x, y) = ((x - 0.5) * self.size, (y - 0.5) * self.size);

        [
            self.center[0] + cos * x - sin * y,
            self.center[1] + sin * x + cos * y,
        ]
    }

    fn matrix(self, aspect: f32) -> [f32; 6] {
        let origin = self.to_picture(0.0, 0.0);
        let right = self.to_picture(1.0, 0.0);
        let down = self.to_picture(0.0, 1.0);

        [
            (right[0] - origin[0]) / aspect,
            (down[0] - origin[0]) / aspect,
            origin[0] / aspect,
            right[1] - origin[1],
            down[1] - origin[1],
            origin[1],
        ]
    }
}

#[derive(Clone, Copy, Debug)]
enum Search {
    Picture(Region),
    /// The followed face with this number.
    Face(u32),
}

struct Followed {
    number: u32,
    /// Where the next frame's face should be.
    expected: Region,
    face: Option<Face>,
    smoother: Smoother,
}

pub struct Tracker {
    detector: Model,
    mesh: Model,
    aspect: f32,
    /// How many faces to follow, 1 or 2.
    wanted: usize,
    followed: Vec<Followed>,
    next_number: u32,
    next_search: f64,
    /// What is still to be looked at in the frame of `frame_time`.
    pending: VecDeque<Search>,
    frame_time: Option<f64>,
}

impl Tracker {
    pub fn new() -> Result<Self, String> {
        static DETECTOR_MODEL: OnceLock<Result<Model, String>> = OnceLock::new();
        static MESH_MODEL: OnceLock<Result<Model, String>> = OnceLock::new();

        Ok(Self {
            detector: load("face detector", DETECTOR, DETECTOR_SHA256, &DETECTOR_MODEL)?,
            mesh: load("face mesh", MESH, MESH_SHA256, &MESH_MODEL)?,
            aspect: 1.0,
            wanted: 1,
            followed: Vec::new(),
            next_number: 0,
            next_search: 0.0,
            pending: VecDeque::new(),
            frame_time: None,
        })
    }

    /// How many faces to follow from the next frame on.
    pub fn want(&mut self, faces: usize) {
        if faces != self.wanted {
            self.wanted = faces;
            self.next_search = 0.0;
        }
    }

    /// The faces in this frame with their numbers, which they keep as long as
    /// they are followed. The one that is followed longest comes first.
    pub fn faces(&self) -> impl Iterator<Item = (u32, &Face)> {
        self.followed
            .iter()
            .filter_map(|followed| Some((followed.number, followed.face.as_ref()?)))
    }

    pub fn next_crop(&mut self, aspect: f32, time: f64) -> Crop {
        if (aspect - self.aspect).abs() > 1e-3 {
            // Another camera or format: old positions mean nothing here.
            self.aspect = aspect;
            self.followed.clear();
            self.next_search = 0.0;
            self.frame_time = None;
        }

        if self.frame_time != Some(time) {
            self.frame_time = Some(time);
            self.plan(time);
        }

        let (size, region) = match self.pending.front() {
            Some(Search::Picture(region)) => (DETECTOR_EDGE, Some(*region)),
            Some(Search::Face(number)) => (
                MESH_EDGE,
                self.followed
                    .iter()
                    .find(|followed| followed.number == *number)
                    .map(|followed| followed.expected),
            ),
            None => (0, None),
        };

        region.map_or(
            Crop {
                size: 0,
                matrix: [0.0; 6],
            },
            |region| Crop {
                size,
                matrix: region.matrix(aspect),
            },
        )
    }

    /// What to look at in a new frame.
    fn plan(&mut self, time: f64) {
        self.followed.truncate(self.wanted);
        self.pending.clear();
        self.pending
            .extend(self.followed.iter().map(|f| Search::Face(f.number)));

        let waiting = time < self.next_search && self.next_search - time < 1.0;

        if self.followed.len() < self.wanted && !waiting {
            self.next_search = time
                + if self.followed.is_empty() {
                    SEARCH_INTERVAL
                } else {
                    SECOND_SEARCH_INTERVAL
                };
            // After the known faces, so that they are not found once more.
            self.pending.push_back(Search::Picture(Region {
                center: [self.aspect / 2.0, 0.5],
                size: self.aspect.max(1.0),
                angle: 0.0,
            }));
        }
    }

    pub fn process(&mut self, rgba: &[u8], time: f64) -> Result<Step, String> {
        match self.pending.pop_front() {
            None => {}
            Some(Search::Picture(region)) => {
                for expected in self.detect(rgba, region)? {
                    if self.followed.len() == self.wanted {
                        break;
                    }

                    let number = self.next_number;
                    self.next_number = self.next_number.wrapping_add(1);
                    self.followed.push(Followed {
                        number,
                        expected,
                        face: None,
                        smoother: Smoother::default(),
                    });
                    self.pending.push_back(Search::Face(number));
                }
            }
            Some(Search::Face(number)) => {
                if let Some(at) = self.followed.iter().position(|f| f.number == number) {
                    // Also when it fails: a broken face would fail forever.
                    let mut followed = self.followed.remove(at);
                    let there = self.follow(&mut followed, rgba, time)?;
                    let known = self.followed.iter().any(|other| {
                        other.face.is_some() && same(other.expected, followed.expected)
                    });

                    if there && !known {
                        self.followed.insert(at, followed);
                    } else if !known {
                        self.next_search = 0.0;
                    }
                }
            }
        }

        Ok(if self.pending.is_empty() {
            Step::Done
        } else {
            Step::CropAgain
        })
    }

    /// New faces in the whole picture, the clearest one first.
    fn detect(&self, rgba: &[u8], region: Region) -> Result<Vec<Region>, String> {
        let input = tensor(rgba, DETECTOR_EDGE, 2.0 / 255.0, -1.0)?;
        let result = self
            .detector
            .run(tvec!(input.into()))
            .map_err(|error| format!("face detection failed: {error}"))?;
        let boxes = floats(&result[0])?;
        let scores = floats(&result[1])?;
        let mut candidates: Vec<(usize, f32)> = scores
            .iter()
            .copied()
            .enumerate()
            .filter(|(_, score)| sigmoid(*score) >= DETECTION_SCORE)
            .collect();
        candidates.sort_by(|a, b| b.1.total_cmp(&a.1));

        let mut known: Vec<Region> = self.followed.iter().map(|f| f.expected).collect();
        let mut found = Vec::new();

        for (index, _) in candidates {
            let anchor = anchor(index);
            let raw = &boxes[index * 16..index * 16 + 16];
            let position = |i: usize| {
                region.to_picture(
                    anchor[0] + raw[i] / DETECTOR_EDGE as f32,
                    anchor[1] + raw[i + 1] / DETECTOR_EDGE as f32,
                )
            };
            let (left, right) = (position(4), position(6));
            let size = raw[2].max(raw[3]) / DETECTOR_EDGE as f32 * region.size;
            let face = Region {
                center: position(0),
                size: size * 1.5,
                angle: (right[1] - left[1]).atan2(right[0] - left[0]),
            };

            // Every face is found by several anchors.
            if size >= 0.02 && !known.iter().any(|&other| same(other, face)) {
                known.push(face);
                found.push(face);
            }
        }

        Ok(found)
    }

    /// Updates a face and returns whether it is still there.
    fn follow(&self, followed: &mut Followed, rgba: &[u8], time: f64) -> Result<bool, String> {
        let region = followed.expected;
        let input = tensor(rgba, MESH_EDGE, 1.0 / 255.0, 0.0)?;
        let result = self
            .mesh
            .run(tvec!(input.into()))
            .map_err(|error| format!("face tracking failed: {error}"))?;
        let points = floats(&result[0])?;
        let presence = floats(&result[1])?;

        if points.len() != LANDMARKS * 3 || points.iter().any(|v| !v.is_finite()) {
            return Err("the face mesh model returned no mesh".into());
        }

        if sigmoid(presence[0]) < PRESENCE_SCORE {
            return Ok(false);
        }

        let edge = MESH_EDGE as f32;
        let mut landmarks: Vec<[f32; 3]> = points
            .chunks_exact(3)
            .map(|p| {
                let [x, y] = region.to_picture(p[0] / edge, p[1] / edge);

                [x, y, p[2] / edge * region.size]
            })
            .collect();
        followed.smoother.smooth(&mut landmarks, region.size, time);

        let Some(expected) = region_around(&landmarks) else {
            return Ok(false);
        };
        followed.expected = expected;

        let (light, light_direction) = light(rgba, points, region.angle);
        let skin = SKIN.map(|i| sample(rgba, points, i));
        let face = followed.face.get_or_insert_with(|| Face {
            landmarks: Vec::new(),
            aspect: self.aspect,
            light,
            light_direction,
            skin,
        });

        face.landmarks = landmarks;
        face.aspect = self.aspect;

        // The light changes slowly; flicker would be visible on the solids.
        let follow_slowly = |value: &mut [f32; 3], target: [f32; 3]| {
            for (value, target) in value.iter_mut().zip(target) {
                *value += (target - *value) * 0.1;
            }
        };
        follow_slowly(&mut face.light, light);
        follow_slowly(&mut face.light_direction, light_direction);

        for (color, target) in face.skin.iter_mut().zip(skin) {
            follow_slowly(color, target);
        }

        Ok(true)
    }
}

/// Whether two crops are around the same face.
fn same(a: Region, b: Region) -> bool {
    let apart = (a.center[0] - b.center[0]).hypot(a.center[1] - b.center[1]);

    // Crops are half as large again as their face.
    apart < a.size.max(b.size) * 0.3
}

fn tensor(rgba: &[u8], edge: usize, factor: f32, offset: f32) -> Result<Tensor, String> {
    if rgba.len() != edge * edge * 4 {
        return Err(format!("expected a crop of {edge} pixels"));
    }

    let mut values = Vec::with_capacity(edge * edge * 3);

    for pixel in rgba.chunks_exact(4) {
        values.extend(pixel[..3].iter().map(|&v| f32::from(v) * factor + offset));
    }

    Tensor::from_shape(&[1, edge, edge, 3], &values).map_err(|error| error.to_string())
}

fn floats(value: &TValue) -> Result<&[f32], String> {
    value
        .try_as_plain_ram()
        .and_then(|value| value.as_slice::<f32>())
        .map_err(|error| error.to_string())
}

fn sigmoid(value: f32) -> f32 {
    1.0 / (1.0 + (-value).exp())
}

/// Center of the detector's anchor: 2 per cell of a 16x16 grid, then 6 per
/// cell of an 8x8 grid.
fn anchor(index: usize) -> [f32; 2] {
    let (cell, grid) = if index < 512 {
        (index / 2, 16)
    } else {
        ((index - 512) / 6, 8)
    };

    [
        ((cell % grid) as f32 + 0.5) / grid as f32,
        ((cell / grid) as f32 + 0.5) / grid as f32,
    ]
}

/// The crop for the next frame, or none when the face left the picture.
fn region_around(landmarks: &[[f32; 3]]) -> Option<Region> {
    // Outer corners of the eyes.
    let (left, right) = (landmarks[33], landmarks[263]);
    let angle = (right[1] - left[1]).atan2(right[0] - left[0]);
    let (sin, cos) = angle.sin_cos();
    let mut low = [f32::MAX; 2];
    let mut high = [f32::MIN; 2];

    for p in landmarks {
        let turned = [cos * p[0] + sin * p[1], cos * p[1] - sin * p[0]];

        for axis in 0..2 {
            low[axis] = low[axis].min(turned[axis]);
            high[axis] = high[axis].max(turned[axis]);
        }
    }

    let center = [(low[0] + high[0]) / 2.0, (low[1] + high[1]) / 2.0];
    let size = (high[0] - low[0]).max(high[1] - low[1]) * 1.5;

    if !(0.03..4.0).contains(&size) {
        return None;
    }

    Some(Region {
        center: [
            cos * center[0] - sin * center[1],
            sin * center[0] + cos * center[1],
        ],
        size,
        angle,
    })
}

/// The crop's color around a landmark, each channel 0 to 1.
fn sample(rgba: &[u8], points: &[f32], index: usize) -> [f32; 3] {
    let at = |v: f32| (v.max(0.0) as usize).min(MESH_EDGE - 3);
    let (x, y) = (at(points[index * 3]), at(points[index * 3 + 1]));
    let mut sum = [0.0; 3];

    for dy in 0..3 {
        for dx in 0..3 {
            let start = ((y + dy) * MESH_EDGE + x + dx) * 4;

            for (channel, value) in sum.iter_mut().enumerate() {
                *value += f32::from(rgba[start + channel]) / (9.0 * 255.0);
            }
        }
    }

    sum
}

/// Color of the light and the side it comes from, from the skin's colors.
fn light(rgba: &[u8], points: &[f32], angle: f32) -> ([f32; 3], [f32; 3]) {
    let sample = |index: usize| sample(rgba, points, index);
    let brightness = |c: [f32; 3]| 0.3 * c[0] + 0.59 * c[1] + 0.11 * c[2];
    // Cheeks, forehead and chin.
    let (left, right) = (sample(50), sample(280));
    let (top, bottom) = (sample(151), sample(199));
    let mut mean = [0.0; 3];

    for i in 0..3 {
        mean[i] = (left[i] + right[i] + top[i] + bottom[i]) / 4.0;
    }

    let level = brightness(mean);
    // Skin is not gray, so only a part of its tint is taken for the light's.
    let light = mean.map(|v| {
        let tint = (v / level.max(0.02)).clamp(0.6, 1.5);

        ((0.35 + 1.15 * level) * (0.8 + 0.2 * tint)).clamp(0.3, 1.3)
    });
    let total = level.max(0.05);
    let x = ((brightness(right) - brightness(left)) / total).clamp(-1.0, 1.0);
    let y = ((brightness(top) - brightness(bottom)) / total).clamp(-0.6, 1.0) + 0.5;
    let (sin, cos) = (-angle).sin_cos();

    (
        light,
        super::maths::normalize([cos * x - sin * y, sin * x + cos * y, 1.0]),
    )
}

/// One Euro filter: steady while the face rests, quick when it moves.
#[derive(Default)]
struct Smoother {
    values: Vec<[f32; 3]>,
    speeds: Vec<[f32; 3]>,
    time: f64,
}

impl Smoother {
    fn smooth(&mut self, landmarks: &mut [[f32; 3]], face_size: f32, time: f64) {
        let elapsed = (time - self.time) as f32;
        self.time = time;

        if self.values.len() != landmarks.len() || !(0.0..0.5).contains(&elapsed) {
            self.values = landmarks.to_vec();
            self.speeds = vec![[0.0; 3]; landmarks.len()];

            return;
        }

        if elapsed == 0.0 {
            landmarks.copy_from_slice(&self.values);

            return;
        }

        let weight = |cutoff: f32| {
            let step = 2.0 * PI * cutoff * elapsed;

            step / (step + 1.0)
        };
        let speed_weight = weight(2.0);

        // One speed for the whole face, so its parts do not lag differently
        // and shimmer against each other.
        let mut motion = 0.0;

        for (i, p) in landmarks.iter().enumerate() {
            for axis in 0..3 {
                let speed = (p[axis] - self.values[i][axis]) / elapsed / face_size;
                self.speeds[i][axis] += (speed - self.speeds[i][axis]) * speed_weight;
            }

            motion += self.speeds[i][0].hypot(self.speeds[i][1]);
        }

        motion /= landmarks.len() as f32;

        for (i, p) in landmarks.iter_mut().enumerate() {
            let own = self.speeds[i][0].hypot(self.speeds[i][1]);
            let cutoff = 1.8 + 22.0 * motion.max(own * 0.6);

            for axis in 0..3 {
                let weight = weight(if axis == 2 { cutoff * 0.6 } else { cutoff });
                self.values[i][axis] += (p[axis] - self.values[i][axis]) * weight;
            }

            *p = self.values[i];
        }
    }
}
