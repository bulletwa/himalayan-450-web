//! Rigid-body tree with a floating base. Equations of motion are Newton-Euler projected onto the
//! joint coordinates: M(q) u' = Q, with M and Q assembled from each body's Jacobians.
//!
//! u = [base velocity (world), base angular velocity (world), one rate per joint].

use nalgebra::{DMatrix, DVector, Matrix3, Matrix3xX, UnitQuaternion, UnitVector3, Vector3};

#[derive(Clone, Copy, Debug, PartialEq)]
pub enum Joint {
    Free,
    Revolute(Vector3<f64>),
    Prismatic(Vector3<f64>),
}

#[derive(Clone, Debug)]
pub struct Body {
    pub parent: usize,
    pub joint: Joint,
    /// Joint origin in the parent frame. Body frames are aligned with the parent at zero joint angle.
    pub offset: Vector3<f64>,
    pub mass: f64,
    /// Centre of mass in the body frame.
    pub com: Vector3<f64>,
    /// Inertia about the centre of mass, body frame.
    pub inertia: Matrix3<f64>,
}

#[derive(Clone, Debug)]
pub struct Pose {
    pub rot: UnitQuaternion<f64>,
    pub pos: Vector3<f64>,
    pub jv: Matrix3xX<f64>,
    pub jw: Matrix3xX<f64>,
    pub vel: Vector3<f64>,
    pub omega: Vector3<f64>,
    /// Accelerations of the body origin and frame when u' = 0.
    pub bias_a: Vector3<f64>,
    pub bias_alpha: Vector3<f64>,
}

impl Pose {
    pub fn point(&self, local: Vector3<f64>) -> Vector3<f64> {
        self.pos + self.rot * local
    }

    /// Velocity of the body material at world point `p`.
    pub fn velocity_at(&self, p: Vector3<f64>) -> Vector3<f64> {
        self.vel + self.omega.cross(&(p - self.pos))
    }

    /// Jacobian of the velocity of the body material at world point `p`.
    pub fn jacobian_at(&self, p: Vector3<f64>) -> Matrix3xX<f64> {
        &self.jv - (p - self.pos).cross_matrix() * &self.jw
    }
}

#[derive(Clone, Debug)]
pub struct Tree {
    pub bodies: Vec<Body>,
    pub base_pos: Vector3<f64>,
    pub base_rot: UnitQuaternion<f64>,
    /// Joint coordinate of body i (i >= 1) is q[i - 1].
    pub q: Vec<f64>,
    pub u: DVector<f64>,
}

impl Tree {
    pub fn new(bodies: Vec<Body>) -> Self {
        assert_eq!(bodies[0].joint, Joint::Free);
        assert!(bodies.iter().enumerate().skip(1).all(|(i, b)| b.parent < i && b.joint != Joint::Free));
        let joints = bodies.len() - 1;
        Self { bodies, base_pos: Vector3::zeros(), base_rot: UnitQuaternion::identity(), q: vec![0.0; joints], u: DVector::zeros(6 + joints) }
    }

    pub fn nv(&self) -> usize {
        self.u.len()
    }

    /// Index into `u` of the rate of the joint that moves `body`.
    pub fn dof(&self, body: usize) -> usize {
        5 + body
    }

    pub fn poses(&self) -> Vec<Pose> {
        let nv = self.nv();
        let mut poses: Vec<Pose> = Vec::with_capacity(self.bodies.len());
        let mut base = Pose {
            rot: self.base_rot,
            pos: self.base_pos,
            jv: Matrix3xX::zeros(nv),
            jw: Matrix3xX::zeros(nv),
            vel: self.u.fixed_rows::<3>(0).into(),
            omega: self.u.fixed_rows::<3>(3).into(),
            bias_a: Vector3::zeros(),
            bias_alpha: Vector3::zeros(),
        };
        base.jv.fixed_view_mut::<3, 3>(0, 0).fill_with_identity();
        base.jw.fixed_view_mut::<3, 3>(0, 3).fill_with_identity();
        poses.push(base);

        for (i, body) in self.bodies.iter().enumerate().skip(1) {
            let p = &poses[body.parent];
            let (dof, q) = (self.dof(i), self.q[i - 1]);
            let rate = self.u[dof];
            let (rot, r, axis) = match body.joint {
                Joint::Revolute(a) => {
                    let turn = UnitQuaternion::from_axis_angle(&UnitVector3::new_normalize(a), q);
                    (p.rot * turn, p.rot * body.offset, p.rot * a)
                }
                Joint::Prismatic(a) => (p.rot, p.rot * (body.offset + a * q), p.rot * a),
                Joint::Free => unreachable!(),
            };
            let mut jv = &p.jv - r.cross_matrix() * &p.jw;
            let mut jw = p.jw.clone();
            let mut omega = p.omega;
            let mut vel = p.vel + p.omega.cross(&r);
            let mut bias_alpha = p.bias_alpha;
            let mut bias_a = p.bias_a + p.bias_alpha.cross(&r) + p.omega.cross(&p.omega.cross(&r));
            match body.joint {
                Joint::Revolute(_) => {
                    jw.column_mut(dof).copy_from(&axis);
                    omega += axis * rate;
                    bias_alpha += p.omega.cross(&(axis * rate));
                }
                _ => {
                    jv.column_mut(dof).copy_from(&axis);
                    vel += axis * rate;
                    bias_a += 2.0 * p.omega.cross(&(axis * rate));
                }
            }
            poses.push(Pose { rot, pos: p.pos + r, jv, jw, vel, omega, bias_a, bias_alpha });
        }
        poses
    }

    /// Mass matrix and the generalized force from gravity and velocity-dependent terms.
    pub fn assemble(&self, poses: &[Pose], gravity: Vector3<f64>) -> (DMatrix<f64>, DVector<f64>) {
        let nv = self.nv();
        let mut m = DMatrix::zeros(nv, nv);
        let mut f = DVector::zeros(nv);
        for (body, pose) in self.bodies.iter().zip(poses) {
            let c = pose.rot * body.com;
            let jc = &pose.jv - c.cross_matrix() * &pose.jw;
            let ac = pose.bias_a + pose.bias_alpha.cross(&c) + pose.omega.cross(&pose.omega.cross(&c));
            let rm = pose.rot.to_rotation_matrix();
            let inertia = rm.matrix() * body.inertia * rm.matrix().transpose();
            m += jc.transpose() * &jc * body.mass + pose.jw.transpose() * (inertia * &pose.jw);
            f += jc.transpose() * ((gravity - ac) * body.mass);
            f -= pose.jw.transpose() * (inertia * pose.bias_alpha + pose.omega.cross(&(inertia * pose.omega)));
        }
        (m, f)
    }

    /// Semi-implicit Euler: velocities first, then positions with the new velocities.
    pub fn integrate(&mut self, accel: &DVector<f64>, dt: f64) {
        self.u += accel * dt;
        self.base_pos += self.u.fixed_rows::<3>(0) * dt;
        let w: Vector3<f64> = self.u.fixed_rows::<3>(3).into();
        self.base_rot = UnitQuaternion::from_scaled_axis(w * dt) * self.base_rot;
        self.base_rot.renormalize();
        for i in 0..self.q.len() {
            self.q[i] += self.u[6 + i] * dt;
        }
    }

    /// Kinetic plus gravitational potential energy.
    pub fn energy(&self, gravity: Vector3<f64>) -> f64 {
        self.bodies.iter().zip(self.poses()).map(|(body, pose)| {
            let c = pose.point(body.com);
            let v = pose.velocity_at(c);
            let w = pose.rot.inverse() * pose.omega;
            0.5 * body.mass * v.norm_squared() + 0.5 * w.dot(&(body.inertia * w)) - body.mass * gravity.dot(&c)
        }).sum()
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn chain() -> Tree {
        let body = |parent, joint, offset: [f64; 3]| Body {
            parent,
            joint,
            offset: offset.into(),
            mass: 5.0,
            com: Vector3::new(0.1, 0.05, -0.2),
            inertia: Matrix3::from_diagonal(&Vector3::new(0.3, 0.4, 0.2)),
        };
        let mut t = Tree::new(vec![
            body(0, Joint::Free, [0.0; 3]),
            body(0, Joint::Revolute(Vector3::new(0.0, 1.0, 0.0)), [0.5, 0.0, 0.0]),
            body(1, Joint::Prismatic(Vector3::new(-0.45, 0.0, 0.89).normalize()), [0.3, 0.1, 0.0]),
            body(2, Joint::Revolute(Vector3::new(0.0, 0.0, 1.0)), [0.0, 0.2, -0.4]),
        ]);
        t.u.copy_from_slice(&[1.0, -2.0, 0.5, 2.0, 1.0, -3.0, 4.0, 0.7, -5.0]);
        t
    }

    fn drift(dt: f64) -> f64 {
        let g = Vector3::new(0.0, 0.0, -9.81);
        let mut t = chain();
        let start = t.energy(g);
        for _ in 0..(1.0 / dt) as usize {
            let poses = t.poses();
            let (m, f) = t.assemble(&poses, g);
            let a = m.cholesky().expect("mass matrix is positive definite").solve(&f);
            t.integrate(&a, dt);
        }
        ((t.energy(g) - start) / start).abs()
    }

    #[test]
    fn energy_is_conserved_and_error_shrinks_with_the_step() {
        let (coarse, fine) = (drift(1e-4), drift(5e-5));
        assert!(coarse < 1e-2, "drift {coarse}");
        assert!(fine < coarse * 0.7, "no convergence: {coarse} -> {fine}");
    }
}
