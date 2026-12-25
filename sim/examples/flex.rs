//! How far the compliance joints bend in a hard corner and over the rough track.

use himalayan_sim::bike::{HEAD_FLEX, SWING_FLEX};
use himalayan_sim::{Bike, Inputs, Params, Terrain};

fn main() {
    let params = Params::project();
    for (name, terrain, lane, speed, lean) in [("cornering", Terrain::Flat, 0.0, 22.0, 0.7), ("rough track", Terrain::Proving, 10.0, 14.0, 0.0)] {
        let mut bike = Bike::new(&params, terrain, 3);
        bike.tree.base_pos.y = lane;
        bike.set_speed(speed);
        let mut peak = [0.0_f64; 2];
        for i in 0..16_000 {
            let throttle = if i > 200 { 0.3 } else { 0.0 };
            bike.step(&Inputs { throttle, lean: if i > 1000 { lean } else { 0.0 }, ..Default::default() }, 5e-4);
            for (p, body) in peak.iter_mut().zip([HEAD_FLEX, SWING_FLEX]) {
                *p = p.max(bike.tree.q[body - 1].abs().to_degrees());
            }
        }
        println!("{name}: head twist {:.3} deg, swingarm twist {:.3} deg, final lean {:.1} deg", peak[0], peak[1], bike.roll_heading_pitch().0.to_degrees());
    }
}
