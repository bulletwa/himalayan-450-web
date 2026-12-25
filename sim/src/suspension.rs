//! Fork spring and damper, and the rear shock driven through its rocker linkage.

use crate::params::Params;

#[derive(Clone, Debug)]
pub struct SpringDamper {
    pub rate: f64,
    pub preload: f64,
    compression: f64,
    rebound: f64,
    travel: f64,
    stop_zone: f64,
    stop_force: f64,
}

impl SpringDamper {
    /// Force resisting compression `x` (m, 0 = fully extended) at compression speed `v`.
    pub fn force(&self, x: f64, v: f64) -> f64 {
        let spring = self.preload + self.rate * x;
        // Damping turns degressive above the shim knee.
        let c = if v >= 0.0 { self.compression } else { self.rebound };
        let knee = 0.4;
        let speed = if v.abs() < knee { v.abs() } else { knee + 0.4 * (v.abs() - knee) };
        let damper = c * speed * v.signum();
        // Hydraulic bump stop near full travel, then solid stops at both ends.
        let zone = ((x - (self.travel - self.stop_zone)) / self.stop_zone).clamp(0.0, 1.5);
        let stop = self.stop_force * zone * zone + if v > 0.0 { 4000.0 * zone * v } else { 0.0 };
        let over = 3.0e6 * (x - self.travel).max(0.0) - 4.0e5 * (-x).max(0.0);
        let top = if x < 0.0 { -3000.0 * v.min(0.0).abs() } else { 0.0 };
        spring + damper + stop + over + top
    }

    pub fn front(p: &Params) -> Self {
        let s = |k: &str| p.get(&format!("model.springs.front_{k}"));
        Self {
            rate: s("rate") * 1000.0,
            preload: s("preload"),
            compression: s("compression"),
            rebound: s("rebound"),
            travel: p.mm("suspension.front.wheel_travel"),
            stop_zone: s("bump_stop_zone") / 1000.0,
            stop_force: s("bump_stop_force"),
        }
    }

    pub fn rear_shock(p: &Params, stroke: f64, notch: i32) -> Self {
        let s = |k: &str| p.get(&format!("model.springs.rear_{k}"));
        Self {
            rate: s("shock_rate") * 1000.0,
            preload: s("shock_preload") + f64::from(notch - 3) * s("preload_step"),
            compression: s("compression"),
            rebound: s("rebound"),
            travel: stroke,
            stop_zone: s("bump_stop_zone") / 1000.0,
            stop_force: s("bump_stop_force"),
        }
    }
}

type P2 = [f64; 2];

fn sub(a: P2, b: P2) -> P2 {
    [a[0] - b[0], a[1] - b[1]]
}

/// Rear linkage solved in the bike's vertical plane, tabulated against swingarm angle.
#[derive(Clone, Debug)]
pub struct Linkage {
    step: f64,
    start: f64,
    /// Shock compression (m) at each tabulated swingarm angle.
    table: Vec<f64>,
    /// Shock stroke used by the full wheel travel.
    pub stroke: f64,
    /// Swingarm angle at full wheel travel (rad, positive = compression).
    pub max_angle: f64,
}

impl Linkage {
    /// `axle` is the rear axle relative to the swingarm pivot, (x, z) in metres, fully extended.
    pub fn new(p: &Params, axle: P2) -> Self {
        let l = |k: &str| p.mm(&format!("model.linkage.{k}"));
        let arm = [l("arm_point_x"), l("arm_point_z")];
        let rocker = [l("rocker_pivot_x"), l("rocker_pivot_z")];
        let top = [l("shock_top_x"), l("shock_top_z")];
        let (a, b, link) = (l("rocker_link_arm"), l("rocker_shock_arm"), l("link_length"));
        let psi = p.get("model.linkage.rocker_angle");
        // Positive angle is a right-handed turn about +y, which lifts a point behind the pivot.
        let turn = |v: P2, t: f64| [v[0] * t.cos() + v[1] * t.sin(), -v[0] * t.sin() + v[1] * t.cos()];
        let shock_length = |angle: f64| {
            let s = turn(arm, angle);
            let d = sub(s, rocker);
            let dist = d[0].hypot(d[1]);
            let cos = (a * a + dist * dist - link * link) / (2.0 * a * dist);
            assert!(cos.abs() <= 1.0, "linkage cannot reach swingarm angle {angle}");
            let ang = d[1].atan2(d[0]) + cos.acos() + psi;
            let bp = [rocker[0] + b * ang.cos(), rocker[1] + b * ang.sin()];
            let e = sub(bp, top);
            e[0].hypot(e[1])
        };

        let travel = p.mm("suspension.rear.wheel_travel");
        let rise = |t: f64| turn(axle, t)[1] - axle[1];
        let (mut lo, mut hi) = (0.0, 0.8);
        for _ in 0..60 {
            let mid = 0.5 * (lo + hi);
            if rise(mid) < travel { lo = mid } else { hi = mid }
        }
        let max_angle = lo;
        let (start, step) = (-0.02, 0.002);
        let count = ((max_angle + 0.04 - start) / step) as usize + 2;
        let free = shock_length(0.0);
        let table = (0..count).map(|i| free - shock_length(start + i as f64 * step)).collect();
        Self { step, start, table, stroke: free - shock_length(max_angle), max_angle }
    }

    /// (shock compression, d compression / d angle)
    pub fn at(&self, angle: f64) -> (f64, f64) {
        let i = (((angle - self.start) / self.step).floor().max(0.0) as usize).min(self.table.len() - 2);
        let slope = (self.table[i + 1] - self.table[i]) / self.step;
        (self.table[i] + slope * (angle - self.start - i as f64 * self.step), slope)
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn linkage_has_the_intended_stroke_and_rising_rate() {
        let p = Params::project();
        let l = Linkage::new(&p, [-0.547, p.get("tyres.rear.nominal_radius") - 0.494]);
        assert!((0.065..0.085).contains(&l.stroke), "stroke {}", l.stroke);
        let (early, late) = (l.at(0.01).1, l.at(l.max_angle - 0.01).1);
        assert!(early > 0.0 && late > early * 1.1, "not rising: {early} {late}");
    }
}
