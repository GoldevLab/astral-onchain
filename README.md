# Astral Clash on Starknet

1v1 del motor (`../motor`), con la autoridad en un World de Dojo. El cliente Rust solo presenta y firma. La pantalla sigue a 60 fps. En Sepolia un beat (commit + reveal) cae en unos 3 segundos, porque el bloque típico dura ~1,5 s.

El escenario es el Coliseo del motor, en centímetros. +x es el este y +y es arriba. Los cuatro kits son Blade, Fox, Sentinel y Striker.

## Contratos

```bash
sozo test
```

Katana local (la clave de abajo es la de seed 0, solo vale en local):

```bash
katana --dev --dev.no-fee --http.cors_origins "*"
sozo build && sozo migrate
```

## Sepolia

`dojo_sepolia.toml` apunta a `https://api.cartridge.gg/x/starknet/sepolia`. Sustituye `account_address` y `private_key` por una cuenta con STRK. No uses la clave de Katana.

```bash
sozo build && sozo migrate --profile sepolia
```

El cliente de esa red lee `manifest_sepolia.json`.

El cliente de presentación (`client/`) enlaza el motor en `../motor`, el repo [astral-clash-arena](https://github.com/GoldevLab/astral-clash-arena). Sin esa carpeta hermana, `cargo test` del cliente no compila. El servidor web (`server/`) no lo necesita.

La demo pública está en https://astral-onchain.fly.dev/

## Probarlo en la web

`server/` sirve un formulario. Cada envío abre una partida en el Katana local, compromete y revela. En Fly ese Katana vive dentro de la misma máquina y no se publica.

```bash
cd server && cargo run
```

## Partida local

Con Katana en marcha (`katana --dev --dev.no-fee`) y el world migrado:

```bash
cd client && cargo run --bin astral-play -- right wait
```

Abre una partida nueva con las cuentas `katana0` y `katana1` de ese nodo, compromete, revela y escribe la pose que manda el contrato. Las intenciones son `wait`, `left`, `right`, `jump`, `attack`, `shield`, `special` y `dodge`. Esas cuentas solo existen en Katana local.

## Presentación

`client/` depende de `arena` y clava la pose con `apply_authority` antes de `step_frame`. El hash de un commit es `commit_hash_felt(índice, salt)`. El salt sale de `random_salt` y pasa de 2^128. Quien no compromete o no revela pierde una stock, y hace falta abrir el propio commit para cobrar ese tiempo. Una pausa no cuenta para el plazo. Un esquive no se puede repetir en el beat siguiente.

Índices de intención: Wait 0, Left 1, Right 2, Jump 3, Attack 4, Shield 5, Special 6, Dodge 7.
