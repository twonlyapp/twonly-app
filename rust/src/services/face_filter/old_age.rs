//! Many years later: wrinkles, bags under the eyes, age spots and bushy white
//! eyebrows.

use super::maths::{add, scale, smoothstep, Pose, Vec3};
use super::output::Output;
use super::paint::{bare, smooth, tint, Paint};
use super::solid::{curve, in_head, occluder, sphere, Pen, Surface};
use super::tracker::Face;
use std::sync::OnceLock;

/// A fold: its line on the right half of the face, half its width, its depth.
type Fold = (&'static [[f32; 2]], f32, f32);

const FOLDS: [Fold; 18] = [
    // From the nose around the mouth, and from its corners to the chin.
    (
        &[[1.7, -1.2], [2.7, -2.4], [3.5, -3.7], [3.8, -5.0]],
        0.20,
        1.0,
    ),
    (&[[2.8, -4.7], [3.2, -5.7], [3.1, -6.9]], 0.16, 0.9),
    (&[[4.6, -2.0], [5.0, -3.6], [4.7, -5.2]], 0.12, 0.55),
    // Bags under the eyes.
    (
        &[[1.6, 2.0], [2.5, 1.35], [3.6, 1.2], [4.7, 1.8]],
        0.15,
        0.95,
    ),
    (
        &[[1.7, 1.5], [2.6, 0.75], [3.8, 0.55], [5.0, 1.2]],
        0.12,
        0.6,
    ),
    // Crow's feet.
    (&[[4.7, 2.9], [5.6, 3.4], [6.5, 4.0]], 0.09, 0.9),
    (&[[4.8, 2.6], [5.8, 2.7], [6.8, 2.8]], 0.09, 0.95),
    (&[[4.7, 2.3], [5.6, 1.9], [6.4, 1.3]], 0.09, 0.9),
    (&[[4.5, 2.0], [5.2, 1.3], [5.8, 0.4]], 0.08, 0.6),
    // Between the brows.
    (&[[0.55, 3.6], [0.7, 4.5], [0.6, 5.4]], 0.12, 0.9),
    // Around the lips.
    (&[[0.45, -2.6], [0.5, -3.2]], 0.06, 0.6),
    (&[[1.15, -2.7], [1.3, -3.4]], 0.06, 0.65),
    (&[[1.8, -3.0], [2.0, -3.7]], 0.06, 0.6),
    (&[[0.6, -5.7], [0.7, -6.3]], 0.06, 0.5),
    (&[[1.4, -5.5], [1.7, -6.1]], 0.06, 0.5),
    // The chin and the cheeks.
    (&[[0.0, -6.5], [1.0, -6.6], [1.9, -7.0]], 0.12, 0.7),
    (&[[5.6, -0.6], [5.7, -2.2], [5.2, -3.8]], 0.10, 0.45),
    (&[[6.3, -0.8], [6.2, -2.6], [5.6, -4.4]], 0.10, 0.4),
];

/// Lines across the forehead, by height, with their depth.
const FOREHEAD: [(f32, f32); 4] = [(5.65, 0.8), (6.25, 1.0), (6.85, 0.85), (7.4, 0.55)];

/// Age spots: place and size.
const SPOTS: [(f32, f32, f32); 11] = [
    (-5.4, 5.6, 0.34),
    (-4.2, 6.6, 0.20),
    (3.4, 6.5, 0.26),
    (5.7, 5.2, 0.22),
    (-6.0, 0.2, 0.36),
    (-5.2, -0.9, 0.20),
    (5.5, -0.2, 0.30),
    (6.1, 0.9, 0.20),
    (4.4, -1.1, 0.16),
    (-2.0, 7.2, 0.18),
    (-4.6, -5.0, 0.22),
];

pub fn draw(face: &Face, pose: &Pose, grown: f32, output: &mut Output<'_>) {
    static DESIGN: OnceLock<Paint> = OnceLock::new();

    output.set_fur(0.75 * pose.scale * grown);
    occluder(face, pose, output);
    DESIGN.get_or_init(design).draw(face, pose, grown, output);

    let mut pen = Pen {
        pose,
        aspect: face.aspect,
        output,
    };

    brow(&mut pen, face, [107, 66, 105, 63, 70], grown);
    brow(&mut pen, face, [336, 296, 334, 293, 300], grown);
}

fn design() -> Paint {
    let mut paint = Paint::default();

    // Paler skin that hangs in soft shadows.
    paint.skin(tint([0.98, 0.95, 0.90]), 1, |p| bare(p, true));

    for side in [-1.0, 1.0] {
        let mut shade = |center: [f32; 2], size: [f32; 2], lean: f32, strength: f32| {
            paint.spot(
                [center[0] * side, center[1]],
                |angle| {
                    let (sin, cos) = angle.sin_cos();

                    [side * (cos * size[0] + sin * lean), sin * size[1]]
                },
                0.9,
                tint([0.66, 0.54, 0.50]),
                strength,
            );
        };
        // Under the eyes, below the cheekbones, at the temples and the jaw.
        shade([3.1, 1.45], [1.9, 0.75], 0.0, 0.62);
        shade([5.2, -2.6], [1.3, 2.6], 0.7, 0.60);
        shade([6.4, 4.0], [0.9, 1.6], 0.0, 0.45);
        shade([4.1, -6.6], [1.2, 0.8], 0.0, 0.40);
        shade([3.0, 3.7], [1.9, 0.5], 0.0, 0.45);
    }

    for (line, width, depth) in FOLDS {
        for side in [-1.0, 1.0] {
            fold(&mut paint, line, side, width, depth);
        }
    }

    for (i, (height, depth)) in FOREHEAD.into_iter().enumerate() {
        let wave = if i % 2 == 0 { 0.10 } else { -0.08 };
        let wide = 5.0 - 0.45 * i as f32;
        let line = [
            [-wide, height - 0.35],
            [-wide * 0.55, height + 0.12 + wave],
            [0.0, height - 0.1],
            [wide * 0.5, height + 0.14 - wave],
            [wide, height - 0.3],
        ];
        fold(&mut paint, &line, 1.0, 0.13, depth);
    }

    for (x, y, size) in SPOTS {
        paint.spot(
            [x, y],
            |angle| {
                let size =
                    size * (1.0 + 0.10 * (angle * 2.0 + x).sin() + 0.06 * (angle * 5.0 + y).sin());

                [angle.cos() * size * 1.15, angle.sin() * size]
            },
            0.8,
            tint([0.74, 0.60, 0.48]),
            0.7,
        );
    }

    paint
}

/// A dark line in a soft shadow, with light on the skin below it.
fn fold(paint: &mut Paint, line: &[[f32; 2]], side: f32, width: f32, depth: f32) {
    let taper = move |t: f32| 0.35 + 0.65 * smoothstep(0.0, 0.4, t) * smoothstep(1.0, 0.6, t);
    let places = smooth(line, side, 11);
    let below: Vec<_> = places
        .iter()
        .map(|place| place.moved([side * width * 0.9, -width * 1.1]))
        .collect();

    paint.crease(
        &places,
        |t| width * 4.6 * taper(t),
        tint([0.66, 0.54, 0.50]),
        0.6 * depth,
    );
    paint.crease(
        &below,
        |t| width * 2.0 * taper(t),
        tint([1.22, 1.18, 1.14]),
        0.6 * depth,
    );
    paint.crease(
        &places,
        |t| width * 1.0 * taper(t),
        tint([0.50, 0.37, 0.33]),
        0.8 * depth,
    );
}

/// White hair along the real brow.
fn brow(pen: &mut Pen<'_, '_>, face: &Face, places: [usize; 5], grown: f32) {
    let pose = pen.pose;
    let spine: [Vec3; 5] = std::array::from_fn(|i| {
        add(
            in_head(face, pose, places[i]),
            // The landmarks are the brow's upper edge.
            [0.0, -0.35, 0.35],
        )
    });
    let shape = move |u: f32, v: f32| {
        let n = sphere(u, v);
        let center = curve(&spine, u.clamp(0.0, 1.0));
        let thick = 0.5 * (1.0 - 0.45 * u) * grown;

        add(
            center,
            scale([n[0] * 0.6, n[1] * 0.4 + n[2] * 0.2, n[2]], thick),
        )
    };
    // Around the spine, not along it.
    let around = move |u: f32, v: f32| {
        let end = (1.0 - (2.0 * u - 1.0).abs().powi(6)).max(0.0).sqrt();
        let middle = curve(&spine, u.clamp(0.0, 1.0));
        let edge = shape(0.5, v);
        let from = curve(&spine, 0.5);
        let out = [
            0.0,
            edge[1] - from[1] + edge[0] - from[0],
            edge[2] - from[2],
        ];

        add(middle, scale(out, end * (1.0 - 0.4 * u)))
    };

    pen.surface(18, 12, around, |_, _| Surface {
        color: [0.93, 0.92, 0.90],
        gloss: 0.05,
        fur: 1.0,
    });
}
