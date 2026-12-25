//! Fits the unknown engine values to the published torque curve by random search, then prints
//! them. Copy the result into params/engine_model.toml (values tagged "calibrated").

use himalayan_sim::engine::{dyno, Design, TARGET};
use himalayan_sim::Params;

/// (key, lowest, highest)
const FREE: [(&str, f64, f64); 21] = [
    ("breathing.intake_duration", 235.0, 265.0),
    ("breathing.intake_centre", 98.0, 118.0),
    ("breathing.exhaust_duration", 235.0, 270.0),
    ("breathing.exhaust_centre", 98.0, 118.0),
    ("breathing.intake_runner_length", 0.2, 0.55),
    ("breathing.intake_runner_diameter", 36.0, 44.0),
    ("breathing.exhaust_runner_length", 0.4, 1.3),
    ("breathing.exhaust_runner_diameter", 34.0, 44.0),
    ("breathing.intake_discharge", 0.4, 0.65),
    ("breathing.exhaust_discharge", 0.4, 0.65),
    ("breathing.muffler_backpressure", 4.0e6, 3.0e7),
    ("breathing.airbox_diameter", 26.0, 50.0),
    ("combustion.burn_duration", 40.0, 65.0),
    ("combustion.burn_duration_per_krpm", 0.0, 4.0),
    ("combustion.heat_loss_scale", 0.9, 1.6),
    ("combustion.combustion_efficiency", 0.90, 0.97),
    ("combustion.knock_retard", 0.0, 28.0),
    ("combustion.knock_retard_end", 3500.0, 7500.0),
    ("friction.constant", 0.4, 1.0),
    ("friction.speed", 0.05, 0.2),
    ("friction.speed_squared", 0.0005, 0.004),
];

fn score(base: &Params, values: &[f64]) -> f64 {
    let mut p = base.clone();
    for ((key, _, _), v) in FREE.iter().zip(values) {
        p.set(&format!("engine_model.{key}"), *v);
    }
    let d = Design::new(&p);
    let mut total = 0.0;
    for (rpm, want) in TARGET {
        let got = dyno(&d, rpm, 1.0);
        // The two claimed peaks count more than the inferred points.
        let weight = if rpm == 5500.0 || rpm == 8000.0 { 4.0 } else { 1.0 };
        total += weight * (got.torque / want - 1.0).powi(2);
        if rpm == 5500.0 {
            total += 0.2 * (got.bsfc / 260.0 - 1.0).powi(2);
        }
    }
    total
}

fn main() {
    let base = Params::project();
    let mut best: Vec<f64> = FREE.iter().map(|f| base.get(&format!("engine_model.{}", f.0)).clamp(f.1, f.2)).collect();
    let mut best_score = score(&base, &best);
    let threads = std::thread::available_parallelism().map_or(4, |n| n.get());
    let mut seed = 0x2545_f491_4f6c_dd1d_u64;
    let mut random = move || {
        seed ^= seed << 13;
        seed ^= seed >> 7;
        seed ^= seed << 17;
        (seed >> 11) as f64 / (1u64 << 53) as f64
    };
    for round in 0..400 {
        // Wide steps early, fine ones late.
        let spread = 0.25 * (1.0 - round as f64 / 400.0).powi(2) + 0.01;
        let trials: Vec<Vec<f64>> = (0..threads * 2)
            .map(|_| {
                let often = random().max(0.2);
                best.iter().zip(FREE).map(|(&v, (_, lo, hi))| if random() < often { (v + (random() - random()) * spread * (hi - lo)).clamp(lo, hi) } else { v }).collect()
            })
            .collect();
        let results: Vec<(f64, &Vec<f64>)> = std::thread::scope(|s| {
            let handles: Vec<_> = trials.chunks(2).map(|c| s.spawn(|| c.iter().map(|t| (score(&base, t), t)).collect::<Vec<_>>())).collect();
            handles.into_iter().flat_map(|h| h.join().unwrap()).collect()
        });
        for (s, t) in results {
            if s < best_score {
                (best_score, best) = (s, t.clone());
            }
        }
        if round % 50 == 49 {
            eprintln!("round {} score {best_score:.5}", round + 1);
        }
    }
    for ((key, _, _), v) in FREE.iter().zip(&best) {
        println!("{key} {v:.6}");
    }
}
