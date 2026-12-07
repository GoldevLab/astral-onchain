//! Read a `sozo model get` table and turn it into the pose the motor draws.

use std::collections::BTreeMap;

use starknet_crypto::Felt;

use crate::{commit_hash_felt, random_salt, ChainBody};

/// `Wait = 0` … `Dodge = 7`, the same order as the Cairo enum.
pub fn intent_index(name: &str) -> Option<u8> {
    Some(match name.to_ascii_lowercase().as_str() {
        "wait" | "0" => 0,
        "left" | "1" => 1,
        "right" | "2" => 2,
        "jump" | "3" => 3,
        "attack" | "4" => 4,
        "shield" | "5" => 5,
        "special" | "6" => 6,
        "dodge" | "7" => 7,
        _ => return None,
    })
}

pub fn intent_name(index: u8) -> &'static str {
    match index {
        1 => "left",
        2 => "right",
        3 => "jump",
        4 => "attack",
        5 => "shield",
        6 => "special",
        7 => "dodge",
        _ => "wait",
    }
}

/// Poseidon commitment the contract stores, plus the salt that opens it.
pub struct Commit {
    pub index: u8,
    pub salt: Felt,
    pub hash: Felt,
}

pub fn commit_for(index: u8) -> Commit {
    let salt = random_salt();
    let hash = commit_hash_felt(index, salt);
    Commit { index, salt, hash }
}

pub fn felt_hex(felt: &Felt) -> String {
    let bytes = felt.to_bytes_be();
    let hex: String = bytes.iter().map(|byte| format!("{byte:02x}")).collect();
    let trimmed = hex.trim_start_matches('0');
    if trimmed.is_empty() {
        "0x0".to_string()
    } else {
        format!("0x{trimmed}")
    }
}

pub fn field_map(text: &str) -> BTreeMap<String, String> {
    let mut fields = BTreeMap::new();
    for line in text.lines() {
        let Some((key, value)) = line.split_once(':') else {
            continue;
        };
        let key = key.trim().trim_matches(|c: char| c == '{' || c == '}');
        let value = value.trim().trim_end_matches(',');
        if key.is_empty() || value.is_empty() {
            continue;
        }
        fields.insert(key.to_string(), value.to_string());
    }
    fields
}

pub fn next_match_id(text: &str) -> Option<u32> {
    field_map(text).get("next_match")?.parse().ok()
}

fn flag(value: &str) -> bool {
    value == "1" || value.eq_ignore_ascii_case("true")
}

pub fn chain_body_from_model(text: &str) -> Option<ChainBody> {
    let fields = field_map(text);
    Some(ChainBody {
        x_cm: fields.get("x")?.parse().ok()?,
        y_cm: fields.get("y")?.parse().ok()?,
        percent: fields.get("percent")?.parse().ok()?,
        stocks: fields.get("stocks")?.parse().ok()?,
        face_right: flag(fields.get("face_right")?),
        alive: flag(fields.get("alive")?),
    })
}

pub fn phase_name(text: &str) -> Option<String> {
    let raw = field_map(text).get("phase")?.clone();
    Some(raw.trim_start_matches("Phase::").to_string())
}

#[cfg(test)]
mod tests {
    use super::*;

    const BODY: &str = r#"{
    match_id        : 1,
    slot            : 1,
    spawned         : 1,
    x               : -300,
    y               : 0,
    percent         : 0,
    stocks          : 3,
    face_right      : 1,
    alive           : 1,
    dodged_last     : 0
}"#;

    #[test]
    fn reads_a_sozo_body() {
        let body = chain_body_from_model(BODY).unwrap();
        assert_eq!(body.x_cm, -300);
        assert_eq!(body.y_cm, 0);
        assert_eq!(body.stocks, 3);
        assert!(body.face_right && body.alive);
    }

    #[test]
    fn names_follow_the_cairo_enum() {
        assert_eq!(intent_index("Right"), Some(2));
        assert_eq!(intent_index("dodge"), Some(7));
        assert_eq!(intent_name(4), "attack");
        assert!(intent_index("grab").is_none());
    }

    #[test]
    fn a_commit_opens_with_its_own_salt() {
        let commit = commit_for(2);
        assert_eq!(commit.hash, commit_hash_felt(2, commit.salt));
        assert!(crate::salt_is_strong(commit.salt));
        assert!(felt_hex(&commit.hash).starts_with("0x"));
    }
}
