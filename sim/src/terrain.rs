//! Height fields the bike can ride on.

use nalgebra::Vector3;

#[derive(Clone, Copy, Debug, PartialEq)]
pub enum Terrain {
    Flat,
    /// Constant gradient along x (rise over run).
    Slope(f64),
    /// Small overlapping waves, amplitude in metres.
    Rough(f64),
    /// The ground used by the Godot scene: flat road with bumps, a rough strip and a jump ramp.
    Proving,
}

impl Terrain {
    pub fn height(&self, x: f64, y: f64) -> f64 {
        let waves = |a: f64| a * ((7.1 * x).sin() * (5.3 * y + 1.0).sin() + 0.5 * (13.7 * x + 3.1 * y).sin());
        match *self {
            Terrain::Flat => 0.0,
            Terrain::Slope(g) => g * x,
            Terrain::Rough(a) => waves(a),
            Terrain::Proving => {
                let mut h = 0.0;
                // Speed bumps in the lane y = 0.
                for at in [60.0, 68.0, 76.0] {
                    let d: f64 = x - at;
                    if d.abs() < 0.3 && y.abs() < 3.0 {
                        h += 0.06 * (d / 0.3 * std::f64::consts::FRAC_PI_2).cos().powi(2);
                    }
                }
                // Rough track to the left.
                if (6.0..14.0).contains(&y) && (20.0..140.0).contains(&x) {
                    h += waves(0.025);
                }
                // Ramp to the right: rises 0.8 m over 6 m, then drops.
                if (-12.0..-8.0).contains(&y) && (40.0..46.0).contains(&x) {
                    h += 0.8 * (x - 40.0) / 6.0;
                }
                h
            }
        }
    }

    pub fn normal(&self, x: f64, y: f64) -> Vector3<f64> {
        let e = 0.01;
        let dx = (self.height(x + e, y) - self.height(x - e, y)) / (2.0 * e);
        let dy = (self.height(x, y + e) - self.height(x, y - e)) / (2.0 * e);
        Vector3::new(-dx, -dy, 1.0).normalize()
    }
}
