use himalayan_sim::{Bike, Inputs, Params, Terrain};

const DT: f64 = 5e-4;

fn ride(b: &mut Bike, secs: f64, input: Inputs) {
    for _ in 0..(secs / DT) as usize {
        b.step(&input, DT);
    }
}

fn parked() -> Bike {
    let mut b = Bike::new(&Params::project(), Terrain::Flat, 3);
    ride(&mut b, 2.0, Inputs::default());
    b
}

/// Press the pedal, let the change finish and say where the box is.
fn press(b: &mut Bike, up: bool) -> usize {
    b.shift(up);
    ride(b, 0.5, Inputs { auto_shift: false, ..Default::default() });
    b.telemetry.gear
}

#[test]
fn pattern_is_one_down_five_up_with_neutral_between_first_and_second() {
    let mut b = parked();
    let up: Vec<usize> = (0..6).map(|_| press(&mut b, true)).collect();
    assert_eq!(up, [2, 3, 4, 5, 6, 6]);
    let down: Vec<usize> = (0..6).map(|_| press(&mut b, false)).collect();
    assert_eq!(down, [5, 4, 3, 2, 1, 1]);
    b.neutral();
    ride(&mut b, 0.6, Inputs::default());
    assert_eq!(b.telemetry.gear, 0);
    assert_eq!(press(&mut b, false), 1);
    b.neutral();
    ride(&mut b, 0.6, Inputs::default());
    assert_eq!(press(&mut b, true), 2);
    b.neutral();
    ride(&mut b, 0.6, Inputs::default());
    assert_eq!(b.telemetry.gear, 0, "the half press down from 2nd");
    press(&mut b, true);
    press(&mut b, true);
    b.neutral();
    assert_eq!(press(&mut b, true), 4, "no neutral from 3rd");
}

#[test]
fn neutral_drives_nothing_and_the_engine_revs() {
    let mut b = parked();
    b.neutral();
    ride(&mut b, 0.6, Inputs::default());
    ride(&mut b, 3.0, Inputs { throttle: 0.4, ..Default::default() });
    let t = b.telemetry;
    assert_eq!(t.gear, 0);
    assert!(t.speed.abs() < 0.05, "moved at {} m/s", t.speed);
    assert!(t.rpm > 3000.0, "{} rpm", t.rpm);
}

#[test]
fn clutch_lever_held_revs_freely_and_released_pulls_away() {
    let mut b = parked();
    ride(&mut b, 3.0, Inputs { throttle: 0.4, clutch_lever: 1.0, ..Default::default() });
    assert!(b.telemetry.speed.abs() < 0.05 && b.telemetry.rpm > 3000.0, "{:?}", b.telemetry.rpm);
    ride(&mut b, 3.0, Inputs { throttle: 0.4, ..Default::default() });
    assert!(b.telemetry.speed > 3.0, "{}", b.telemetry.speed);
}

#[test]
fn a_change_takes_time_with_the_clutch_in() {
    let mut b = parked();
    b.set_speed(15.0);
    ride(&mut b, 1.0, Inputs { throttle: 0.2, auto_shift: false, ..Default::default() });
    let before = b.telemetry.gear;
    b.shift(true);
    ride(&mut b, 0.05, Inputs { auto_shift: false, ..Default::default() });
    assert!(b.telemetry.gear == before && b.telemetry.clutch < 0.7 && b.telemetry.shift_stroke > 0.0);
    ride(&mut b, 0.15, Inputs { auto_shift: false, ..Default::default() });
    assert_eq!(b.telemetry.gear, before + 1);
}

#[test]
fn the_automatic_box_is_in_first_after_a_hard_stop() {
    for secs in [4.0, 6.0, 8.0, 10.0, 12.0] {
        let mut b = parked();
        ride(&mut b, secs, Inputs { throttle: 1.0, ..Default::default() });
        ride(&mut b, 20.0, Inputs { front_brake: 1.0, rear_brake: 1.0, ..Default::default() });
        assert_eq!(b.telemetry.gear, 1, "after {secs} s of throttle");
        assert!(b.telemetry.rpm > 800.0, "{} rpm", b.telemetry.rpm);
    }
}

#[test]
fn a_gear_picked_at_a_standstill_stays() {
    let mut b = parked();
    b.shift(true);
    ride(&mut b, 0.5, Inputs::default());
    b.shift(true);
    ride(&mut b, 3.0, Inputs::default());
    assert_eq!(b.telemetry.gear, 3);
}
