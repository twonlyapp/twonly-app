//! Two people trade faces.
//!
//! Each face is cut out along the mesh and laid on the other head. It keeps
//! its own expression, but turns with the head it is on, takes over that
//! head's skin tone and light, and fades out towards the edge.

use super::maths::{add, mix, scale, Pose, Vec3};
use super::output::Output;
use super::solid::in_head;
use super::tracker::{canonical, Face, LANDMARKS, SKIN};
use std::collections::HashMap;
use std::sync::OnceLock;

/// By how many edges a landmark is away from the mesh's rim: how much of the
/// other face is seen there, and how far it has its own shape. The rim always
/// follows the head below, so chins and cheeks do not stick out.
const OPACITY: [f32; 4] = [0.0, 0.42, 0.85, 1.0];
const OWN_SHAPE: [f32; 4] = [0.0, 0.35, 0.75, 1.0];

/// At its rim the other face is taken from a little further inside, as the
/// background may start right there.
const INWARD: [f32; 4] = [0.07, 0.05, 0.02, 0.0];

/// How far a measured skin color reaches, in centimeters.
const REACH: f32 = 3.5;

const NOSE: usize = 5;

pub fn draw(faces: [&Face; 2], grown: f32, output: &mut Output<'_>) {
    output.set_picture();

    let poses = faces.map(Pose::fit);

    for (below, above) in [(0, 1), (1, 0)] {
        lay(
            (faces[below], &poses[below]),
            (faces[above], &poses[above]),
            grown.clamp(0.0, 1.0),
            output,
        );
    }
}

/// Lays the face `above` on the head `below`.
fn lay(below: (&Face, &Pose), above: (&Face, &Pose), opacity: f32, output: &mut Output<'_>) {
    let average = canonical();
    let vertices: Vec<_> = (0..LANDMARKS)
        .map(|i| {
            let ring = rings()[i];
            let own = OWN_SHAPE[ring.min(OWN_SHAPE.len() - 1)];
            let p = below.0.landmarks[i];
            let place = mix(
                [p[0], -p[1], -p[2]],
                below.1.point(in_head(above.0, above.1, i)),
                own,
            );
            let tone = tone(below.0, above.0, average.vertices[i]);
            let from = mix(
                above.0.landmarks[i],
                above.0.landmarks[NOSE],
                INWARD[ring.min(INWARD.len() - 1)],
            );

            [
                place[0] / below.0.aspect,
                -place[1],
                place[2],
                tone.lift[0],
                tone.lift[1],
                tone.lift[2],
                tone.contrast[0],
                tone.contrast[1],
                tone.contrast[2],
                from[0] / above.0.aspect,
                from[1],
                0.0,
                tone.skin,
                OPACITY[ring.min(OPACITY.len() - 1)] * opacity,
            ]
        })
        .collect();

    for triangle in &average.triangles {
        for &i in triangle {
            output.solid(&vertices[usize::from(i)]);
        }
    }
}

/// Turns the upper face's skin color into the lower one's: its colors are
/// multiplied by `contrast`, then `lift` is added, less to what is darker than
/// `skin`. Multiplying alone would turn dark skin on a light head harsh.
struct Tone {
    contrast: Vec3,
    lift: Vec3,
    /// Brightness of the upper face's skin.
    skin: f32,
}

fn tone(below: &Face, above: &Face, at: Vec3) -> Tone {
    let (below, above) = (skin(below, at), skin(above, at));
    let contrast: Vec3 = std::array::from_fn(|i| (below[i] / above[i].max(0.02)).clamp(0.45, 1.35));

    Tone {
        contrast,
        lift: std::array::from_fn(|i| below[i] - above[i] * contrast[i]),
        skin: (above[0] + above[1] + above[2]) / 3.0,
    }
}

fn skin(face: &Face, at: Vec3) -> Vec3 {
    let mut sum = [0.0; 3];
    let mut total = 0.0;

    for (&place, &color) in SKIN.iter().zip(&face.skin) {
        let p = canonical().vertices[place];
        let away = (p[0] - at[0]).hypot(p[1] - at[1]) / REACH;
        // A little of everything, so one strand of hair is not a skin tone.
        let weight = (-0.5 * away * away).exp() + 0.12;
        sum = add(sum, scale(color, weight));
        total += weight;
    }

    scale(sum, 1.0 / total)
}

/// For each landmark, how many edges it is away from the mesh's rim.
pub fn rings() -> &'static [usize] {
    static RINGS: OnceLock<Vec<usize>> = OnceLock::new();

    RINGS.get_or_init(|| {
        let mut edges: HashMap<(usize, usize), usize> = HashMap::new();

        for triangle in &canonical().triangles {
            let [a, b, c] = triangle.map(usize::from);

            for (from, to) in [(a, b), (b, c), (c, a)] {
                *edges.entry((from.min(to), from.max(to))).or_default() += 1;
            }
        }

        let mut rings = vec![usize::MAX; LANDMARKS];

        // Only edges on the rim belong to a single triangle.
        for (&(a, b), _) in edges.iter().filter(|(_, count)| **count == 1) {
            rings[a] = 0;
            rings[b] = 0;
        }

        for ring in 0..LANDMARKS {
            let mut reached = false;

            for &(a, b) in edges.keys() {
                for (from, to) in [(a, b), (b, a)] {
                    if rings[from] == ring && rings[to] == usize::MAX {
                        rings[to] = ring + 1;
                        reached = true;
                    }
                }
            }

            if !reached {
                break;
            }
        }

        rings
    })
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn the_mesh_has_one_rim_around_the_face() {
        // 36 landmarks from the forehead over the jaw and back. Eyes and mouth
        // are filled, so they are no rims.
        assert_eq!(rings().iter().filter(|ring| **ring == 0).count(), 36);
        assert_eq!(rings()[10], 0);
        assert_eq!(rings()[152], 0);
        assert!(rings()[13] > 3 && rings()[159] > 3);
        assert!(rings().iter().all(|ring| *ring < 30));
    }
}
