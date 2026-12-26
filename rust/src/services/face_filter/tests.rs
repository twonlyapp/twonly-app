use super::maths::Pose;
use super::output::{Output, CAPACITY, HEADER};
use super::tracker::{canonical, Face, LANDMARKS, SKIN};
use super::{beard, dog, face_swap, sunglasses, warps, FaceFilter, Filter, Step};

/// The average face, turned by `yaw`, in the middle of a portrait picture.
fn face(yaw: f32, mouth: f32) -> Face {
    let (sin, cos) = yaw.sin_cos();
    let landmarks = canonical()
        .vertices
        .iter()
        .enumerate()
        .map(|(i, v)| {
            let y = v[1] - if i == 14 { mouth } else { 0.0 };
            let x = cos * v[0] + sin * v[2];
            let z = cos * v[2] - sin * v[0];

            [0.28 + x * 0.02, 0.5 - y * 0.02, -z * 0.02]
        })
        .collect();

    Face {
        landmarks,
        aspect: 0.5625,
        light: [1.0; 3],
        light_direction: [0.0, 0.0, 1.0],
        skin: [[0.6, 0.45, 0.4]; SKIN.len()],
    }
}

#[test]
fn pose_recovers_a_turned_head() {
    let yaw = 0.5_f32;
    let pose = Pose::fit(&face(yaw, 0.0));

    assert!((pose.scale - 0.02).abs() < 1e-4);
    assert!((pose.rotation[0][0] - yaw.cos()).abs() < 1e-3);
    assert!((pose.rotation[0][2] - yaw.sin()).abs() < 1e-3);

    let tip = pose.point(canonical().vertices[4]);
    let landmark = face(yaw, 0.0).landmarks[4];
    assert!((tip[0] - landmark[0]).abs() < 1e-3);
    assert!((-tip[1] - landmark[1]).abs() < 1e-3);
}

#[test]
fn a_dog_with_its_tongue_out_fits_the_output() {
    let mut data = vec![0.0; CAPACITY];
    let face = face(0.3, 4.0);
    let pose = Pose::fit(&face);
    let mut dog = dog::Dog::default();
    let mut closed = 0.0;

    for frame in 0..40 {
        let mut output = Output::new(&mut data);
        output.clear();
        dog.draw(&face, &pose, 1.0, 1.0 / 30.0, &mut output);

        if frame == 0 {
            closed = data[2];
        }
    }

    // The tongue comes out over the first frames.
    assert!(data[2] >= closed);
    let used = HEADER + data[1] as usize * 3 + data[2] as usize * 14;
    assert!(used < CAPACITY, "{used} of {CAPACITY}");
    assert!(data[..used].iter().all(|v| v.is_finite()));
}

#[test]
fn a_beard_and_sunglasses_fit_the_output() {
    let mut data = vec![0.0; CAPACITY];
    let face = face(-0.4, 3.0);
    let pose = Pose::fit(&face);
    let mut sunglasses = sunglasses::Sunglasses::default();

    for which in 0..2 {
        for _ in 0..10 {
            let mut output = Output::new(&mut data);
            output.clear();

            if which == 0 {
                beard::draw(&face, &pose, 1.0, &mut output);
            } else {
                sunglasses.draw(&face, &pose, 1.0, 1.0 / 30.0, &mut output);
            }
        }

        let used = HEADER + data[1] as usize * 3 + data[2] as usize * 14;
        assert!(data[2] > 0.0 && used < CAPACITY, "{used} of {CAPACITY}");
        assert!(data[..used].iter().all(|v| v.is_finite()));
    }
}

#[test]
fn swapped_faces_lie_on_the_other_head() {
    let mut data = vec![0.0; CAPACITY];
    let mut faces = [face(0.2, 0.0), face(-0.3, 1.0)];

    for p in &mut faces[1].landmarks {
        p[0] += 0.3;
    }

    faces[1].skin = [[0.3, 0.2, 0.16]; SKIN.len()];
    face_swap::draw([&faces[0], &faces[1]], 1.0, &mut Output::new(&mut data));

    let count = canonical().triangles.len() * 3;
    assert_eq!(data[2] as usize, 2 * count);

    let middle = |face: usize, column: usize| {
        (0..count)
            .map(|i| data[HEADER + (face * count + i) * 14 + column])
            .sum::<f32>()
            / count as f32
    };
    // The heads are turned, which moves their middles a little. The first is
    // on the left head with the picture of the right one.
    let apart = 0.3 / 0.5625;
    assert!((middle(1, 0) - middle(0, 0) - apart).abs() < 0.08);
    assert!((middle(0, 9) - middle(1, 9) - apart).abs() < 0.08);
    // And skin as bright as the left one's.
    assert!((0.3 * middle(0, 6) + middle(0, 3) - 0.6).abs() < 0.01);
    assert!(data[..HEADER + 2 * count * 14]
        .iter()
        .all(|v| v.is_finite()));
}

#[test]
fn warps_stay_on_the_face() {
    let mut data = vec![0.0; CAPACITY];

    for draw in [warps::big_eyes, warps::big_mouth] {
        let mut output = Output::new(&mut data);
        output.clear();
        draw(&face(0.0, 0.0), 1.0, &mut output);

        assert!(data[23] > 0.0, "no warp");
        assert!((0.1..0.5).contains(&data[16]) && (0.2..0.9).contains(&data[17]));
    }
}

#[test]
fn an_empty_picture_has_no_face() {
    let mut filter = FaceFilter::new().unwrap();
    let mut data = vec![0.0; CAPACITY];
    let crop = filter.next_crop(0.5625, 1.0);
    assert_eq!(crop.size, 128);

    let pixels = vec![90; crop.size * crop.size * 4];
    let step = filter
        .process(&pixels, Filter::Dog, 1.0, &mut Output::new(&mut data))
        .unwrap();
    assert_eq!(step, Step::Done);
    assert_eq!(data[0], 0.0);

    // Not every frame is searched while there is no face.
    assert_eq!(filter.next_crop(0.5625, 1.03).size, 0);
    assert_eq!(filter.next_crop(0.5625, 1.2).size, 128);
    assert_eq!(canonical().vertices.len(), LANDMARKS);
}
