//! A rainbow that pours out of the open mouth, with stars in it. Small painted
//! rainbows on the cheeks show that the filter is on.

use super::maths::{add, mix, normalize, scale, smoothstep, Pose, Vec3};
use super::output::Output;
use super::paint::{cover, glitter, smooth, Paint};
use super::solid::{in_head, mouth_open, occluder, Pen, Surface};
use super::tracker::Face;
use std::f32::consts::TAU;
use std::sync::OnceLock;

const COLORS: [Vec3; 7] = [
    [1.05, 0.12, 0.14],
    [1.10, 0.48, 0.08],
    [1.10, 0.92, 0.14],
    [0.18, 0.86, 0.26],
    [0.12, 0.70, 1.05],
    [0.22, 0.30, 1.05],
    [0.68, 0.22, 0.98],
];

/// Centimeters per second, and how far it falls before it is out of sight.
const SPEED: f32 = 46.0;
const LENGTH: f32 = 46.0;

/// Corners and middle of the open mouth.
const CORNERS: [usize; 2] = [78, 308];
const UPPER_LIP: usize = 13;
const LOWER_LIP: usize = 14;

#[derive(Default)]
pub struct Rainbow {
    /// How far its first and its last part have come.
    front: f32,
    back: f32,
    flowing: bool,
    /// Which way is down, for the head; it follows a turning head slowly.
    down: Option<Vec3>,
}

impl Rainbow {
    pub fn draw(
        &mut self, face: &Face, pose: &Pose, grown: f32, elapsed: f32, time: f32,
        output: &mut Output<'_>,
    ) {
        static DESIGN: OnceLock<Paint> = OnceLock::new();

        occluder(face, pose, output);
        DESIGN.get_or_init(design).draw(face, pose, grown, output);

        self.flow(mouth_open(face), elapsed);

        let down = pose.to_head([0.0, -1.0, 0.0]);
        let slow = self.down.map_or(down, |last| {
            normalize(mix(last, down, (elapsed * 9.0).min(1.0)))
        });
        self.down = Some(slow);

        if self.front - self.back < 0.3 {
            return;
        }

        let [left, right] = CORNERS.map(|i| in_head(face, pose, i));
        let (upper, lower) = (
            in_head(face, pose, UPPER_LIP),
            in_head(face, pose, LOWER_LIP),
        );
        let stream = Stream {
            // Behind the lips, so that it comes out between them.
            root: add(mix(upper, lower, 0.12), [0.0, 0.0, -1.2]),
            down: slow,
            half: ((right[0] - left[0]) * 0.45).clamp(0.8, 2.8),
            height: (upper[1] - lower[1]).clamp(0.3, 3.5),
            time,
        };
        let mut pen = Pen {
            pose,
            aspect: face.aspect,
            output,
        };

        for (i, color) in COLORS.into_iter().enumerate() {
            stream.stripe(&mut pen, i, color, self.back, self.front);
        }

        stream.stars(&mut pen, self.back, self.front);
    }

    fn flow(&mut self, open: f32, elapsed: f32) {
        // Two limits, so that it does not stutter between them.
        self.flowing = open > if self.flowing { 0.035 } else { 0.055 };

        if self.flowing {
            if self.back > 0.0 {
                // It had stopped: what still falls is let go of.
                self.front = 0.0;
                self.back = 0.0;
            }

            self.front = (self.front + SPEED * elapsed).min(LENGTH);
        } else if self.front > 0.0 {
            self.back += SPEED * elapsed;
            self.front = (self.front + SPEED * elapsed).min(LENGTH);

            if self.back >= self.front {
                self.front = 0.0;
                self.back = 0.0;
            }
        }
    }
}

struct Stream {
    root: Vec3,
    down: Vec3,
    /// Half its width in the mouth.
    half: f32,
    /// How far the mouth is open.
    height: f32,
    time: f32,
}

impl Stream {
    /// `across` runs from -1 to 1, `way` is counted in centimeters.
    fn at(&self, across: f32, way: f32) -> Vec3 {
        let out = 4.2 * (1.0 - (-way / 2.6).exp());
        let fall = (way - 1.6).max(0.0).powi(2) / (way + 2.0);
        let wide = self.half * (1.0 + 0.030 * way);
        let sway = 0.022 * way * (way * 0.30 - self.time * 5.0).sin();
        let ripple = 0.25 * (way * 0.75 - self.time * 9.0 + across * 1.2).sin();

        add(
            add(self.root, scale(self.down, fall)),
            [
                across * wide + sway,
                0.0,
                // Bulges in the middle.
                out + 0.5 * (1.0 - across * across) + ripple * smoothstep(1.0, 6.0, way),
            ],
        )
    }

    fn stripe(&self, pen: &mut Pen<'_, '_>, index: usize, color: Vec3, back: f32, front: f32) {
        let middle = (index as f32 + 0.5) / COLORS.len() as f32 * 2.0 - 1.0;
        let half = 1.0 / COLORS.len() as f32;
        let shape = |u: f32, v: f32| {
            let way = back + (front - back) * u.clamp(0.0, 1.0);
            let (sin, cos) = (v * TAU).sin_cos();
            // Round at the front, each stripe by itself.
            let end = smoothstep(front, front - 1.2, way).sqrt();
            let p = self.at(middle + cos * half * 1.12 * end, way);
            // Fills the mouth where it starts.
            let thick = 0.30 + self.height * 0.5 * smoothstep(2.6, 0.0, way);

            add(
                p,
                [
                    0.0,
                    sin * thick * end * smoothstep(5.0, 1.0, way),
                    sin * 0.30 * end * smoothstep(1.0, 5.0, way),
                ],
            )
        };

        pen.surface(36, 8, shape, |u, _| {
            let way = back + (front - back) * u;
            // Light that runs down with it.
            let glint = (way * 0.55 - self.time * 12.0 + index as f32 * 0.25)
                .sin()
                .max(0.0)
                .powi(8);

            Surface {
                color: mix(color, [1.3; 3], 0.45 * glint),
                gloss: 0.35,
                fur: 0.0,
            }
        });
    }

    fn stars(&self, pen: &mut Pen<'_, '_>, back: f32, front: f32) {
        for i in 0..7 {
            let seed = i as f32;
            let way = (seed * 6.6 + self.time * SPEED * 0.55) % LENGTH;

            if way < back + 1.5 || way > front - 1.0 {
                continue;
            }

            let across = (seed * 2.4).sin() * 0.95;
            let center = add(self.at(across, way), [0.0, 0.0, 0.9]);
            let size = 0.62 + 0.22 * (seed * 1.7).sin();
            let spin = self.time * 2.5 + seed;
            let shape = move |u: f32, v: f32| {
                let angle = v * TAU;
                let point = 0.42 + 0.58 * (angle * 2.5).cos().abs().powf(1.6);
                let (thick, out) = ((u - 0.5) * TAU * 0.5).sin_cos();
                let radius = size * point * out.max(0.0);

                add(
                    center,
                    [
                        (angle + spin).cos() * radius,
                        (angle + spin).sin() * radius,
                        thick * 0.28 * size,
                    ],
                )
            };

            pen.surface(6, 30, shape, |_, _| Surface {
                color: [1.5, 1.25, 0.35],
                gloss: 0.5,
                fur: 0.0,
            });
        }
    }
}

fn design() -> Paint {
    let mut paint = Paint::default();

    for side in [-1.0, 1.0] {
        for (i, color) in [0, 1, 2, 3, 4, 6]
            .map(|i| COLORS[i])
            .into_iter()
            .enumerate()
        {
            // Arcs from beside the nose to the cheek.
            let down = i as f32 * 0.30;
            paint.line(
                &smooth(
                    &[
                        [2.0 + down * 0.35, 0.1 - down],
                        [3.2, 1.05 - down],
                        [4.7, 1.05 - down],
                        [6.0 - down * 0.35, 0.0 - down],
                    ],
                    side,
                    18,
                ),
                |t| 0.19 * smoothstep(0.0, 0.08, t) * smoothstep(1.0, 0.92, t),
                cover(color),
                0.9,
            );
        }

        paint.spot(
            [4.0 * side, 0.2],
            |angle| [angle.cos() * 2.3, angle.sin() * 1.3],
            0.5,
            glitter(1.0),
            1.0,
        );
    }

    paint
}
