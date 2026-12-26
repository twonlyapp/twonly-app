//! What the platform renderers draw, as one flat list of `f32`.
//!
//! The layout is shared with `FaceFilterRenderer.kt` and
//! `FaceFilterRenderer.swift`; change all three together.
//!
//! | Offset | Content |
//! |---|---|
//! | 0 | 1 when a face was found |
//! | 1 | vertices of the occluder |
//! | 2 | vertices of the solid |
//! | 3 | fur length in picture heights |
//! | 4..7 | light color |
//! | 7..10 | light direction (x right, y up, z to the viewer) |
//! | 10 | how the solid is drawn: 0 opaque with fur, 1 see-through, 2 with the camera's picture on it |
//! | 11 | how many people were found, also when that is too few to draw anything |
//! | 16..48 | 4 warps of 8: center x, y (picture heights), cos, sin, radius x, y, amount, used |
//! | 48..72 | 4 shadows of 6: center x, y, radius x, y, strength, angle |
//! | 72.. | occluder (x, y, z), solid (14 each) |
//!
//! A warp enlarges what is in its middle, or shrinks it with a negative amount.
//! `used` is 0 after the last one. A solid vertex is position, normal, color, texture position, gloss, fur.
//! Gloss below zero stands for thin hair with skin in between: -1 for none to -2
//! for dense. With the camera's picture on it, a solid's texture position is a
//! place in the picture, color is multiplied, normal is added, gloss is the
//! brightness from which on all of it is added, and fur is the opacity.

use super::tracker::Face;

pub const HEADER: usize = 72;
pub const WARPS: usize = 16;
pub const MAX_WARPS: usize = 4;
pub const SHADOWS: usize = 48;
pub const MAX_SHADOWS: usize = 4;
pub const SOLID_VERTEX: usize = 14;

/// Large enough for every filter; the renderers allocate this many `f32`.
pub const CAPACITY: usize = 480_000;

pub struct Output<'a> {
    data: &'a mut [f32],
    length: usize,
    warps: usize,
    shadows: usize,
}

impl<'a> Output<'a> {
    pub fn new(data: &'a mut [f32]) -> Self {
        assert!(data.len() >= HEADER);

        Self {
            data,
            length: HEADER,
            warps: 0,
            shadows: 0,
        }
    }

    pub(super) fn clear(&mut self) {
        self.data[..HEADER].fill(0.0);
        self.length = HEADER;
        self.warps = 0;
        self.shadows = 0;
    }

    pub(super) fn set_face(&mut self, face: &Face) {
        self.data[0] = 1.0;
        self.data[4..7].copy_from_slice(&face.light);
        self.data[7..10].copy_from_slice(&face.light_direction);
    }

    pub(super) fn set_fur(&mut self, length: f32) {
        self.data[3] = length;
    }

    pub(super) fn set_see_through(&mut self) {
        self.data[10] = 1.0;
    }

    pub(super) fn set_picture(&mut self) {
        self.data[10] = 2.0;
    }

    pub(super) fn set_people(&mut self, count: usize) {
        self.data[11] = count as f32;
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
        debug_assert!(self.data[2] == 0.0);
        self.push(1, &vertex);
    }

    pub(super) fn solid(&mut self, vertex: &[f32; SOLID_VERTEX]) {
        self.push(2, vertex);
    }

    fn push(&mut self, counter: usize, vertex: &[f32]) {
        let end = self.length + vertex.len();

        if end > self.data.len() {
            debug_assert!(false, "face filter output is full");
            return;
        }

        self.data[self.length..end].copy_from_slice(vertex);
        self.length = end;
        self.data[counter] += 1.0;
    }
}
