//! Thin layer between the physics core and Godot. Converts from the simulator's frame
//! (x forward, y left, z up) to Godot's (x right, y up, -z forward).

use godot::prelude::*;
use himalayan_sim::engine::Mode;
use himalayan_sim::bike::{HEAD_FLEX, SWING_FLEX, FRONT_WHEEL, REAR_WHEEL, SWINGARM, TORSO};
use himalayan_sim::{Bike, Inputs, Params, Terrain};
use nalgebra::Vector3 as V3;

struct HimalayanExtension;

#[gdextension]
unsafe impl ExtensionLibrary for HimalayanExtension {}

/// Physics steps per second.
const RATE: f64 = 2000.0;

fn point(v: V3<f64>) -> Vector3 {
    Vector3::new(-v.y as f32, v.z as f32, -v.x as f32)
}

#[derive(GodotClass)]
#[class(base=Node)]
struct SimBike {
    params: Params,
    bike: Bike,
    backlog: f64,
}

#[godot_api]
impl INode for SimBike {
    fn init(_base: Base<Node>) -> Self {
        let params = Params::project();
        let bike = Bike::new(&params, Terrain::Proving, 3);
        Self { params, bike, backlog: 0.0 }
    }
}

#[godot_api]
impl SimBike {
    #[func]
    fn reset(&mut self, preload_notch: i64) {
        self.bike = Bike::new(&self.params, Terrain::Proving, preload_notch.clamp(1, 6) as i32);
        self.backlog = 0.0;
    }

    /// Advance by `delta` seconds of game time.
    #[func]
    fn advance(&mut self, delta: f64, throttle: f64, front_brake: f64, rear_brake: f64, lean: f64, abs: bool, auto_shift: bool, clutch_lever: f64) {
        let input = Inputs { throttle, front_brake, rear_brake, lean, abs_front: true, abs_rear: abs, auto_shift, clutch_lever, ..Default::default() };
        // Never try to catch up more than a tenth of a second.
        self.backlog = (self.backlog + delta).min(0.1);
        while self.backlog >= 1.0 / RATE && !self.crashed() {
            self.bike.step(&input, 1.0 / RATE);
            self.backlog -= 1.0 / RATE;
        }
    }

    #[func]
    fn set_eco(&mut self, eco: bool) {
        self.bike.engine.mode = if eco { Mode::Eco } else { Mode::Performance };
    }

    /// Exhaust audio produced since the last call, as stereo frames at 22 050 Hz.
    #[func]
    fn audio(&mut self) -> PackedVector2Array {
        self.bike.engine.sound.samples.drain(..).map(|s| Vector2::new(s, s)).collect()
    }

    /// The model has no bodywork to fall on, so stop it once it is past recovery.
    #[func]
    fn crashed(&self) -> bool {
        let (roll, _, pitch) = self.bike.roll_heading_pitch();
        roll.abs() > 1.1 || pitch.abs() > 1.0
    }

    #[func]
    fn shift(&mut self, up: bool) {
        self.bike.shift(up);
    }

    #[func]
    fn neutral(&mut self) {
        self.bike.neutral();
    }

    /// World transforms in body order: frame, torso, fork, lower fork, front wheel, swingarm, rear wheel.
    #[func]
    fn transforms(&self) -> Array<Transform3D> {
        // The two compliance joints carry no parts, so they are not drawn.
        self.bike.tree.poses().iter().enumerate().filter(|(i, _)| *i != HEAD_FLEX && *i != SWING_FLEX).map(|(_, pose)| {
            // Images of Godot's axes: right = -y, up = z, back = -x in the simulator.
            let axis = |a: V3<f64>| point(pose.rot * a);
            let basis = Basis::from_cols(axis(-V3::y()), axis(V3::z()), axis(-V3::x()));
            Transform3D::new(basis, point(pose.pos))
        }).collect()
    }

    /// Design positions relative to the parent body, for drawing.
    #[func]
    fn layout(&self) -> VarDictionary {
        let o = |i: usize| point(self.bike.tree.bodies[i].offset);
        vdict! {
            "hip" => o(TORSO), "head" => o(HEAD_FLEX), "front_axle" => o(FRONT_WHEEL), "pivot" => o(SWING_FLEX),
            "rear_axle" => o(REAR_WHEEL), "front_radius" => self.params.get("tyres.front.nominal_radius"),
            "rear_radius" => self.params.get("tyres.rear.nominal_radius"),
        }
    }

    #[func]
    fn telemetry(&self) -> VarDictionary {
        let t = self.bike.telemetry;
        let e = &self.bike.engine;
        vdict! {
            "speed" => t.speed * 3.6, "rpm" => t.rpm, "gear" => t.gear as i64, "shift_time" => t.shift_time, "shift_stroke" => t.shift_stroke, "clutch" => t.clutch, "torque" => t.engine_torque,
            "roll" => t.roll.to_degrees(), "pitch" => t.pitch.to_degrees(), "steer" => t.steer.to_degrees(),
            "steer_torque" => t.steer_torque, "fork" => t.fork_travel * 1000.0, "rear" => t.rear_travel * 1000.0,
            "load_front" => t.front.load, "load_rear" => t.rear.load, "slip_front" => t.front.slip_ratio,
            "slip_rear" => t.rear.slip_ratio, "chain" => t.chain_tension, "distance" => t.distance, "time" => t.time,
            "crank" => e.cylinder.theta, "swing" => self.bike.tree.q[SWINGARM - 1], "rear_angle" => self.bike.tree.q[REAR_WHEEL - 1],
            "coolant" => e.thermal.coolant - 273.15, "oil" => e.thermal.oil - 273.15, "oil_bar" => e.thermal.oil_pressure(t.rpm),
            "fan" => e.thermal.fan, "volts" => e.electrics.volts, "fuel" => e.fuel_used_kg / 0.745,
            "peak_bar" => e.cylinder.peak_pressure / 1.0e5, "spark" => e.cylinder.spark_advance,
            "map_kpa" => e.cylinder.manifold_pressure / 1000.0,
            "vibration" => t.shake.abs() / self.bike.total_mass() / 9.81,
        }
    }

    /// Ground height under a Godot-space position.
    #[func]
    fn ground(&self, x: f64, z: f64) -> f64 {
        Terrain::Proving.height(-z, -x)
    }
}
