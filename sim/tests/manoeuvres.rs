use himalayan_sim::{Bike, Inputs, Params, Terrain};

const DT: f64 = 5e-4;

fn bike(terrain: Terrain, speed: f64) -> Bike {
    let mut b = Bike::new(&Params::project(), terrain, 3);
    if speed > 0.0 {
        b.set_speed(speed);
    }
    b
}

/// Ride for `secs`, calling `input` with the time since the start of this leg.
fn ride(b: &mut Bike, secs: f64, dt: f64, mut input: impl FnMut(f64) -> Inputs, mut watch: impl FnMut(f64, &Bike)) {
    for i in 0..(secs / dt).round() as usize {
        let t = i as f64 * dt;
        b.step(&input(t), dt);
        watch(t, b);
    }
}

fn throttle(x: f64) -> Inputs {
    Inputs { throttle: x, ..Default::default() }
}

#[test]
fn static_mass_and_loads() {
    let mut b = bike(Terrain::Flat, 0.0);
    ride(&mut b, 3.0, DT, |_| Inputs::default(), |_, _| {});
    let t = b.telemetry;
    // Official kerb mass is 196 kg; the part model plus fluids must land on it, plus 75 kg of rider.
    assert!((b.total_mass() - (196.0 + 75.0)).abs() < 1.0, "{}", b.total_mass());
    let weight = b.total_mass() * 9.81;
    assert!((t.front.load + t.rear.load - weight).abs() < 0.01 * weight, "{} {}", t.front.load, t.rear.load);
    // Sag with rider between 20 and 35 percent of 200 mm.
    for sag in [t.fork_travel, t.rear_travel] {
        assert!((0.040..0.070).contains(&sag), "sag {sag}");
    }
    assert!(t.speed.abs() < 0.05 && t.roll.abs() < 0.01);
}

#[test]
fn countersteers_and_holds_the_asked_lean() {
    let mut b = bike(Terrain::Flat, 20.0);
    ride(&mut b, 1.0, DT, |_| throttle(0.2), |_, _| {});
    let mut most_left: f64 = 0.0;
    ride(&mut b, 0.4, DT, |_| Inputs { lean: 0.45, ..throttle(0.2) }, |_, b| most_left = most_left.max(b.telemetry.steer));
    assert!(most_left > 0.002, "no countersteer: {most_left}");
    ride(&mut b, 6.0, DT, |_| Inputs { lean: 0.45, ..throttle(0.2) }, |_, _| {});
    let t = b.telemetry;
    assert!((t.roll - 0.45).abs() < 0.05, "lean {}", t.roll);
    assert!(t.steer < 0.0 && t.heading != 0.0);
    // And stands back up.
    ride(&mut b, 4.0, DT, |_| throttle(0.2), |_, _| {});
    assert!(b.telemetry.roll.abs() < 0.04, "roll {}", b.telemetry.roll);
}

#[test]
fn survives_a_range_of_speeds_and_leans() {
    for speed in [5.0, 10.0, 25.0, 38.0] {
        for lean in [-0.5, -0.2, 0.2, 0.5] {
            let lean = if speed < 7.0 { lean * 0.5 } else { lean };
            let mut b = bike(Terrain::Flat, speed);
            let mut worst: f64 = 0.0;
            let cruise = if speed > 30.0 { 0.6 } else { 0.15 };
            ride(&mut b, 8.0, DT, |t| Inputs { lean: if t > 0.5 { lean } else { 0.0 }, ..throttle(cruise) }, |_, b| worst = worst.max(b.telemetry.roll.abs()));
            assert!(worst < lean.abs() + 0.2, "speed {speed} lean {lean}: reached {worst}");
            assert!((b.telemetry.roll - lean).abs() < 0.08, "speed {speed} lean {lean}: ended {}", b.telemetry.roll);
        }
    }
}

#[test]
fn hands_off_at_speed_has_no_wobble_or_weave() {
    // A slow drift into a lean (capsize) is normal for a motorcycle; shaking is not.
    let mut b = bike(Terrain::Flat, 22.0);
    ride(&mut b, 0.1, DT, |_| Inputs { steer_torque: Some(15.0), ..throttle(0.2) }, |_, _| {});
    // After the first second the steering may keep drifting one way, but must not swing back by more than
    // this. Smaller ripples are numerical detail; with the steering damper removed the swings are over twice it.
    const SWING: f64 = 3.5e-5; // rad, 0.002 deg
    let (mut last, mut direction) = (b.telemetry.steer, 0.0_f64);
    let (mut turned_at, mut worst) = (f64::NAN, 0.0_f64);
    ride(&mut b, 4.0, DT, |_| Inputs { steer_torque: Some(0.0), ..throttle(0.2) }, |t, b| {
        if t < 0.5 {
            last = b.telemetry.steer;
            return; // the nudge itself settling
        }
        let change = b.telemetry.steer - last;
        if change.abs() > 1e-6 {
            if change.signum() != direction && direction != 0.0 {
                // `last` is where the steering turned round; compare it with the turn before.
                if t > 1.0 && !turned_at.is_nan() {
                    worst = worst.max((last - turned_at).abs());
                }
                turned_at = last;
            }
            direction = change.signum();
            last = b.telemetry.steer;
        }
    });
    assert!(worst < SWING, "steering swung back {:.4} deg", worst.to_degrees());
    assert!(b.telemetry.roll.abs() < 0.2, "fell over too fast: {}", b.telemetry.roll);
}

#[test]
fn top_speed_and_acceleration() {
    let mut b = bike(Terrain::Flat, 0.0);
    let mut to_100 = None;
    ride(&mut b, 45.0, DT, |_| throttle(1.0), |t, b| {
        if to_100.is_none() && b.telemetry.speed > 100.0 / 3.6 { to_100 = Some(t) }
    });
    let kmh = b.telemetry.speed * 3.6;
    assert!((135.0..162.0).contains(&kmh), "top speed {kmh}");
    let to_100 = to_100.expect("reaches 100 km/h");
    assert!((5.0..10.0).contains(&to_100), "0-100 in {to_100}");
}

#[test]
fn braking_distance_and_abs() {
    let mut b = bike(Terrain::Flat, 100.0 / 3.6);
    ride(&mut b, 0.5, DT, |_| throttle(0.1), |_, _| {});
    let start = b.telemetry.distance;
    let (mut stop, mut worst_pitch): (Option<f64>, f64) = (None, 0.0);
    ride(&mut b, 6.0, DT, |_| Inputs { front_brake: 1.0, rear_brake: 1.0, ..Default::default() }, |_, b| {
        worst_pitch = worst_pitch.min(b.telemetry.pitch);
        if stop.is_none() && b.telemetry.speed < 0.3 { stop = Some(b.telemetry.distance - start) }
    });
    let metres = stop.expect("stops");
    assert!((38.0..55.0).contains(&metres), "braking distance {metres}");
    assert!(worst_pitch > -0.25, "went over the front: {worst_pitch}");
}

#[test]
fn climbs_a_slope_more_slowly() {
    let speed_after = |terrain| {
        let mut b = bike(terrain, 15.0);
        ride(&mut b, 6.0, DT, |_| throttle(0.5), |_, _| {});
        b.telemetry.speed
    };
    assert!(speed_after(Terrain::Slope(0.08)) < speed_after(Terrain::Flat) - 2.0);
}

#[test]
fn rides_rough_ground_and_the_suspension_works() {
    let mut b = bike(Terrain::Rough(0.02), 12.0);
    let (mut low, mut high): (f64, f64) = (1.0, 0.0);
    ride(&mut b, 8.0, DT, |_| throttle(0.25), |t, b| {
        if t > 1.0 {
            low = low.min(b.telemetry.fork_travel);
            high = high.max(b.telemetry.fork_travel);
        }
    });
    assert!(b.telemetry.roll.abs() < 0.2 && b.telemetry.speed > 5.0);
    assert!(high - low > 0.015, "fork hardly moved: {low}..{high}");
}

#[test]
fn halving_the_time_step_changes_little() {
    let end = |dt| {
        let mut b = bike(Terrain::Flat, 20.0);
        let mut distance = 0.0;
        ride(&mut b, 5.0, dt, |t| Inputs { lean: if t > 1.0 { 0.35 } else { 0.0 }, ..throttle(0.4) }, |_, b| distance = b.telemetry.distance);
        (b.telemetry.speed, b.telemetry.heading, distance)
    };
    let (a, c) = (end(DT), end(DT / 2.0));
    assert!((a.0 - c.0).abs() < 0.01 * c.0, "speed {} {}", a.0, c.0);
    assert!((a.1 - c.1).abs() < 0.01 * c.1.abs(), "heading {} {}", a.1, c.1);
    assert!((a.2 - c.2).abs() < 0.01 * c.2, "distance {} {}", a.2, c.2);
}

#[test]
fn idles_near_the_official_speed_and_makes_a_sound() {
    let mut b = bike(Terrain::Flat, 0.0);
    ride(&mut b, 8.0, DT, |_| Inputs::default(), |_, _| {});
    b.engine.sound.samples.clear();
    let (mut sum, mut n) = (0.0, 0);
    ride(&mut b, 0.4, DT, |_| Inputs::default(), |_, b| {
        sum += b.telemetry.rpm;
        n += 1;
    });
    let rpm = sum / f64::from(n);
    assert!((1150.0..1450.0).contains(&rpm), "idle {rpm}");
    let s = &b.engine.sound.samples;
    // 22 050 samples a second, neither silent nor clipped.
    assert!((s.len() as i64 - 8820).abs() < 100, "{} samples", s.len());
    let rms = (s.iter().map(|x| x * x).sum::<f32>() / s.len() as f32).sqrt();
    let peak = s.iter().fold(0.0_f32, |m, x| m.max(x.abs()));
    println!("idle rms {rms} peak {peak}");
    assert!(rms > 0.005 && peak < 0.98, "rms {rms} peak {peak}");
}

#[test]
fn eco_mode_is_softer_and_uses_less_fuel_at_the_same_twist() {
    let run = |mode| {
        let mut b = bike(Terrain::Flat, 12.0);
        b.engine.mode = mode;
        ride(&mut b, 5.0, DT, |_| throttle(0.4), |_, _| {});
        (b.telemetry.speed, b.engine.fuel_used_kg)
    };
    let (sport, eco) = (run(himalayan_sim::engine::Mode::Performance), run(himalayan_sim::engine::Mode::Eco));
    assert!(eco.0 < sport.0 && eco.1 < sport.1, "{sport:?} {eco:?}");
}

/// Full keys, right or left, holding about `speed` with the throttle. Returns the most bar angle, the width the
/// turn needed, the most lean, the biggest jump in steer angle between two steps, and how far round it came.
fn turn(speed: f64, to: impl Fn(f64) -> f64, demand: f64, secs: f64) -> (f64, f64, f64, f64, f64) {
    let mut b = bike(Terrain::Flat, speed);
    ride(&mut b, 1.0, DT, |_| throttle(0.05), |_, _| {});
    let (mut bars, mut wide, mut lean, mut jerk, mut round): (f64, f64, f64, f64, f64) = (0.0, 0.0, 0.0, 0.0, 0.0);
    let (mut last, mut heading) = (b.telemetry.steer, b.telemetry.heading);
    let y0 = b.tree.base_pos.y;
    for i in 0..(secs / DT) as usize {
        let t = i as f64 * DT;
        let throttle = (0.04 + 0.15 * (to(t) - b.telemetry.speed)).clamp(0.0, 0.6);
        b.step(&Inputs { throttle, lean: demand * 0.733 * (t / 0.6).min(1.0), ..Default::default() }, DT);
        let now = b.telemetry;
        let turned = (now.heading - heading + std::f64::consts::PI).rem_euclid(std::f64::consts::TAU) - std::f64::consts::PI;
        heading = now.heading;
        round += turned;
        bars = bars.max(now.steer.abs());
        lean = lean.max(now.roll.abs());
        jerk = jerk.max((now.steer - last).abs() / DT);
        last = now.steer;
        if round.abs() < std::f64::consts::PI {
            wide = wide.max((b.tree.base_pos.y - y0).abs());
        }
    }
    (bars, wide, lean, jerk, round)
}

#[test]
fn u_turns_on_the_bars_at_walking_pace() {
    for side in [1.0, -1.0] {
        let (bars, wide, lean, _, round) = turn(2.8, |_| 2.8, side, 8.0);
        println!("u-turn {side}: bars {bars:.2} rad, {wide:.1} m wide, lean {lean:.2}, round {round:.2}");
        assert!(bars > 0.5, "bars only {bars}");
        assert!(round * side < -std::f64::consts::PI, "came round {round}");
        assert!(wide < 7.0, "{wide} m wide");
        assert!(lean < 0.45, "lean {lean}");
    }
}

#[test]
fn speeding_up_in_a_turn_hands_over_to_lean_smoothly() {
    for demand in [0.3, 1.0] {
        let (_, _, lean, jerk, _) = turn(3.0, |t| 3.0 + t.min(8.0), demand, 12.0);
        println!("handover {demand}: most lean {lean:.2}, fastest bar movement {jerk:.1} rad/s");
        assert!(lean < demand * 0.733 + 0.2, "lean {lean}");
        assert!(jerk < 6.0, "bars jerk {jerk}");
    }
}
