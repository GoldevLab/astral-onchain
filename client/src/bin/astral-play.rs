//! Play one beat on local Katana with the two prefunded dev accounts.
//!
//! `sozo --katana-account` resolves katana0 and katana1. Those keys stay on the
//! node. This binary does not embed them and it does not talk to Sepolia.

use std::env;
use std::path::PathBuf;
use std::process::Command;

use astral_present::play::{
    chain_body_from_model, commit_for, felt_hex, intent_index, intent_name, next_match_id,
    phase_name,
};
use astral_present::metres_from_cm;

fn main() {
    let mut args = env::args().skip(1);
    let p1 = args.next().unwrap_or_else(|| "right".to_string());
    let p2 = args.next().unwrap_or_else(|| "wait".to_string());
    let p1_index = intent_index(&p1).unwrap_or_else(|| usage());
    let p2_index = intent_index(&p2).unwrap_or_else(|| usage());
    if let Err(error) = play(p1_index, p2_index) {
        eprintln!("{error}");
        std::process::exit(1);
    }
}

fn usage() -> ! {
    eprintln!(
        "uso: astral-play <intención p1> <intención p2>\n\
         intenciones: wait left right jump attack shield special dodge"
    );
    std::process::exit(2);
}

fn project_root() -> PathBuf {
    PathBuf::from(env!("CARGO_MANIFEST_DIR")).join("..")
}

fn sozo(args: &[String]) -> Result<String, String> {
    let output = Command::new("sozo")
        .current_dir(project_root())
        .args(args)
        .output()
        .map_err(|error| format!("no encuentro sozo ({error}). Hace falta asdf en el PATH"))?;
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

fn execute(account: &str, call: &[String]) -> Result<String, String> {
    let mut args = vec!["execute".to_string()];
    args.extend(call.iter().cloned());
    args.push("--katana-account".to_string());
    args.push(account.to_string());
    args.push("--wait".to_string());
    sozo(&args)
}

fn model(name: &str, keys: &[&str]) -> Result<String, String> {
    let mut args = vec!["model".to_string(), "get".to_string(), name.to_string()];
    args.extend(keys.iter().map(|key| (*key).to_string()));
    sozo(&args)
}

fn play(p1_index: u8, p2_index: u8) -> Result<(), String> {
    let counter = model("astral-Counter", &["0"])?;
    let match_id = next_match_id(&counter).ok_or("el contador no tiene next_match")?;
    let id = match_id.to_string();
    execute("katana0", &["astral-actions".into(), "open_match".into()])?;
    execute("katana1", &["astral-actions".into(), "join".into(), id.clone()])?;
    execute("katana0", &["astral-actions".into(), "ready".into(), id.clone()])?;
    execute("katana1", &["astral-actions".into(), "ready".into(), id.clone()])?;

    let p1 = commit_for(p1_index);
    let p2 = commit_for(p2_index);
    execute(
        "katana0",
        &["astral-actions".into(), "commit".into(), id.clone(), felt_hex(&p1.hash)],
    )?;
    execute(
        "katana1",
        &["astral-actions".into(), "commit".into(), id.clone(), felt_hex(&p2.hash)],
    )?;
    execute(
        "katana0",
        &[
            "astral-actions".into(),
            "reveal".into(),
            id.clone(),
            p1.index.to_string(),
            felt_hex(&p1.salt),
        ],
    )?;
    execute(
        "katana1",
        &[
            "astral-actions".into(),
            "reveal".into(),
            id.clone(),
            p2.index.to_string(),
            felt_hex(&p2.salt),
        ],
    )?;

    let left = model("astral-Body", &[&id, "1"])?;
    let right = model("astral-Body", &[&id, "2"])?;
    let clash = model("astral-Clash", &[&id])?;
    let left_body = chain_body_from_model(&left).ok_or("no pude leer el cuerpo de p1")?;
    let right_body = chain_body_from_model(&right).ok_or("no pude leer el cuerpo de p2")?;
    let phase = phase_name(&clash).unwrap_or_else(|| "Play".to_string());
    println!(
        "partida {id}  {phase}\n\
         p1 {p1_name}  x={p1_m:.2} m  y={p1_y:.2} m  {p1_pct}%  stocks {p1_stocks}\n\
         p2 {p2_name}  x={p2_m:.2} m  y={p2_y:.2} m  {p2_pct}%  stocks {p2_stocks}",
        p1_name = intent_name(p1_index),
        p2_name = intent_name(p2_index),
        p1_m = metres_from_cm(left_body.x_cm),
        p1_y = metres_from_cm(left_body.y_cm),
        p1_pct = left_body.percent,
        p1_stocks = left_body.stocks,
        p2_m = metres_from_cm(right_body.x_cm),
        p2_y = metres_from_cm(right_body.y_cm),
        p2_pct = right_body.percent,
        p2_stocks = right_body.stocks,
    );
    Ok(())
}
