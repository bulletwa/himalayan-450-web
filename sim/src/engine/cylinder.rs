//! Gas exchange, combustion, heat loss, friction and piston inertia of one cylinder.

use std::f64::consts::PI;

use super::auxiliary::Sound;
use crate::params::Params;

pub const P0: f64 = 101_325.0;
pub const T0: f64 = 298.0;
pub const R: f64 = 287.0;
const LHV: f64 = 43.4e6;
const CYCLE: f64 = 4.0 * PI;

#[derive(Clone, Debug)]
pub struct Design {
    pub bore: f64,
    pub stroke: f64,
    pub rod: f64,
    pub compression: f64,
    pub intake_valve: f64,
    pub exhaust_valve: f64,
    pub intake_lift: f64,
    pub exhaust_lift: f64,
    pub throttle_bore: f64,
    pub intake_duration: f64,
    pub intake_centre: f64,
    pub exhaust_duration: f64,
    pub exhaust_centre: f64,
    pub intake_length: f64,
    pub intake_diameter: f64,
    pub exhaust_length: f64,
    pub exhaust_diameter: f64,
    pub intake_cd: f64,
    pub exhaust_cd: f64,
    pub muffler: f64,
    pub manifold: f64,
    pub airbox: f64,
    pub knock_retard: f64,
    pub knock_end: f64,
    pub burn_duration: f64,
    pub burn_per_krpm: f64,
    pub heat_scale: f64,
    pub combustion_efficiency: f64,
    pub wot_afr: f64,
    pub part_afr: f64,
    pub friction: [f64; 4],
    pub reciprocating_mass: f64,
    pub primary_residual: f64,
    pub step_deg: f64,
}

impl Design {
    pub fn new(p: &Params) -> Self {
        let g = |k: &str| p.get(&format!("engine.geometry.{k}"));
        let m = |k: &str| p.get(&format!("engine_model.{k}"));
        Self {
            bore: g("bore") / 1000.0,
            stroke: g("stroke") / 1000.0,
            rod: g("rod_length") / 1000.0,
            compression: g("compression_ratio"),
            intake_valve: g("intake_valve_diameter") / 1000.0,
            exhaust_valve: g("exhaust_valve_diameter") / 1000.0,
            intake_lift: p.mm("engine.cams.intake_lift"),
            exhaust_lift: p.mm("engine.cams.exhaust_lift"),
            throttle_bore: g("throttle_body") / 1000.0,
            intake_duration: m("breathing.intake_duration"),
            intake_centre: m("breathing.intake_centre"),
            exhaust_duration: m("breathing.exhaust_duration"),
            exhaust_centre: m("breathing.exhaust_centre"),
            intake_length: m("breathing.intake_runner_length"),
            intake_diameter: m("breathing.intake_runner_diameter") / 1000.0,
            exhaust_length: m("breathing.exhaust_runner_length"),
            exhaust_diameter: m("breathing.exhaust_runner_diameter") / 1000.0,
            intake_cd: m("breathing.intake_discharge"),
            exhaust_cd: m("breathing.exhaust_discharge"),
            muffler: m("breathing.muffler_backpressure"),
            manifold: m("breathing.manifold_volume"),
            airbox: m("breathing.airbox_diameter") / 1000.0,
            knock_retard: m("combustion.knock_retard"),
            knock_end: m("combustion.knock_retard_end"),
            burn_duration: m("combustion.burn_duration"),
            burn_per_krpm: m("combustion.burn_duration_per_krpm"),
            heat_scale: m("combustion.heat_loss_scale"),
            combustion_efficiency: m("combustion.combustion_efficiency"),
            wot_afr: m("combustion.wot_afr"),
            part_afr: m("combustion.part_load_afr"),
            friction: [m("friction.constant"), m("friction.peak_pressure"), m("friction.speed"), m("friction.speed_squared")],
            reciprocating_mass: m("mechanism.reciprocating_mass"),
            primary_residual: m("mechanism.primary_residual"),
            step_deg: 0.5,
        }
    }

    pub fn displacement(&self) -> f64 {
        PI / 4.0 * self.bore * self.bore * self.stroke
    }

    /// Piston travel from TDC and its first two derivatives with crank angle.
    pub fn piston(&self, theta: f64) -> (f64, f64, f64) {
        let r = self.stroke / 2.0;
        let (s, c) = theta.sin_cos();
        let root = (self.rod * self.rod - r * r * s * s).sqrt();
        let x = r * (1.0 - c) + self.rod - root;
        let dx = r * s + r * r * s * c / root;
        let ddx = r * c + (r * r * (c * c - s * s)) / root + r.powi(4) * s * s * c * c / root.powi(3);
        (x, dx, ddx)
    }

    /// Cylinder volume and dV/dθ.
    pub fn volume(&self, theta: f64) -> (f64, f64) {
        let area = PI / 4.0 * self.bore * self.bore;
        let clearance = self.displacement() / (self.compression - 1.0);
        let (x, dx, _) = self.piston(theta);
        (clearance + area * x, area * dx)
    }

    /// Effective flow area of a pair of valves at crank angle `theta`.
    fn valve_area(&self, theta: f64, centre: f64, duration: f64, lift: f64, diameter: f64, cd: f64) -> f64 {
        let duration = duration.to_radians();
        let mut from_open = (theta - centre + duration / 2.0).rem_euclid(CYCLE);
        if from_open > duration {
            return 0.0;
        }
        from_open *= PI / duration;
        let l = lift * from_open.sin().powi(2);
        // Curtain area, limited by the port throat.
        2.0 * cd * (PI * diameter * l).min(0.7 * PI / 4.0 * diameter * diameter)
    }
}

#[derive(Clone, Copy, Debug)]
pub struct Operating {
    /// Butterfly opening, 0..1.
    pub throttle: f64,
    pub spark: bool,
    pub fuel: bool,
    pub wall_temperature: f64,
    /// Friction multiplier from oil temperature.
    pub oil_factor: f64,
}

#[derive(Clone, Copy, Debug, Default)]
pub struct Output {
    /// Mean crank torque over the call (Nm).
    pub torque: f64,
    pub shake: f64,
    /// Fuel and fresh air taken in during the call (kg).
    pub fuel: f64,
    pub air: f64,
    /// Mean rates over the call (W).
    pub wall_heat: f64,
    pub friction_power: f64,
}

#[derive(Clone, Debug)]
pub struct Cylinder {
    pub design: Design,
    /// Crank angle in [0, 4π).
    pub theta: f64,
    mass: f64,
    pub temperature: f64,
    /// Burned-gas fraction of the charge.
    burned: f64,
    pub manifold_pressure: f64,
    intake_flow: f64,
    exhaust_flow: f64,
    exhaust_mean: f64,
    /// Heat still to be released this cycle and the burn timing.
    heat: f64,
    burn_start: f64,
    burn_span: f64,
    cycle_peak: f64,
    cycle_work: f64,
    pub peak_pressure: f64,
    pub indicated_work: f64,
    pub spark_advance: f64,
}

/// Mass flow through an orifice between two pressures (positive from `up` to `down`).
fn orifice(area: f64, up: f64, down: f64, temperature: f64) -> f64 {
    let (hi, lo, sign) = if up >= down { (up, down, 1.0) } else { (down, up, -1.0) };
    let ratio = (lo / hi).max(0.528);
    let g: f64 = 1.38;
    let flow = |r: f64| (2.0 * g / (g - 1.0) * (r.powf(2.0 / g) - r.powf((g + 1.0) / g))).max(0.0).sqrt();
    // Linear near equal pressures, where the square-root law would ring.
    let psi = if ratio > 0.97 { flow(0.97) * (1.0 - ratio) / 0.03 } else { flow(ratio) };
    sign * area * hi / (R * temperature).sqrt() * psi
}

/// New flow in a runner with inertia `area/length` and a valve resistance, implicit in the drag.
fn runner(flow: f64, drive: f64, area: f64, length: f64, valve: f64, density: f64, dt: f64) -> f64 {
    if valve < 1.0e-6 {
        return 0.0;
    }
    let k = dt * area / length;
    let q = k / (2.0 * density * valve * valve);
    let rhs = flow + k * drive;
    rhs.signum() * ((1.0 + 4.0 * q * rhs.abs()).sqrt() - 1.0) / (2.0 * q)
}

impl Cylinder {
    pub fn new(design: Design) -> Self {
        let mass = P0 * design.volume(0.0).0 / (R * 900.0);
        Self {
            design,
            theta: 0.0,
            mass,
            temperature: 900.0,
            burned: 1.0,
            manifold_pressure: P0,
            intake_flow: 0.0,
            exhaust_flow: 0.0,
            exhaust_mean: 0.0,
            heat: 0.0,
            burn_start: 0.0,
            burn_span: 1.0,
            cycle_peak: P0,
            cycle_work: 0.0,
            peak_pressure: P0,
            indicated_work: 0.0,
            spark_advance: 20.0,
        }
    }

    pub fn pressure(&self) -> f64 {
        self.mass * R * self.temperature / self.design.volume(self.theta).0
    }

    /// Integrate for `dt` seconds at constant crank speed `omega` (rad/s).
    pub fn advance(&mut self, dt: f64, omega: f64, op: &Operating, sound: &mut Sound) -> Output {
        let mut out = Output::default();
        if dt <= 0.0 {
            return out;
        }
        // At least 20 microsecond-scale resolution when the crank is nearly stopped.
        let steps = ((omega * dt / self.design.step_deg.to_radians()).ceil() as usize).max((dt / 2.0e-4).ceil() as usize);
        let h = dt / steps as f64;
        for _ in 0..steps {
            self.step(h, omega, op, sound, &mut out);
        }
        out.torque /= dt;
        out.shake /= dt;
        out.wall_heat /= dt;
        out.friction_power /= dt;
        out
    }

    fn step(&mut self, h: f64, omega: f64, op: &Operating, sound: &mut Sound, out: &mut Output) {
        let d = &self.design;
        let dtheta = omega * h;
        let theta = self.theta;
        let next = theta + dtheta;
        let (volume, _) = d.volume(theta);
        let (volume_next, _) = d.volume(next);
        let pressure = self.mass * R * self.temperature / volume;
        let rpm = omega * 30.0 / PI;

        // Throttle into the manifold.
        let full = PI / 4.0 * d.throttle_bore * d.throttle_bore;
        let butterfly = full * 0.85 * (0.0005 + 0.9995 * (1.0 - (op.throttle * PI / 2.0 * 0.93).cos()) / (1.0 - (PI / 2.0 * 0.93).cos()));
        // The airbox sits in series with the butterfly.
        let box_area = PI / 4.0 * d.airbox * d.airbox;
        let area = butterfly * box_area / butterfly.hypot(box_area);
        let through_throttle = orifice(area, P0, self.manifold_pressure, T0);

        // Valves and runners.
        let intake_centre = d.intake_centre.to_radians();
        let exhaust_centre = CYCLE - d.exhaust_centre.to_radians();
        let a_in = d.valve_area(theta, intake_centre, d.intake_duration, d.intake_lift, d.intake_valve, d.intake_cd);
        let a_ex = d.valve_area(theta, exhaust_centre, d.exhaust_duration, d.exhaust_lift, d.exhaust_valve, d.exhaust_cd);
        let runner_in = PI / 4.0 * d.intake_diameter * d.intake_diameter;
        let runner_ex = PI / 4.0 * d.exhaust_diameter * d.exhaust_diameter;
        let port_temperature = T0 + 15.0;
        let up = if self.intake_flow >= 0.0 { self.manifold_pressure / (R * port_temperature) } else { pressure / (R * self.temperature) };
        self.intake_flow = runner(self.intake_flow, self.manifold_pressure - pressure, runner_in, d.intake_length, a_in, up, h);
        let back = P0 + d.muffler * self.exhaust_mean * self.exhaust_mean;
        let up = if self.exhaust_flow >= 0.0 { pressure / (R * self.temperature) } else { back / (R * 800.0) };
        self.exhaust_flow = runner(self.exhaust_flow, pressure - back, runner_ex, d.exhaust_length, a_ex, up, h);
        // Choked-flow ceiling.
        let choke = |a: f64, p: f64, t: f64| 0.685 * a * p / (R * t).sqrt();
        self.intake_flow = self.intake_flow.clamp(-choke(a_in, pressure, self.temperature), choke(a_in, self.manifold_pressure, port_temperature));
        self.exhaust_flow = self.exhaust_flow.clamp(-choke(a_ex, back, 800.0), choke(a_ex, pressure, self.temperature));
        self.exhaust_mean += (self.exhaust_flow - self.exhaust_mean) * (h / 0.05).min(1.0);
        self.manifold_pressure = (self.manifold_pressure + R * port_temperature / d.manifold * (through_throttle - self.intake_flow) * h).clamp(5.0e3, 1.5 * P0);
        sound.push(h, self.exhaust_flow);

        // Start of compression: fix this cycle's fuel and spark.
        let closing = (intake_centre + d.intake_duration.to_radians() / 2.0).rem_euclid(CYCLE);
        if theta < closing && next >= closing {
            let fresh = self.mass * (1.0 - self.burned);
            let load = (self.manifold_pressure / P0).min(1.0);
            let rich = ((load - 0.75) / 0.2).clamp(0.0, 1.0);
            let afr = d.part_afr + (d.wot_afr - d.part_afr) * rich;
            let fuel = if op.fuel { fresh / afr } else { 0.0 };
            // Burns slower at light load and with more residual gas.
            self.burn_span = (d.burn_duration + d.burn_per_krpm * (rpm / 1000.0 - 5.0)) * (1.0 + 0.4 * (1.0 - load) + 0.6 * self.burned.min(0.4));
            // Spark map: half burn near 9 degrees after TDC, held back at low speed and high load.
            let knock = d.knock_retard * ((load - 0.6) / 0.4).clamp(0.0, 1.0) * ((d.knock_end - rpm) / 2500.0).clamp(0.0, 1.0);
            self.spark_advance = (0.6 * self.burn_span - 9.0 - knock).clamp(0.0, 50.0);
            self.burn_span = self.burn_span.max(10.0);
            self.burn_start = 2.0 * PI - self.spark_advance.to_radians();
            self.heat = if op.spark && fuel > 0.0 {
                // Rich mixtures run out of oxygen.
                LHV * d.combustion_efficiency * fuel.min(fresh / 14.7)
            } else {
                0.0
            };
            out.fuel += fuel;
            out.air += fresh;
        }

        // Wiebe heat release.
        let wiebe = |t: f64| {
            let x = ((t - self.burn_start) / self.burn_span.to_radians()).max(0.0);
            1.0 - (-5.0 * x.min(2.0).powi(3)).exp()
        };
        let released = wiebe(next) - wiebe(theta);
        let dq = self.heat * released;

        // Woschni heat loss to the walls.
        let speed = 2.0 * d.stroke * omega / (2.0 * PI);
        let closed = a_in == 0.0 && a_ex == 0.0;
        let w = if closed { 2.28 * speed } else { 6.18 * speed } + 2.0 + if released > 0.0 { 4.0 } else { 0.0 };
        let hc = 3.26 * d.bore.powf(-0.2) * (pressure / 1000.0).powf(0.8) * self.temperature.powf(-0.55) * w.powf(0.8) * d.heat_scale;
        let surface = 2.4 * PI / 4.0 * d.bore * d.bore + PI * d.bore * d.piston(theta).0;
        let dloss = hc * surface * (self.temperature - op.wall_temperature) * h;

        // Flows carry enthalpy and burned gas.
        let gamma = (1.39 - 0.09 * ((self.temperature - 300.0) / 2000.0).clamp(0.0, 1.0) - 0.03 * self.burned).max(1.25);
        let cv = R / (gamma - 1.0);
        let cp = cv + R;
        let (dm_in, dm_ex) = (self.intake_flow * h, self.exhaust_flow * h);
        let h_in = if dm_in >= 0.0 { cp * port_temperature } else { cp * self.temperature };
        let h_ex = if dm_ex >= 0.0 { cp * self.temperature } else { cp * 800.0 };
        let work = pressure * (volume_next - volume);
        let energy = self.mass * cv * self.temperature + dq - dloss - work + dm_in * h_in - dm_ex * h_ex;
        let mass = (self.mass + dm_in - dm_ex).max(1.0e-6);

        let mut burned_mass = self.mass * self.burned + released * self.mass * (1.0 - self.burned) * if self.heat > 0.0 { 1.0 } else { 0.0 };
        burned_mass += if dm_in < 0.0 { dm_in * self.burned } else { 0.0 };
        burned_mass -= if dm_ex >= 0.0 { dm_ex * self.burned } else { dm_ex };
        self.burned = (burned_mass / mass).clamp(0.0, 1.0);
        self.mass = mass;
        self.temperature = (energy / (mass * cv)).clamp(200.0, 3500.0);

        // Torques and forces.
        self.cycle_peak = self.cycle_peak.max(pressure);
        self.cycle_work += work;
        let mid = theta + dtheta / 2.0;
        let (_, dv) = d.volume(mid);
        let (_, dx, ddx) = d.piston(mid);
        let fmep = (d.friction[0] + d.friction[1] * self.peak_pressure / 1.0e5 + d.friction[2] * speed + d.friction[3] * speed * speed) * 1.0e5 * op.oil_factor;
        let friction = fmep * d.displacement() / CYCLE * (omega / 10.0).min(1.0);
        let gas = (pressure - P0) * dv;
        let inertia = -d.reciprocating_mass * omega * omega * ddx * dx;
        out.torque += (gas + inertia - friction) * h;
        out.wall_heat += dloss;
        out.friction_power += friction * omega * h;
        let r = d.stroke / 2.0;
        let primary = r * mid.cos();
        let secondary = ddx - primary;
        out.shake += d.reciprocating_mass * omega * omega * (d.primary_residual * primary + secondary) * h;

        self.theta = next;
        if self.theta >= CYCLE {
            self.theta -= CYCLE;
            self.peak_pressure = self.cycle_peak;
            self.indicated_work = self.cycle_work;
            self.cycle_peak = pressure;
            self.cycle_work = 0.0;
        }
    }
}
