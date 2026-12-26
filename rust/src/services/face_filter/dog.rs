//! The dog: ears, nose, muzzle and a tongue that comes out with the mouth.

use super::maths::{add, cross, mix, normalize, scale, smoothstep, sub, Pose, Spring, Vec3};
use super::output::Output;
use super::solid::{self, curve, in_head, mouth_open, occluder, shift, sphere, Pen, Surface};
use super::tracker::Face;
use std::f32::consts::TAU;

const NOSE_TIP: usize = 4;
const LOWER_LIP: usize = 14;

const BROWN: Vec3 = [0.60, 0.36, 0.18];
const DARK_BROWN: Vec3 = [0.34, 0.18, 0.09];
const TAN: Vec3 = [0.80, 0.58, 0.38];
const CREAM: Vec3 = [0.95, 0.89, 0.80];
const PINK: Vec3 = [0.90, 0.42, 0.46];

/// Length of the fur in centimeters.
const FUR: f32 = 0.55;

#[derive(Default)]
pub struct Dog {
    /// How far the tips of the ears are off their resting place, per axis.
    ears: [Spring; 3],
    tongue: Spring,
    last_position: Option<Vec3>,
}

impl Dog {
    pub fn draw(
        &mut self, face: &Face, pose: &Pose, grown: f32, elapsed: f32, output: &mut Output<'_>,
    ) {
        let swing = self.swing_ears(pose, elapsed);
        // Real noses and mouths are not where the average face has them.
        let nose_shift = shift(face, pose, NOSE_TIP);
        let lower_lip = in_head(face, pose, LOWER_LIP);
        let open = mouth_open(face);
        let tongue = self
            .tongue
            .step(smoothstep(0.045, 0.13, open), 190.0, 17.0, elapsed)
            .max(0.0);

        output.set_fur(FUR * pose.scale * grown);
        shadows(pose, nose_shift, grown, output);
        occluder(face, pose, output);

        let mut pen = Pen {
            pose,
            aspect: face.aspect,
            output,
        };

        for side in [-1.0, 1.0] {
            ear(&mut pen, side, swing, grown);
            puff(&mut pen, side, nose_shift, grown);
        }

        snout_nose(&mut pen, nose_shift, grown);

        if tongue > 0.03 {
            draw_tongue(&mut pen, lower_lip, tongue);
        }
    }

    /// The ears hang down whichever way the head leans, and lag behind when
    /// it moves.
    fn swing_ears(&mut self, pose: &Pose, elapsed: f32) -> Vec3 {
        let position = scale(pose.point([0.0, 9.0, 0.0]), 1.0 / pose.scale);
        let moved = self
            .last_position
            .map_or([0.0; 3], |last| pose.to_head(sub(position, last)));
        self.last_position = Some(position);

        let down = pose.to_head([0.0, -1.0, 0.0]);
        let rest = scale(sub(down, [0.0, -1.0, 0.0]), 4.0);
        let mut swing = [0.0; 3];

        for axis in 0..3 {
            let spring = &mut self.ears[axis];
            spring.value = (spring.value - moved[axis] * 0.75).clamp(-6.0, 6.0);
            swing[axis] = spring.step(rest[axis], 120.0, 7.5, elapsed);
        }

        swing
    }
}

/// Soft shadows that seat the muzzle and the ears on the head.
fn shadows(pose: &Pose, nose_shift: Vec3, grown: f32, output: &mut Output<'_>) {
    let mut shadow = |center: Vec3, radius: [f32; 2], strength: f32| {
        solid::shadow(pose, center, radius, strength * grown.min(1.0), output);
    };

    shadow(add([0.0, -2.9, 6.0], nose_shift), [4.6, 2.9], 0.42);
    shadow([-6.0, 7.3, 2.0], [3.4, 2.6], 0.38);
    shadow([6.0, 7.3, 2.0], [3.4, 2.6], 0.38);
}

fn ear(pen: &mut Pen<'_, '_>, side: f32, swing: Vec3, grown: f32) {
    // The left ear, seen from the front, mirrored for the right one.
    let resting = [
        [4.2, 7.4, 0.6],
        [6.2, 14.0, -0.4],
        [12.0, 13.6, 0.4],
        [11.8, 7.4, 2.6],
        [10.4, 3.4, 3.4],
    ];
    let mut spine = resting;

    for (i, p) in spine.iter_mut().enumerate() {
        let t = i as f32 / 4.0;
        p[0] *= side;
        *p = add(*p, scale(swing, t * t));
        *p = mix(
            [resting[0][0] * side, resting[0][1], resting[0][2]],
            *p,
            grown,
        );
    }

    let facing = normalize([0.35 * side, 0.05, 1.0]);
    let shape = move |u: f32, v: f32| {
        let u = u.clamp(0.0, 1.0);
        let center = curve(&spine, u);
        let tangent = normalize(sub(
            curve(&spine, (u + 0.01).min(1.0)),
            curve(&spine, (u - 0.01).max(0.0)),
        ));
        let across = normalize(cross(tangent, facing));
        let out = cross(across, tangent);
        // Narrow at the head, widest below the bend, round at the tip.
        let profile = (1.45 + 1.75 * smoothstep(0.0, 0.62, u))
            * (1.0 - ((u - 0.72).max(0.0) / 0.28).powi(2)).max(0.0).sqrt()
            * smoothstep(-0.12, 0.10, u);
        let (sin, cos) = (v * TAU).sin_cos();
        let width = profile * grown;
        // Cupped: the edges come forward around the hollow of the ear.
        let cup = 0.22 * width * cos * cos;

        add(
            add(center, scale(across, cos * width)),
            scale(out, sin * 0.42 * width.min(1.4) + cup),
        )
    };

    pen.surface(24, 20, shape, |u, v| {
        let (sin, cos) = (v * TAU).sin_cos();
        // The hollow in front, near the head.
        let hollow = smoothstep(0.25, 0.7, sin)
            * (1.0 - smoothstep(0.35, 0.72, cos.abs()))
            * (1.0 - smoothstep(0.34, 0.52, u))
            * smoothstep(0.02, 0.12, u);
        let fur = mix(BROWN, DARK_BROWN, smoothstep(0.35, 0.95, u));

        Surface {
            color: mix(fur, scale(PINK, 0.8), hollow * 0.85),
            gloss: 0.08,
            fur: 1.0 - 0.8 * hollow,
        }
    });
}

/// One half of the muzzle.
fn puff(pen: &mut Pen<'_, '_>, side: f32, shift: Vec3, grown: f32) {
    let center = add([1.45 * side, -2.55, 6.15], shift);
    let radius = scale([2.25, 1.5, 1.75], grown);
    let shape = move |u: f32, v: f32| {
        let n = sphere(u, v);

        add(
            center,
            [
                n[0] * radius[0],
                // Lower on the outside, like lips that hang a little.
                n[1] * radius[1] - 0.28 * n[0] * side * grown,
                n[2] * radius[2] * (1.0 - 0.25 * (n[0] * side).max(0.0)),
            ],
        )
    };

    pen.surface(16, 22, shape, |u, v| {
        let n = sphere(u, v);
        let out = n[0] * side;
        let edge = smoothstep(0.45, 0.95, out.max(n[1] * 0.9));
        let mut color = mix(CREAM, TAN, edge);

        // Where the whiskers grow.
        for spot in [[0.25, 0.1], [0.55, 0.2], [0.42, -0.25], [0.72, -0.12]] {
            let d = (out - spot[0]).hypot(n[1] - spot[1]);

            if n[2] > 0.0 {
                color = mix(color, DARK_BROWN, 0.85 * (1.0 - smoothstep(0.05, 0.10, d)));
            }
        }

        Surface {
            color,
            gloss: 0.05,
            fur: 0.5,
        }
    });
}

fn snout_nose(pen: &mut Pen<'_, '_>, shift: Vec3, grown: f32) {
    let center = add([0.0, -0.55, 7.75], shift);
    let nostril = |n: Vec3| {
        let d = ((n[0].abs() - 0.42) / 0.20).hypot((n[1] + 0.22) / 0.26);

        if n[2] > 0.0 {
            1.0 - smoothstep(0.4, 1.15, d)
        } else {
            0.0
        }
    };
    let shape = move |u: f32, v: f32| {
        let n = sphere(u, v);
        let dent = nostril(n) * 0.42;
        // Wide on top and narrow below.
        let width = 1.85 * (1.0 + 0.28 * n[1]);

        add(
            center,
            scale(
                [n[0] * width, n[1] * 1.25, n[2] * 1.15 * (1.0 - dent)],
                grown,
            ),
        )
    };

    pen.surface(22, 30, shape, |u, v| Surface {
        color: mix([0.075, 0.06, 0.065], [0.008; 3], nostril(sphere(u, v))),
        gloss: 1.0 - nostril(sphere(u, v)),
        fur: 0.0,
    });
}

fn draw_tongue(pen: &mut Pen<'_, '_>, lower_lip: Vec3, out: f32) {
    let root = add(lower_lip, [0.0, 0.25, -1.6]);
    let spine = [
        root,
        add(root, scale([0.0, 0.3, 2.0], out.min(1.0))),
        add(root, scale([0.0, 0.0, 3.6], out)),
        add(root, scale([0.0, -2.6, 4.0], out)),
        add(root, scale([0.0, -5.4, 3.3], out)),
    ];
    let shape = move |u: f32, v: f32| {
        let u = u.clamp(0.0, 1.0);
        let center = curve(&spine, u);
        let tangent = normalize(sub(
            curve(&spine, (u + 0.01).min(1.0)),
            curve(&spine, (u - 0.01).max(0.0)),
        ));
        let across = [1.0, 0.0, 0.0];
        let up = normalize(cross(across, tangent));
        let profile = (1.15 + 0.45 * smoothstep(0.2, 0.75, u))
            * (1.0 - ((u - 0.70).max(0.0) / 0.30).powi(2)).max(0.0).sqrt();
        let (sin, cos) = (v * TAU).sin_cos();
        // A groove down the middle.
        let groove = 0.16 * (-(cos / 0.22).powi(2)).exp() * sin.abs();

        add(
            add(center, scale(across, cos * profile)),
            scale(up, sin * 0.34 * profile.min(1.0) - sin.signum() * groove),
        )
    };

    pen.surface(16, 20, shape, |_, v| {
        let cos = (v * TAU).cos();

        Surface {
            color: mix(
                PINK,
                [0.72, 0.24, 0.30],
                (-(cos / 0.16).powi(2)).exp() * 0.7,
            ),
            gloss: 0.55,
            fur: 0.0,
        }
    });
}
