//! Virtual dyno: full-throttle curve against the published figures.

use himalayan_sim::engine::{dyno, Design, TARGET};
use himalayan_sim::Params;

fn main() {
    let p = Params::project();
    let d = Design::new(&p);
    println!("  rpm   Nm    kW   published   VE   peak bar  BSFC g/kWh");
    for rpm in (1500..=9000).step_by(500) {
        let r = dyno(&d, rpm as f64, 1.0);
        let want = TARGET.iter().find(|t| t.0 == r.rpm).map(|t| format!("{:.1}", t.1)).unwrap_or_default();
        println!("{:5} {:5.1} {:5.1}   {:>6}    {:.2}   {:5.1}    {:5.0}", rpm, r.torque, r.power_kw, want, r.volumetric_efficiency, r.peak_bar, r.bsfc);
    }
}
