//! Ride a short script headless and print the telemetry as CSV at 100 Hz:
//! accelerate, turn right, stand up, brake.

use himalayan_sim::{Bike, Inputs, Params, Terrain};

fn main() {
    let mut bike = Bike::new(&Params::project(), Terrain::Flat, 3);
    let dt = 5e-4;
    println!("time_s,speed_kmh,rpm,gear,engine_nm,roll_deg,pitch_deg,heading_deg,steer_deg,bar_nm,fork_mm,rear_mm,load_front_n,load_rear_n,slip_front,slip_rear,chain_n");
    for i in 0..40_000 {
        let time = i as f64 * dt;
        let input = Inputs {
            throttle: if time < 14.0 { 0.6 } else { 0.0 },
            lean: if (7.0..11.0).contains(&time) { 0.45 } else { 0.0 },
            front_brake: if time > 14.0 { 0.6 } else { 0.0 },
            ..Default::default()
        };
        bike.step(&input, dt);
        if i % 20 == 0 {
            let t = bike.telemetry;
            println!(
                "{:.2},{:.2},{:.0},{},{:.2},{:.2},{:.2},{:.2},{:.3},{:.2},{:.1},{:.1},{:.0},{:.0},{:.4},{:.4},{:.0}",
                t.time, t.speed * 3.6, t.rpm, t.gear, t.engine_torque, t.roll.to_degrees(), t.pitch.to_degrees(), t.heading.to_degrees(),
                t.steer.to_degrees(), t.steer_torque, t.fork_travel * 1000.0, t.rear_travel * 1000.0, t.front.load, t.rear.load,
                t.front.slip_ratio, t.rear.slip_ratio, t.chain_tension
            );
        }
    }
}
