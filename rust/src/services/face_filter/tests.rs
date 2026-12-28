use super::maths::Pose;
use super::output::{Layer, Output, CAPACITY, HEADER, PEOPLE, PERSON, WARPS};
use super::tracker::{canonical, Face, LANDMARKS, SKIN};
use super::{
    angel, beard, clown, devil, dog, face_swap, led_visor, make_up, old_age, rainbow, solid,
    sunglasses, warps, FaceFilter, Filter, Step,
};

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

/// How many numbers one person took.
fn size(data: &[f32], person: usize) -> usize {
    let at = PEOPLE + person * PERSON;

    data[at] as usize * 3 + (data[at + 1] + data[at + 9]) as usize * 14
}

/// How many numbers were written, and the solid vertices of the first person.
fn used(data: &[f32]) -> (usize, f32) {
    let numbers: usize = (0..data[0] as usize).map(|i| size(data, i)).sum();

    (HEADER + numbers, data[PEOPLE + 1])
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
fn every_filter_fits_the_output_on_two_people() {
    let mut data = vec![0.0; CAPACITY];
    let faces = [face(0.3, 4.0), face(-0.4, 3.0)];
    let closed = [face(0.3, 0.0), face(-0.4, 0.0)];
    let mut dogs = [dog::Dog::default(), dog::Dog::default()];
    let mut sunglasses = [(); 2].map(|()| sunglasses::Sunglasses::default());
    let mut rainbows = [(); 2].map(|()| rainbow::Rainbow::default());
    let mut visors = [(); 2].map(|()| led_visor::LedVisor::default());

    for which in 0..11 {
        // The dog's tongue and the rainbow come out over the first frames.
        for frame in 0..60 {
            let time = frame as f32 / 30.0;
            let mut output = Output::new(&mut data);
            output.clear();

            for (i, face) in faces.iter().enumerate() {
                let pose = Pose::fit(face);
                output.add_person(face, [Layer::Front, Layer::Back][i]);

                match which {
                    0 => dogs[i].draw(face, &pose, 1.0, 1.0 / 30.0, &mut output),
                    1 => beard::draw(face, &pose, 1.0, &mut output),
                    2 => sunglasses[i].draw(face, &pose, 1.0, 1.0 / 30.0, &mut output),
                    3 => devil::draw(face, &pose, 1.0, &mut output),
                    4 => angel::draw(face, &pose, 1.0, time, &mut output),
                    5 => clown::draw(face, &pose, 1.0, &mut output),
                    6 => {
                        solid::occluder(face, &pose, &mut output);
                        make_up::draw(face, &pose, 1.0, &mut output);
                    }
                    7 => old_age::draw(face, &pose, 1.0, &mut output),
                    8 => rainbows[i].draw(face, &pose, 1.0, 1.0 / 30.0, time, &mut output),
                    // Its padlock, and with closed mouths its hearts.
                    9 => visors[i].draw(face, &pose, 1.0, 1.0 / 30.0, time, &mut output),
                    _ => {
                        let face = &closed[i];
                        visors[i].draw(face, &pose, 1.0, 1.0 / 30.0, time, &mut output);
                    }
                }
            }
        }

        let (used, solids) = used(&data);
        println!("filter {which}: {used} of {CAPACITY}");
        // Make-up is only paint.
        assert_eq!(solids > 0.0, which != 6);
        assert_eq!(data[PEOPLE + 9] > 0.0, (3..9).contains(&which));
        assert!(used < CAPACITY, "{used} of {CAPACITY}");
        assert!(data[..used].iter().all(|v| v.is_finite()));

        // Everything on the first head is in front of the second one.
        let first = size(&data, 0);
        assert!(data[HEADER + 2] >= 0.0);
        assert!(data[HEADER + first + 2] <= 0.0);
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
    let mut output = Output::new(&mut data);
    output.add_person(&faces[0], Layer::Only);
    face_swap::draw([&faces[0], &faces[1]], 1.0, &mut output);

    let count = canonical().triangles.len() * 3;
    assert_eq!(used(&data).1 as usize, 2 * count);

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
        // On two people.
        draw(&face(0.0, 0.0), 1.0, &mut output);
        let one = data[WARPS..].iter().skip(7).step_by(8).take(8).sum::<f32>();
        let mut output = Output::new(&mut data);
        output.clear();
        draw(&face(0.0, 0.0), 1.0, &mut output);
        draw(&face(0.2, 0.0), 1.0, &mut output);

        let warps = &data[WARPS..WARPS + 64];
        assert!(one > 0.0, "no warp");
        assert_eq!(warps.iter().skip(7).step_by(8).sum::<f32>(), 2.0 * one);
        assert!((0.1..0.5).contains(&warps[0]) && (0.2..0.9).contains(&warps[1]));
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
