//! Poseidon commits and `sozo model get` tables. Same hash as the Cairo rules.

use std::collections::BTreeMap;
use std::path::Path;
use std::process::Command;

use starknet_crypto::{poseidon_hash_many, Felt};

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct ChainBody {
    pub x_cm: i32,
    pub y_cm: i32,
    pub percent: u16,
    pub stocks: u8,
    pub face_right: bool,
    pub alive: bool,
}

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

fn felt_u64(value: u64) -> Felt {
    Felt::from_hex(&format!("0x{value:x}")).expect("u64 fits in a felt")
}

pub fn commit_hash_felt(intent_index: u8, salt: Felt) -> Felt {
    poseidon_hash_many(&[felt_u64(intent_index as u64), salt])
}

pub fn random_salt() -> Felt {
    let mut bytes = [0u8; 32];
    getrandom::getrandom(&mut bytes).expect("os rng");
    bytes[0] = 0;
    bytes[1] = 0;
    bytes[14] |= 1;
    Felt::from_bytes_be(&bytes)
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

pub fn sozo(root: &Path, args: &[String]) -> Result<String, String> {
    let output = Command::new("sozo")
        .current_dir(root)
        .args(args)
        .output()
        .map_err(|error| format!("no encuentro sozo ({error})"))?;
    let text = format!(
        "{}{}",
        String::from_utf8_lossy(&output.stdout),
        String::from_utf8_lossy(&output.stderr)
    );
    if output.status.success() {
        Ok(text)
    } else {
        Err(text)
    }
}

fn execute(root: &Path, account: &str, call: &[String]) -> Result<String, String> {
    let mut args = vec!["execute".to_string()];
    args.extend(call.iter().cloned());
    args.push("--katana-account".to_string());
    args.push(account.to_string());
    args.push("--wait".to_string());
    sozo(root, &args)
}

fn model(root: &Path, name: &str, keys: &[&str]) -> Result<String, String> {
    let mut args = vec!["model".to_string(), "get".to_string(), name.to_string()];
    args.extend(keys.iter().map(|key| (*key).to_string()));
    sozo(root, &args)
}

pub struct Beat {
    pub match_id: u32,
    pub phase: String,
    pub p1: ChainBody,
    pub p2: ChainBody,
}

/// Opens a fresh match on the Katana this process can reach and resolves one beat.
pub fn play_beat(root: &Path, p1_index: u8, p2_index: u8) -> Result<Beat, String> {
    let counter = model(root, "astral-Counter", &["0"])?;
    let match_id = next_match_id(&counter).ok_or("el contador no tiene next_match")?;
    let id = match_id.to_string();
    execute(root, "katana0", &["astral-actions".into(), "open_match".into()])?;
    execute(root, "katana1", &["astral-actions".into(), "join".into(), id.clone()])?;
    execute(root, "katana0", &["astral-actions".into(), "ready".into(), id.clone()])?;
    execute(root, "katana1", &["astral-actions".into(), "ready".into(), id.clone()])?;

    let p1_salt = random_salt();
    let p2_salt = random_salt();
    let p1_hash = commit_hash_felt(p1_index, p1_salt);
    let p2_hash = commit_hash_felt(p2_index, p2_salt);
    execute(
        root,
        "katana0",
        &["astral-actions".into(), "commit".into(), id.clone(), felt_hex(&p1_hash)],
    )?;
    execute(
        root,
        "katana1",
        &["astral-actions".into(), "commit".into(), id.clone(), felt_hex(&p2_hash)],
    )?;
    execute(
        root,
        "katana0",
        &[
            "astral-actions".into(),
            "reveal".into(),
            id.clone(),
            p1_index.to_string(),
            felt_hex(&p1_salt),
        ],
    )?;
    execute(
        root,
        "katana1",
        &[
            "astral-actions".into(),
            "reveal".into(),
            id.clone(),
            p2_index.to_string(),
            felt_hex(&p2_salt),
        ],
    )?;

    let left = model(root, "astral-Body", &[&id, "1"])?;
    let right = model(root, "astral-Body", &[&id, "2"])?;
    let clash = model(root, "astral-Clash", &[&id])?;
    Ok(Beat {
        match_id,
        phase: phase_name(&clash).unwrap_or_else(|| "Play".to_string()),
        p1: chain_body_from_model(&left).ok_or("no pude leer el cuerpo de p1")?,
        p2: chain_body_from_model(&right).ok_or("no pude leer el cuerpo de p2")?,
    })
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn salt_nine_matches_cairo() {
        let hash = commit_hash_felt(2, felt_u64(9));
        let cairo = Felt::from_hex(
            "0x1d590bda2ad8cc22327bc316ae863da14d8d91ded22a80349a28d77dede9dca",
        )
        .unwrap();
        assert_eq!(hash, cairo);
    }

    #[test]
    fn reads_spawn_centimetres() {
        let text = "{\n    x               : -300,\n    y               : 0,\n    percent         : 0,\n    stocks          : 3,\n    face_right      : 1,\n    alive           : 1,\n}";
        let body = chain_body_from_model(text).unwrap();
        assert_eq!(body.x_cm, -300);
        assert!(body.alive && body.face_right);
    }
}
