//! What the platform renderers draw, as one flat list of `f32`.
//!
//! The layout is shared with `FaceFilterRenderer.kt` and
//! `FaceFilterRenderer.swift`; change all three together.
//!
//! | Offset | Content |
//! |---|---|
//! | 0 | how many people to draw something on, 0 when the picture stays as it is |
//! | 1 | how the solids are drawn: 0 opaque with fur, 1 see-through, 2 with the camera's picture on them |
//! | 2 | how many people were found, also when that is too few to draw anything |
//! | 4..14, 14..24 | per person, see below |
//! | 24..88 | 8 warps of 8: center x, y (picture heights), cos, sin, radius x, y, amount, used |
//! | 88..136 | 8 shadows of 6: center x, y, radius x, y, strength, angle |
//! | 136.. | per person: occluder (x, y, z), paint (14 each), solid (14 each) |
//!
//! | Per person | Content |
//! |---|---|
//! | 0 | vertices of the occluder |
//! | 1 | vertices of the solid |
//! | 2 | fur length in picture heights |
//! | 3..6 | light color |
//! | 6..9 | light direction (x right, y up, z to the viewer) |
//! | 9 | vertices of the paint on the skin |
//!
//! Every occluder is drawn before the first solid, so people hide each other.
//! Paint comes before the solids and hides nothing. A paint vertex is position,
//! (1 to multiply the picture, 0 to cover it or 2 for glitter only, glitter, turn of the head), color,
//! place on the average face, 0, brightness of the skin, opacity.
//!
//! A warp enlarges what is in its middle, or shrinks it with a negative amount.
//! `used` is 0 after the last one. A solid vertex is position, normal, color, texture position, gloss, fur.
//! Gloss below zero stands for thin hair with skin in between: -1 for none to -2
//! for dense. With the camera's picture on it, a solid's texture position is a
//! place in the picture, color is multiplied, normal is added, gloss is the
//! brightness from which on all of it is added, and fur is the opacity.

use super::tracker::Face;

pub const MAX_PEOPLE: usize = 2;
pub const PEOPLE: usize = 4;
pub const PERSON: usize = 10;
pub const WARPS: usize = 24;
pub const MAX_WARPS: usize = 8;
pub const SHADOWS: usize = 88;
pub const MAX_SHADOWS: usize = 8;
pub const HEADER: usize = 136;
pub const SOLID_VERTEX: usize = 14;

/// Large enough for every filter on two people; the renderers allocate this many `f32`.
pub const CAPACITY: usize = 960_000;

/// Where a person is in front of or behind another one.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub(super) enum Layer {
    Only,
    Front,
    Back,
}

pub struct Output<'a> {
    data: &'a mut [f32],
    /// Where the numbers of the person being drawn start.
    person: usize,
    layer: Layer,
    length: usize,
    warps: usize,
    shadows: usize,
}

impl<'a> Output<'a> {
    pub fn new(data: &'a mut [f32]) -> Self {
        assert!(data.len() >= HEADER);

        Self {
            data,
            person: PEOPLE,
            layer: Layer::Only,
            length: HEADER,
            warps: 0,
            shadows: 0,
        }
    }

    pub(super) fn clear(&mut self) {
        self.data[..HEADER].fill(0.0);
        self.person = PEOPLE;
        self.layer = Layer::Only;
        self.length = HEADER;
        self.warps = 0;
        self.shadows = 0;
    }

    /// What is drawn from here on belongs to this face.
    pub(super) fn add_person(&mut self, face: &Face, layer: Layer) {
        let index = self.data[0] as usize;
        assert!(index < MAX_PEOPLE);

        self.data[0] += 1.0;
        self.person = PEOPLE + index * PERSON;
        self.layer = layer;
        self.data[self.person + 3..self.person + 6].copy_from_slice(&face.light);
        self.data[self.person + 6..self.person + 9].copy_from_slice(&face.light_direction);
    }

    pub(super) fn set_fur(&mut self, length: f32) {
        self.data[self.person + 2] = length;
    }

    pub(super) fn set_see_through(&mut self) {
        self.data[1] = 1.0;
    }

    pub(super) fn set_picture(&mut self) {
        self.data[1] = 2.0;
    }

    pub(super) fn set_people(&mut self, count: usize) {
        self.data[2] = count as f32;
    }

    pub(super) fn warp(&mut self, center: [f32; 2], angle: f32, radius: [f32; 2], amount: f32) {
        if self.warps == MAX_WARPS || radius[0] <= 0.0 || radius[1] <= 0.0 {
            return;
        }

        let at = WARPS + self.warps * 8;
        self.data[at..at + 8].copy_from_slice(&[
            center[0],
            center[1],
            angle.cos(),
            angle.sin(),
            radius[0],
            radius[1],
            amount,
            1.0,
        ]);
        self.warps += 1;
    }

    pub(super) fn shadow(&mut self, center: [f32; 2], radius: [f32; 2], strength: f32, angle: f32) {
        if self.shadows == MAX_SHADOWS {
            return;
        }

        let at = SHADOWS + self.shadows * 6;
        self.data[at..at + 6]
            .copy_from_slice(&[center[0], center[1], radius[0], radius[1], strength, angle]);
        self.shadows += 1;
    }

    pub(super) fn occluder(&mut self, vertex: [f32; 3]) {
        // The parts follow each other, so they have to be written in order.
        debug_assert!(self.data[self.person + 1] == 0.0 && self.data[self.person + 9] == 0.0);
        self.push(0, &vertex);
    }

    pub(super) fn paint(&mut self, vertex: &[f32; SOLID_VERTEX]) {
        debug_assert!(self.data[self.person + 1] == 0.0);
        self.push(9, vertex);
    }

    pub(super) fn solid(&mut self, vertex: &[f32; SOLID_VERTEX]) {
        self.push(1, vertex);
    }

    fn push(&mut self, counter: usize, vertex: &[f32]) {
        let end = self.length + vertex.len();

        if end > self.data.len() {
            debug_assert!(false, "face filter output is full");
            return;
        }

        self.data[self.length..end].copy_from_slice(vertex);
        // Depth is counted from each head's own middle, so everything on the
        // closer head goes in front of everything on the other one.
        let z = &mut self.data[self.length + 2];
        *z = match self.layer {
            Layer::Only => *z,
            Layer::Front => z.clamp(-1.0, 1.0) * 0.5 + 0.5,
            Layer::Back => z.clamp(-1.0, 1.0) * 0.5 - 0.5,
        };
        self.length = end;
        self.data[self.person + counter] += 1.0;
    }
}
