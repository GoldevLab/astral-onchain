//! Browser front for one on-chain beat. Katana stays on localhost; this port is the only public one.

mod chain;

use std::env;
use std::path::PathBuf;
use std::sync::Mutex;

use tiny_http::{Header, Method, Response, Server, StatusCode};

use chain::{intent_index, intent_name, play_beat, ChainBody};

fn main() {
    let port = env::var("PORT").unwrap_or_else(|_| "8080".into());
    let root = env::var("ASTRAL_ROOT")
        .map(PathBuf::from)
        .unwrap_or_else(|_| PathBuf::from("/opt/astral"));
    let server = Server::http(format!("0.0.0.0:{port}")).expect("bind");
    println!("astral-web listening on {port}");
    let gate = Mutex::new(());
    for mut request in server.incoming_requests() {
        let response = match (request.method(), request.url()) {
            (Method::Get, "/health") => Response::from_string("ok").with_status_code(StatusCode(200)),
            (Method::Get, "/") => page(None, None),
            (Method::Post, "/play") => {
                let mut body = String::new();
                let _ = request.as_reader().read_to_string(&mut body);
                match form_intents(&body) {
                    Ok((p1, p2)) => {
                        let _hold = gate.lock().expect("play lock");
                        match play_beat(&root, p1, p2) {
                            Ok(beat) => page(Some(&render_beat(p1, p2, &beat)), None),
                            Err(error) => page(None, Some(&trim_error(&error))),
                        }
                    }
                    Err(error) => page(None, Some(error)),
                }
            }
            _ => Response::from_string("no").with_status_code(StatusCode(404)),
        };
        let _ = request.respond(response);
    }
}

fn form_intents(body: &str) -> Result<(u8, u8), &'static str> {
    let mut p1 = None;
    let mut p2 = None;
    for pair in body.split('&') {
        let Some((key, value)) = pair.split_once('=') else {
            continue;
        };
        let value = value.replace('+', " ");
        match key {
            "p1" => p1 = intent_index(&value),
            "p2" => p2 = intent_index(&value),
            _ => {}
        }
    }
    match (p1, p2) {
        (Some(p1), Some(p2)) => Ok((p1, p2)),
        _ => Err("Elige una intención para cada luchador."),
    }
}

fn trim_error(error: &str) -> String {
    let mut text = error.trim().to_string();
    if text.len() > 700 {
        text.truncate(700);
        text.push('…');
    }
    text
}

struct ShownBeat {
    pub match_id: u32,
    pub phase: String,
    pub p1_name: String,
    pub p2_name: String,
    pub p1: ChainBody,
    pub p2: ChainBody,
}

fn render_beat(p1: u8, p2: u8, beat: &chain::Beat) -> ShownBeat {
    ShownBeat {
        match_id: beat.match_id,
        phase: beat.phase.clone(),
        p1_name: intent_name(p1).to_string(),
        p2_name: intent_name(p2).to_string(),
        p1: beat.p1,
        p2: beat.p2,
    }
}

fn page(result: Option<&ShownBeat>, error: Option<&str>) -> Response<std::io::Cursor<Vec<u8>>> {
    let html = html_page(result, error);
    Response::from_string(html).with_header(
        Header::from_bytes(&b"Content-Type"[..], &b"text/html; charset=utf-8"[..]).unwrap(),
    )
}

fn metres(cm: i32) -> String {
    format!("{:.2}", cm as f32 / 100.0)
}

fn escape(text: &str) -> String {
    text.replace('&', "&amp;")
        .replace('<', "&lt;")
        .replace('>', "&gt;")
}

fn options(selected: &str) -> String {
    ["wait", "left", "right", "jump", "attack", "shield", "special", "dodge"]
        .into_iter()
        .map(|name| {
            let mark = if name == selected { " selected" } else { "" };
            format!(r#"<option value="{name}"{mark}>{name}</option>"#)
        })
        .collect()
}

fn html_page(result: Option<&ShownBeat>, error: Option<&str>) -> String {
    let (p1_selected, p2_selected) = result
        .map(|beat| (beat.p1_name.as_str(), beat.p2_name.as_str()))
        .unwrap_or(("right", "wait"));
    let banner = if let Some(error) = error {
        format!(
            r#"<p class="banner" role="alert">{}</p>"#,
            escape(error)
        )
    } else if let Some(beat) = result {
        format!(
            r#"<section class="result" aria-live="polite">
              <h2>Partida {id} · {phase}</h2>
              <p>p1 {p1} · x {p1x} m · y {p1y} m · {p1pct}% · {p1stocks} stocks</p>
              <p>p2 {p2} · x {p2x} m · y {p2y} m · {p2pct}% · {p2stocks} stocks</p>
            </section>"#,
            id = beat.match_id,
            phase = escape(&beat.phase),
            p1 = escape(&beat.p1_name),
            p2 = escape(&beat.p2_name),
            p1x = metres(beat.p1.x_cm),
            p1y = metres(beat.p1.y_cm),
            p1pct = beat.p1.percent,
            p1stocks = beat.p1.stocks,
            p2x = metres(beat.p2.x_cm),
            p2y = metres(beat.p2.y_cm),
            p2pct = beat.p2.percent,
            p2stocks = beat.p2.stocks,
        )
    } else {
        String::new()
    };
    format!(
        r#"<!doctype html>
<html lang="es">
<head>
  <meta charset="utf-8">
  <meta name="viewport" content="width=device-width, initial-scale=1">
  <title>Astral Clash on-chain</title>
  <style>
    :root {{ color-scheme: dark; accent-color: #3ed9ff; }}
    body {{
      margin: 0;
      min-height: 100dvh;
      background: #05070f;
      color: #f4f7ff;
      font-family: system-ui, "Segoe UI", sans-serif;
      line-height: 1.4;
    }}
    main {{
      max-width: 36rem;
      margin-inline: auto;
      padding: 1.5rem 1.25rem 3rem;
    }}
    h1 {{ font-size: 1.8rem; letter-spacing: 0.04em; margin-block-end: 0.4rem; }}
    .lede {{ color: #8ea0c4; margin-block-start: 0; }}
    form {{ display: flex; flex-direction: column; gap: 1.25rem; }}
    fieldset {{
      border: 1px solid #24304a;
      border-radius: 0.75rem;
      margin: 0;
      padding: 0.9rem 1rem 1rem;
    }}
    legend {{ padding-inline: 0.3rem; }}
    label {{ display: block; margin-block-end: 0.35rem; }}
    select {{
      font: inherit;
      font-size: max(1rem, 1em);
      width: 100%;
      min-height: 48px;
      padding: 0.6rem 0.75rem;
      border-radius: 0.5rem;
      border: 1px solid #3a4d73;
      background: #0c1220;
      color: inherit;
    }}
    button {{
      font: inherit;
      font-size: max(1rem, 1em);
      min-height: 48px;
      border: 0;
      border-radius: 0.6rem;
      background: #3ed9ff;
      color: #041018;
      font-weight: 700;
    }}
    button:focus-visible, select:focus-visible {{
      outline: 3px solid #ffd048;
      outline-offset: 2px;
    }}
    .result, .banner {{
      margin-block-start: 1.25rem;
      padding: 0.9rem 1rem;
      border-radius: 0.75rem;
    }}
    .result {{ background: #102033; }}
    .banner {{ background: #3a1824; }}
    .result h2 {{ margin: 0 0 0.4rem; font-size: 1.1rem; }}
    .result p {{ margin: 0.2rem 0; }}
  </style>
</head>
<body>
  <main>
    <h1 id="title">Astral Clash</h1>
    <p class="lede">Un beat on-chain. El contrato mueve a los dos luchadores. Esta demo usa un Katana en el servidor, no tu wallet ni Sepolia. Tarda unos segundos.</p>
    <form action="/play" method="POST" aria-labelledby="title">
      <fieldset>
        <legend>Luchador 1</legend>
        <label for="p1">Intención</label>
        <select id="p1" name="p1" required>{p1_options}</select>
      </fieldset>
      <fieldset>
        <legend>Luchador 2</legend>
        <label for="p2">Intención</label>
        <select id="p2" name="p2" required>{p2_options}</select>
      </fieldset>
      <button type="submit">Jugar este beat</button>
    </form>
    {banner}
  </main>
  <script>
    const form = document.querySelector("form");
    form.addEventListener("submit", () => {{
      const button = form.querySelector("button");
      button.disabled = true;
      button.textContent = "Resolviendo el beat…";
    }});
  </script>
</body>
</html>"#,
        p1_options = options(p1_selected),
        p2_options = options(p2_selected),
        banner = banner,
    )
}
