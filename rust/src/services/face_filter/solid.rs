//! What the 3D filters are built with.
//!
//! Everything is built in the head's own space (centimeters, y up, z to the
//! viewer), then placed with the head's pose. An invisible head in the same
//! space hides what lies behind the real one.

use super::maths::{add, cross, dot, mix, normalize, scale, sub, Pose, Vec3};
use super::output::{Output, SOLID_VERTEX};
use super::tracker::{canonical, Face};
use std::f32::consts::{PI, TAU};

const UPPER_LIP: usize = 13;
const LOWER_LIP: usize = 14;
const FOREHEAD: usize = 10;
const CHIN: usize = 152;

#[derive(Clone, Copy)]
pub struct Surface {
    pub color: Vec3,
    pub gloss: f32,
    /// 0 to 1, how long the fur is.
    pub fur: f32,
}

fn landmark(face: &Face, index: usize) -> Vec3 {
    let p = face.landmarks[index];

    [p[0], -p[1], -p[2]]
}

/// A landmark in the head's space.
pub fn in_head(face: &Face, pose: &Pose, index: usize) -> Vec3 {
    let p = sub(landmark(face, index), pose.translation);

    scale(pose.to_head(p), 1.0 / pose.scale)
}

/// How far a landmark is from where the average face has it.
pub fn shift(face: &Face, pose: &Pose, index: usize) -> Vec3 {
    sub(in_head(face, pose, index), canonical().vertices[index])
}

/// The gap between the lips, as a part of the face's height.
pub fn mouth_open(face: &Face) -> f32 {
    let gap = sub(landmark(face, UPPER_LIP), landmark(face, LOWER_LIP));
    let height = sub(landmark(face, FOREHEAD), landmark(face, CHIN));

    gap[0].hypot(gap[1]) / height[0].hypot(height[1]).max(1e-4)
}

/// A soft shadow on the skin around a place on the head.
pub fn shadow(pose: &Pose, center: Vec3, radius: [f32; 2], strength: f32, output: &mut Output<'_>) {
    let roll = -pose.rotation[1][0].atan2(pose.rotation[0][0]);
    let p = pose.point(center);
    output.shadow(
        [p[0], -p[1]],
        radius.map(|r| r * pose.scale),
        strength,
        roll,
    );
}

/// A tube along `spine` with the given half width at each place.
pub fn tube(
    spine: [Vec3; 5], width: impl Fn(f32) -> f32 + Copy,
) -> impl Fn(f32, f32) -> Vec3 + Copy {
    move |u, v| {
        let u = u.clamp(0.0, 1.0);
        let center = curve(&spine, u);
        let along = normalize(sub(
            curve(&spine, (u + 0.01).min(1.0)),
            curve(&spine, (u - 0.01).max(0.0)),
        ));
        let side = if along[1].abs() > 0.9 {
            [1.0, 0.0, 0.0]
        } else {
            [0.0, 1.0, 0.0]
        };
        let across = normalize(cross(along, side));
        let up = cross(across, along);
        // Round at both ends.
        let end = (1.0 - (2.0 * u - 1.0).abs().powi(12)).max(0.0).sqrt();
        let (sin, cos) = (v * TAU).sin_cos();
        let width = width(u) * end;

        add(
            center,
            add(scale(across, cos * width), scale(up, sin * width)),
        )
    }
}

/// The real head: its mesh in front and an ellipsoid for the skull.
pub fn occluder(face: &Face, pose: &Pose, output: &mut Output<'_>) {
    for triangle in &canonical().triangles {
        for &i in triangle {
            let p = face.landmarks[usize::from(i)];
            output.occluder([p[0] / face.aspect, p[1], -p[2]]);
        }
    }

    let (rows, columns) = (12, 20);
    let at = |row: usize, column: usize| {
        let n = sphere(row as f32 / rows as f32, column as f32 / columns as f32);
        // Stays below the mesh everywhere, also in the hollows of the cheeks.
        let p = pose.point([n[0] * 7.0, 1.0 + n[1] * 8.9, -3.0 + n[2] * 6.6]);

        [p[0] / face.aspect, -p[1], p[2]]
    };

    for row in 0..rows {
        for column in 0..columns {
            for (r, c) in QUAD {
                output.occluder(at(row + r, column + c));
            }
        }
    }
}

/// Two triangles of a grid cell, as (row, column) offsets.
const QUAD: [(usize, usize); 6] = [(0, 0), (1, 0), (0, 1), (0, 1), (1, 0), (1, 1)];

/// A point on the unit sphere; u runs from bottom to top, v around.
pub fn sphere(u: f32, v: f32) -> Vec3 {
    let (sin, cos) = (u * PI).sin_cos();
    let (around_sin, around_cos) = (v * TAU).sin_cos();

    [sin * around_sin, -cos, sin * around_cos]
}

pub struct Pen<'a, 'b> {
    pub pose: &'a Pose,
    pub aspect: f32,
    pub output: &'a mut Output<'b>,
}

impl Pen<'_, '_> {
    /// Draws the closed surface `shape(u, v)`, u and v each from 0 to 1.
    pub fn surface(
        &mut self, rows: usize, columns: usize, shape: impl Fn(f32, f32) -> Vec3,
        look: impl Fn(f32, f32) -> Surface,
    ) {
        // Which way round a shape runs differs, so its middle tells outside
        // from inside.
        let outward = sub(shape(0.5, 0.0), shape(0.5, 0.5));
        let flip = dot(raw_normal(&shape, 0.5, 0.0), outward) < 0.0;
        let mut vertices = Vec::with_capacity((rows + 1) * (columns + 1));

        for row in 0..=rows {
            for column in 0..=columns {
                let u = row as f32 / rows as f32;
                let v = column as f32 / columns as f32;
                vertices.push(self.vertex(u, v, &shape, flip, look(u, v)));
            }
        }

        for row in 0..rows {
            for column in 0..columns {
                for (r, c) in QUAD {
                    self.output
                        .solid(&vertices[(row + r) * (columns + 1) + column + c]);
                }
            }
        }
    }

    fn vertex(
        &self, u: f32, v: f32, shape: &impl Fn(f32, f32) -> Vec3, flip: bool, surface: Surface,
    ) -> [f32; SOLID_VERTEX] {
        let normal = scale(raw_normal(shape, u, v), if flip { -1.0 } else { 1.0 });

        // Fur grows where it is on the skin, whatever the shape does.
        self.place(shape(u, v), normal, [u * 40.0, v * 40.0], surface)
    }

    /// A vertex from the head's space, ready to draw.
    pub fn place(
        &self, local: Vec3, normal: Vec3, fur_place: [f32; 2], surface: Surface,
    ) -> [f32; SOLID_VERTEX] {
        let normal = self.pose.direction(normal);
        let p = self.pose.point(local);

        [
            p[0] / self.aspect,
            -p[1],
            p[2],
            normal[0],
            normal[1],
            normal[2],
            surface.color[0],
            surface.color[1],
            surface.color[2],
            fur_place[0],
            fur_place[1],
            local[2],
            surface.gloss,
            surface.fur,
        ]
    }
}

fn raw_normal(shape: &impl Fn(f32, f32) -> Vec3, u: f32, v: f32) -> Vec3 {
    const STEP: f32 = 0.004;

    // The poles are single points, so the normal is taken next to them.
    let u = u.clamp(0.02, 0.98);
    let along = sub(shape(u + STEP, v), shape(u - STEP, v));
    let around = sub(shape(u, v + STEP), shape(u, v - STEP));

    normalize(cross(around, along))
}

pub fn curve(points: &[Vec3; 5], t: f32) -> Vec3 {
    // De Casteljau.
    let mut p = *points;

    for left in (1..5).rev() {
        for i in 0..left {
            p[i] = mix(p[i], p[i + 1], t);
        }
    }

    p[0]
}
