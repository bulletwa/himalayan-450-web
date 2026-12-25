//! The rider's hands: turns a wanted lean angle into handlebar torque by steering towards the
//! fall, which makes countersteering emerge by itself.

#[derive(Clone, Copy, Debug, Default)]
pub struct State {
    pub speed: f64,
    pub roll: f64,
    pub roll_rate: f64,
    pub steer: f64,
    pub steer_rate: f64,
}

#[derive(Clone, Copy, Debug, Default)]
pub struct Rider {
    /// Slow correction for lean error that the feed-forward steer angle misses.
    trim: f64,
    /// The lean the rider is working towards: the demand, rate limited like a real flick.
    aim: f64,
}

impl Rider {
    /// Handlebar torque (Nm, positive turns left) that drives the bike towards `lean` (rad, right).
    pub fn steer_torque(&mut self, s: State, lean: f64, wheelbase: f64, rake: f64, max_steer: f64, dt: f64) -> f64 {
        let v = s.speed.max(2.0);
        let step = (lean - self.aim).clamp(-0.8 * dt, 0.8 * dt);
        self.aim += step;
        let fall = s.roll - self.aim;
        // Roll rate the rider wants while flicking, so damping does not fight the flick.
        let wanted_rate = step / dt;
        // Steady turn: tan(lean) = v^2 / (g R), with R from the steer angle projected on the ground.
        let steady = -(wheelbase * 9.81 * self.aim.tan() / (v * v)) / rake.cos();
        let gain_p = (6.0 / v).clamp(0.25, 3.0);
        let gain_d = (2.0 / v).clamp(0.08, 0.8);
        if step != 0.0 {
            // The correction learned for the last turn does not carry into the next.
            self.trim *= (-3.0 * dt).exp();
        }
        if s.speed <= 3.0 {
            self.trim = 0.0;
        } else if step == 0.0 && fall.abs() < 0.12 && s.roll_rate.abs() < 0.2 {
            // Only once the turn is established, otherwise it winds up and overshoots.
            self.trim = (self.trim + 0.6 * gain_p * fall * dt).clamp(-0.15, 0.15);
        }
        let target = (steady - gain_p * fall - self.trim - gain_d * (s.roll_rate - wanted_rate)).clamp(-max_steer, max_steer);
        (400.0 * (target - s.steer) - 18.0 * s.steer_rate).clamp(-90.0, 90.0)
    }
}
