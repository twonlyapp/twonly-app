//! The clown: a white face with a painted smile, a red nose, curls and a hat
//! that is too small.

use super::maths::{add, scale, smoothstep, Pose, Vec3};
use super::output::Output;
use super::paint::{around_eye, bare, cover, mouth, ring, smooth, Anchor, Paint, LIPS};
use super::solid::{occluder, shadow, shift, sphere, Pen, Surface};
use super::tracker::Face;
use std::sync::OnceLock;

const NOSE_TIP: usize = 4;

const WHITE: Vec3 = [0.97, 0.95, 0.92];
const RED: Vec3 = [0.86, 0.06, 0.07];
const BLUE: Vec3 = [0.10, 0.40, 0.90];
const BLACK: Vec3 = [0.03, 0.03, 0.04];
const ORANGE: Vec3 = [1.0, 0.36, 0.05];

/// The curls on one side: middle and size.
const CURLS: [([f32; 3], f32); 6] = [
    ([8.9, -1.8, -3.4], 2.7),
    ([10.2, 1.8, -3.6], 3.1),
    ([10.4, 5.8, -3.8], 3.2),
    ([8.8, 9.4, -3.8], 3.1),
    ([5.7, 11.6, -4.0], 2.9),
    ([2.2, 12.6, -4.6], 2.7),
];

pub fn draw(face: &Face, pose: &Pose, grown: f32, output: &mut Output<'_>) {
    static DESIGN: OnceLock<Paint> = OnceLock::new();
    let nose = shift(face, pose, NOSE_TIP);

    output.set_fur(1.0 * pose.scale * grown);
    shadow(
        pose,
        add([0.0, -1.0, 7.0], nose),
        [2.4, 2.2],
        0.35 * grown.clamp(0.0, 1.0),
        output,
    );
    occluder(face, pose, output);
    DESIGN.get_or_init(design).draw(face, pose, grown, output);

    let mut pen = Pen {
        pose,
        aspect: face.aspect,
        output,
    };

    ball(&mut pen, add([0.0, -0.4, 8.1], nose), 1.75 * grown, |_| {
        Surface {
            color: RED,
            gloss: 1.0,
            fur: 0.0,
        }
    });

    for (center, size) in CURLS {
        for side in [-1.0, 1.0] {
            let center = [center[0] * side, center[1], center[2]];
            // Rows of small locks.
            let look = |n: Vec3| Surface {
                color: scale(
                    ORANGE,
                    0.86 + 0.14 * (n[1] * 11.0).sin() * (n[0] * 9.0 + n[2] * 9.0).sin(),
                ),
                gloss: 0.08,
                fur: 1.0,
            };
            ball(&mut pen, center, size * grown, look);
        }
    }

    hat(&mut pen, grown);
}

fn ball(pen: &mut Pen<'_, '_>, center: Vec3, size: f32, look: impl Fn(Vec3) -> Surface) {
    let shape = move |u: f32, v: f32| add(center, scale(sphere(u, v), size));

    pen.surface(10, 14, shape, |u, v| look(sphere(u, v)));
}

fn hat(pen: &mut Pen<'_, '_>, grown: f32) {
    let drop = (1.0 - grown) * 9.0;
    // Askew.
    let place = move |p: Vec3| {
        let (sin, cos) = (-0.24_f32).sin_cos();

        [
            2.4 + p[0] * cos - p[1] * sin,
            13.9 + drop + p[0] * sin + p[1] * cos,
            -2.2 + p[2],
        ]
    };
    let crown = move |u: f32, v: f32| {
        let n = sphere(u, v);

        place([n[0] * 3.0, 0.4 + n[1].max(-0.1) * 4.2, n[2] * 3.0])
    };
    let brim = move |u: f32, v: f32| {
        let n = sphere(u, v);

        place([n[0] * 4.7, n[1] * 0.38 + 0.12 * n[0] * n[0], n[2] * 4.7])
    };

    pen.surface(18, 24, crown, |u, v| {
        let height = sphere(u, v)[1];
        let band = smoothstep(0.03, 0.06, height) * smoothstep(0.34, 0.31, height);

        Surface {
            color: if band > 0.5 {
                [0.98, 0.78, 0.10]
            } else {
                [0.10, 0.56, 0.24]
            },
            gloss: 0.15,
            fur: 0.0,
        }
    });
    pen.surface(10, 32, brim, |_, _| Surface {
        color: [0.09, 0.50, 0.21],
        gloss: 0.12,
        fur: 0.0,
    });
}

fn design() -> Paint {
    let mut paint = Paint::default();

    paint.mask(cover(WHITE), |p| 0.94 * bare(p, false));

    for (eye, side) in [(0, -1.0), (1, 1.0)] {
        // Tall diamonds with the eyes in the middle.
        let lids = around_eye(eye);
        let edge: Vec<Anchor> = lids
            .iter()
            .map(|anchor| {
                let [x, y] = anchor.resting();
                let (out, up) = ((x * side - 3.15) / 1.25, (y - 2.65) / 0.35);
                let length = (out.abs() + up.abs()).max(1e-3);

                Anchor::at([
                    side * (3.15 + out / length * 1.65),
                    2.75 + up / length * if up > 0.0 { 3.6 } else { 2.9 },
                ])
            })
            .collect();
        paint.between(&lids, &edge, 5, |_, out| {
            (cover(BLUE), 0.95 * smoothstep(1.0, 0.86, out))
        });
        paint.line(
            &smooth(&[[1.5, 6.3], [2.6, 7.2], [4.0, 7.2], [5.2, 6.1]], side, 16),
            |t| 0.27 * smoothstep(0.0, 0.3, t) * smoothstep(1.0, 0.7, t) + 0.03,
            cover(BLACK),
            0.95,
        );
        paint.spot(
            [5.35 * side, -0.7],
            |angle| [angle.cos() * 1.25, angle.sin() * 1.25],
            0.25,
            cover([0.95, 0.25, 0.30]),
            0.95,
        );
    }

    // A smile much larger than the lips, with a dark edge.
    let lips = ring(&LIPS);
    let smile = |size: f32| -> Vec<Anchor> {
        lips.iter()
            .map(|anchor| {
                let [x, y] = anchor.resting();
                let x = x * 1.75 * size;
                let y = -4.35 + (y + 4.35) * size * if y > -4.35 { 1.25 } else { 1.75 };

                Anchor::at([x, y + 0.085 * x * x - 0.2])
            })
            .collect()
    };
    let (red, dark) = (smile(1.0), smile(1.13));
    paint.between(&lips, &dark, 5, |_, out| {
        (cover(BLACK), smoothstep(1.0, 0.9, out))
    });
    paint.between(&lips, &red, 5, |_, out| {
        (cover(RED), smoothstep(1.0, 0.92, out))
    });
    paint.between(&lips, &mouth(), 3, |_, _| (cover(RED), 1.0));
    paint
}

/// All curls are around the head, not in front of the face.
#[cfg(test)]
#[test]
fn curls_leave_the_face_free() {
    for (center, size) in CURLS {
        assert!(center[0].hypot(center[1] - 1.0) > 8.0);
        assert!(center[2] + size < 1.0);
    }
}
