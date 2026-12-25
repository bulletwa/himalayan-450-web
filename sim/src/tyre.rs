//! Toroidal tyre contact, Magic-Formula-shaped forces with camber thrust and combined slip,
//! and first-order relaxation of the contact patch.

use nalgebra::Vector3;

use crate::params::Params;
use crate::terrain::Terrain;

#[derive(Clone, Debug)]
pub struct Tyre {
    pub radius: f64,
    pub crown: f64,
    stiffness: f64,
    damping: f64,
    mu: f64,
    cornering: f64,
    camber: f64,
    longitudinal: f64,
    relax_lat: f64,
    relax_long: f64,
    trail: f64,
    pub rolling_resistance: f64,
    load_sensitivity: f64,
    nominal_load: f64,
    /// Contact patch deflections (m), longitudinal and lateral.
    defl: (f64, f64),
}

#[derive(Clone, Copy, Debug, Default)]
pub struct Contact {
    pub point: Vector3<f64>,
    pub force: Vector3<f64>,
    /// Self-aligning moment from pneumatic trail, about the ground normal.
    pub moment: Vector3<f64>,
    pub load: f64,
    pub fx: f64,
    pub fy: f64,
    pub slip_ratio: f64,
    pub slip_angle: f64,
    pub camber: f64,
}

/// Unit-peak Magic Formula with unit slope at the origin.
fn shape(x: f64) -> f64 {
    const C: f64 = 1.4;
    const E: f64 = -0.2;
    let b = 1.0 / C;
    let bx = b * x;
    (C * (bx - E * (bx - bx.atan())).atan()).sin()
}

impl Tyre {
    pub fn new(p: &Params, end: &str, nominal_load: f64) -> Self {
        let t = |k: &str| p.get(&format!("tyres.{end}.{k}"));
        Self {
            radius: t("nominal_radius"),
            crown: p.mm(&format!("model.tyre.{end}_crown_radius")),
            stiffness: p.get(&format!("model.tyre.{end}_vertical_stiffness")),
            damping: p.get("model.tyre.vertical_damping"),
            mu: t("peak_mu"),
            cornering: t("cornering_stiffness"),
            camber: t("camber_stiffness"),
            longitudinal: p.get("model.tyre.longitudinal_stiffness"),
            relax_lat: t("relaxation_length"),
            relax_long: 0.5 * t("relaxation_length"),
            trail: p.mm("model.tyre.pneumatic_trail"),
            rolling_resistance: p.get("model.tyre.rolling_resistance"),
            load_sensitivity: p.get("model.tyre.load_sensitivity"),
            nominal_load,
            defl: (0.0, 0.0),
        }
    }

    /// Where the tyre meets the ground: (material point, penetration depth, ground normal).
    pub fn contact_geometry(&self, centre: Vector3<f64>, axis: Vector3<f64>, ground: &Terrain) -> (Vector3<f64>, f64, Vector3<f64>) {
        let n = ground.normal(centre.x, centre.y);
        let down = -(n - axis * n.dot(&axis)).normalize();
        let crown_centre = centre + down * (self.radius - self.crown);
        let low = crown_centre - n * self.crown;
        let surface = Vector3::new(low.x, low.y, ground.height(low.x, low.y));
        let depth = (surface - low).dot(&n);
        (low + n * depth.max(0.0), depth, n)
    }

    /// `velocity` is that of the wheel material at the contact point (spin included),
    /// `centre_velocity` that of the axle.
    pub fn update(&mut self, point: Vector3<f64>, depth: f64, normal: Vector3<f64>, axis: Vector3<f64>, velocity: Vector3<f64>, centre_velocity: Vector3<f64>, dt: f64) -> Contact {
        if depth <= 0.0 {
            self.defl = (0.0, 0.0);
            return Contact { point, ..Default::default() };
        }
        let load = (self.stiffness * depth - self.damping * velocity.dot(&normal)).max(0.0);
        let forward = axis.cross(&normal).normalize();
        let left = normal.cross(&forward);
        let rolling = centre_velocity.dot(&forward).abs();
        let (slide_x, slide_y) = (velocity.dot(&forward), velocity.dot(&left));

        // Contact patch as a relaxing spring: du/dt = -slide - |v| u / sigma (implicit in u).
        self.defl.0 = (self.defl.0 - slide_x * dt) / (1.0 + rolling * dt / self.relax_long);
        self.defl.1 = (self.defl.1 - slide_y * dt) / (1.0 + rolling * dt / self.relax_lat);
        // Damp the spring at walking pace, where rolling cannot.
        let damp = 0.02 * (1.0 - rolling / 2.0).max(0.0);
        let kappa = (self.defl.0 / self.relax_long - damp * slide_x).clamp(-3.0, 3.0);
        let tan_alpha = (self.defl.1 / self.relax_lat - damp * slide_y).clamp(-3.0, 3.0);

        let gamma = axis.dot(&normal).clamp(-1.0, 1.0).asin();
        let mu = self.mu * (1.0 - self.load_sensitivity * (load - self.nominal_load) / self.nominal_load).clamp(0.6, 1.2);

        // Combined slip in units of the friction limit; camber leaning right pushes right (-left).
        let sx = self.longitudinal * kappa / mu;
        let sy = (self.cornering * tan_alpha - self.camber * gamma) / mu;
        let s = sx.hypot(sy);
        let (fx, fy) = if s > 1e-9 {
            let f = shape(s) * mu * load;
            (f * sx / s, f * sy / s)
        } else {
            (0.0, 0.0)
        };
        let trail = self.trail * (1.0 - s / 3.0).max(0.0);
        let slip_fy = self.cornering * tan_alpha * load;
        let limited = slip_fy.clamp(-mu * load, mu * load);
        Contact {
            point,
            force: normal * load + forward * fx + left * fy,
            moment: normal * (-trail * limited),
            load,
            fx,
            fy,
            slip_ratio: kappa,
            slip_angle: tan_alpha.atan(),
            camber: gamma,
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn force_shape_peaks_at_one_and_starts_with_unit_slope() {
        assert!((shape(1e-4) / 1e-4 - 1.0).abs() < 1e-3);
        let peak = (0..2000).map(|i| shape(i as f64 * 0.01)).fold(0.0, f64::max);
        assert!((peak - 1.0).abs() < 1e-3, "{peak}");
    }
}
