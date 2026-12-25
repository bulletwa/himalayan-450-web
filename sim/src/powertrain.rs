//! Gearbox ratios, crank-side inertia and clutch capacities. The engine itself is in `engine`.

use crate::params::Params;

#[derive(Clone, Debug)]
pub struct Powertrain {
    pub inertia: f64,
    pub primary: f64,
    pub gears: [f64; 6],
    pub final_drive: f64,
    pub capacity: f64,
    pub slipper: f64,
    pub efficiency: f64,
}

impl Powertrain {
    pub fn new(p: &Params) -> Self {
        let r = |k: &str| p.get(&format!("drivetrain.ratios.{k}"));
        Self {
            inertia: p.get("model.inertia.crank"),
            primary: r("primary"),
            gears: std::array::from_fn(|i| r(&format!("gear_{}", i + 1))),
            final_drive: r("final"),
            capacity: p.get("model.controls.clutch_capacity"),
            slipper: p.get("model.controls.slipper_capacity"),
            efficiency: p.get("model.controls.driveline_efficiency"),
        }
    }

    /// Crank speed over rear wheel speed in the given gear (1..=6), or 0 in neutral (gear 0).
    pub fn ratio(&self, gear: usize) -> f64 {
        if gear == 0 {
            return 0.0;
        }
        self.primary * self.gears[gear - 1] * self.final_drive
    }
}
