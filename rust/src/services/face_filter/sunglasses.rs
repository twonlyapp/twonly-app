//! Mirrored sunglasses and a striped cap with a propeller on top, which turns
//! faster when the mouth opens.

use super::maths::{add, mix, normalize, scale, smoothstep, Pose, Spring, Vec3};
use super::output::Output;
use super::solid::{mouth_open, occluder, shadow, shift, sphere, tube, Pen, Surface};
use super::tracker::Face;
use std::f32::consts::{PI, TAU};

const NOSE_BRIDGE: usize = 6;

const BLACK: Vec3 = [0.025, 0.025, 0.03];
const RED: Vec3 = [0.86, 0.13, 0.14];
const YELLOW: Vec3 = [0.98, 0.76, 0.12];
const BLUE: Vec3 = [0.10, 0.38, 0.82];
const GREEN: Vec3 = [0.13, 0.64, 0.33];

/// The cap's panels; the cap shows two rounds of them.
const PANELS: [Vec3; 4] = [RED, YELLOW, BLUE, GREEN];

/// Half the size of a lens, and its middle, for the right one.
const LENS: [f32; 2] = [2.95, 2.25];
const LENS_AT: [f32; 2] = [3.45, 2.25];

/// Middle of the cap's rim and half its size.
const CAP: Vec3 = [0.0, 8.3, -2.7];
const CAP_SIZE: Vec3 = [9.5, 8.6, 9.3];

#[derive(Default)]
pub struct Sunglasses {
    angle: f32,
    speed: Spring,
}

impl Sunglasses {
    pub fn draw(
        &mut self, face: &Face, pose: &Pose, grown: f32, elapsed: f32, output: &mut Output<'_>,
    ) {
        // More would look like turning backwards at the camera's frame rate.
        let target = 3.5 + 17.0 * smoothstep(0.03, 0.14, mouth_open(face));
        let speed = self.speed.step(target, 12.0, 6.0, elapsed);
        self.angle = (self.angle + speed * elapsed) % TAU;

        let mut nose = shift(face, pose, NOSE_BRIDGE);
        nose[0] = 0.0;
        // They drop onto the nose, and the cap onto the head.
        let drop = 1.0 - grown;
        let glasses = add(nose, [0.0, drop * 9.0, drop * 2.0]);
        let cap = [0.0, drop * 10.0, 0.0];

        let strength = grown.clamp(0.0, 1.0);
        shadow(
            pose,
            add([0.0, 0.9, 5.0], nose),
            [6.8, 2.2],
            0.32 * strength,
            output,
        );
        shadow(pose, [0.0, 7.4, 4.6], [8.0, 1.9], 0.42 * strength, output);
        occluder(face, pose, output);

        let mut pen = Pen {
            pose,
            aspect: face.aspect,
            output,
        };
        // What the lenses mirror moves as the head turns.
        let turn = pose.rotation[0][2] * 9.0 + pose.rotation[1][2] * 4.0;

        for side in [-1.0, 1.0] {
            lens(&mut pen, side, glasses, turn);
            frame(&mut pen, side, glasses);
        }

        bridge(&mut pen, glasses);
        draw_cap(&mut pen, cap);
        propeller(&mut pen, cap, self.angle);
    }
}

/// A place on a lens's outline or, with a smaller `size`, inside of it:
/// flat along the brow, round below and higher on the outside.
fn on_lens(side: f32, angle: f32, size: f32) -> [f32; 2] {
    let (sin, cos) = angle.sin_cos();
    let soften = |v: f32| v.signum() * v.abs().powf(0.72);
    let (x, y) = (soften(cos) * size, soften(sin) * size);
    let narrow = 1.0 - 0.13 * (1.0 - y) * 0.5;

    [
        (LENS_AT[0] + x * LENS[0] * narrow) * side,
        LENS_AT[1] + y * LENS[1] + 0.28 * x,
    ]
}

/// The glasses bend around the face.
fn bend(x: f32) -> f32 {
    6.55 - 0.042 * x * x
}

fn lens(pen: &mut Pen<'_, '_>, side: f32, at: Vec3, turn: f32) {
    let shape = move |u: f32, v: f32| {
        // From the back through the edge to the front.
        let (size, depth) = ((u * PI).sin(), -(u * PI).cos());
        let [x, y] = on_lens(side, v * TAU, size);

        add(at, [x, y, bend(x) + depth * 0.3])
    };

    pen.surface(22, 40, shape, |u, v| {
        let [x, y] = on_lens(side, v * TAU, (u * PI).sin());
        let height = (y - LENS_AT[1]) / LENS[1] * 0.5 + 0.5;
        // An evening sky.
        let low = mix(
            [1.0, 0.72, 0.20],
            [0.98, 0.30, 0.32],
            smoothstep(0.0, 0.42, height),
        );
        let sky = mix(low, [0.22, 0.12, 0.62], smoothstep(0.38, 0.95, height));
        let across = (x - LENS_AT[0] * side) * 0.8 + (y - LENS_AT[1]) * 0.6 + turn;
        let band = |from: f32, width: f32| {
            smoothstep(from - 0.5, from, across)
                * (1.0 - smoothstep(from + width, from + width + 0.5, across))
        };

        Surface {
            color: mix(
                sky,
                [1.0; 3],
                0.6 * band(-0.9, 0.75) + 0.4 * band(0.35, 0.2),
            ),
            gloss: 1.0,
            fur: 0.0,
        }
    });
}

fn frame(pen: &mut Pen<'_, '_>, side: f32, at: Vec3) {
    let shape = move |u: f32, v: f32| {
        let angle = v * TAU;
        let [x, y] = on_lens(side, angle, 1.0);
        let around = (u - 0.5) * TAU;
        // Thicker along the brow.
        let width = 0.34 + 0.16 * smoothstep(-0.2, 0.8, angle.sin());
        let out = normalize([angle.cos() * side, angle.sin(), 0.0]);

        add(
            at,
            add(
                [x, y, bend(x)],
                add(
                    scale(out, around.cos() * width),
                    [0.0, 0.0, around.sin() * 0.42],
                ),
            ),
        )
    };

    pen.surface(8, 44, shape, |_, _| glossy(BLACK));

    // The arm to the ear.
    let hinge = LENS_AT[0] + LENS[0];
    let arm = [
        [hinge, 3.4, bend(hinge) + 0.1],
        [hinge + 0.9, 3.5, bend(hinge) - 0.2],
        [8.1, 3.3, 1.8],
        [8.2, 3.0, -1.0],
        [8.0, 2.2, -4.0],
    ]
    .map(|p| add(at, [p[0] * side, p[1], p[2]]));

    pen.surface(14, 10, tube(arm, |_| 0.36), |_, _| glossy(BLACK));
}

fn bridge(pen: &mut Pen<'_, '_>, at: Vec3) {
    let spine = [
        [-1.0, 2.9, 6.5],
        [-0.5, 3.3, 6.7],
        [0.0, 3.5, 6.8],
        [0.5, 3.3, 6.7],
        [1.0, 2.9, 6.5],
    ]
    .map(|p| add(at, p));

    pen.surface(8, 10, tube(spine, |_| 0.34), |_, _| glossy(BLACK));
}

fn draw_cap(pen: &mut Pen<'_, '_>, at: Vec3) {
    // The rim is a little higher over the forehead than in the neck.
    let tilt = |z: f32| 0.01 * (z - CAP[2]);
    let dome = move |u: f32, v: f32| {
        let (height, out) = (u.clamp(0.0, 1.0) * PI * 0.5).sin_cos();
        let (sin, cos) = (v * TAU).sin_cos();
        // The panels bulge between their seams.
        let bulge = 1.0 + 0.025 * (v * TAU * 4.0).sin().abs() * out;
        let z = CAP[2] + cos * out * CAP_SIZE[2] * bulge;

        add(
            at,
            [
                sin * out * CAP_SIZE[0] * bulge,
                CAP[1] + height * CAP_SIZE[1] + tilt(z) * out,
                z,
            ],
        )
    };

    pen.surface(12, 64, dome, |_, v| {
        let place = v * 8.0;
        let seam = 0.5 - (place.fract() - 0.5).abs();
        let color = PANELS[place as usize % PANELS.len()];

        Surface {
            color: scale(color, 0.55 + 0.45 * smoothstep(0.0, 0.13, seam)),
            gloss: 0.12,
            fur: 0.0,
        }
    });

    let rim = move |u: f32, v: f32| {
        let (sin, cos) = (v * TAU).sin_cos();
        let around = (u - 0.5) * TAU;
        let out = 1.0 + around.cos() * 0.055;
        let z = CAP[2] + cos * CAP_SIZE[2] * out;

        add(
            at,
            [
                sin * CAP_SIZE[0] * out,
                CAP[1] + tilt(z) + around.sin() * 0.75,
                z,
            ],
        )
    };

    pen.surface(8, 48, rim, |_, _| Surface {
        color: scale(BLUE, 0.7),
        gloss: 0.1,
        fur: 0.0,
    });
}

fn propeller(pen: &mut Pen<'_, '_>, at: Vec3, angle: f32) {
    let top = add(at, [CAP[0], CAP[1] + CAP_SIZE[1], CAP[2]]);
    let ball = |center: Vec3, size: Vec3| {
        move |u: f32, v: f32| {
            let n = sphere(u, v);

            add(center, [n[0] * size[0], n[1] * size[1], n[2] * size[2]])
        }
    };

    pen.surface(8, 14, ball(top, [1.1, 0.5, 1.1]), |_, _| glossy(YELLOW));
    pen.surface(
        8,
        10,
        ball(add(top, [0.0, 1.2, 0.0]), [0.26, 1.3, 0.26]),
        |_, _| glossy(BLACK),
    );
    pen.surface(
        10,
        14,
        ball(add(top, [0.0, 2.4, 0.0]), [0.62; 3]),
        |_, _| glossy(YELLOW),
    );

    let (sin, cos) = angle.sin_cos();

    for (side, color) in [(1.0, RED), (-1.0, BLUE)] {
        let blade = move |u: f32, v: f32| {
            let n = sphere(u, v);
            let along = (n[0] * 0.5 + 0.5) * 5.6 + 0.3;
            let width = 1.25 * smoothstep(-0.6, 3.6, along);
            // Pitched, like a real one.
            let (across, up) = (n[2] * width, n[1] * 0.16 + n[2] * width * 0.42);
            let (x, z) = (along * side, across * side);

            add(top, [x * cos + z * sin, 2.4 + up, z * cos - x * sin])
        };

        pen.surface(14, 20, blade, move |_, _| glossy(color));
    }
}

fn glossy(color: Vec3) -> Surface {
    Surface {
        color,
        gloss: 0.8,
        fur: 0.0,
    }
}
