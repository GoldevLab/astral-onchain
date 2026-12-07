//! Chain state, drawn by the Motor engine.
//!
//! Sepolia closes a block about every 1.5s, and a beat is a commit plus a reveal,
//! so the authoritative exchange lands about every 3s. `arena` keeps drawing at 60 Hz.
//! Call [`apply_authority`] before `ArenaWorld::step_frame`. It sets `chain_authority`,
//! so the motor draws that pose and does not run physics or the CPU over it.

pub mod play;

use arena::fighter::Fighter;
use arena::specials::Kit;
use arena::ui_screens::{MatchMode, Screen};
use arena::ArenaWorld;
use glam::Vec3;
use starknet_crypto::{poseidon_hash_many, Felt};

/// Centimetres on chain become metres in the motor. +x is east, +y is up.
pub fn metres_from_cm(cm: i32) -> f32 {
    cm as f32 / 100.0
}

/// `Blade = 0`, `Fox = 1`, `Sentinel = 2`, `Striker = 3`, same order as the Cairo enum.
pub fn motor_kit(index: u8) -> Kit {
    match index {
        1 => Kit::Fox,
        2 => Kit::Sentinel,
        3 => Kit::Striker,
        _ => Kit::Blade,
    }
}

fn felt_u64(value: u64) -> Felt {
    Felt::from_hex(&format!("0x{value:x}")).expect("u64 fits in a felt")
}

/// Poseidon of `(intent index, salt)`, the same hash `rules::intent_hash` stores.
pub fn commit_hash(intent_index: u8, salt: u64) -> Felt {
    commit_hash_felt(intent_index, felt_u64(salt))
}

/// Same hash with a full felt salt. The contract rejects a salt below 2^128.
pub fn commit_hash_felt(intent_index: u8, salt: Felt) -> Felt {
    poseidon_hash_many(&[felt_u64(intent_index as u64), salt])
}

/// True when the high 128 bits are nonzero, which is what the contract requires.
pub fn salt_is_strong(salt: Felt) -> bool {
    salt.to_bytes_be()[..16].iter().any(|byte| *byte != 0)
}

/// Salt of at least 2^128 and below the Stark field prime.
pub fn random_salt() -> Felt {
    let mut bytes = [0u8; 32];
    getrandom::getrandom(&mut bytes).expect("os rng");
    bytes[0] = 0;
    bytes[1] = 0;
    bytes[14] |= 1;
    Felt::from_bytes_be(&bytes)
}

#[derive(Clone, Copy, Debug)]
pub struct ChainBody {
    pub x_cm: i32,
    pub y_cm: i32,
    pub percent: u16,
    pub stocks: u8,
    pub face_right: bool,
    pub alive: bool,
}

/// Overwrites both fighters with the chain bodies and freezes the simulation on that pose.
/// `match_stocks` is the match length from Config, not the stocks either fighter has left.
pub fn apply_authority(world: &mut ArenaWorld, p1: ChainBody, p2: ChainBody, match_stocks: u8) {
    world.chain_authority = true;
    world.mode = MatchMode::Training;
    world.screen = Screen::Fight;
    world.stock_count = match_stocks.max(1);
    pin(&mut world.fighters[0], p1);
    pin(&mut world.fighters[1], p2);
}

fn pin(fighter: &mut Fighter, body: ChainBody) {
    fighter.body.position = Vec3::new(metres_from_cm(body.x_cm), metres_from_cm(body.y_cm), 0.0);
    fighter.body.velocity = Vec3::ZERO;
    fighter.body.face_right = body.face_right;
    fighter.body.grounded = body.y_cm == 0;
    fighter.percent = body.percent as f32;
    fighter.stocks = if body.alive { body.stocks } else { 0 };
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn centimetres_match_the_colosseum_spawn() {
        assert_eq!(metres_from_cm(-300), -3.0);
        assert_eq!(metres_from_cm(1480), 14.8);
    }

    #[test]
    fn kits_follow_the_cairo_enum() {
        assert_eq!(motor_kit(0), Kit::Blade);
        assert_eq!(motor_kit(1), Kit::Fox);
        assert_eq!(motor_kit(2), Kit::Sentinel);
        assert_eq!(motor_kit(3), Kit::Striker);
    }

    #[test]
    fn salt_changes_the_commitment() {
        let right = commit_hash(2, 9);
        let cairo = Felt::from_hex(
            "0x1d590bda2ad8cc22327bc316ae863da14d8d91ded22a80349a28d77dede9dca",
        )
        .unwrap();
        assert_eq!(right, cairo);
        assert_ne!(right, Felt::ZERO);
        assert_ne!(right, commit_hash(2, 10));
        assert_ne!(right, commit_hash(1, 9));
    }

    #[test]
    fn random_salt_clears_the_contract_bar() {
        let salt = random_salt();
        assert!(salt_is_strong(salt));
        assert!(!salt_is_strong(felt_u64(u64::MAX)));
        let hashed = commit_hash_felt(2, salt);
        assert_ne!(hashed, Felt::ZERO);
    }
}
