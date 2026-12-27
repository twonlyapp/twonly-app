//! The devil: horns, red skin, dark eyes and sharp brows.

use super::maths::{add, cross, mix, normalize, scale, smoothstep, sub, Pose, Vec3};
use super::output::Output;
use super::paint::{around_eye, bare, cover, mouth, ring, smooth, tint, Anchor, Paint, LIPS};
use super::solid::{curve, occluder, shadow, Pen, Surface};
use super::tracker::Face;
use std::f32::consts::TAU;
use std::sync::OnceLock;

const BLACK: Vec3 = [0.05, 0.01, 0.015];

pub fn draw(face: &Face, pose: &Pose, grown: f32, output: &mut Output<'_>) {
    static DESIGN: OnceLock<Paint> = OnceLock::new();

    for side in [-1.0, 1.0] {
        shadow(
            pose,
            [4.0 * side, 7.2, 3.0],
            [2.3, 1.8],
            0.45 * grown.clamp(0.0, 1.0),
            output,
        );
    }

    occluder(face, pose, output);
    DESIGN.get_or_init(design).draw(face, pose, grown, output);

    let mut pen = Pen {
        pose,
        aspect: face.aspect,
        output,
    };

    for side in [-1.0, 1.0] {
        horn(&mut pen, side, grown);
    }
}

fn horn(pen: &mut Pen<'_, '_>, side: f32, grown: f32) {
    // On the skin, so that its round end can be seen.
    let root = [3.9, 6.9, 4.4];
    let spine = [
        root,
        [5.2, 9.4, 4.4],
        [6.9, 11.8, 2.8],
        [7.6, 14.4, 1.6],
        [6.3, 17.0, 0.6],
    ]
    .map(|p| {
        let p = mix(root, p, grown);

        [p[0] * side, p[1], p[2]]
    });
    let shape = move |u: f32, v: f32| {
        let u = u.clamp(0.0, 1.0);
        // Rings around the thick end.
        let rings = 0.07 * (u * 60.0).sin() * smoothstep(0.75, 0.3, u);

        // Closed and round at its root.
        let end = (1.0 - (1.0 - u / 0.07).max(0.0).powi(2)).max(0.0).sqrt();
        let width = end * (1.55 * (1.0 - u).powf(0.75) + rings) * grown;
        let along = normalize(sub(
            curve(&spine, (u + 0.01).min(1.0)),
            curve(&spine, (u - 0.01).max(0.0)),
        ));
        let across = normalize(cross(along, [0.0, 0.0, 1.0]));
        let (sin, cos) = (v * TAU).sin_cos();

        add(
            curve(&spine, u),
            add(
                scale(across, cos * width),
                scale(cross(across, along), sin * width),
            ),
        )
    };

    pen.surface(44, 18, shape, |u, _| Surface {
        color: scale(
            mix([0.50, 0.03, 0.03], BLACK, smoothstep(0.25, 0.85, u)),
            0.8 + 0.3 * (u * 60.0).sin() * smoothstep(0.75, 0.3, u),
        ),
        gloss: 0.8,
        fur: 0.0,
    });
}

fn design() -> Paint {
    let mut paint = Paint::default();

    paint.mask(tint([1.28, 0.34, 0.28]), |p| 0.85 * bare(p, false));

    for (eye, side) in [(0, -1.0), (1, 1.0)] {
        // Dark around the eyes, drawn out to the temples.
        let lids = around_eye(eye);
        let edge: Vec<Anchor> = lids
            .iter()
            .map(|anchor| {
                let [x, y] = anchor.resting();
                let out = (x * side - 3.15) / 1.25;
                let up = (y - 2.65) / 0.35;

                Anchor::at([
                    side * (3.15 + out * 2.0 + 0.7 * out.max(0.0)),
                    2.65 + up * 1.05 + 0.9 * out.max(0.0),
                ])
            })
            .collect();
        paint.between(&lids, &edge, 5, |_, out| {
            (cover(BLACK), 0.92 * (1.0 - out).powf(0.7))
        });

        // Sharp brows.
        paint.line(
            &smooth(
                &[[0.9, 3.75], [2.6, 4.75], [4.5, 6.0], [6.4, 6.9]],
                side,
                16,
            ),
            |t| 0.52 * smoothstep(-0.25, 0.25, t) * (1.0 - t).powf(0.7) + 0.02,
            cover(BLACK),
            0.95,
        );
        // Hollow cheeks and lines beside the nose.
        paint.spot(
            [5.0 * side, -2.5],
            |angle| {
                let (sin, cos) = angle.sin_cos();

                [side * (cos * 0.9 + sin * 1.1), sin * 2.2]
            },
            0.9,
            tint([0.35, 0.18, 0.18]),
            0.75,
        );
        paint.line(
            &smooth(&[[0.5, 3.9], [0.7, 5.0], [1.2, 6.2]], side, 10),
            |t| 0.14 * (1.0 - t),
            cover(BLACK),
            0.7,
        );
    }

    // A pointed beard.
    paint.spot(
        [0.0, -7.6],
        |angle| {
            let (sin, cos) = angle.sin_cos();

            [
                cos * if sin > 0.0 { 1.0 } else { 1.0 + sin * 0.8 },
                sin * 1.7,
            ]
        },
        0.35,
        cover(BLACK),
        0.9,
    );
    paint.between(&ring(&LIPS), &mouth(), 4, |_, inward| {
        (
            cover([0.16, 0.01, 0.02]),
            0.85 * smoothstep(0.0, 0.3, inward),
        )
    });

    paint
}
