//! Evening make-up: smoky eyes with a wing and lashes, red lips, blush and
//! glitter on the cheeks.

use super::maths::{mix, smoothstep, Pose};
use super::output::Output;
use super::paint::{
    cover, glitter, landmarks, mouth, ring, smooth, tint, Anchor, Color, Paint, LIPS, LOWER_LID,
    UPPER_LID,
};
use super::tracker::Face;
use std::sync::OnceLock;

pub fn draw(face: &Face, pose: &Pose, grown: f32, output: &mut Output<'_>) {
    static DESIGN: OnceLock<Paint> = OnceLock::new();
    DESIGN.get_or_init(design).draw(face, pose, grown, output);
}

fn design() -> Paint {
    let mut paint = Paint::default();

    for (eye, side) in [(0, -1.0), (1, 1.0)] {
        // Blush up to the temples, and light on top of the cheekbones.
        paint.spot(
            [5.0 * side, -0.4],
            |angle| {
                let (sin, cos) = angle.sin_cos();

                [side * (cos * 2.2 - sin * 0.5), sin * 1.25 + cos * 1.1]
            },
            0.85,
            tint([1.06, 0.60, 0.66]),
            0.5,
        );
        paint.spot(
            [4.7 * side, 0.9],
            |angle| {
                [
                    angle.cos() * 2.0,
                    angle.sin() * 0.9 + angle.cos() * 0.4 * side,
                ]
            },
            0.7,
            glitter(1.0),
            1.0,
        );

        eye_shadow(&mut paint, eye, side);
        eye_liner(&mut paint, eye, side);

        // A little more brow.
        paint.line(
            &smooth(
                &[[1.3, 4.5], [2.7, 4.85], [4.0, 4.85], [5.5, 4.2]],
                side,
                14,
            ),
            |t| 0.36 * (1.0 - 0.75 * t),
            tint([0.62, 0.56, 0.54]),
            0.7,
        );
    }

    lips(&mut paint);

    paint
}

fn eye_shadow(paint: &mut Paint, eye: usize, side: f32) {
    let crease = smooth(
        &[
            [5.6, 3.55],
            [4.6, 4.15],
            [3.2, 4.3],
            [2.1, 3.95],
            [1.5, 3.0],
        ],
        side,
        9,
    );

    paint.between(&landmarks(&UPPER_LID[eye]), &crease, 5, |along, up| {
        // Plum outside, rose gold with glitter in the middle.
        let gold = (1.0 - ((along - 0.6) / 0.35).powi(2)).max(0.0) * (1.0 - up);
        let color = Color {
            glitter: gold * 0.8,
            ..cover(mix([0.30, 0.09, 0.20], [0.86, 0.50, 0.42], gold))
        };
        let ends = smoothstep(0.0, 0.18, along) * smoothstep(1.0, 0.85, along);

        (color, 0.85 * (1.0 - up).powf(0.8) * (0.35 + 0.65 * ends))
    });
    paint.line(
        &landmarks(&LOWER_LID[eye][..8]),
        |t| 0.22 * (1.0 - 0.6 * t),
        cover([0.22, 0.07, 0.14]),
        0.55,
    );
}

fn eye_liner(paint: &mut Paint, eye: usize, side: f32) {
    let black = cover([0.015, 0.012, 0.015]);
    // From the inner corner along the lid, out into the wing.
    let mut line: Vec<Anchor> = landmarks(&UPPER_LID[eye]);
    line.reverse();
    let corner = Anchor::landmark(UPPER_LID[eye][0]);
    line.extend([1.0, 2.0, 3.0].map(|i: f32| corner.moved([side * 0.40 * i, 0.27 * i])));
    paint.line(
        &line,
        |t| 0.05 + 0.14 * smoothstep(0.1, 0.72, t) * smoothstep(1.02, 0.78, t),
        black,
        0.95,
    );

    for i in 0..9 {
        // More of them and longer ones on the outside.
        let along = i as f32 / 8.0;
        let at = along * 6.4;
        let start = at as usize;
        let root = Anchor::landmark(UPPER_LID[eye][start])
            .mix(Anchor::landmark(UPPER_LID[eye][start + 1]), at.fract());
        let length = 0.95 - 0.45 * along;
        let out = side * (0.75 - 1.0 * along);
        let lash = [0.0, 0.33, 0.66, 1.0]
            .map(|t: f32| root.moved([out * length * t, length * t.powf(1.35)]));
        paint.line(&lash, |t| 0.055 * (1.0 - t) + 0.008, black, 0.9);
    }
}

fn lips(paint: &mut Paint) {
    let red = cover([0.70, 0.045, 0.11]);

    paint.between(&ring(&LIPS), &mouth(), 5, |_, inward| {
        (red, 0.9 * smoothstep(0.0, 0.25, inward))
    });

    // Gloss on the lower lip.
    let shine: Vec<Anchor> = [(405, 402), (314, 317), (17, 14), (84, 87), (181, 178)]
        .map(|(outer, inner)| Anchor::landmark(outer).mix(Anchor::landmark(inner), 0.5))
        .to_vec();
    paint.line(
        &shine,
        |t| 0.16 * (1.0 - (2.0 * t - 1.0).powi(2)),
        tint([1.7, 1.9, 1.9]),
        0.6,
    );
}
