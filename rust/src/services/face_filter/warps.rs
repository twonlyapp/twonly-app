//! The filters that bend the picture itself: big eyes and big mouth.

use super::maths::Pose;
use super::output::Output;
use super::tracker::Face;

/// Outer corner, inner corner, upper lid, lower lid.
const EYES: [[usize; 4]; 2] = [[33, 133, 159, 145], [263, 362, 386, 374]];

/// Left corner, right corner, top of the upper lip, bottom of the lower lip.
const MOUTH: [usize; 4] = [61, 291, 0, 17];

/// Between the eyes, and where the nose meets the upper lip.
const NOSE: [usize; 2] = [6, 2];

const FOREHEAD: usize = 10;
const CHIN: usize = 152;

fn point(face: &Face, index: usize) -> [f32; 2] {
    [face.landmarks[index][0], face.landmarks[index][1]]
}

fn middle(a: [f32; 2], b: [f32; 2]) -> [f32; 2] {
    [(a[0] + b[0]) / 2.0, (a[1] + b[1]) / 2.0]
}

fn distance(a: [f32; 2], b: [f32; 2]) -> f32 {
    (a[0] - b[0]).hypot(a[1] - b[1])
}

pub fn big_eyes(face: &Face, grown: f32, output: &mut Output<'_>) {
    const SIZE: f32 = 1.35;

    let (left, right) = (point(face, EYES[0][0]), point(face, EYES[1][0]));
    let roll = (right[1] - left[1]).atan2(right[0] - left[0]);
    let height = distance(point(face, FOREHEAD), point(face, CHIN));

    for eye in EYES {
        let [outer, inner, upper, lower] = eye.map(|i| point(face, i));
        let center = middle(middle(outer, inner), middle(upper, lower));
        // The far eye of a turned head is foreshortened, its height is not.
        let width = distance(outer, inner).max(height * 0.09) * SIZE;
        output.warp(
            center,
            roll,
            [width, width.max(height * 0.13 * SIZE)],
            0.52 * grown,
        );
    }
}

/// A cartoon of a face: a mouth from cheek to cheek, a tiny nose squeezed in
/// above it and big eyes that sit low under a high forehead.
pub fn big_mouth(face: &Face, grown: f32, output: &mut Output<'_>) {
    let (left, right) = (point(face, EYES[0][0]), point(face, EYES[1][0]));
    let roll = (right[1] - left[1]).atan2(right[0] - left[0]);
    let height = distance(point(face, FOREHEAD), point(face, CHIN));

    // Turned to the side, the nose and the mouth are at the edge of the face,
    // which would get dents.
    let facing = 1.0 - Pose::fit(face).rotation[0][2].abs().min(1.0);

    // First, so that it also pushes the changed nose and eyes away.
    let [start, end, upper, lower] = MOUTH.map(|i| point(face, i));
    output.warp(
        middle(middle(start, end), middle(upper, lower)),
        roll,
        // A turned head's mouth is foreshortened, its height is not; an open
        // one needs more room above and below.
        [
            (distance(start, end) * 1.8).max(height * 0.46),
            (distance(upper, lower) * 1.7).max(height * 0.38),
        ],
        (0.45 + 0.22 * facing) * grown,
    );

    let [bridge, base] = NOSE.map(|i| point(face, i));
    output.warp(
        middle(middle(bridge, base), base),
        roll,
        [height * 0.17, height * 0.22],
        // Below zero it shrinks.
        -0.95 * facing * facing * grown,
    );

    // What lies below the middle of a warp moves down.
    let up = [roll.sin() * height * 0.035, -roll.cos() * height * 0.035];
    for eye in EYES {
        let [outer, inner, top, bottom] = eye.map(|i| point(face, i));
        let center = middle(middle(outer, inner), middle(top, bottom));
        let width = (distance(outer, inner) * 1.5).max(height * 0.2);
        output.warp(
            [center[0] + up[0], center[1] + up[1]],
            roll,
            [width, width.max(height * 0.24)],
            0.5 * grown,
        );
    }
}
