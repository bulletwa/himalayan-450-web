//! Rides the load cases for the stress analysis and writes the forces on the structure, in the
//! frame's own axes (x forward, y left, z up), to fea/out/loads/<case>.csv at 1 kHz.

use himalayan_sim::{Bike, Inputs, Params, Terrain};
use std::fmt::Write as _;

const DT: f64 = 5e-4;

struct Case {
    name: &'static str,
    terrain: Terrain,
    speed: f64,
    /// Starting point across the proving ground.
    lane: f64,
    seconds: f64,
    input: fn(f64) -> Inputs,
}

fn cruise(t: f64) -> Inputs {
    // Enough throttle to hold speed roughly; the first instant settles the bike.
    Inputs { throttle: if t > 0.1 { 0.35 } else { 0.0 }, ..Default::default() }
}

fn main() {
    let cases = [
        Case { name: "standing", terrain: Terrain::Flat, speed: 0.0, lane: 0.0, seconds: 4.0, input: |_| Inputs::default() },
        Case { name: "braking", terrain: Terrain::Flat, speed: 33.0, lane: 0.0, seconds: 5.0,
               input: |t| Inputs { front_brake: if t > 0.5 { 1.0 } else { 0.0 }, rear_brake: if t > 0.5 { 1.0 } else { 0.0 }, ..Default::default() } },
        Case { name: "launch", terrain: Terrain::Flat, speed: 0.0, lane: 0.0, seconds: 6.0, input: |t| Inputs { throttle: if t > 0.5 { 1.0 } else { 0.0 }, ..Default::default() } },
        Case { name: "cornering", terrain: Terrain::Flat, speed: 22.0, lane: 0.0, seconds: 7.0,
               input: |t| Inputs { throttle: 0.25, lean: if t > 4.0 { -0.7 } else if t > 0.5 { 0.7 } else { 0.0 }, ..Default::default() } },
        Case { name: "speed_bumps", terrain: Terrain::Proving, speed: 14.0, lane: 0.0, seconds: 7.0, input: cruise },
        Case { name: "rough_track", terrain: Terrain::Proving, speed: 14.0, lane: 10.0, seconds: 9.0, input: cruise },
        Case { name: "jump", terrain: Terrain::Proving, speed: 17.0, lane: -10.0, seconds: 5.0, input: cruise },
    ];
    let out = concat!(env!("CARGO_MANIFEST_DIR"), "/../fea/out/loads");
    std::fs::create_dir_all(out).expect("output folder");
    let params = Params::project();
    for case in cases {
        let mut bike = Bike::new(&params, case.terrain, 3);
        bike.tree.base_pos.y = case.lane;
        if case.speed > 0.0 {
            bike.set_speed(case.speed);
        }
        let mut csv = String::from("t,ffx,ffy,ffz,frx,fry,frz,fpx,fpy,fpz,rpx,rpy,rpz,chain,shock,speed,roll,fork,rear\n");
        let mut peak = (0.0_f64, 0.0_f64);
        for i in 0..(case.seconds / DT) as usize {
            let t = i as f64 * DT;
            bike.step(&(case.input)(t), DT);
            // Skip the first half second while the suspension settles.
            if t < 0.5 && case.name != "standing" || i % 2 != 0 {
                continue;
            }
            let m = bike.telemetry;
            let back = bike.tree.base_rot.inverse();
            let local = |p: nalgebra::Vector3<f64>| back * (p - bike.tree.base_pos);
            let (ff, fr) = (back * m.front.force, back * m.rear.force);
            let (pf, pr) = (local(m.front.point), local(m.rear.point));
            peak = (peak.0.max(m.front.load), peak.1.max(m.rear.load));
            writeln!(csv, "{t:.3},{:.1},{:.1},{:.1},{:.1},{:.1},{:.1},{:.4},{:.4},{:.4},{:.4},{:.4},{:.4},{:.1},{:.1},{:.2},{:.3},{:.4},{:.4}",
                     ff.x, ff.y, ff.z, fr.x, fr.y, fr.z, pf.x, pf.y, pf.z, pr.x, pr.y, pr.z, m.chain_tension, m.shock_force,
                     m.speed, m.roll, m.fork_travel, m.rear_travel).unwrap();
        }
        std::fs::write(format!("{out}/{}.csv", case.name), csv).expect("write");
        let (roll, _, pitch) = bike.roll_heading_pitch();
        println!("{:12} peak tyre load front {:6.0} N, rear {:6.0} N, end roll {:5.1} deg, pitch {:5.1} deg", case.name, peak.0, peak.1, roll.to_degrees(), pitch.to_degrees());
    }
}
