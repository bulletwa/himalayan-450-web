//! Single-cylinder four-stroke, integrated by crank angle. Zero-dimensional cylinder, intake and
//! exhaust runners with gas inertia, Wiebe combustion, Woschni wall heat loss, Chen-Flynn friction.
//! Crank angle 0 is top dead centre at the start of the intake stroke.

pub mod auxiliary;
pub mod cylinder;

pub use auxiliary::{Electrics, Sound, Thermal};
pub use cylinder::{Cylinder, Design, Operating};

use crate::params::Params;
use std::f64::consts::PI;

/// Published full-throttle crank torque (rpm, Nm) that the model is fitted to: 40 Nm at 5500 and
/// 29.44 kW at 8000 from Royal Enfield, the shape in between from the dyno description.
pub const TARGET: [(f64, f64); 7] = [(2000.0, 30.0), (3000.0, 36.0), (4000.0, 38.2), (5500.0, 40.0), (7000.0, 37.8), (8000.0, 35.14), (8500.0, 31.0)];

#[derive(Clone, Copy, Debug, Default, PartialEq)]
pub enum Mode {
    #[default]
    Performance,
    Eco,
}

const KP: f64 = 6.0e-5;
const KI: f64 = 3.0e-5;

/// The engine as it sits in the bike: cylinder plus ECU, cooling, electrics and sound.
#[derive(Clone, Debug)]
pub struct Engine {
    pub cylinder: Cylinder,
    pub thermal: Thermal,
    pub electrics: Electrics,
    pub sound: Sound,
    pub mode: Mode,
    pub idle: f64,
    pub limit: f64,
    idle_air: f64,
    /// Smoothed brake torque, about one cycle.
    pub mean_torque: f64,
    pub fuel_used_kg: f64,
    /// Shaking force along the cylinder axis, averaged over the last call.
    pub shake: f64,
}

impl Engine {
    pub fn new(p: &Params) -> Self {
        let design = Design::new(p);
        Self {
            cylinder: Cylinder::new(design),
            thermal: Thermal::warm(),
            electrics: Electrics::new(p),
            sound: Sound::new(),
            mode: Mode::default(),
            idle: p.get("engine.performance.idle_rpm"),
            limit: p.get("engine.performance.rev_limit_rpm"),
            idle_air: 0.04,
            mean_torque: 0.0,
            fuel_used_kg: 0.0,
            shake: 0.0,
        }
    }

    /// Ride-by-wire: rider's twist to butterfly opening.
    fn throttle_map(&self, pedal: f64) -> f64 {
        match self.mode {
            Mode::Performance => pedal,
            // Softer response and a little less than wide open.
            Mode::Eco => 0.6 * pedal * pedal.sqrt() + 0.12 * pedal,
        }
    }

    /// Run for `dt` seconds at `rpm`. Returns the mean crank torque over that time.
    pub fn advance(&mut self, dt: f64, rpm: f64, pedal: f64, road_speed: f64) -> f64 {
        let pedal = pedal.clamp(0.0, 1.0);
        // Idle valve: proportional and integral control around the idle speed, twistgrip shut.
        let error = self.idle - rpm;
        if pedal < 0.02 && rpm > 300.0 && rpm < self.idle + 700.0 {
            self.idle_air = (self.idle_air + error * KI * dt).clamp(0.0, 0.12);
        }
        let opening = self.throttle_map(pedal).max((self.idle_air + error * KP).clamp(0.0, 0.2));
        let op = Operating {
            throttle: opening.min(1.0),
            spark: rpm < self.limit,
            // Fuel cut on the overrun.
            fuel: !(pedal < 0.02 && rpm > self.idle + 1200.0) && rpm < self.limit,
            wall_temperature: self.thermal.wall(),
            oil_factor: self.thermal.friction_factor(),
        };
        let omega = rpm.max(0.0) * PI / 30.0;
        let out = self.cylinder.advance(dt, omega, &op, &mut self.sound);
        self.mean_torque += (out.torque - self.mean_torque) * (dt * rpm.max(600.0) / 120.0).min(1.0);
        self.shake = out.shake;
        self.fuel_used_kg += out.fuel;
        self.thermal.update(dt, out.wall_heat, out.friction_power, road_speed);
        self.electrics.update(dt, rpm, self.thermal.fan);
        out.torque
    }
}

/// Settled figures at one speed and throttle, for the virtual dyno.
#[derive(Clone, Copy, Debug, Default)]
pub struct Point {
    pub rpm: f64,
    pub torque: f64,
    pub power_kw: f64,
    pub volumetric_efficiency: f64,
    pub peak_bar: f64,
    pub bsfc: f64,
    pub imep_bar: f64,
    pub manifold_kpa: f64,
}

pub fn dyno(design: &Design, rpm: f64, throttle: f64) -> Point {
    let mut c = Cylinder::new(design.clone());
    let op = Operating { throttle, spark: true, fuel: true, wall_temperature: 440.0, oil_factor: 1.0 };
    let mut sound = Sound::muted();
    let omega = rpm * PI / 30.0;
    let cycle = 4.0 * PI / omega;
    for _ in 0..8 {
        c.advance(cycle, omega, &op, &mut sound);
    }
    let mut sum = cylinder::Output::default();
    let cycles = 3;
    let out = c.advance(cycle * cycles as f64, omega, &op, &mut sound);
    sum.torque += out.torque;
    sum.fuel += out.fuel;
    sum.air += out.air;
    let power = sum.torque * omega;
    let n = cycles as f64;
    Point {
        rpm,
        torque: sum.torque,
        power_kw: power / 1000.0,
        volumetric_efficiency: sum.air / n / (cylinder::P0 / (cylinder::R * cylinder::T0) * design.displacement()),
        peak_bar: c.peak_pressure / 1.0e5,
        bsfc: if power > 0.0 { sum.fuel / (cycle * n) * 3.6e9 / power } else { 0.0 },
        imep_bar: c.indicated_work / design.displacement() / 1.0e5,
        manifold_kpa: c.manifold_pressure / 1000.0,
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn design() -> Design {
        Design::new(&Params::project())
    }

    #[test]
    fn geometry_gives_the_official_displacement_and_compression() {
        let d = design();
        assert!((d.displacement() * 1.0e6 - 451.65).abs() < 0.5);
        assert!((d.volume(PI).0 / d.volume(0.0).0 - 11.5).abs() < 0.01);
    }

    #[test]
    fn full_throttle_dyno_matches_the_published_curve() {
        let d = design();
        for (rpm, want) in TARGET {
            let got = dyno(&d, rpm, 1.0).torque;
            assert!((got / want - 1.0).abs() < 0.05, "{rpm} rpm: {got:.1} Nm, published {want}");
        }
        let kw = dyno(&d, 8000.0, 1.0).power_kw;
        assert!((kw / 29.44 - 1.0).abs() < 0.03, "{kw} kW");
        let torque = dyno(&d, 5500.0, 1.0).torque;
        assert!((torque / 40.0 - 1.0).abs() < 0.03, "{torque} Nm");
    }

    #[test]
    fn figures_are_physically_sensible() {
        let p = dyno(&design(), 5500.0, 1.0);
        assert!((0.8..1.15).contains(&p.volumetric_efficiency), "VE {}", p.volumetric_efficiency);
        assert!((45.0..100.0).contains(&p.peak_bar), "peak {} bar", p.peak_bar);
        assert!((220.0..360.0).contains(&p.bsfc), "bsfc {}", p.bsfc);
        let shut = dyno(&design(), 3000.0, 0.03);
        assert!(shut.manifold_kpa < 60.0 && shut.torque < 5.0, "{} kPa {} Nm", shut.manifold_kpa, shut.torque);
    }

    #[test]
    fn halving_the_crank_step_changes_torque_little() {
        let mut fine = design();
        fine.step_deg /= 2.0;
        let (a, b) = (dyno(&design(), 5500.0, 1.0).torque, dyno(&fine, 5500.0, 1.0).torque);
        assert!((a / b - 1.0).abs() < 0.01, "{a} {b}");
    }
}
