//! The angel: a halo that floats above the head, wings that beat slowly behind
//! it, and golden glitter.

use super::maths::{add, cross, mix, normalize, scale, smoothstep, Pose, Vec3};
use super::output::Output;
use super::paint::{bare, cover, glitter, landmarks, smooth, tint, Color, Paint, UPPER_LID};
use super::solid::{occluder, Pen, Surface};
use super::tracker::Face;
use std::f32::consts::TAU;
use std::sync::OnceLock;

/// Above 1, so that it shines in the dark too.
const GOLD: Vec3 = [1.75, 1.30, 0.42];

pub fn draw(face: &Face, pose: &Pose, grown: f32, time: f32, output: &mut Output<'_>) {
    static DESIGN: OnceLock<Paint> = OnceLock::new();

    occluder(face, pose, output);
    DESIGN.get_or_init(design).draw(face, pose, grown, output);

    let mut pen = Pen {
        pose,
        aspect: face.aspect,
        output,
    };

    for side in [-1.0, 1.0] {
        wing(&mut pen, side, grown, time);
    }

    halo(&mut pen, grown, time);
}

fn halo(pen: &mut Pen<'_, '_>, grown: f32, time: f32) {
    let height = 15.0 + 0.35 * (time * 1.9).sin() + (1.0 - grown) * 8.0;
    let shape = move |u: f32, v: f32| {
        let (sin, cos) = (v * TAU).sin_cos();
        let (up, out) = (u * TAU).sin_cos();
        let radius = 5.9 + 0.52 * out;
        let p = [sin * radius, up * 0.52, cos * radius];

        // Tilted, to be seen as a ring from the front.
        [p[0], height + p[1] + p[2] * 0.20, -2.5 + p[2] * 0.95]
    };

    pen.surface(12, 56, shape, |u, v| {
        let light = 0.85 + 0.15 * (v * TAU * 3.0 + time * 2.0).sin();

        Surface {
            color: mix(
                scale(GOLD, light),
                [2.0, 1.8, 1.2],
                0.25 * (u * TAU).sin().max(0.0),
            ),
            gloss: 0.7,
            fur: 0.0,
        }
    });
}

fn wing(pen: &mut Pen<'_, '_>, side: f32, grown: f32, time: f32) {
    let beat = 0.10 * (time * 2.4).sin();

    // Three rows of feathers: the longest ones lie at the back.
    for (row, (count, length, width)) in [(7, 11.5, 1.35), (6, 8.0, 1.25), (5, 4.8, 1.15)]
        .into_iter()
        .enumerate()
    {
        for i in 0..count {
            let t = i as f32 / (count - 1) as f32;
            // From down beside the neck to steeply up.
            let angle = -0.55 + 1.75 * t + beat * (0.4 + t);
            let length = length * (0.72 + 0.28 * t) * grown;
            let along = [angle.cos() * side, angle.sin(), -0.12];
            let root = [
                (6.6 + 1.6 * t) * side,
                -5.0 + 3.6 * t,
                -6.5 + 0.7 * row as f32 + 0.05 * i as f32,
            ];
            feather(pen, root, normalize(along), length, width * grown);
        }
    }
}

fn feather(pen: &mut Pen<'_, '_>, root: Vec3, along: Vec3, length: f32, width: f32) {
    let across = normalize(cross([0.0, 0.0, 1.0], along));
    let shape = move |u: f32, v: f32| {
        let (sin, cos) = (v * TAU).sin_cos();
        let u = u.clamp(0.0, 1.0);
        // Widest near its round tip, which hangs a little.
        let profile = (smoothstep(-0.3, 0.7, u) * (1.0 - u.powi(4)))
            .max(0.0)
            .sqrt()
            * width;
        let center = add(root, scale(along, u * length));

        add(
            add(center, scale(across, cos * profile)),
            [0.0, -0.10 * length * u * u, sin * 0.22 * profile.min(1.0)],
        )
    };

    pen.surface(10, 8, shape, |u, v| {
        let edge = (v * TAU).cos().abs();

        Surface {
            color: mix(
                [0.93, 0.94, 0.96],
                [0.52, 0.59, 0.78],
                0.75 * edge * edge * (0.4 + 0.6 * u),
            ),
            gloss: 0.12,
            fur: 0.0,
        }
    });
}

fn design() -> Paint {
    let mut paint = Paint::default();
    let gold = |amount: f32| Color {
        glitter: amount,
        ..cover([1.0, 0.72, 0.42])
    };

    paint.skin(tint([1.07, 1.04, 1.0]), 1, |p| bare(p, false));

    for (eye, side) in [(0, -1.0), (1, 1.0)] {
        paint.spot(
            [4.9 * side, 0.1],
            |angle| {
                [
                    angle.cos() * 2.2,
                    angle.sin() * 1.3 + angle.cos() * 0.5 * side,
                ]
            },
            0.8,
            tint([1.08, 0.80, 0.80]),
            0.6,
        );
        paint.spot(
            [4.6 * side, 0.9],
            |angle| {
                [
                    angle.cos() * 2.3,
                    angle.sin() * 1.0 + angle.cos() * 0.5 * side,
                ]
            },
            0.6,
            glitter(1.4),
            1.0,
        );
        let crease = smooth(
            &[[5.4, 3.3], [4.5, 3.95], [3.2, 4.1], [2.1, 3.8], [1.5, 2.9]],
            side,
            9,
        );
        paint.between(&landmarks(&UPPER_LID[eye]), &crease, 4, |_, up| {
            (gold(0.9), 0.75 * (1.0 - up))
        });
    }

    paint
}
