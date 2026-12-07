use astral::models::{Intent, Kit};
use astral::rules::{self, Duelist, BLAST_RIGHT, SPAWN_X};

fn at(x: i32, stocks: u8, percent: u16) -> Duelist {
    Duelist { x, y: 0, percent, stocks, face_right: true, alive: true, dodged_last: false }
}

#[test]
fn test_spawn_sides_differ() {
    let a = rules::spawn_body(1, 3);
    let b = rules::spawn_body(2, 3);
    assert(a.x == -SPAWN_X && b.x == SPAWN_X, 'spawns mixed');
    assert(a.face_right && !b.face_right, 'facing');
}

#[test]
fn test_walk_and_jump() {
    let a = rules::spawn_body(1, 3);
    let b = rules::spawn_body(2, 3);
    let step = rules::resolve(a, b, Intent::Right, Intent::Jump, Kit::Blade, Kit::Blade);
    assert(step.a.x == a.x + 140, 'walk');
    assert(step.b.y == 220, 'jump');
    assert(step.a.y == 0, 'walker grounded');
}

#[test]
fn test_attack_in_range_and_dodge() {
    let a = at(0, 3, 0);
    let b = at(100, 3, 0);
    let hit = rules::resolve(a, b, Intent::Attack, Intent::Wait, Kit::Blade, Kit::Blade);
    assert(hit.b.percent == 8, 'jab damage');
    assert(hit.a_hit, 'should connect');
    let dodge = rules::resolve(a, b, Intent::Attack, Intent::Dodge, Kit::Blade, Kit::Blade);
    assert(dodge.b.percent == 0, 'dodge');
    assert(!dodge.a_hit, 'dodge connects');
}

#[test]
fn test_out_of_range_misses() {
    let a = at(0, 3, 0);
    let b = at(191, 3, 0);
    let miss = rules::resolve(a, b, Intent::Attack, Intent::Wait, Kit::Blade, Kit::Blade);
    assert(miss.b.percent == 0 && !miss.b_hit, 'range');
}

#[test]
fn test_shield_quarters_damage() {
    let a = at(0, 3, 0);
    let b = at(100, 3, 0);
    let blocked = rules::resolve(a, b, Intent::Attack, Intent::Shield, Kit::Blade, Kit::Blade);
    assert(blocked.b.percent == 2, 'chip');
}

#[test]
fn test_ko_removes_last_stock() {
    let a = at(1300, 1, 0);
    let b = at(1400, 1, 400);
    let done = rules::resolve(a, b, Intent::Attack, Intent::Wait, Kit::Blade, Kit::Blade);
    assert(done.over && done.winner == 1, 'winner');
    assert(!done.b.alive && done.b.stocks == 0, 'eliminated');
    assert(done.b.x > BLAST_RIGHT || done.b.stocks == 0, 'blast');
}

#[test]
fn test_commit_hash_changes_with_salt() {
    let h1 = rules::intent_hash(2, 9);
    let h2 = rules::intent_hash(2, 10);
    assert(h1 != 0 && h1 != h2, 'hash');
    assert(
        h1 == 0x1d590bda2ad8cc22327bc316ae863da14d8d91ded22a80349a28d77dede9dca, 'client hash',
    );
}

#[test]
fn test_dodge_cannot_repeat() {
    let a = at(0, 3, 0);
    let b = at(100, 3, 0);
    let first = rules::resolve(a, b, Intent::Dodge, Intent::Attack, Kit::Blade, Kit::Blade);
    assert(first.a.percent == 0 && first.a.dodged_last, 'first dodge');
    let second = rules::resolve(first.a, b, Intent::Dodge, Intent::Attack, Kit::Blade, Kit::Blade);
    assert(second.a.percent == 8 && !second.a.dodged_last, 'second dodge');
}

#[test]
#[should_panic(expected: ('weak salt',))]
fn test_short_salt_is_rejected() {
    rules::assert_strong_salt(9);
}

#[test]
#[should_panic(expected: ('weak salt',))]
fn test_word_salt_is_rejected() {
    rules::assert_strong_salt(0x10000000000000000);
}

#[test]
fn test_pause_freezes_the_clock() {
    assert(rules::live_now(40, true, 10, 0) == 10, 'frozen');
    assert(rules::live_now(50, false, 10, 30) == 20, 'debt');
}

#[test]
fn test_respawn_faces_center() {
    let a = at(1300, 2, 0);
    let b = at(1400, 2, 400);
    let done = rules::resolve(a, b, Intent::Attack, Intent::Wait, Kit::Blade, Kit::Blade);
    assert(!done.over && done.b.stocks == 1, 'stock left');
    assert(done.b.x == rules::SPAWN_X && done.b.y == 0 && done.b.percent == 0, 'respawn');
    assert(!done.b.face_right && done.b.alive, 'facing');
}

#[test]
#[should_panic(expected: ('x range',))]
fn test_abs_rejects_far_coordinate() {
    let a = at(-20000, 3, 0);
    let b = at(0, 3, 0);
    rules::resolve(a, b, Intent::Attack, Intent::Wait, Kit::Blade, Kit::Blade);
}
