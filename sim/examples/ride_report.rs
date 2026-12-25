//! Fuel use, temperatures, vibration and idle from the whole bike.

use himalayan_sim::engine::Thermal;
use himalayan_sim::{Bike, Inputs, Params, Terrain};

const DT: f64 = 5e-4;

/// Hold `kmh` with a simple cruise control. Returns (L/100 km, coolant C, oil C, shake peak N, rpm).
fn cruise(kmh: f64, secs: f64, thermal: Option<Thermal>) -> (f64, f64, f64, f64, f64) {
    let mut bike = Bike::new(&Params::project(), Terrain::Flat, 3);
    if let Some(t) = thermal {
        bike.engine.thermal = t;
    }
    let target = kmh / 3.6;
    bike.set_speed(target);
    // Cruise in the tall gear a rider would pick.
    let gear = if kmh >= 60.0 { 6 } else if kmh > 0.0 { 4 } else { 1 };
    bike.set_gear(gear);
    let (mut throttle, mut fuel0, mut dist0, mut shake) = (0.15_f64, 0.0, 0.0, 0.0_f64);
    for i in 0..(secs / DT) as usize {
        let error = target - bike.telemetry.speed;
        if i > 200 {
            throttle = (throttle + 0.08 * error * DT).clamp(0.0, 1.0);
        }
        let pedal = if target > 0.0 { (throttle + 0.08 * error).clamp(0.0, 1.0) } else { 0.0 };
        bike.step(&Inputs { throttle: pedal, auto_shift: false, ..Default::default() }, DT);
        if i == (10.0 / DT) as usize {
            (fuel0, dist0) = (bike.engine.fuel_used_kg, bike.telemetry.distance);
        }
        if i > (10.0 / DT) as usize {
            shake = shake.max(bike.telemetry.shake.abs());
        }
    }
    let litres = (bike.engine.fuel_used_kg - fuel0) / 0.745;
    let per_100 = if target > 0.0 { litres / ((bike.telemetry.distance - dist0) / 1000.0) * 100.0 } else { 0.0 };
    let t = &bike.engine.thermal;
    (per_100, t.coolant - 273.0, t.oil - 273.0, shake, bike.telemetry.rpm)
}

fn main() {
    println!("speed  L/100km  coolant  oil   shake N   rpm");
    for kmh in [0.0, 40.0, 60.0, 90.0, 120.0] {
        let (fuel, coolant, oil, shake, rpm) = cruise(kmh, 40.0, None);
        println!("{kmh:5.0}  {fuel:7.2}  {coolant:7.0}  {oil:3.0}  {shake:8.0}  {rpm:5.0}");
    }
    let (_, coolant, oil, _, rpm) = cruise(0.0, 600.0, Some(Thermal::cold()));
    println!("cold start, 10 min idle: coolant {coolant:.0} C, oil {oil:.0} C, {rpm:.0} rpm");
}
