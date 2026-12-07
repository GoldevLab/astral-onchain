use core::poseidon::poseidon_hash_span;
use super::models::{Intent, Kit};

/// Colosseum from `motor` `stage.rs`, stored in centimetres. +x east, +y up.
pub const FLOOR_MIN: i32 = -760;
pub const FLOOR_MAX: i32 = 760;
pub const BLAST_LEFT: i32 = -1480;
pub const BLAST_RIGHT: i32 = 1480;
pub const BLAST_BOTTOM: i32 = -860;
pub const BLAST_TOP: i32 = 1180;
pub const SPAWN_X: i32 = 300;
pub const JUMP_CM: i32 = 220;
pub const GRAVITY_CM: i32 = 180;
pub const REVEAL_GAP: u64 = 45;

#[derive(Copy, Drop, PartialEq, Debug)]
pub struct Duelist {
    pub x: i32,
    pub y: i32,
    pub percent: u16,
    pub stocks: u8,
    pub face_right: bool,
    pub alive: bool,
    pub dodged_last: bool,
}

#[derive(Copy, Drop, PartialEq, Debug)]
pub struct Resolved {
    pub a: Duelist,
    pub b: Duelist,
    pub a_hit: bool,
    pub b_hit: bool,
    pub over: bool,
    pub winner: u8,
}

pub fn intent_index(intent: Intent) -> u8 {
    match intent {
        Intent::Wait => 0,
        Intent::Left => 1,
        Intent::Right => 2,
        Intent::Jump => 3,
        Intent::Attack => 4,
        Intent::Shield => 5,
        Intent::Special => 6,
        Intent::Dodge => 7,
    }
}

pub fn intent_hash(index: u8, salt: felt252) -> felt252 {
    poseidon_hash_span([index.into(), salt].span())
}

/// A salt below 2^128 can be searched. The high limb has to be nonzero.
pub fn assert_strong_salt(salt: felt252) {
    assert(salt != 0, 'zero salt');
    let wide: u256 = salt.into();
    assert(wide.high != 0, 'weak salt');
}

/// Play clock. Time spent paused does not advance commit or reveal deadlines.
pub fn live_now(now: u64, paused: bool, paused_at: u64, time_offset: u64) -> u64 {
    let frozen = if paused && now >= paused_at {
        now - paused_at
    } else {
        0
    };
    let shifted = if now >= time_offset {
        now - time_offset
    } else {
        0
    };
    if shifted >= frozen {
        shifted - frozen
    } else {
        0
    }
}

/// A dodge cannot be repeated on the next beat. The rejected dodge is a wait.
pub fn legal_intent(dodged_last: bool, intent: Intent) -> Intent {
    if dodged_last && intent == Intent::Dodge {
        Intent::Wait
    } else {
        intent
    }
}

pub fn spawn_body(slot: u8, stocks: u8) -> Duelist {
    let right = slot == 2;
    Duelist {
        x: if right {
            SPAWN_X
        } else {
            -SPAWN_X
        },
        y: 0,
        percent: 0,
        stocks,
        face_right: !right,
        alive: true,
        dodged_last: false,
    }
}

fn on_floor(x: i32) -> bool {
    x >= FLOOR_MIN && x <= FLOOR_MAX
}

fn abs_cm(v: i32) -> u32 {
    assert(v > -20000, 'x range');
    if v < 0 {
        (-v).try_into().unwrap()
    } else {
        v.try_into().unwrap()
    }
}

fn kit_stats(kit: Kit) -> (u16, u32, u32, u16, u16, u32) {
    match kit {
        Kit::Blade => (100, 140, 190, 8, 14, 180),
        Kit::Fox => (80, 180, 150, 6, 11, 160),
        Kit::Sentinel => (130, 100, 170, 11, 16, 220),
        Kit::Striker => (90, 150, 260, 7, 12, 170),
    }
}

fn step_body(mut d: Duelist, intent: Intent, walk: u32) -> Duelist {
    if !d.alive {
        return d;
    }
    let ground = d.y == 0 && on_floor(d.x);
    let step_u = if ground {
        walk
    } else {
        walk / 2
    };
    let step: i32 = step_u.try_into().unwrap();
    match intent {
        Intent::Left => { d.x -= step; },
        Intent::Right => { d.x += step; },
        _ => {},
    }
    if intent == Intent::Jump && d.y == 0 && on_floor(d.x) {
        d.y = JUMP_CM;
        return d;
    }
    if d.y > 0 {
        d.y -= GRAVITY_CM;
        if d.y <= 0 {
            if on_floor(d.x) {
                d.y = 0;
            }
        }
    } else if d.y == 0 && !on_floor(d.x) {
        d.y = -GRAVITY_CM;
    } else if d.y < 0 {
        d.y -= GRAVITY_CM;
    }
    d
}

fn in_range(a: Duelist, b: Duelist, range_cm: u32) -> bool {
    abs_cm(a.x - b.x) <= range_cm && abs_cm(a.y - b.y) <= range_cm
}

fn connects(
    attacker: Duelist, defender: Duelist, attack: Intent, defend: Intent, range_cm: u32,
) -> bool {
    if !attacker.alive || !defender.alive {
        return false;
    }
    if defend == Intent::Dodge {
        return false;
    }
    let offensive = attack == Intent::Attack || attack == Intent::Special;
    offensive && in_range(attacker, defender, range_cm)
}

fn knockback_cm(percent: u16, damage: u16, weight: u16, base_cm: u32) -> u32 {
    let pct: u32 = percent.into();
    let dmg: u32 = damage.into();
    let den: u32 = weight.into() + 100;
    let sum = pct / 10 + (pct * dmg) / 22;
    sum * 200 * 24 / den + base_cm
}

fn apply_hit(attacker: Duelist, mut defender: Duelist, damage: u16, weight: u16, base_cm: u32, shielded: bool) -> Duelist {
    let mut damage = damage;
    if shielded {
        damage = damage / 4;
    }
    let mut kb = knockback_cm(percent_after(defender.percent, damage), damage, weight, base_cm);
    if shielded {
        kb = kb / 4;
    }
    let grown: u32 = defender.percent.into() + damage.into();
    defender.percent = if grown > 999 {
        999
    } else {
        grown.try_into().unwrap()
    };
    let kb_i: i32 = kb.try_into().unwrap();
    let sign: i32 = if attacker.x <= defender.x {
        1
    } else {
        -1
    };
    defender.x += sign * kb_i;
    defender.y += (kb_i / 3);
    defender
}

fn percent_after(percent: u16, damage: u16) -> u16 {
    let grown: u32 = percent.into() + damage.into();
    if grown > 999 {
        999
    } else {
        grown.try_into().unwrap()
    }
}

fn offstage(d: Duelist) -> bool {
    d.x < BLAST_LEFT || d.x > BLAST_RIGHT || d.y < BLAST_BOTTOM || d.y > BLAST_TOP
}

pub fn lose_stock(mut d: Duelist, spawn_x: i32) -> (Duelist, bool) {
    assert(d.stocks > 0, 'no stock');
    d.stocks -= 1;
    d.dodged_last = false;
    d.percent = 0;
    if d.stocks == 0 {
        d.alive = false;
        return (d, true);
    }
    d.x = spawn_x;
    d.y = 0;
    d.alive = true;
    d.face_right = spawn_x < 0;
    (d, false)
}

pub fn resolve(a0: Duelist, b0: Duelist, intent_a: Intent, intent_b: Intent, kit_a: Kit, kit_b: Kit) -> Resolved {
    let ia = legal_intent(a0.dodged_last, intent_a);
    let ib = legal_intent(b0.dodged_last, intent_b);
    let (wa, walk_a, range_a, jab_a, spec_a, base_a) = kit_stats(kit_a);
    let (wb, walk_b, range_b, jab_b, spec_b, base_b) = kit_stats(kit_b);
    let mut a = step_body(a0, ia, walk_a);
    let mut b = step_body(b0, ib, walk_b);
    if a.alive && b.alive {
        if a.x <= b.x {
            a.face_right = true;
            b.face_right = false;
        } else {
            a.face_right = false;
            b.face_right = true;
        }
    }

    let a_would = a.alive
        && b.alive
        && (ia == Intent::Attack || ia == Intent::Special)
        && in_range(a, b, range_a);
    let b_would = a.alive
        && b.alive
        && (ib == Intent::Attack || ib == Intent::Special)
        && in_range(b, a, range_b);
    let clash = a_would && b_would;
    let a_connects = !clash && connects(a, b, ia, ib, range_a);
    let b_connects = !clash && connects(b, a, ib, ia, range_b);

    let dmg_a = if ia == Intent::Special {
        spec_a
    } else {
        jab_a
    };
    let dmg_b = if ib == Intent::Special {
        spec_b
    } else {
        jab_b
    };
    if a_connects {
        b = apply_hit(a, b, dmg_a, wb, base_a, ib == Intent::Shield);
    }
    if b_connects {
        a = apply_hit(b, a, dmg_b, wa, base_b, ia == Intent::Shield);
    }

    a.dodged_last = ia == Intent::Dodge;
    b.dodged_last = ib == Intent::Dodge;
    let mut a_out = false;
    let mut b_out = false;
    if a.alive && offstage(a) {
        let (next, gone) = lose_stock(a, -SPAWN_X);
        a = next;
        a_out = gone;
    }
    if b.alive && offstage(b) {
        let (next, gone) = lose_stock(b, SPAWN_X);
        b = next;
        b_out = gone;
    }
    let over = a_out || b_out;
    let winner = if a_out && b_out {
        0
    } else if a_out {
        2
    } else if b_out {
        1
    } else {
        0
    };
    Resolved { a, b, a_hit: a_connects, b_hit: b_connects, over, winner }
}
