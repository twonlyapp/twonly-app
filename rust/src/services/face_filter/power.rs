//! Decides whether the phone has time for a second person.
//!
//! The renderer reports how long each frame took. A second person is followed
//! only while the frames stay well within the time the camera leaves for them,
//! so the picture never stutters because of it.

/// The camera takes 30 pictures a second.
const FRAME: f64 = 1.0 / 30.0;
/// How much of a frame's time may be expected to be used, and how much may
/// really be used, before one person has to do. The gap keeps it from changing
/// back and forth.
const ENOUGH: f64 = 0.85;
const TOO_MUCH: f64 = 0.95;
/// What a second person adds to a frame's time, before it was measured.
const EXPECTED: f64 = 0.4;
/// The first frames of a filter also load what it needs.
const WARM_UP: u32 = 12;

#[derive(Clone, Copy, Default)]
struct Average {
    seconds: f64,
    frames: u32,
}

impl Average {
    fn add(&mut self, seconds: f64) {
        self.frames = self.frames.saturating_add(1);
        // The frames of the warm-up are soon forgotten.
        let weight = if self.frames <= WARM_UP { 0.5 } else { 0.08 };
        self.seconds += (seconds.min(3.0 * FRAME) - self.seconds) * weight;
    }

    fn is_known(&self) -> bool {
        self.frames > WARM_UP
    }
}

#[derive(Default)]
pub struct Power {
    /// Time for a frame with one person and with two.
    average: [Average; 2],
    /// What the second person added when it was too much.
    extra: Option<f64>,
    for_two: bool,
}

impl Power {
    pub fn is_enough_for_two(&self) -> bool {
        self.for_two
    }

    /// A frame with this many people took this long.
    pub fn spent(&mut self, seconds: f64, people: usize) {
        if !(1..=2).contains(&people) || !seconds.is_finite() {
            return;
        }

        self.average[people - 1].add(seconds);
        let now = self.average[people - 1];
        let one = self.average[0];

        if !now.is_known() {
            return;
        }

        if self.for_two {
            if now.seconds > TOO_MUCH * FRAME {
                self.for_two = false;
                self.extra = Some((now.seconds - one.seconds).max(one.seconds * EXPECTED));
            }
        } else if people == 1 {
            let extra = self.extra.unwrap_or(one.seconds * EXPECTED);

            if one.seconds + extra < ENOUGH * FRAME {
                self.for_two = true;
                self.average[1] = Average::default();
            }
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn run(power: &mut Power, frames: usize, one: f64, two: f64) -> usize {
        let mut changes = 0;

        for _ in 0..frames {
            let before = power.is_enough_for_two();
            let (seconds, people) = if before { (two, 2) } else { (one, 1) };
            power.spent(seconds, people);
            changes += usize::from(before != power.is_enough_for_two());
        }

        changes
    }

    #[test]
    fn a_fast_phone_gets_a_second_person() {
        let mut power = Power::default();
        assert!(!power.is_enough_for_two());
        assert_eq!(run(&mut power, 900, 0.010, 0.017), 1);
        assert!(power.is_enough_for_two());
    }

    #[test]
    fn a_slow_phone_never_tries() {
        let mut power = Power::default();
        assert_eq!(run(&mut power, 900, 0.024, 0.040), 0);
        assert!(!power.is_enough_for_two());
    }

    #[test]
    fn a_phone_that_turns_out_too_slow_tries_only_once() {
        let mut power = Power::default();
        assert_eq!(run(&mut power, 900, 0.016, 0.036), 2);
        assert!(!power.is_enough_for_two());
    }

    #[test]
    fn a_phone_that_gets_hot_goes_back_to_one_person() {
        let mut power = Power::default();
        run(&mut power, 100, 0.010, 0.017);
        assert_eq!(run(&mut power, 900, 0.022, 0.037), 1);
        assert!(!power.is_enough_for_two());
    }
}
