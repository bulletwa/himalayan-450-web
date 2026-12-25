//! The whole motorcycle: builds the body tree from the parameters and advances it in time.

use nalgebra::{DVector, Matrix3, Vector3};

use crate::engine::Engine;
use crate::params::Params;
use crate::powertrain::Powertrain;
use crate::rider::{Rider, State};
use crate::suspension::{Linkage, SpringDamper};
use crate::terrain::Terrain;
use crate::tree::{Body, Joint, Pose, Tree};
use crate::tyre::{Contact, Tyre};

pub const FRAME: usize = 0;
pub const TORSO: usize = 1;
/// The lean the keys ask for when held, rad.
const FULL_LEAN: f64 = 0.733;
/// The keys turn the bars below this speed and ask for lean above the other, m/s.
const BARS_BELOW: f64 = 3.9;
const LEAN_ABOVE: f64 = 6.9;
/// The most lean that steering with the bars leads to, rad.
const SLOW_LEAN: f64 = 0.52;

fn smoothstep(x: f64) -> f64 {
    let x = x.clamp(0.0, 1.0);
    x * x * (3.0 - 2.0 * x)
}

/// Massless joint that lets the frame twist at the steering head.
pub const HEAD_FLEX: usize = 2;
pub const FORK_UPPER: usize = 3;
pub const FORK_LOWER: usize = 4;
pub const FRONT_WHEEL: usize = 5;
/// Massless joint that lets the swingarm twist.
pub const SWING_FLEX: usize = 6;
pub const SWINGARM: usize = 7;
pub const REAR_WHEEL: usize = 8;

const GRAVITY: f64 = 9.81;

/// A gear change: the clutch goes in over `CLUTCH_IN` seconds, the pedal moves the dogs at `DOGS`,
/// and the clutch is eased out from `CLUTCH_OUT`. The throttle is shut until `CUT`. The times are
/// estimates of a quick change at full throttle; with the drag area they were set against a real ride.
pub const CLUTCH_IN: f64 = 0.05;
pub const DOGS: f64 = 0.07;
pub const CLUTCH_OUT: f64 = 0.12;
pub const CUT: f64 = 0.16;
pub const SHIFT_TIME: f64 = 0.2;

#[derive(Clone, Copy, Debug)]
struct Shift {
    to: usize,
    stroke: f64,
    t: f64,
}

#[derive(Clone, Copy, Debug)]
pub struct Inputs {
    /// 0..1
    pub throttle: f64,
    pub front_brake: f64,
    pub rear_brake: f64,
    /// Wanted lean, rad, positive right. Ignored when `steer_torque` is set.
    pub lean: f64,
    /// Direct handlebar torque, bypassing the rider model.
    pub steer_torque: Option<f64>,
    /// 0 = fully pulled, 1 = released. `None` lets the automatic clutch work.
    pub clutch: Option<f64>,
    /// The rider's own pull on the lever, 0 released to 1 fully in. It can only pull the clutch
    /// further than the automatic one already has.
    pub clutch_lever: f64,
    pub abs_front: bool,
    pub abs_rear: bool,
    pub auto_shift: bool,
}

impl Default for Inputs {
    fn default() -> Self {
        Self { throttle: 0.0, front_brake: 0.0, rear_brake: 0.0, lean: 0.0, steer_torque: None, clutch: None, clutch_lever: 0.0, abs_front: true, abs_rear: true, auto_shift: true }
    }
}

#[derive(Clone, Copy, Debug, Default)]
pub struct Telemetry {
    pub time: f64,
    pub speed: f64,
    pub distance: f64,
    pub rpm: f64,
    /// 0 is neutral.
    pub gear: usize,
    /// Seconds into a gear change, or negative when there is none.
    pub shift_time: f64,
    /// What the gear foot does in it: positive lifts, negative presses, a half is into neutral.
    pub shift_stroke: f64,
    /// 1 with the clutch fully home, 0 with the lever pulled in.
    pub clutch: f64,
    pub engine_torque: f64,
    /// Shaking force along the cylinder (N).
    pub shake: f64,
    pub roll: f64,
    pub pitch: f64,
    pub heading: f64,
    pub steer: f64,
    pub steer_torque: f64,
    pub fork_travel: f64,
    pub rear_travel: f64,
    pub shock_force: f64,
    pub chain_tension: f64,
    pub front: Contact,
    pub rear: Contact,
}

pub struct Bike {
    pub tree: Tree,
    pub terrain: Terrain,
    pub gear: usize,
    pub telemetry: Telemetry,
    pub engine: Engine,
    power: Powertrain,
    rider: Rider,
    fork: SpringDamper,
    shock: SpringDamper,
    linkage: Linkage,
    front_tyre: Tyre,
    rear_tyre: Tyre,
    engine_speed: f64,
    /// Crank position in the frame and cylinder axis.
    crank: Vector3<f64>,
    cylinder_axis: Vector3<f64>,
    locked: bool,
    abs: [f64; 2],
    shifting: Option<Shift>,
    queued: Option<usize>,
    /// Seconds before the automatic gearshift may act again.
    shift_wait: f64,
    /// The bike has moved and the automatic box has not yet gone back to 1st.
    rolled: bool,
    /// Countershaft centre in the frame.
    countershaft: Vector3<f64>,
    sprockets: (f64, f64),
    rake: f64,
    /// (stiffness, damping) of the head and swingarm compliance joints.
    flex: [(f64, f64); 2],
    wheelbase: f64,
    max_steer: f64,
    steering_damping: f64,
    brake_torque: [f64; 2],
    drag: Vector3<f64>,
    aero_point: Vector3<f64>,
}

impl Bike {
    pub fn new(p: &Params, terrain: Terrain, preload_notch: i32) -> Self {
        let v = |x: f64, z: f64| Vector3::new(x, 0.0, z);
        let layout = |k: &str| p.mm(&format!("model.layout.{k}"));
        let mass = |k: &str| p.get(&format!("model.mass.{k}"));
        let diag = |x, y, z| Matrix3::from_diagonal(&Vector3::new(x, y, z));

        let rake = p.get("chassis.geometry.rake").to_radians();
        let wheelbase = p.mm("chassis.geometry.wheelbase");
        let trail = p.mm("chassis.geometry.trail");
        let (rf, rr) = (p.get("tyres.front.nominal_radius"), p.get("tyres.rear.nominal_radius"));
        let pivot = v(layout("swingarm_pivot_x"), layout("swingarm_pivot_z"));
        let rear_axle = v(0.0, rr);
        let front_axle = v(wheelbase, rf);
        // The steering axis meets the ground `trail` ahead of the front contact point.
        let head_z = layout("steering_head_z");
        let head = v(wheelbase + trail - head_z * rake.tan(), head_z);
        let up_fork = v(-rake.sin(), rake.cos());

        let hip = v(layout("rider_hip_x"), layout("rider_hip_z"));
        let seat = v(layout("rider_lower_x"), layout("rider_lower_z"));
        let torso = v(0.05, layout("rider_torso_height"));

        // Masses and inertias of the machine come from the part model (cad/model.py). The pilot
        // sits on top: legs and hips move with the frame, the torso is its own body.
        let part = |name: &str, key: &str| p.get(&format!("mass_model.{name}.{key}"));
        let com = |name: &str| v(part(name, "com_x") / 1000.0, part(name, "com_z") / 1000.0);
        let tensor = |name: &str| {
            let (x, y, z, xz) = (part(name, "ixx"), part(name, "iyy"), part(name, "izz"), part(name, "ixz"));
            Matrix3::new(x, 0.0, xz, 0.0, y, 0.0, xz, 0.0, z)
        };
        let point = |m: f64, r: Vector3<f64>| (Matrix3::identity() * r.norm_squared() - r * r.transpose()) * m;

        let body = |parent, joint, offset, mass, com, inertia| Body { parent, joint, offset, mass, com, inertia };
        let y = Vector3::y();
        let (machine, rider_lower) = (part("frame", "mass"), mass("rider_lower"));
        let frame_all = machine + rider_lower;
        let frame_all_com = (com("frame") * machine + seat * rider_lower) / frame_all;
        let frame_all_inertia = tensor("frame") + point(machine, com("frame") - frame_all_com) + point(rider_lower, seat - frame_all_com) + diag(1.0, 1.0, 1.0);
        let tree = Tree::new(vec![
            body(0, Joint::Free, Vector3::zeros(), frame_all, frame_all_com, frame_all_inertia),
            body(FRAME, Joint::Revolute(Vector3::x()), hip, mass("rider_upper"), torso, diag(1.4, 1.35, 0.9)),
            body(FRAME, Joint::Revolute(up_fork.cross(&y).normalize()), head, 0.0, Vector3::zeros(), Matrix3::zeros()),
            body(HEAD_FLEX, Joint::Revolute(up_fork), Vector3::zeros(), part("fork_upper", "mass"), com("fork_upper") - head, tensor("fork_upper")),
            body(FORK_UPPER, Joint::Prismatic(up_fork), Vector3::zeros(), part("fork_lower", "mass"), com("fork_lower") - head, tensor("fork_lower")),
            body(FORK_LOWER, Joint::Revolute(y), front_axle - head, part("front_wheel", "mass"), Vector3::zeros(), tensor("front_wheel")),
            body(FRAME, Joint::Revolute(Vector3::x()), pivot, 0.0, Vector3::zeros(), Matrix3::zeros()),
            body(SWING_FLEX, Joint::Revolute(y), Vector3::zeros(), part("swingarm", "mass"), com("swingarm") - pivot, tensor("swingarm")),
            body(SWINGARM, Joint::Revolute(y), rear_axle - pivot, part("rear_wheel", "mass"), Vector3::zeros(), tensor("rear_wheel")),
        ]);

        let linkage = Linkage::new(p, [rear_axle.x - pivot.x, rear_axle.z - pivot.z]);
        let shock = SpringDamper::rear_shock(p, linkage.stroke, preload_notch);
        let teeth = |k: &str| p.get(&format!("drivetrain.teeth.{k}"));
        let pitch = p.mm("drivetrain.chain.pitch");
        let sprocket = |n: f64| pitch / (2.0 * (std::f64::consts::PI / n).sin());
        let total: f64 = tree.bodies.iter().map(|b| b.mass).sum();
        let power = Powertrain::new(p);
        let engine = Engine::new(p);
        let lean = p.get("engine.geometry.cylinder_lean").to_radians();
        Self {
            tree,
            terrain,
            gear: 1,
            telemetry: Telemetry::default(),
            engine_speed: engine.idle * std::f64::consts::PI / 30.0,
            engine,
            crank: pivot + v(layout("crank_ahead_of_pivot"), layout("crank_above_pivot")),
            cylinder_axis: v(lean.sin(), lean.cos()),
            power,
            rider: Rider::default(),
            fork: SpringDamper::front(p),
            shock,
            linkage,
            front_tyre: Tyre::new(p, "front", total * GRAVITY / 2.0),
            rear_tyre: Tyre::new(p, "rear", total * GRAVITY / 2.0),
            locked: false,
            abs: [1.0; 2],
            shifting: None,
            queued: None,
            shift_wait: 0.0,
            rolled: false,
            countershaft: pivot + v(layout("countershaft_ahead_of_pivot"), layout("countershaft_above_pivot")),
            sprockets: (sprocket(teeth("front_sprocket")), sprocket(teeth("rear_sprocket"))),
            rake,
            wheelbase,
            // stiffness (Nm/rad) and about 3 percent of critical damping
            flex: [("frame_twist", 75.0), ("swingarm_twist", 25.0)].map(|(k, c)| (p.get(&format!("stiffness.structure.{k}")), c)),
            max_steer: p.get("model.controls.max_steer"),
            steering_damping: p.get("model.controls.steering_damping"),
            brake_torque: [p.get("model.controls.front_brake_torque"), p.get("model.controls.rear_brake_torque")],
            drag: Vector3::new(p.get("chassis.aero.drag_area"), 0.0, p.get("chassis.aero.lift_area")),
            aero_point: v(layout("aero_x"), layout("aero_z")),
        }
    }

    pub fn total_mass(&self) -> f64 {
        self.tree.bodies.iter().map(|b| b.mass).sum()
    }

    /// Start rolling at `speed` (m/s) in the gear that suits it, wheels already spinning.
    pub fn set_speed(&mut self, speed: f64) {
        let forward = self.tree.base_rot * Vector3::x();
        self.tree.u.fixed_rows_mut::<3>(0).copy_from(&(forward * speed));
        let (front, rear) = (self.tree.dof(FRONT_WHEEL), self.tree.dof(REAR_WHEEL));
        self.tree.u[front] = speed / self.front_tyre.radius;
        self.tree.u[rear] = speed / self.rear_tyre.radius;
        let wheel = speed / self.rear_tyre.radius;
        self.gear = (1..=6).find(|&g| wheel * self.power.ratio(g) * 30.0 / std::f64::consts::PI < 6000.0).unwrap_or(6);
        self.engine_speed = (wheel * self.power.ratio(self.gear)).max(self.engine_speed);
    }

    /// One press of the gear pedal. The pattern is 1-N-2-3-4-5-6, and a full press goes past neutral.
    pub fn shift(&mut self, up: bool) {
        let from = self.wanted_gear();
        let next = match (from, up) {
            (0, false) => 1,
            (0, true) => 2,
            (g, true) => (g + 1).min(6),
            (g, false) => (g - 1).max(1),
        };
        self.change_to(next);
    }

    /// The half press into neutral, from 1st or 2nd only.
    pub fn neutral(&mut self) {
        if matches!(self.wanted_gear(), 1 | 2) {
            self.change_to(0);
        }
    }

    /// Put the box in a gear at once, for setting up a test.
    pub fn set_gear(&mut self, gear: usize) {
        self.gear = gear.min(6);
        self.locked = false;
        (self.shifting, self.queued) = (None, None);
    }

    fn wanted_gear(&self) -> usize {
        self.queued.or(self.shifting.map(|s| s.to)).unwrap_or(self.gear)
    }

    fn change_to(&mut self, to: usize) {
        if to == self.wanted_gear() {
            return;
        }
        if self.shifting.is_some() {
            self.queued = Some(to);
        } else {
            let half = if to == 0 { 0.5 } else { 1.0 };
            let up = match (self.gear, to) {
                (0, to) => to > 1,
                (from, 0) => from == 1,
                (from, to) => to > from,
            };
            self.shifting = Some(Shift { to, stroke: if up { half } else { -half }, t: 0.0 });
        }
    }

    pub fn roll_heading_pitch(&self) -> (f64, f64, f64) {
        let x = self.tree.base_rot * Vector3::x();
        let z = self.tree.base_rot * Vector3::z();
        let heading = x.y.atan2(x.x);
        let (s, c) = heading.sin_cos();
        let side = -z.x * s + z.y * c;
        ((-side).atan2(z.z), heading, x.z.clamp(-1.0, 1.0).asin())
    }

    /// Generalized force per unit rear-wheel torque delivered through the chain. It acts as a
    /// pure pair of forces along the taut run, so anti-squat falls out of the geometry.
    fn chain_gradient(&self, poses: &[Pose], driving: bool) -> DVector<f64> {
        let (front_r, rear_r) = self.sprockets;
        let frame = &poses[FRAME];
        let front = frame.point(self.countershaft);
        let rear = poses[REAR_WHEEL].pos;
        let d = front - rear;
        let along = d.normalize();
        let side = frame.rot * Vector3::y();
        let mut up = along.cross(&side).normalize();
        if up.dot(&(frame.rot * Vector3::z())) < 0.0 {
            up = -up;
        }
        let normal = if driving { up } else { -up };
        let beta = ((rear_r - front_r) / d.norm()).asin();
        let n = normal * beta.cos() + along * beta.sin();
        let (on_rear, on_front) = (rear + n * rear_r, front + n * front_r);
        // Positive wheel torque pulls along the top run; negative pulls along the bottom run.
        let pull = (on_front - on_rear).normalize() * if driving { 1.0 } else { -1.0 } / rear_r;
        poses[REAR_WHEEL].jacobian_at(on_rear).transpose() * pull - frame.jacobian_at(on_front).transpose() * pull
    }

    pub fn step(&mut self, input: &Inputs, dt: f64) {
        use std::f64::consts::PI;
        let poses = self.tree.poses();
        let (mut m, mut f) = self.tree.assemble(&poses, Vector3::new(0.0, 0.0, -GRAVITY));
        let push = |f: &mut DVector<f64>, body: usize, at: Vector3<f64>, force: Vector3<f64>| {
            *f += poses[body].jacobian_at(at).transpose() * force;
        };
        let (roll, heading, pitch) = self.roll_heading_pitch();
        let base_vel: Vector3<f64> = self.tree.u.fixed_rows::<3>(0).into();
        let omega: Vector3<f64> = self.tree.u.fixed_rows::<3>(3).into();
        let forward = self.tree.base_rot * Vector3::x();
        let speed = base_vel.dot(&forward);
        let dof = |b: usize| 5 + b;

        // Tyres.
        let mut contacts = [Contact::default(); 2];
        for (i, (tyre, wheel)) in [(&mut self.front_tyre, FRONT_WHEEL), (&mut self.rear_tyre, REAR_WHEEL)].into_iter().enumerate() {
            let pose = &poses[wheel];
            let axis = pose.rot * Vector3::y();
            let (point, depth, normal) = tyre.contact_geometry(pose.pos, axis, &self.terrain);
            let c = tyre.update(point, depth, normal, axis, pose.velocity_at(point), pose.vel, dt);
            if c.load > 0.0 {
                push(&mut f, wheel, c.point, c.force);
                f += pose.jw.transpose() * c.moment;
                let spin = self.tree.u[dof(wheel)];
                f[dof(wheel)] -= tyre.rolling_resistance * c.load * tyre.radius * (spin / 0.5).tanh();
            }
            contacts[i] = c;
        }

        // Fork and rear shock.
        let fork_i = dof(FORK_LOWER);
        let (travel, rate) = (self.tree.q[FORK_LOWER - 1], self.tree.u[fork_i]);
        f[fork_i] -= self.fork.force(travel, rate);
        let arm_i = dof(SWINGARM);
        let angle = self.tree.q[SWINGARM - 1];
        let (shock_x, slope) = self.linkage.at(angle);
        let shock_force = self.shock.force(shock_x, slope * self.tree.u[arm_i]);
        f[arm_i] -= shock_force * slope;

        // Frame and swingarm compliance, from the structural analysis.
        for (body, stiffness) in [(HEAD_FLEX, self.flex[0]), (SWING_FLEX, self.flex[1])] {
            let i = dof(body);
            f[i] -= stiffness.0 * self.tree.q[body - 1] + stiffness.1 * self.tree.u[i];
        }

        // Rider: hips hold the torso upright over the bike, hands steer.
        let lean_i = dof(TORSO);
        f[lean_i] -= 380.0 * self.tree.q[TORSO - 1] + 60.0 * self.tree.u[lean_i];
        let steer_i = dof(FORK_UPPER);
        let steer = self.tree.q[FORK_UPPER - 1];
        let steer_rate = self.tree.u[steer_i];
        let roll_rate = omega.dot(&forward);
        // Slow, the keys turn the bars; fast, they ask for a lean; in between, some of each. The lean that goes
        // with a bar angle is the one whose turn balances it.
        let slow = 1.0 - smoothstep((speed - BARS_BELOW) / (LEAN_ABOVE - BARS_BELOW));
        let demand = (input.lean / FULL_LEAN).clamp(-1.0, 1.0);
        let v2 = speed.max(1.0).powi(2);
        // Full lock when crawling, less with speed, so that the turn never needs much lean.
        let lock = (GRAVITY * self.wheelbase * SLOW_LEAN.tan() / (v2 * self.rake.cos())).min(self.max_steer);
        let bars = demand * lock;
        let bar_lean = (speed * speed * bars * self.rake.cos() / (GRAVITY * self.wheelbase)).atan();
        let lean = slow * bar_lean + (1.0 - slow) * input.lean;
        let torque = input.steer_torque.unwrap_or_else(|| {
            let state = State { speed, roll, roll_rate, steer, steer_rate };
            let leaning = self.rider.steer_torque(state, lean, self.wheelbase, self.rake, self.max_steer, dt);
            // Turning right is a negative steer angle.
            let turning = (400.0 * (-bars - steer) - 18.0 * steer_rate).clamp(-90.0, 90.0);
            slow * turning + (1.0 - slow) * leaning
        });
        let stop = -900.0 * (steer - steer.clamp(-self.max_steer, self.max_steer));
        f[steer_i] += torque + stop - self.steering_damping * steer_rate;

        // Below walking pace a rider holds the bike up with their feet, and while steering with the bars they
        // balance it into the turn with their body and the clutch.
        let feet = ((3.0 - speed.abs()) / 1.5).clamp(0.0, 1.0);
        let held = feet.max(slow);
        if held > 0.0 && input.steer_torque.is_none() {
            let hold = forward * (-(2500.0 * (roll - slow * bar_lean) + 500.0 * roll_rate) * held);
            f += poses[FRAME].jw.transpose() * hold;
        }

        // Air.
        let air = poses[FRAME].point(self.aero_point);
        let v_air = poses[FRAME].velocity_at(air);
        let q = 0.5 * 1.2 * v_air.norm();
        push(&mut f, FRAME, air, -v_air * (q * self.drag.x) + Vector3::z() * (q * v_air.norm() * self.drag.z));

        // Brakes act between each wheel and its carrier, with anti-lock control.
        let demands = [input.front_brake, input.rear_brake];
        let enabled = [input.abs_front, input.abs_rear];
        for (i, wheel) in [FRONT_WHEEL, REAR_WHEEL].into_iter().enumerate() {
            let slipping = contacts[i].load > 0.0 && contacts[i].slip_ratio < -0.12 && speed > 1.5;
            let change = if enabled[i] && slipping { -25.0 } else { 8.0 };
            self.abs[i] = (self.abs[i] + change * dt).clamp(0.05, 1.0);
            let k = dof(wheel);
            let spin = self.tree.u[k];
            let wanted = demands[i].clamp(0.0, 1.0) * self.brake_torque[i] * if enabled[i] { self.abs[i] } else { 1.0 };
            // Never more than would stop the wheel within a few steps.
            let torque = wanted.min(spin.abs() * m[(k, k)] / (4.0 * dt));
            f[k] -= torque * spin.signum();
        }

        // Automatic clutch and gearshift.
        let rpm = self.engine_speed * 30.0 / PI;
        self.shift_wait = (self.shift_wait - dt).max(0.0);
        // Coming to a stop, go back down to 1st; a gear picked at a standstill is left alone.
        self.rolled |= speed.abs() > 1.0;
        if input.auto_shift && self.rolled && speed.abs() < 0.5 && input.throttle < 0.05 && self.shifting.is_none() && self.shift_wait == 0.0 {
            if self.gear > 1 {
                self.shift(false);
                self.shift_wait = 0.25;
            }
            self.rolled = self.wanted_gear() > 1;
        }
        if input.auto_shift && self.shifting.is_none() && self.shift_wait == 0.0 && self.locked && self.gear > 0 {
            if rpm > 7800.0 && input.throttle > 0.05 && self.gear < 6 {
                self.shift(true);
                self.shift_wait = 0.6;
            } else if rpm < 3000.0 && self.gear > 1 {
                self.shift(false);
                self.shift_wait = 0.6;
            }
        }
        // The change in progress: how far the clutch is home for it, and whether the throttle is shut.
        let (mut for_shift, mut cut) = (1.0, false);
        if let Some(mut s) = self.shifting {
            s.t += dt;
            if s.t >= DOGS && self.gear != s.to {
                self.gear = s.to;
                self.locked = false;
            }
            for_shift = if s.t < CLUTCH_IN { 1.0 - s.t / CLUTCH_IN } else { ((s.t - CLUTCH_OUT) / (SHIFT_TIME - CLUTCH_OUT)).clamp(0.0, 1.0) };
            cut = s.t < CUT;
            self.shifting = (s.t < SHIFT_TIME).then_some(s);
            if self.shifting.is_none() {
                if let Some(next) = self.queued.take() {
                    self.change_to(next);
                }
            }
        }
        // Pulled in as the revs near idle, so that no gear or brake can stall the engine.
        let auto = if speed < 5.0 {
            if input.throttle > 0.02 { ((rpm - 1500.0) / 2500.0).clamp(0.0, 1.0) } else if speed < 2.0 { 0.0 } else { ((rpm - 1100.0) / 400.0).clamp(0.0, 1.0) }
        } else {
            ((rpm - 1100.0) / 400.0).clamp(0.0, 1.0)
        };
        let engaged = input.clutch.unwrap_or(auto).clamp(0.0, 1.0).min(1.0 - input.clutch_lever.clamp(0.0, 1.0)) * for_shift;
        // In neutral the clutch drives nothing, wherever the lever is.
        let coupled = if self.gear == 0 { 0.0 } else { engaged };

        // Engine, clutch and chain.
        let pedal = if cut { 0.0 } else { input.throttle };
        let mut engine = self.engine.advance(dt, rpm, pedal, speed);
        // Starter motor, so a stall does not end the ride.
        if rpm < 500.0 && coupled < 0.05 {
            engine += 90.0;
        }
        push(&mut f, FRAME, poses[FRAME].point(self.crank), poses[FRAME].rot * self.cylinder_axis * self.engine.shake);
        let ratio = self.power.ratio(self.gear);
        // Losses follow the direction of the average load, not of each firing pulse.
        let efficiency = if self.engine.mean_torque >= 0.0 { self.power.efficiency } else { 1.0 / self.power.efficiency };
        let mut gradient = self.chain_gradient(&poses, self.telemetry.chain_tension >= 0.0);
        let input_speed = ratio * gradient.dot(&self.tree.u);
        let (cap_drive, cap_back) = (self.power.capacity * coupled, self.power.slipper.min(self.power.capacity * coupled));
        if !self.locked && coupled > 0.95 && (self.engine_speed - input_speed).abs() < 3.0 {
            self.locked = true;
        }

        let clutch_torque;
        let accel;
        if self.locked {
            // Crank and wheel move as one: the crank inertia joins the mass matrix.
            m += &gradient * gradient.transpose() * (self.power.inertia * ratio * ratio);
            f += &gradient * (engine * ratio * efficiency);
            accel = m.clone().cholesky().expect("mass matrix").solve(&f);
            let crank_accel = ratio * gradient.dot(&accel);
            clutch_torque = engine - self.power.inertia * crank_accel;
            if clutch_torque > cap_drive || clutch_torque < -cap_back {
                self.locked = false;
            }
        } else {
            let slip = self.engine_speed - input_speed;
            clutch_torque = if slip >= 0.0 { cap_drive * (slip / 5.0).min(1.0) } else { -cap_back * (-slip / 5.0).min(1.0) };
            if (clutch_torque >= 0.0) != (self.telemetry.chain_tension >= 0.0) {
                gradient = self.chain_gradient(&poses, clutch_torque >= 0.0);
            }
            // Implicit in the clutch's viscous region so light wheels in low gears stay stable.
            if slip.abs() < 5.0 && coupled > 0.0 {
                let cap = if slip >= 0.0 { cap_drive } else { cap_back };
                m += &gradient * gradient.transpose() * (cap / 5.0 * ratio * ratio * dt);
            }
            f += &gradient * (clutch_torque * ratio * efficiency);
            accel = m.clone().cholesky().expect("mass matrix").solve(&f);
        }

        self.tree.integrate(&accel, dt);
        if self.locked {
            self.engine_speed = ratio * gradient.dot(&self.tree.u);
            if self.engine_speed < self.engine.idle * 0.75 * PI / 30.0 {
                self.locked = false;
            }
        } else {
            self.engine_speed = (self.engine_speed + (engine - clutch_torque) / self.power.inertia * dt).max(0.0);
        }

        let t = &mut self.telemetry;
        *t = Telemetry {
            time: t.time + dt,
            speed,
            distance: t.distance + speed * dt,
            rpm: self.engine_speed * 30.0 / PI,
            gear: self.gear,
            shift_time: self.shifting.map_or(-1.0, |s| s.t),
            shift_stroke: self.shifting.map_or(0.0, |s| s.stroke),
            clutch: engaged,
            engine_torque: self.engine.mean_torque,
            shake: self.engine.shake,
            roll,
            pitch,
            heading,
            steer,
            steer_torque: torque,
            fork_travel: travel,
            rear_travel: {
                let a = self.tree.bodies[REAR_WHEEL].offset;
                -a.x * angle.sin() + a.z * (angle.cos() - 1.0)
            },
            shock_force,
            chain_tension: clutch_torque * ratio * efficiency / self.sprockets.1,
            front: contacts[0],
            rear: contacts[1],
        };
    }
}
