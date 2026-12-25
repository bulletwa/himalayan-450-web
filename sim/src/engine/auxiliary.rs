//! Cooling and oil temperatures, the electrical system, and the exhaust note.

use crate::params::Params;

pub const SAMPLE_RATE: f64 = 22_050.0;
const AMBIENT: f64 = 298.0;

/// Lumped temperatures (K): engine metal, coolant, oil.
#[derive(Clone, Debug)]
pub struct Thermal {
    pub metal: f64,
    pub coolant: f64,
    pub oil: f64,
    pub fan: bool,
}

impl Thermal {
    pub fn warm() -> Self {
        Self { metal: 383.0, coolant: 358.0, oil: 363.0, fan: false }
    }

    pub fn cold() -> Self {
        Self { metal: AMBIENT, coolant: AMBIENT, oil: AMBIENT, fan: false }
    }

    /// Gas-side wall temperature.
    pub fn wall(&self) -> f64 {
        self.metal + 50.0
    }

    /// Thick cold oil costs more; 1.0 at 90 C.
    pub fn friction_factor(&self) -> f64 {
        1.0 + 1.2 * ((363.0 - self.oil) / 65.0).clamp(0.0, 1.0).powi(2)
    }

    /// Oil pressure in bar, relief-valve limited.
    pub fn oil_pressure(&self, rpm: f64) -> f64 {
        (rpm / 1000.0 * 1.1 * self.friction_factor().sqrt()).min(5.0)
    }

    pub fn update(&mut self, dt: f64, gas_heat: f64, friction: f64, road_speed: f64) {
        let metal_to_coolant = 260.0 * (self.metal - self.coolant);
        let oil_to_coolant = 45.0 * (self.oil - self.coolant);
        let metal_to_oil = 40.0 * (self.metal - self.oil);
        // Thermostat opens between 75 and 88 C; fan switches in above 101 C.
        let open = ((self.coolant - 348.0) / 13.0).clamp(0.03, 1.0);
        if self.coolant > 374.0 { self.fan = true }
        if self.coolant < 368.0 { self.fan = false }
        let air = road_speed.abs() * 0.7 + if self.fan { 6.0 } else { 0.5 };
        let radiator = open * 55.0 * air.powf(0.7) * (self.coolant - AMBIENT);
        let case = (6.0 + 1.5 * road_speed.abs()) * (self.oil - AMBIENT);
        self.metal += (gas_heat - metal_to_coolant - metal_to_oil) * dt / 9000.0;
        self.coolant += (metal_to_coolant + oil_to_coolant - radiator) * dt / 4600.0;
        self.oil += (friction * 0.6 + metal_to_oil - oil_to_coolant - case) * dt / 4100.0;
    }
}

#[derive(Clone, Debug)]
pub struct Electrics {
    alternator: f64,
    capacity_wh: f64,
    pub charge: f64,
    pub volts: f64,
    pub load: f64,
}

impl Electrics {
    pub fn new(p: &Params) -> Self {
        Self {
            alternator: p.get("engine.electrical.alternator_power"),
            capacity_wh: p.get("engine.electrical.battery_capacity") * p.get("engine.electrical.battery_voltage"),
            charge: 0.9,
            volts: 13.8,
            load: 0.0,
        }
    }

    pub fn update(&mut self, dt: f64, rpm: f64, fan: bool) {
        // ignition and ECU, fuel pump, lamps and display, fan
        let load = 30.0 + 45.0 + 70.0 + if fan { 60.0 } else { 0.0 };
        let supply = self.alternator * (rpm / 1400.0).clamp(0.0, 1.0);
        self.load = load;
        self.charge = (self.charge + (supply - load).min(60.0) * dt / 3600.0 / self.capacity_wh).clamp(0.0, 1.0);
        self.volts = if supply >= load { 13.6 + 0.6 * self.charge } else { 11.6 + 1.1 * self.charge };
    }
}

/// Turns exhaust-port flow into audio: the radiated pressure follows the rate of change of flow,
/// then rings in the pipe and is softened by the muffler.
#[derive(Clone, Debug)]
pub struct Sound {
    pub samples: Vec<f32>,
    enabled: bool,
    clock: f64,
    last_flow: f64,
    sum: f64,
    span: f64,
    pipe: Vec<f64>,
    head: usize,
    low: f64,
}

impl Sound {
    pub fn new() -> Self {
        // Tail pipe of about 1.2 m at 500 m/s: reflections come back after 4.8 ms.
        Self { samples: Vec::new(), enabled: true, clock: 0.0, last_flow: 0.0, sum: 0.0, span: 0.0, pipe: vec![0.0; 106], head: 0, low: 0.0 }
    }

    pub fn muted() -> Self {
        Self { enabled: false, ..Self::new() }
    }

    pub fn push(&mut self, dt: f64, flow: f64) {
        if !self.enabled {
            return;
        }
        self.sum += flow * dt;
        self.span += dt;
        self.clock += dt * SAMPLE_RATE;
        while self.clock >= 1.0 {
            self.clock -= 1.0;
            let mean = if self.span > 0.0 { self.sum / self.span } else { self.last_flow };
            let pulse = (mean - self.last_flow) * 150.0;
            self.last_flow = mean;
            (self.sum, self.span) = (0.0, 0.0);
            let echo = self.pipe[self.head];
            let inside = pulse - 0.55 * echo;
            self.pipe[self.head] = inside;
            self.head = (self.head + 1) % self.pipe.len();
            self.low += 0.35 * (inside - self.low);
            // Keep about half a second at most if nobody is listening.
            if self.samples.len() < 11_000 {
                self.samples.push(self.low.tanh() as f32);
            }
        }
    }
}

impl Default for Sound {
    fn default() -> Self {
        Self::new()
    }
}
