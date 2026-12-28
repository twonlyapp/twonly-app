//! Color on the skin: make-up, face paint and wrinkles.
//!
//! A design is made once, on the average face, out of triangles whose corners
//! hang on the landmarks around them. It is then laid on every real face and
//! moves with each expression. The renderer keeps the skin's own light.

use super::maths::{add, scale, smoothstep, Pose, Vec3};
use super::output::{Output, SOLID_VERTEX};
use super::tracker::{canonical, Face, SKIN};
use std::f32::consts::TAU;

/// How far the paint lies above the skin, in centimeters. Between its corners
/// it is flat and would dip into round cheeks; as the picture has no
/// perspective, nobody sees the gap.
const THICKNESS: f32 = 0.8;

/// How much is painted one edge away from the mesh's rim, so that a painted face
/// has no hard edge.
const NEAR_RIM: f32 = 0.85;

/// The mesh's upper rim, from the left to the right temple. The forehead goes
/// on above it.
const HAIRLINE: [usize; 13] = [162, 21, 54, 103, 67, 109, 10, 338, 297, 332, 284, 251, 389];

/// The upper and the lower lid of the eye on the picture's left, from the outer
/// to the inner corner.
pub const UPPER_LID: [[usize; 9]; 2] = [
    [33, 246, 161, 160, 159, 158, 157, 173, 133],
    [263, 466, 388, 387, 386, 385, 384, 398, 362],
];
pub const LOWER_LID: [[usize; 9]; 2] = [
    [33, 7, 163, 144, 145, 153, 154, 155, 133],
    [263, 249, 390, 373, 374, 380, 381, 382, 362],
];
/// The lips' outer and inner edge, once around from the left corner.
pub const LIPS: [usize; 20] = [
    61, 185, 40, 39, 37, 0, 267, 269, 270, 409, 291, 375, 321, 405, 314, 17, 84, 181, 91, 146,
];
const MOUTH: [usize; 20] = [
    78, 191, 80, 81, 82, 13, 312, 311, 310, 415, 308, 324, 318, 402, 317, 14, 87, 178, 88, 95,
];

#[derive(Clone, Copy)]
pub struct Color {
    pub color: Vec3,
    /// 0 paints this color, 1 multiplies the skin's with it, 2 leaves the skin
    /// and what is painted on it alone, for glitter only.
    pub multiply: f32,
    pub glitter: f32,
}

/// Covers the skin, which only leaves its light and shadow.
pub fn cover(color: Vec3) -> Color {
    Color {
        color,
        multiply: 0.0,
        glitter: 0.0,
    }
}

/// Darkens, brightens or tints the skin.
pub fn tint(color: Vec3) -> Color {
    Color {
        color,
        multiply: 1.0,
        glitter: 0.0,
    }
}

pub fn glitter(amount: f32) -> Color {
    Color {
        glitter: amount,
        multiply: 2.0,
        color: [1.0; 3],
    }
}

/// A place on the face as a blend of up to 6 landmarks, moved by `offset`
/// centimeters to the side and up.
#[derive(Clone, Copy, Default)]
pub struct Anchor {
    corners: [(usize, f32); 6],
    offset: [f32; 2],
}

impl Anchor {
    pub fn landmark(index: usize) -> Self {
        let mut corners = [(0, 0.0); 6];
        corners[0] = (index, 1.0);

        Self {
            corners,
            offset: [0.0; 2],
        }
    }

    /// The place with these coordinates on the average face, seen from the
    /// front.
    pub fn at([x, y]: [f32; 2]) -> Self {
        let average = canonical();
        let mut best: Option<(f32, Self)> = None;

        for triangle in &average.triangles {
            let index = triangle.map(usize::from);
            let [a, b, c] = index.map(|i| average.vertices[i]);
            let area = (b[0] - a[0]) * (c[1] - a[1]) - (c[0] - a[0]) * (b[1] - a[1]);

            if area.abs() < 1e-6 {
                continue;
            }

            let s = ((x - a[0]) * (c[1] - a[1]) - (c[0] - a[0]) * (y - a[1])) / area;
            let t = ((b[0] - a[0]) * (y - a[1]) - (x - a[0]) * (b[1] - a[1])) / area;

            if s < -1e-4 || t < -1e-4 || s + t > 1.0001 {
                continue;
            }

            let z = a[2] + (b[2] - a[2]) * s + (c[2] - a[2]) * t;

            if best.is_none_or(|(highest, _)| z > highest) {
                let mut anchor = Self::default();
                anchor.corners[0] = (index[0], 1.0 - s - t);
                anchor.corners[1] = (index[1], s);
                anchor.corners[2] = (index[2], t);
                best = Some((z, anchor));
            }
        }

        best.map_or_else(
            || {
                // Beside the face: next to the closest landmark.
                let away = |v: &Vec3| (v[0] - x).hypot(v[1] - y);
                let (index, v) = average
                    .vertices
                    .iter()
                    .enumerate()
                    .min_by(|a, b| away(a.1).total_cmp(&away(b.1)))
                    .unwrap_or((0, &[0.0; 3]));

                Self::landmark(index).moved([x - v[0], y - v[1]])
            },
            |(_, anchor)| anchor,
        )
    }

    pub fn moved(mut self, by: [f32; 2]) -> Self {
        self.offset = [self.offset[0] + by[0], self.offset[1] + by[1]];
        self
    }

    /// Between two places that hang on at most 3 landmarks each.
    pub fn mix(self, other: Self, t: f32) -> Self {
        let mut mixed = Self::default();

        for i in 0..3 {
            mixed.corners[i] = (self.corners[i].0, self.corners[i].1 * (1.0 - t));
            mixed.corners[i + 3] = (other.corners[i].0, other.corners[i].1 * t);
        }

        for axis in 0..2 {
            mixed.offset[axis] = self.offset[axis] * (1.0 - t) + other.offset[axis] * t;
        }

        mixed
    }

    /// Where it is on the average face.
    pub fn resting(&self) -> [f32; 2] {
        let mut sum = [0.0; 3];

        for (index, weight) in self.corners {
            sum = add(sum, scale(canonical().vertices[index], weight));
        }

        [sum[0] + self.offset[0], sum[1] + self.offset[1]]
    }
}

#[derive(Clone, Copy)]
struct Spot {
    anchor: Anchor,
    resting: [f32; 2],
    color: Color,
    opacity: f32,
}

/// A finished design; three spots make a triangle. Later parts cover earlier
/// ones.
#[derive(Default)]
pub struct Paint {
    spots: Vec<Spot>,
}

impl Paint {
    /// A net of anchors; `look(row, column)` tells color and opacity.
    fn net(&mut self, rows: &[Vec<Anchor>], look: impl Fn(usize, usize) -> (Color, f32)) {
        let spot = |row: usize, column: usize| {
            let anchor = rows[row][column];
            let (color, opacity) = look(row, column);

            Spot {
                anchor,
                resting: anchor.resting(),
                color,
                opacity,
            }
        };

        for row in 1..rows.len() {
            for column in 1..rows[row].len() {
                let corners = [
                    spot(row - 1, column - 1),
                    spot(row, column - 1),
                    spot(row - 1, column),
                    spot(row, column),
                ];

                if corners.iter().any(|corner| corner.opacity > 0.0) {
                    self.spots
                        .extend([0, 1, 2, 2, 1, 3].map(|corner| corners[corner]));
                }
            }
        }
    }

    /// The whole face, as dense as `opacity` says for a place on the average
    /// face. Each triangle of the mesh is split `finer` times.
    pub fn skin(&mut self, color: Color, finer: usize, opacity: impl Fn([f32; 2]) -> f32) {
        self.mesh(color, finer, |_| 0.0, opacity);
    }

    /// Like `skin`, but up to the jaw and the hair.
    pub fn mask(&mut self, color: Color, opacity: impl Fn([f32; 2]) -> f32) {
        const ABOVE: f32 = 2.2;
        let rim = |y: f32| 0.5 + 0.5 * smoothstep(2.0, 6.0, y);
        self.mesh(color, 2, rim, &opacity);

        let line = landmarks(&HAIRLINE);
        let rows: Vec<Vec<Anchor>> = [0.0, 0.35, 0.7, 1.0]
            .iter()
            .map(|far| {
                line.iter()
                    .map(|anchor| {
                        let [x, y] = anchor.resting();
                        let length = x.hypot(y);

                        anchor.moved([x, y].map(|v| v / length * ABOVE * far))
                    })
                    .collect()
            })
            .collect();
        self.net(&rows, |row, column| {
            let resting = line[column].resting();
            let ends = (column.min(line.len() - 1 - column) as f32 / 3.0).min(1.0);
            let fade = if row == 0 {
                1.0
            } else {
                ends * [1.0, 0.75, 0.3, 0.0][row]
            };

            (color, opacity(resting) * rim(resting[1]) * fade)
        });
    }

    fn mesh(
        &mut self, color: Color, finer: usize, rim: impl Fn(f32) -> f32,
        opacity: impl Fn([f32; 2]) -> f32,
    ) {
        let average = canonical();
        let rings = super::face_swap::rings();

        for triangle in &average.triangles {
            let [a, b, c] = triangle.map(usize::from);
            let spot = |[i, j]: [usize; 2]| {
                let (s, t) = (i as f32 / finer as f32, j as f32 / finer as f32);
                let mut anchor = Anchor::default();
                anchor.corners[0] = (a, 1.0 - s - t);
                anchor.corners[1] = (b, s);
                anchor.corners[2] = (c, t);
                let rim: f32 = anchor.corners[..3]
                    .iter()
                    .map(|(index, weight)| {
                        let edge = rim(average.vertices[*index][1]);

                        weight
                            * match rings[*index] {
                                0 => edge,
                                1 => edge.max(NEAR_RIM),
                                _ => 1.0,
                            }
                    })
                    .sum();
                let resting = anchor.resting();

                Spot {
                    anchor,
                    resting,
                    color,
                    opacity: opacity(resting) * rim,
                }
            };

            let mut add = |corners: [[usize; 2]; 3]| {
                let spots = corners.map(spot);

                if spots.iter().any(|spot| spot.opacity > 0.0) {
                    self.spots.extend(spots);
                }
            };

            for i in 0..finer {
                for j in 0..finer - i {
                    add([[i, j], [i + 1, j], [i, j + 1]]);

                    if i + j + 1 < finer {
                        add([[i + 1, j], [i + 1, j + 1], [i, j + 1]]);
                    }
                }
            }
        }
    }

    /// The area between two lines with as many places each. `look` gets the
    /// way along them and from the first to the second, both 0 to 1.
    pub fn between(
        &mut self, from: &[Anchor], to: &[Anchor], steps: usize,
        look: impl Fn(f32, f32) -> (Color, f32),
    ) {
        let rows: Vec<Vec<Anchor>> = (0..=steps)
            .map(|step| {
                from.iter()
                    .zip(to)
                    .map(|(a, b)| a.mix(*b, step as f32 / steps as f32))
                    .collect()
            })
            .collect();

        self.net(&rows, |row, column| {
            look(
                column as f32 / (from.len() - 1) as f32,
                row as f32 / steps as f32,
            )
        });
    }

    /// A soft spot; `outline` gives its edge for an angle, from the middle.
    pub fn spot(
        &mut self, center: [f32; 2], outline: impl Fn(f32) -> [f32; 2], soft: f32, color: Color,
        opacity: f32,
    ) {
        // Small ones need fewer corners to look round.
        let size = outline(0.0).map(f32::abs);
        let columns = ((size[0].max(size[1]) * 14.0) as usize).clamp(12, 36);
        let sizes = [0.0, (1.0 - soft) * 0.5, 1.0 - soft, 1.0 - soft * 0.5, 1.0];
        let rows: Vec<Vec<Anchor>> = sizes
            .iter()
            .map(|size| {
                (0..=columns)
                    .map(|column| {
                        let [x, y] = outline(column as f32 / columns as f32 * TAU);

                        Anchor::at([center[0] + x * size, center[1] + y * size])
                    })
                    .collect()
            })
            .collect();

        self.net(&rows, |row, _| {
            (color, opacity * [1.0, 1.0, 1.0, 0.5, 0.0][row])
        });
    }

    /// A line; `width` is half its width for the way along it, 0 to 1.
    pub fn line(
        &mut self, places: &[Anchor], width: impl Fn(f32) -> f32, color: Color, opacity: f32,
    ) {
        let across = [(-1.0, 0.0), (-0.45, 1.0), (0.45, 1.0), (1.0, 0.0)];
        self.stroke(
            places,
            width,
            color,
            |row, _| across[row].1 * opacity,
            &across.map(|a| a.0),
        );
    }

    /// Like `line`, but strongest in its middle and fading to all sides.
    pub fn crease(
        &mut self, places: &[Anchor], width: impl Fn(f32) -> f32, color: Color, opacity: f32,
    ) {
        let look = |row: usize, along: f32| {
            let ends = smoothstep(0.0, 0.35, along) * smoothstep(1.0, 0.65, along);

            [0.0, opacity, 0.0][row] * ends
        };
        self.stroke(places, width, color, look, &[-1.0, 0.0, 1.0]);
    }

    fn stroke(
        &mut self, places: &[Anchor], width: impl Fn(f32) -> f32, color: Color,
        opacity: impl Fn(usize, f32) -> f32, across: &[f32],
    ) {
        let resting: Vec<[f32; 2]> = places.iter().map(Anchor::resting).collect();
        let last = places.len() - 1;
        let rows: Vec<Vec<Anchor>> = across
            .iter()
            .map(|side| {
                (0..=last)
                    .map(|i| {
                        let (a, b) = (resting[i.saturating_sub(1)], resting[(i + 1).min(last)]);
                        let along = [b[0] - a[0], b[1] - a[1]];
                        let length = along[0].hypot(along[1]).max(1e-6);
                        let out = side * width(i as f32 / last as f32) / length;

                        places[i].moved([-along[1] * out, along[0] * out])
                    })
                    .collect()
            })
            .collect();

        self.net(&rows, |row, column| {
            (color, opacity(row, column as f32 / last as f32))
        });
    }

    pub fn draw(&self, face: &Face, pose: &Pose, grown: f32, output: &mut Output<'_>) {
        let skin = scale(
            face.skin
                .iter()
                .fold([0.0; 3], |sum, color| add(sum, *color)),
            1.0 / SKIN.len() as f32,
        );
        let brightness = (skin[0] + skin[1] + skin[2]) / 3.0;
        let (right, up) = (
            scale(pose.direction([1.0, 0.0, 0.0]), pose.scale),
            scale(pose.direction([0.0, 1.0, 0.0]), pose.scale),
        );
        // Glitter sparkles as the head turns.
        let turn = pose.rotation[0][2] * 9.0 + pose.rotation[1][2] * 7.0;
        let strength = grown.clamp(0.0, 1.0);

        for spot in &self.spots {
            let mut p = [0.0; 3];

            for (index, weight) in spot.anchor.corners {
                let landmark = face.landmarks[index];
                p[0] += landmark[0] * weight;
                p[1] -= landmark[1] * weight;
                p[2] -= landmark[2] * weight;
            }

            let [x, y] = spot.anchor.offset;
            p = add(p, add(scale(right, x), scale(up, y)));
            let vertex: [f32; SOLID_VERTEX] = [
                p[0] / face.aspect,
                -p[1],
                p[2] + THICKNESS * pose.scale,
                spot.color.multiply,
                spot.color.glitter,
                turn,
                spot.color.color[0],
                spot.color.color[1],
                spot.color.color[2],
                spot.resting[0],
                spot.resting[1],
                0.0,
                brightness,
                spot.opacity * strength,
            ];
            output.paint(&vertex);
        }
    }
}

pub fn landmarks(indices: &[usize]) -> Vec<Anchor> {
    indices.iter().map(|i| Anchor::landmark(*i)).collect()
}

/// The landmarks once around, ending where they start.
pub fn ring(indices: &[usize]) -> Vec<Anchor> {
    landmarks(indices)
        .into_iter()
        .chain(indices.first().map(|i| Anchor::landmark(*i)))
        .collect()
}

/// The mouth's edge like `ring(&MOUTH)`, but closed lips leave no gap.
pub fn mouth() -> Vec<Anchor> {
    const OVERLAP: f32 = 0.08;

    ring(&MOUTH)
        .into_iter()
        .enumerate()
        .map(|(i, anchor)| match i {
            1..=9 => anchor.moved([0.0, -OVERLAP]),
            11..=19 => anchor.moved([0.0, OVERLAP]),
            _ => anchor,
        })
        .collect()
}

/// Once around an eye; `eye` is 0 for the one on the picture's left.
pub fn around_eye(eye: usize) -> Vec<Anchor> {
    let mut indices = UPPER_LID[eye].to_vec();
    indices.extend(LOWER_LID[eye][1..8].iter().rev());

    ring(&indices)
}

/// `count` places on a smooth curve through `points`, mirrored for `side` -1.
pub fn smooth(points: &[[f32; 2]], side: f32, count: usize) -> Vec<Anchor> {
    let last = points.len() - 1;

    (0..count)
        .map(|i| {
            let at = i as f32 / (count - 1) as f32 * last as f32;
            let start = (at as usize).min(last - 1);
            let t = at - start as f32;
            let [a, b, c, d] = [
                points[start.saturating_sub(1)],
                points[start],
                points[start + 1],
                points[(start + 2).min(last)],
            ];
            let [x, y] = std::array::from_fn(|axis| {
                let (a, b, c, d) = (a[axis], b[axis], c[axis], d[axis]);

                0.5 * (2.0 * b
                    + (c - a) * t
                    + (2.0 * a - 5.0 * b + 4.0 * c - d) * t * t
                    + (3.0 * b - a - 3.0 * c + d) * t * t * t)
            });

            Anchor::at([x * side, y])
        })
        .collect()
}

/// 0 on the eyes and on the open mouth, 1 on the skin; with `lips` they stay
/// free too.
pub fn bare(p: [f32; 2], lips: bool) -> f32 {
    let step = |distance: f32| super::maths::smoothstep(0.85, 1.15, distance);
    let eyes = step(((p[0].abs() - 3.15) / 1.45).hypot((p[1] - 2.65) / 0.42));
    let size = if lips { [2.7, 1.15] } else { [2.2, 0.3] };

    eyes * step((p[0] / size[0]).hypot((p[1] + 4.35) / size[1]))
}
