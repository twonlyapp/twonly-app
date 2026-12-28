//! A visor with a screen of small lights. It shows two pink hearts and, while
//! the mouth is open, a padlock between running characters: what is said there
//! is encrypted.

use super::maths::{add, normalize, scale, smoothstep, Pose, Spring, Vec3};
use super::output::Output;
use super::solid::{curve, mouth_open, occluder, shadow, shift, Pen, Surface};
use super::tracker::Face;
use std::f32::consts::TAU;

const NOSE_BRIDGE: usize = 6;

/// Half the width of the glass, in centimeters.
const HALF: f32 = 7.7;
/// Columns and rows of the glass, fine enough for the glow of the lights.
const GLASS: [usize; 2] = [80, 30];

const FRAME: Vec3 = [0.93, 0.95, 0.98];
const PINK: Vec3 = [2.6, 0.32, 0.95];
const GREEN: Vec3 = [0.25, 2.3, 0.95];
const WHITE: Vec3 = [1.9, 2.4, 2.1];

const HEART: [&str; 8] = [
    ".##...##.",
    "####.####",
    "#########",
    "#########",
    ".#######.",
    "..#####..",
    "...###...",
    "....#....",
];
const PADLOCK: [&str; 13] = [
    "...#####...",
    "..##...##..",
    ".##.....##.",
    ".##.....##.",
    ".##.....##.",
    "###########",
    "###########",
    "####...####",
    "####...####",
    "#####.#####",
    "#####.#####",
    "###########",
    "###########",
];
/// 0 to 9 and A to F, each row of a character as three bits.
const CHARACTERS: [[u8; 5]; 16] = [
    [7, 5, 5, 5, 7],
    [2, 6, 2, 2, 7],
    [7, 1, 7, 4, 7],
    [7, 1, 3, 1, 7],
    [5, 5, 7, 1, 1],
    [7, 4, 7, 1, 7],
    [7, 4, 7, 5, 7],
    [7, 1, 2, 2, 2],
    [7, 5, 7, 5, 7],
    [7, 5, 7, 1, 7],
    [2, 5, 7, 5, 5],
    [6, 5, 6, 5, 6],
    [3, 4, 4, 4, 3],
    [6, 5, 5, 5, 6],
    [7, 4, 6, 4, 7],
    [7, 4, 6, 4, 4],
];

struct Light {
    x: f32,
    y: f32,
    /// Half its size.
    half: f32,
    color: Vec3,
}

#[derive(Default)]
pub struct LedVisor {
    open: bool,
    /// 0 shows the hearts, 1 the padlock.
    lock: Spring,
}

impl LedVisor {
    pub fn draw(
        &mut self, face: &Face, pose: &Pose, grown: f32, elapsed: f32, time: f32,
        output: &mut Output<'_>,
    ) {
        // Two limits, so that it does not flicker between them.
        self.open = mouth_open(face) > if self.open { 0.035 } else { 0.055 };
        let target = if self.open { 1.0 } else { 0.0 };
        let lock = self.lock.step(target, 260.0, 30.0, elapsed);

        let mut nose = shift(face, pose, NOSE_BRIDGE);
        nose[0] = 0.0;
        // It drops onto the nose.
        let drop = 1.0 - grown;
        let at = add(nose, [0.0, drop * 9.0, drop * 2.0]);

        shadow(
            pose,
            add([0.0, 0.9, 5.0], nose),
            [7.6, 3.2],
            0.36 * grown.clamp(0.0, 1.0),
            output,
        );
        occluder(face, pose, output);

        let mut lights = Vec::new();
        // One goes dark before the other lights up.
        let hearts = 1.0 - smoothstep(0.0, 0.45, lock);
        let locked = smoothstep(0.55, 1.0, lock);

        if hearts > 0.0 {
            // They beat.
            let beat = (time * 7.0).sin().max(0.0).powi(4);
            pair_of_hearts(&mut lights, hearts * (0.9 + 0.2 * beat));
        }
        if locked > 0.0 {
            characters(&mut lights, time, locked);
            padlock(&mut lights, locked);
        }

        let mut pen = Pen {
            pose,
            aspect: face.aspect,
            output,
        };
        // What the glass mirrors moves as the head turns.
        let turn = pose.rotation[0][2] * 9.0 + pose.rotation[1][2] * 4.0;

        glass(&mut pen, at, &lights, turn);
        for light in &lights {
            draw_light(&mut pen, at, light);
        }
        frame(&mut pen, at);
    }
}

/// The edges of the glass; `across` runs from -1 to 1.
fn top(across: f32) -> f32 {
    5.35 - 0.35 * across.powi(4)
}

fn bottom(across: f32) -> f32 {
    let nose = 2.3 * (-(across / 0.16).powi(2)).exp();

    -0.95 + 2.0 * smoothstep(0.72, 1.05, across.abs()) + nose
}

/// Whether a place is on the glass, with some room to the frame.
fn on_glass(x: f32, y: f32) -> bool {
    let across = x / HALF;

    across.abs() < 0.95 && y > bottom(across) + 0.22 && y < top(across) - 0.2
}

/// The visor bends around the face.
fn bend(x: f32, y: f32) -> f32 {
    7.75 - 0.066 * x * x - 0.02 * (y - 2.4).powi(2)
}

fn dots<'a>(picture: &'a [&str]) -> impl Iterator<Item = (f32, f32)> + 'a {
    picture.iter().enumerate().flat_map(|(row, line)| {
        line.bytes()
            .enumerate()
            .filter(|(_, dot)| *dot == b'#')
            .map(move |(column, _)| (row as f32, column as f32))
    })
}

fn pair_of_hearts(lights: &mut Vec<Light>, bright: f32) {
    for side in [-1.0, 1.0] {
        lights.extend(dots(&HEART).map(|(row, column)| Light {
            x: side * 3.95 + (column - 4.0) * 0.50,
            y: 2.3 + (3.5 - row) * 0.50,
            half: 0.205,
            color: scale(PINK, bright),
        }));
    }
}

fn padlock(lights: &mut Vec<Light>, bright: f32) {
    lights.extend(dots(&PADLOCK).map(|(row, column)| Light {
        x: (column - 5.0) * 0.27,
        y: 4.85 - row * 0.245,
        half: 0.128,
        color: scale(WHITE, bright),
    }));
}

fn characters(lights: &mut Vec<Light>, time: f32, bright: f32) {
    const CELL: f32 = 0.235;

    let step = (time * 6.0) as usize;

    for row in 0..4_usize {
        for column in 0..17_usize {
            let (x, y) = ((column as f32 - 8.0) * 0.94, 4.40 - row as f32 * 1.36);
            // Only whole characters, and the padlock has the middle.
            let (wide, high) = (1.5 * CELL, 2.5 * CELL);
            let whole = [(-wide, -high), (wide, -high), (-wide, high), (wide, high)]
                .iter()
                .all(|(dx, dy)| on_glass(x + dx, y + dy));

            if !whole || x.abs() < 2.2 {
                continue;
            }

            let seed = ((row * 31 + column * 17 + step) % 4096) as f32 + 1.0;
            let random = |factor: f32| ((seed * factor).sin().abs() * 43.7).fract();
            let character = CHARACTERS[(random(12.9) * 16.0) as usize % 16];
            let color = scale(GREEN, bright * (0.22 + 0.78 * random(7.7).powi(2)));

            for (r, bits) in character.into_iter().enumerate() {
                for c in 0..3 {
                    if (bits >> (2 - c)) & 1 == 1 {
                        lights.push(Light {
                            x: x + (c as f32 - 1.0) * CELL,
                            y: y - (r as f32 - 2.0) * CELL,
                            half: 0.10,
                            color,
                        });
                    }
                }
            }
        }
    }
}

/// Dark glass, lit by what shines on it.
fn glass(pen: &mut Pen<'_, '_>, at: Vec3, lights: &[Light], turn: f32) {
    let glow = |x: f32, y: f32| {
        let mut sum = [0.0; 3];

        for light in lights {
            let distance =
                ((x - light.x).powi(2) + (y - light.y).powi(2)) / (light.half * light.half * 14.0);

            if distance < 6.0 {
                sum = add(sum, scale(light.color, 0.055 * (-distance).exp()));
            }
        }

        sum.map(|v| v.min(0.55))
    };
    let [columns, rows] = GLASS;
    let mut vertices = Vec::with_capacity((columns + 1) * (rows + 1));

    for row in 0..=rows {
        for column in 0..=columns {
            let across = column as f32 / columns as f32 * 2.0 - 1.0;
            let (low, high) = (bottom(across), top(across));
            let x = across * HALF;
            let y = low + (high - low) * row as f32 / rows as f32;
            let slant = x + y * 0.5 + turn;
            let band = |middle: f32, from: f32, to: f32| {
                1.0 - smoothstep(from, to, (slant - middle).abs())
            };
            let shine = 0.10 * band(-5.2, 0.5, 0.8) + 0.05 * band(-4.0, 0.15, 0.3);

            vertices.push(pen.place(
                add(at, [x, y, bend(x, y)]),
                normalize([0.132 * x, 0.0, 1.0]),
                [0.0; 2],
                Surface {
                    color: add(add([0.012, 0.016, 0.022], [shine; 3]), glow(x, y)),
                    gloss: 0.55,
                    fur: 0.0,
                },
            ));
        }
    }

    for row in 0..rows {
        for column in 0..columns {
            for (r, c) in [(0, 0), (1, 0), (0, 1), (0, 1), (1, 0), (1, 1)] {
                pen.output
                    .solid(&vertices[(row + r) * (columns + 1) + column + c]);
            }
        }
    }
}

fn draw_light(pen: &mut Pen<'_, '_>, at: Vec3, light: &Light) {
    let corners = [(-1.0, -1.0), (1.0, -1.0), (-1.0, 1.0), (1.0, 1.0)].map(|(x, y)| {
        let (x, y) = (light.x + x * light.half, light.y + y * light.half);

        pen.place(
            // Just in front of the glass.
            add(at, [x, y, bend(x, y) + 0.07]),
            [0.0, 0.0, 1.0],
            [0.0; 2],
            Surface {
                color: light.color,
                gloss: 0.0,
                fur: 0.0,
            },
        )
    });

    for i in [0, 1, 2, 2, 1, 3] {
        pen.output.solid(&corners[i]);
    }
}

fn frame(pen: &mut Pen<'_, '_>, at: Vec3) {
    let look = |gloss: f32| {
        move |_: f32, _: f32| Surface {
            color: FRAME,
            gloss,
            fur: 0.0,
        }
    };
    let rim = move |u: f32, v: f32| {
        // Along the top to the right, and back along the bottom.
        let v = v.rem_euclid(1.0);
        let (across, y) = if v < 0.5 {
            let across = v * 4.0 - 1.0;
            (across, top(across))
        } else {
            let across = 3.0 - v * 4.0;
            (across, bottom(across))
        };
        let (sin, cos) = (u * TAU).sin_cos();
        let out = if across.abs() > 0.98 {
            cos * 0.2 * across.signum()
        } else {
            0.0
        };

        add(
            at,
            [
                across * HALF + out,
                y + cos * 0.24,
                bend(across * HALF, y) + sin * 0.34,
            ],
        )
    };

    pen.surface(8, 100, rim, look(0.8));

    for side in [-1.0_f32, 1.0] {
        let spine = [
            [7.6, 3.0, 3.8],
            [8.5, 3.1, 2.4],
            [9.0, 3.3, 0.4],
            [9.0, 3.2, -3.0],
            [8.3, 2.4, -6.0],
        ]
        .map(|p| add(at, [p[0] * side, p[1], p[2]]));
        let arm = move |u: f32, v: f32| {
            let (sin, cos) = (v * TAU).sin_cos();
            let middle = curve(&spine, u.clamp(0.0, 1.0));

            add(middle, [sin * 0.28, cos * (1.25 - 0.7 * u), 0.0])
        };

        pen.surface(12, 12, arm, look(0.7));
    }
}
