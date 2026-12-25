//! Physics core of the Himalayan 450 digital twin. No Godot types in here.
//! World frame: x forward, y left, z up. Positive roll leans right, positive steer turns left.

pub mod bike;
pub mod engine;
pub mod params;
pub mod powertrain;
pub mod suspension;
pub mod terrain;
pub mod tree;
pub mod tyre;
pub mod rider;

pub use params::Params;

pub use bike::{Bike, Inputs, Telemetry};
pub use terrain::Terrain;
