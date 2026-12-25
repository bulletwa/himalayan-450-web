//! Whole-bike measurements for the validation report and the sensitivity study.
//!
//!     cargo run --release --example validate -- [key=value | key*factor | key+delta]...
//!
//! Prints one `name value` per line. `--response DIR` also writes the hands-off steering responses
//! used to find weave and wobble (tools/modes.py).

use std::fmt::Write as _;

use himalayan_sim::engine::{dyno, Design};
use himalayan_sim::{Bike, Inputs, Params, Terrain};

const DT: f64 = 5e-4;
const G: f64 = 9.81;

fn params(args: &[String]) -> Params {
    let mut p = Params::project();
    for a in args {
        let at = a.find(['=', '*', '+']).unwrap_or_else(|| panic!("bad override {a}"));
        let (key, rest) = a.split_at(at);
        let n: f64 = rest[1..].parse().expect("number");
        let value = match &rest[..1] {
            "=" => n,
            "*" => p.get(key) * n,
            _ => p.get(key) + n,
        };
        p.set(key, value);
    }
    p
}

fn out(name: &str, value: f64) {
    println!("{name} {value:.5}");
}

fn throttle(x: f64) -> Inputs {
    Inputs { throttle: x, ..Default::default() }
}

/// Centre of mass of everything, in the world.
fn centre_of_mass(b: &Bike) -> (f64, f64, f64) {
    let (mut sum, mut mass) = (nalgebra::Vector3::zeros(), 0.0);
    for (body, pose) in b.tree.bodies.iter().zip(b.tree.poses()) {
        sum += pose.point(body.com) * body.mass;
        mass += body.mass;
    }
    let c = sum / mass;
    (c.x, c.z, mass)
}

/// Twist grip that follows a speed trace.
struct Cruise {
    integral: f64,
}

impl Cruise {
    fn inputs(&mut self, b: &Bike, target: f64) -> Inputs {
        let error = target - b.telemetry.speed;
        self.integral = (self.integral + 0.08 * error * DT).clamp(0.0, 1.0);
        if target < 0.1 {
            self.integral = 0.0;
        }
        let drive = self.integral + 0.15 * error;
        let brake = if error < -0.7 || target < 0.1 { (-0.12 * error).clamp(0.0, 0.5) } else { 0.0 };
        Inputs { throttle: if brake > 0.0 || target < 0.1 { 0.0 } else { drive.clamp(0.0, 1.0) }, front_brake: brake, rear_brake: brake, ..Default::default() }
    }
}

/// Own drive cycle of town, country road and highway. NOT the WMTC trace; (seconds, km/h) corners.
const CYCLE: [(f64, f64); 25] = [
    (0.0, 0.0), (10.0, 0.0), (22.0, 40.0), (50.0, 40.0), (60.0, 0.0), (75.0, 0.0), (90.0, 50.0), (130.0, 50.0), (140.0, 25.0),
    (150.0, 25.0), (162.0, 55.0), (195.0, 55.0), (208.0, 0.0), (220.0, 0.0), (240.0, 70.0), (300.0, 70.0), (312.0, 90.0),
    (380.0, 90.0), (388.0, 65.0), (420.0, 65.0), (440.0, 100.0), (500.0, 110.0), (560.0, 100.0), (585.0, 40.0), (600.0, 0.0),
];

fn target(t: f64) -> f64 {
    let i = CYCLE.iter().position(|c| c.0 > t).unwrap_or(CYCLE.len() - 1).max(1);
    let (a, b) = (CYCLE[i - 1], CYCLE[i]);
    (a.1 + (b.1 - a.1) * ((t - a.0) / (b.0 - a.0)).clamp(0.0, 1.0)) / 3.6
}

fn statics(p: &Params) {
    let mut b = Bike::new(p, Terrain::Flat, 3);
    for _ in 0..(4.0 / DT) as usize {
        b.step(&Inputs::default(), DT);
    }
    let t = b.telemetry;
    out("total_mass_kg", b.total_mass());
    out("front_load_fraction", t.front.load / (t.front.load + t.rear.load));
    out("sag_front_mm", t.fork_travel * 1000.0);
    out("sag_rear_mm", t.rear_travel * 1000.0);
}

fn engine(p: &Params) {
    let d = Design::new(p);
    out("torque_5500_nm", dyno(&d, 5500.0, 1.0).torque);
    out("power_8000_kw", dyno(&d, 8000.0, 1.0).power_kw);
    let efficiency = p.get("model.controls.driveline_efficiency");
    out("wheel_power_7700_hp", dyno(&d, 7700.0, 1.0).power_kw * efficiency / 0.7457);
    out("wheel_torque_5840_lbft", dyno(&d, 5840.0, 1.0).torque * efficiency / 1.3558);
}

fn performance(p: &Params) {
    let mut b = Bike::new(p, Terrain::Flat, 3);
    let mut to_100 = f64::NAN;
    for i in 0..(45.0 / DT) as usize {
        b.step(&throttle(1.0), DT);
        if to_100.is_nan() && b.telemetry.speed > 100.0 / 3.6 {
            to_100 = i as f64 * DT;
        }
    }
    out("zero_to_100_s", to_100);
    out("top_speed_kmh", b.telemetry.speed * 3.6);

    let mut b = Bike::new(p, Terrain::Flat, 3);
    b.set_speed(100.0 / 3.6);
    for _ in 0..1000 {
        b.step(&throttle(0.1), DT);
    }
    let start = b.telemetry.distance;
    for _ in 0..(8.0 / DT) as usize {
        b.step(&Inputs { front_brake: 1.0, rear_brake: 1.0, ..Default::default() }, DT);
        if b.telemetry.speed < 0.3 {
            break;
        }
    }
    out("braking_100_0_m", b.telemetry.distance - start);
}

fn fuel(p: &Params) {
    let mut b = Bike::new(p, Terrain::Flat, 3);
    let mut c = Cruise { integral: 0.0 };
    for i in 0..(600.0 / DT) as usize {
        let want = target(i as f64 * DT);
        // Shift by road speed as a relaxed rider would, not at the sim's sporting shift point.
        let gear = 1 + [20.0, 35.0, 48.0, 62.0, 78.0].iter().filter(|&&s| want * 3.6 > s).count();
        if i % 1000 == 0 && b.gear != gear {
            b.shift(gear > b.gear);
        }
        let inputs = Inputs { auto_shift: false, ..c.inputs(&b, want) };
        b.step(&inputs, DT);
    }
    out("cycle_km", b.telemetry.distance / 1000.0);
    out("cycle_l_per_100km", b.engine.fuel_used_kg / 0.745 / (b.telemetry.distance / 1000.0) * 100.0);
}

/// Load transfer under braking and drive, against the rigid-body hand calculation.
fn transfer(p: &Params) {
    // Brake harder and harder with the anti-lock off until the rear wheel leaves the ground.
    // The fitted brake runs out just short of lifting the wheel, so this test is given more.
    let mut stronger = p.clone();
    stronger.set("model.controls.front_brake_torque", 1.4 * p.get("model.controls.front_brake_torque"));
    // Wheel spin-down adds pitching moment: inertia over radius, per unit deceleration.
    let spin = p.get("mass_model.front_wheel.iyy") / p.get("tyres.front.nominal_radius")
        + p.get("mass_model.rear_wheel.iyy") / p.get("tyres.rear.nominal_radius");
    let height = p.mm("model.layout.aero_z");
    let mut b = Bike::new(&stronger, Terrain::Flat, 3);
    b.set_speed(38.0);
    let (mut last_speed, mut decel) = (b.telemetry.speed, 0.0);
    for i in 0..(9.0 / DT) as usize {
        let t = i as f64 * DT;
        let brake = ((t - 1.0) / 3.5).clamp(0.0, 1.0);
        b.step(&Inputs { front_brake: brake, abs_front: false, ..Default::default() }, DT);
        if i % 200 == 0 {
            decel = (last_speed - b.telemetry.speed) / (200.0 * DT);
            last_speed = b.telemetry.speed;
        }
        if t > 1.0 && b.telemetry.rear.load < 30.0 {
            let (x, z, m) = centre_of_mass(&b);
            let (front, speed) = (b.telemetry.front.point, b.telemetry.speed);
            let drag = 0.5 * 1.2 * speed * speed * p.get("chassis.aero.drag_area");
            // Moments about the front contact point: weight holds the rear down, braking lifts it.
            let ahead = ((front.x - x).powi(2) + (front.y).powi(2)).sqrt();
            let hand = (m * G * ahead + drag * height) / (m * z + spin);
            out("stoppie_sim_g", decel / G);
            out("stoppie_hand_g", hand / G);
            break;
        }
        if b.telemetry.speed < 3.0 || b.telemetry.pitch.abs() > 1.0 {
            out("stoppie_sim_g", f64::NAN);
            break;
        }
    }
    // Drive: front load lost under full throttle in first gear, against m a h / wheelbase.
    let mut b = Bike::new(p, Terrain::Flat, 3);
    for _ in 0..(3.0 / DT) as usize {
        b.step(&Inputs::default(), DT);
    }
    let still = b.telemetry.front.load;
    let (mut a_sum, mut load_sum, mut n, mut v0) = (0.0, 0.0, 0, 0.0);
    for i in 0..(2.4 / DT) as usize {
        b.step(&Inputs { auto_shift: false, ..throttle(1.0) }, DT);
        if i == (1.4 / DT) as usize {
            v0 = b.telemetry.speed;
        }
        if i > (1.4 / DT) as usize {
            load_sum += b.telemetry.front.load;
            n += 1;
        }
    }
    a_sum += (b.telemetry.speed - v0) / 1.0;
    let speed = (b.telemetry.speed + v0) / 2.0;
    let drag = 0.5 * 1.2 * speed * speed * p.get("chassis.aero.drag_area");
    let (_, z, m) = centre_of_mass(&b);
    let wheelbase = b.telemetry.front.point.x - b.telemetry.rear.point.x;
    out("drive_accel_g", a_sum / G);
    out("drive_front_load_lost_n", still - load_sum / f64::from(n));
    out("drive_front_load_lost_hand_n", (m * a_sum * z + spin * a_sum + drag * height) / wheelbase);
    out("wheelie_hand_g", (centre_of_mass(&b).0 - b.telemetry.rear.point.x) / z);
}

/// Coast with the clutch in: the energy lost should equal the work done by drag and rolling resistance.
fn energy(p: &Params) {
    let mut b = Bike::new(p, Terrain::Flat, 3);
    b.set_speed(30.0);
    let coast = Inputs { clutch: Some(0.0), steer_torque: Some(0.0), ..Default::default() };
    for _ in 0..(2.0 / DT) as usize {
        b.step(&coast, DT);
    }
    let gravity = nalgebra::Vector3::new(0.0, 0.0, -G);
    let start = b.tree.energy(gravity);
    let mut work = 0.0;
    for _ in 0..(5.0 / DT) as usize {
        b.step(&coast, DT);
        let t = b.telemetry;
        let drag = 0.5 * 1.2 * t.speed * t.speed * p.get("chassis.aero.drag_area");
        let rolling = p.get("model.tyre.rolling_resistance") * (t.front.load + t.rear.load);
        work += (drag + rolling) * t.speed * DT;
    }
    let lost = start - b.tree.energy(gravity);
    out("coast_energy_lost_j", lost);
    out("coast_drag_and_rolling_j", work);
    out("coast_energy_ratio", lost / work);
}

/// Hands off at speed after a tap on the bars: steer angle and yaw rate over time.
fn response(p: &Params, speed: f64, dir: &str) {
    let mut b = Bike::new(p, Terrain::Flat, 3);
    b.set_speed(speed);
    let mut c = Cruise { integral: 0.2 };
    for _ in 0..(2.0 / DT) as usize {
        let inputs = c.inputs(&b, speed);
        b.step(&inputs, DT);
    }
    let mut csv = String::from("t,steer,yaw_rate,roll\n");
    for i in 0..(3.0 / DT) as usize {
        let torque = if i < 100 { 12.0 } else { 0.0 };
        let inputs = Inputs { steer_torque: Some(torque), ..c.inputs(&b, speed) };
        b.step(&inputs, DT);
        if i % 10 == 0 {
            writeln!(csv, "{:.4},{:.7},{:.7},{:.7}", i as f64 * DT, b.telemetry.steer, b.tree.u[5], b.telemetry.roll).unwrap();
        }
    }
    std::fs::write(format!("{dir}/speed_{speed:02.0}.csv"), csv).expect("write response");
}

fn main() {
    let mut args: Vec<String> = std::env::args().skip(1).collect();
    let dir = args.iter().position(|a| a == "--response").map(|i| {
        let d = args.remove(i + 1);
        args.remove(i);
        d
    });
    let p = params(&args);
    statics(&p);
    engine(&p);
    performance(&p);
    fuel(&p);
    transfer(&p);
    energy(&p);
    if let Some(dir) = dir {
        std::fs::create_dir_all(&dir).expect("folder");
        for speed in [10.0, 15.0, 20.0, 25.0, 30.0, 35.0, 39.0] {
            response(&p, speed, &dir);
        }
    }
}
