//! A few days' stubble with a short moustache. It grows on the face's own
//! mesh, so it moves with every expression, and the skin shows through.

use super::maths::{add, cross, normalize, scale, smoothstep, sub, Pose, Vec3};
use super::output::Output;
use super::solid::{in_head, occluder, Pen, Surface};
use super::tracker::{canonical, Face, LANDMARKS};

const COLOR: Vec3 = [0.21, 0.14, 0.10];

/// Length of the moustache's hair in centimeters.
const HAIR: f32 = 0.36;

/// Where the mesh ends, along the jaw from ear to ear.
const JAW: [usize; 23] = [
    127, 234, 93, 132, 58, 172, 136, 150, 149, 176, 148, 152, 377, 400, 378, 379, 365, 397, 288,
    361, 323, 454, 356,
];

/// Each triangle of the mesh is cut into this many along its edges.
const FINER: usize = 3;

pub fn draw(face: &Face, pose: &Pose, grown: f32, output: &mut Output<'_>) {
    output.set_fur(HAIR * pose.scale * grown);
    output.set_see_through();
    occluder(face, pose, output);

    let mut hair = Vec::new();
    let pen = Pen {
        pose,
        aspect: face.aspect,
        output,
    };
    let average = canonical();
    let skin: Vec<Vec3> = (0..LANDMARKS).map(|i| in_head(face, pose, i)).collect();
    let mut normals = vec![[0.0; 3]; LANDMARKS];

    for triangle in &average.triangles {
        let [a, b, c] = triangle.map(usize::from);
        let mut normal = cross(sub(skin[b], skin[a]), sub(skin[c], skin[a]));

        // The mesh faces the viewer or lies on its side, never away.
        if normal[2] < 0.0 {
            normal = scale(normal, -1.0);
        }

        for i in [a, b, c] {
            normals[i] = add(normals[i], normal);
        }
    }

    // Thinner at the mesh's end, which is not quite the end of every jaw.
    let inside: Vec<Vec3> = (0..LANDMARKS)
        .map(|i| [if JAW.contains(&i) { 0.1 } else { 1.0 }, 0.0, 0.0])
        .collect();

    for triangle in &average.triangles {
        let corners = triangle.map(usize::from);
        let side = corners
            .iter()
            .map(|&i| average.vertices[i][0])
            .sum::<f32>()
            .signum();
        // A place in the triangle, counted in steps from its first corner.
        let blend = |list: &[Vec3], [i, j]: [usize; 2]| {
            let (s, t) = (i as f32 / FINER as f32, j as f32 / FINER as f32);
            let [a, b, c] = corners.map(|corner| list[corner]);

            add(add(scale(a, 1.0 - s - t), scale(b, s)), scale(c, t))
        };
        let vertex = |at: [usize; 2]| {
            let resting = blend(&average.vertices, at);
            let normal = normalize(blend(&normals, at));
            let full = density(resting) * blend(&inside, at)[0];

            (
                full,
                pen.place(
                    // Just off the skin, which would cover it otherwise.
                    add(blend(&skin, at), scale(normal, 0.07)),
                    normal,
                    // Around the face, with other hair on the other side.
                    [
                        side * 90.0 + (resting[0].abs() - resting[2] * 0.7) * 4.4,
                        resting[1] * 2.6,
                    ],
                    Surface {
                        color: COLOR,
                        // Below -1 for hair with skin in between.
                        gloss: -1.0 - full * grown.min(1.0),
                        fur: 0.18 + 0.82 * smoothstep(0.6, 0.95, full),
                    },
                ),
            )
        };

        for i in 0..FINER {
            for j in 0..FINER - i {
                let mut cell = vec![[i, j], [i + 1, j], [i, j + 1]];

                if i + j + 1 < FINER {
                    cell.extend([[i + 1, j], [i + 1, j + 1], [i, j + 1]]);
                }

                for part in cell.chunks_exact(3) {
                    let part = [part[0], part[1], part[2]].map(vertex);

                    if part.iter().any(|(full, _)| *full > 0.0) {
                        hair.extend(part.map(|(_, vertex)| vertex));
                    }
                }
            }
        }
    }

    for vertex in &hair {
        output.solid(vertex);
    }
}

/// The height of a line through `points` (distance from the middle, height).
fn line(points: &[[f32; 2]], x: f32) -> f32 {
    points
        .windows(2)
        .find(|pair| x <= pair[1][0])
        .map_or(points[points.len() - 1][1], |pair| {
            let t = (x - pair[0][0]) / (pair[1][0] - pair[0][0]);

            pair[0][1] + (pair[1][1] - pair[0][1]) * t
        })
}

/// From 0 for bare skin over about a half for stubble to 1 for the moustache,
/// for a place on the average face.
fn density(p: Vec3) -> f32 {
    /// Where the stubble begins below the cheeks.
    const CHEEK: [[f32; 2]; 6] = [
        [0.0, -2.0],
        [2.6, -2.5],
        [4.2, -2.5],
        [5.6, -1.4],
        [6.8, 1.2],
        [7.8, 3.4],
    ];
    /// The middle of the moustache and half its height.
    const MOUSTACHE: [[f32; 2]; 5] = [
        [0.0, -2.75],
        [0.9, -2.75],
        [2.0, -3.2],
        [3.0, -4.0],
        [3.5, -4.7],
    ];
    const THICK: [[f32; 2]; 4] = [[0.0, 0.30], [0.7, 0.52], [2.2, 0.46], [3.5, 0.12]];

    let x = p[0].abs();
    let y = p[1];
    // The lips stay bare.
    let lips = (x / 2.75).hypot((y + 4.4) / 1.15);
    let bare = smoothstep(0.92, 1.12, lips);
    let nose = 1.0 - smoothstep(-2.5, -2.1, y) * (1.0 - smoothstep(1.6, 2.4, x));

    let stubble = 0.56 * smoothstep(0.0, 2.0, line(&CHEEK, x) - y);
    // Fuller on the chin, and a small tuft below the lip.
    let chin = 0.12 * smoothstep(3.4, 1.6, x) * smoothstep(-5.6, -6.6, y);
    let tuft = 0.75 * (1.0 - smoothstep(0.45, 1.0, (x / 0.9).hypot((y + 6.0) / 0.75)));
    let off = (y - line(&MOUSTACHE, x)).abs() / line(&THICK, x);
    let moustache = (1.0 - smoothstep(0.6, 1.6, off)) * (1.0 - smoothstep(3.1, 3.6, x));

    ((stubble + chin) * bare).max(tuft * bare).max(moustache) * nose
}
