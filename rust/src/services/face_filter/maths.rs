//! Vectors, the head's pose and a spring.

use super::tracker::{canonical, Face};

pub type Vec3 = [f32; 3];

pub fn add(a: Vec3, b: Vec3) -> Vec3 {
    [a[0] + b[0], a[1] + b[1], a[2] + b[2]]
}

pub fn sub(a: Vec3, b: Vec3) -> Vec3 {
    [a[0] - b[0], a[1] - b[1], a[2] - b[2]]
}

pub fn scale(a: Vec3, factor: f32) -> Vec3 {
    a.map(|v| v * factor)
}

pub fn dot(a: Vec3, b: Vec3) -> f32 {
    a[0] * b[0] + a[1] * b[1] + a[2] * b[2]
}

pub fn cross(a: Vec3, b: Vec3) -> Vec3 {
    [
        a[1] * b[2] - a[2] * b[1],
        a[2] * b[0] - a[0] * b[2],
        a[0] * b[1] - a[1] * b[0],
    ]
}

pub fn normalize(a: Vec3) -> Vec3 {
    scale(a, 1.0 / dot(a, a).sqrt().max(1e-9))
}

pub fn mix(a: Vec3, b: Vec3, t: f32) -> Vec3 {
    add(scale(a, 1.0 - t), scale(b, t))
}

pub fn smoothstep(from: f32, to: f32, value: f32) -> f32 {
    let t = ((value - from) / (to - from)).clamp(0.0, 1.0);
    t * t * (3.0 - 2.0 * t)
}

/// Landmarks that hardly move with the expression: forehead, temples, the
/// corners of the eyes and the bridge of the nose.
const RIGID: [usize; 22] = [
    10, 338, 109, 67, 297, 103, 332, 54, 284, 21, 251, 33, 133, 362, 263, 168, 6, 197, 195, 5, 234,
    454,
];

/// Where the head is: maps the canonical head (centimeters, y up, z to the
/// viewer) to the picture (heights, y up, z to the viewer).
#[derive(Clone, Copy, Debug)]
pub struct Pose {
    /// Rows of the rotation.
    pub rotation: [Vec3; 3],
    pub scale: f32,
    pub translation: Vec3,
}

impl Pose {
    /// Least squares fit of the canonical head onto the landmarks (Horn).
    pub fn fit(face: &Face) -> Self {
        let model = &canonical().vertices;
        let target = |i: usize| {
            let p = face.landmarks[i];
            [p[0], -p[1], -p[2]]
        };
        let count = RIGID.len() as f32;
        let mut model_center = [0.0; 3];
        let mut target_center = [0.0; 3];

        for &i in &RIGID {
            model_center = add(model_center, scale(model[i], 1.0 / count));
            target_center = add(target_center, scale(target(i), 1.0 / count));
        }

        let mut s = [[0.0_f32; 3]; 3];
        let mut model_spread = 0.0;
        let mut target_spread = 0.0;

        for &i in &RIGID {
            let a = sub(model[i], model_center);
            let b = sub(target(i), target_center);
            model_spread += dot(a, a);
            target_spread += dot(b, b);

            for row in 0..3 {
                for column in 0..3 {
                    s[row][column] += a[row] * b[column];
                }
            }
        }

        let [w, x, y, z] = largest_eigenvector([
            [
                s[0][0] + s[1][1] + s[2][2],
                s[1][2] - s[2][1],
                s[2][0] - s[0][2],
                s[0][1] - s[1][0],
            ],
            [
                s[1][2] - s[2][1],
                s[0][0] - s[1][1] - s[2][2],
                s[0][1] + s[1][0],
                s[2][0] + s[0][2],
            ],
            [
                s[2][0] - s[0][2],
                s[0][1] + s[1][0],
                s[1][1] - s[0][0] - s[2][2],
                s[1][2] + s[2][1],
            ],
            [
                s[0][1] - s[1][0],
                s[2][0] + s[0][2],
                s[1][2] + s[2][1],
                s[2][2] - s[0][0] - s[1][1],
            ],
        ]);
        let rotation = [
            [
                1.0 - 2.0 * (y * y + z * z),
                2.0 * (x * y - w * z),
                2.0 * (x * z + w * y),
            ],
            [
                2.0 * (x * y + w * z),
                1.0 - 2.0 * (x * x + z * z),
                2.0 * (y * z - w * x),
            ],
            [
                2.0 * (x * z - w * y),
                2.0 * (y * z + w * x),
                1.0 - 2.0 * (x * x + y * y),
            ],
        ];
        let scale_factor = (target_spread / model_spread.max(1e-9)).sqrt();
        let turned = rotate(&rotation, model_center);

        Self {
            rotation,
            scale: scale_factor,
            translation: sub(target_center, scale(turned, scale_factor)),
        }
    }

    pub fn point(&self, p: Vec3) -> Vec3 {
        add(
            scale(rotate(&self.rotation, p), self.scale),
            self.translation,
        )
    }

    pub fn direction(&self, d: Vec3) -> Vec3 {
        rotate(&self.rotation, d)
    }

    /// A direction in the picture, as the head sees it.
    pub fn to_head(&self, d: Vec3) -> Vec3 {
        let r = &self.rotation;
        [
            r[0][0] * d[0] + r[1][0] * d[1] + r[2][0] * d[2],
            r[0][1] * d[0] + r[1][1] * d[1] + r[2][1] * d[2],
            r[0][2] * d[0] + r[1][2] * d[1] + r[2][2] * d[2],
        ]
    }
}

fn rotate(rotation: &[Vec3; 3], p: Vec3) -> Vec3 {
    [
        dot(rotation[0], p),
        dot(rotation[1], p),
        dot(rotation[2], p),
    ]
}

/// Jacobi iteration for a symmetric 4x4 matrix.
fn largest_eigenvector(mut a: [[f32; 4]; 4]) -> [f32; 4] {
    let mut v = [[0.0_f32; 4]; 4];

    for (i, row) in v.iter_mut().enumerate() {
        row[i] = 1.0;
    }

    for _ in 0..12 {
        for p in 0..3 {
            for q in p + 1..4 {
                if a[p][q].abs() < 1e-12 {
                    continue;
                }

                let theta = 0.5 * (2.0 * a[p][q]).atan2(a[p][p] - a[q][q]);
                let (sin, cos) = theta.sin_cos();

                for row in &mut a {
                    let (x, y) = (row[p], row[q]);
                    row[p] = cos * x + sin * y;
                    row[q] = cos * y - sin * x;
                }

                for k in 0..4 {
                    let (x, y) = (a[p][k], a[q][k]);
                    a[p][k] = cos * x + sin * y;
                    a[q][k] = cos * y - sin * x;
                }

                for row in &mut v {
                    let (x, y) = (row[p], row[q]);
                    row[p] = cos * x + sin * y;
                    row[q] = cos * y - sin * x;
                }
            }
        }
    }

    let best = (0..4)
        .max_by(|&i, &j| a[i][i].total_cmp(&a[j][j]))
        .unwrap_or(0);

    [v[0][best], v[1][best], v[2][best], v[3][best]]
}

/// A damped spring that follows a target.
#[derive(Clone, Copy, Debug, Default)]
pub struct Spring {
    pub value: f32,
    speed: f32,
}

impl Spring {
    pub fn step(&mut self, target: f32, stiffness: f32, damping: f32, elapsed: f32) -> f32 {
        // Small steps keep a stiff spring stable at low frame rates.
        let steps = (elapsed / 0.004).ceil().max(1.0);
        let dt = elapsed / steps;

        for _ in 0..steps as usize {
            self.speed += ((target - self.value) * stiffness - self.speed * damping) * dt;
            self.value += self.speed * dt;
        }

        self.value
    }
}
