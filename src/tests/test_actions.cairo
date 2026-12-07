use dojo::model::{ModelStorage, ModelStorageTest};
use dojo::world::{WorldStorageTrait, world};
use dojo_cairo_test::{
    ContractDefTrait, NamespaceDef, TestResource, WorldStorageTestTrait, spawn_test_world,
};
use starknet::ContractAddress;
use starknet::get_caller_address;
use starknet::testing::{set_block_timestamp, set_caller_address, set_contract_address};
use astral::models::{
    Body, Clash, Config, Counter, Intent, Phase, m_Body, m_Clash, m_Commitment, m_Config,
    m_Counter, m_Seat,
};
use astral::rules;
use astral::systems::actions::{IActionsDispatcher, IActionsDispatcherTrait, actions};
use astral::systems::admin::{IAdminDispatcher, IAdminDispatcherTrait, admin};

fn namespace_def() -> NamespaceDef {
    NamespaceDef {
        namespace: "astral",
        resources: [
            TestResource::Model(m_Config::TEST_CLASS_HASH),
            TestResource::Model(m_Counter::TEST_CLASS_HASH),
            TestResource::Model(m_Clash::TEST_CLASS_HASH),
            TestResource::Model(m_Seat::TEST_CLASS_HASH),
            TestResource::Model(m_Body::TEST_CLASS_HASH),
            TestResource::Model(m_Commitment::TEST_CLASS_HASH),
            TestResource::Event(actions::e_Opened::TEST_CLASS_HASH),
            TestResource::Event(actions::e_Joined::TEST_CLASS_HASH),
            TestResource::Event(actions::e_Beat::TEST_CLASS_HASH),
            TestResource::Contract(actions::TEST_CLASS_HASH),
            TestResource::Contract(admin::TEST_CLASS_HASH),
        ]
            .span(),
    }
}

fn contract_defs() -> Span<dojo_cairo_test::ContractDef> {
    [
        ContractDefTrait::new(@"astral", @"actions")
            .with_writer_of([dojo::utils::bytearray_hash(@"astral")].span()),
        ContractDefTrait::new(@"astral", @"admin")
            .with_writer_of([dojo::utils::bytearray_hash(@"astral")].span()),
    ]
        .span()
}

fn boot() -> (dojo::world::WorldStorage, IActionsDispatcher, IAdminDispatcher) {
    let mut world = spawn_test_world(world::TEST_CLASS_HASH, [namespace_def()].span());
    world.sync_perms_and_inits(contract_defs());
    world.write_model_test(@Config {
        id: 0, set: true, paused: false, stocks: 3, paused_at: 0, time_offset: 0,
    });
    world.write_model_test(@Counter { id: 0, set: true, next_match: 1 });
    let (actions_address, _) = world.dns(@"actions").unwrap();
    let (admin_address, _) = world.dns(@"admin").unwrap();
    (
        world,
        IActionsDispatcher { contract_address: actions_address },
        IAdminDispatcher { contract_address: admin_address },
    )
}

fn as_player(addr: ContractAddress) {
    set_caller_address(addr);
    set_contract_address(addr);
}

fn p1() -> ContractAddress {
    0x111.try_into().unwrap()
}

fn p2() -> ContractAddress {
    0x222.try_into().unwrap()
}

/// Above 2^128, so the eight intents cannot be tabulated from the hash.
fn strong(n: felt252) -> felt252 {
    0x100000000000000000000000000000000 + n
}

fn ready_match(actions: IActionsDispatcher) -> u32 {
    as_player(p1());
    actions.open_match();
    as_player(p2());
    actions.join(1);
    as_player(p1());
    actions.ready(1);
    as_player(p2());
    actions.ready(1);
    1
}

#[test]
fn test_two_players_do_not_share_a_body() {
    let (world, actions, _) = boot();
    as_player(p1());
    actions.open_match();
    as_player(p2());
    actions.join(1);
    let a: Body = world.read_model((1_u32, 1_u8));
    let b: Body = world.read_model((1_u32, 2_u8));
    let clash: Clash = world.read_model(1_u32);
    assert(a.spawned && b.spawned, 'missing body');
    assert(a.x == -300 && b.x == 300, 'spawns mixed');
    assert(clash.p1 == p1() && clash.p2 == p2(), 'seats mixed');
}

#[test]
fn test_reveal_walks_only_the_caller() {
    let (world, actions, _) = boot();
    ready_match(actions);
    let salt1 = strong(9);
    let salt2 = strong(4);
    let right = rules::intent_hash(rules::intent_index(Intent::Right), salt1);
    let wait = rules::intent_hash(rules::intent_index(Intent::Wait), salt2);
    as_player(p1());
    actions.commit(1, right);
    as_player(p2());
    actions.commit(1, wait);
    as_player(p1());
    actions.reveal(1, Intent::Right, salt1);
    as_player(p2());
    actions.reveal(1, Intent::Wait, salt2);
    let a: Body = world.read_model((1_u32, 1_u8));
    let b: Body = world.read_model((1_u32, 2_u8));
    assert(a.x == -160, 'p1 did not walk');
    assert(b.x == 300, 'p2 moved');
}

#[test]
fn test_attack_kos_the_arranged_body() {
    let (mut world, actions, _) = boot();
    world.write_model_test(@Config {
        id: 0, set: true, paused: false, stocks: 1, paused_at: 0, time_offset: 0,
    });
    ready_match(actions);
    let mut left: Body = world.read_model((1_u32, 1_u8));
    let mut right: Body = world.read_model((1_u32, 2_u8));
    left.x = 1300;
    right.x = 1400;
    right.percent = 400;
    world.write_model_test(@left);
    world.write_model_test(@right);
    let salt1 = strong(3);
    let salt2 = strong(5);
    as_player(p1());
    actions.commit(1, rules::intent_hash(rules::intent_index(Intent::Attack), salt1));
    as_player(p2());
    actions.commit(1, rules::intent_hash(rules::intent_index(Intent::Wait), salt2));
    as_player(p1());
    actions.reveal(1, Intent::Attack, salt1);
    as_player(p2());
    actions.reveal(1, Intent::Wait, salt2);
    let clash: Clash = world.read_model(1_u32);
    let victim: Body = world.read_model((1_u32, 2_u8));
    assert(clash.phase == Phase::Over && clash.winner == 1, 'not over');
    assert(!victim.alive && victim.stocks == 0, 'stock left');
}

#[test]
#[should_panic(expected: ('not playing', 'ENTRYPOINT_FAILED'))]
fn test_reveal_without_a_match_panics() {
    let (_, actions, _) = boot();
    as_player(p1());
    actions.reveal(1, Intent::Wait, 1);
}

#[test]
#[should_panic(expected: ('self join', 'ENTRYPOINT_FAILED'))]
fn test_cannot_join_own_match() {
    let (_, actions, _) = boot();
    as_player(p1());
    actions.open_match();
    actions.join(1);
}

#[test]
#[should_panic(expected: ('bad reveal', 'ENTRYPOINT_FAILED'))]
fn test_wrong_salt_panics() {
    let (_, actions, _) = boot();
    ready_match(actions);
    let salt = strong(9);
    let hash = rules::intent_hash(rules::intent_index(Intent::Wait), salt);
    as_player(p1());
    actions.commit(1, hash);
    as_player(p2());
    actions.commit(1, hash);
    as_player(p1());
    actions.reveal(1, Intent::Wait, salt + 1);
}

#[test]
#[should_panic(expected: ('already in', 'ENTRYPOINT_FAILED'))]
fn test_double_commit_panics() {
    let (_, actions, _) = boot();
    ready_match(actions);
    as_player(p1());
    actions.commit(1, 7);
    actions.commit(1, 8);
}

#[test]
#[should_panic(expected: ('not admin', 'ENTRYPOINT_FAILED'))]
fn test_pause_rejects_a_player() {
    let (_, _, admin_system) = boot();
    as_player(p1());
    admin_system.pause(true);
}

#[test]
fn test_missing_commit_costs_a_stock() {
    let (world, actions, _) = boot();
    ready_match(actions);
    let salt = strong(11);
    as_player(p1());
    actions.commit(1, rules::intent_hash(rules::intent_index(Intent::Right), salt));
    set_block_timestamp(45);
    actions.force(1, Intent::Right, salt);
    let p1_body: Body = world.read_model((1_u32, 1_u8));
    let p2_body: Body = world.read_model((1_u32, 2_u8));
    let clash: Clash = world.read_model(1_u32);
    assert(p1_body.x == -300, 'free walk');
    assert(p2_body.stocks == 2 && p2_body.x == 300, 'no forfeit');
    assert(clash.beat == 1 && !clash.pending && !clash.locked, 'beat');
}

#[test]
#[should_panic(expected: ('too soon', 'ENTRYPOINT_FAILED'))]
fn test_late_commit_restarts_the_clock() {
    let (_, actions, _) = boot();
    ready_match(actions);
    let salt1 = strong(11);
    let salt2 = strong(12);
    set_block_timestamp(0);
    as_player(p1());
    actions.commit(1, rules::intent_hash(rules::intent_index(Intent::Right), salt1));
    set_block_timestamp(44);
    as_player(p2());
    actions.commit(1, rules::intent_hash(rules::intent_index(Intent::Wait), salt2));
    set_block_timestamp(45);
    as_player(p1());
    actions.force(1, Intent::Right, salt1);
}

#[test]
fn test_missing_reveal_costs_a_stock() {
    let (world, actions, _) = boot();
    ready_match(actions);
    let salt1 = strong(11);
    let salt2 = strong(12);
    set_block_timestamp(0);
    as_player(p1());
    actions.commit(1, rules::intent_hash(rules::intent_index(Intent::Right), salt1));
    as_player(p2());
    actions.commit(1, rules::intent_hash(rules::intent_index(Intent::Wait), salt2));
    set_block_timestamp(45);
    as_player(p1());
    actions.force(1, Intent::Right, salt1);
    let p1_body: Body = world.read_model((1_u32, 1_u8));
    let p2_body: Body = world.read_model((1_u32, 2_u8));
    let clash: Clash = world.read_model(1_u32);
    assert(p1_body.x == -300, 'free walk');
    assert(p2_body.stocks == 2 && p2_body.alive, 'no forfeit');
    assert(clash.phase == Phase::Play && clash.beat == 1, 'still playing');
}

#[test]
#[should_panic(expected: ('bad reveal', 'ENTRYPOINT_FAILED'))]
fn test_junk_commit_cannot_take_a_stock() {
    let (_, actions, _) = boot();
    ready_match(actions);
    as_player(p1());
    actions.commit(1, 1);
    set_block_timestamp(45);
    actions.force(1, Intent::Wait, strong(1));
}

#[test]
fn test_paused_time_does_not_open_the_window() {
    let (mut world, actions, _) = boot();
    ready_match(actions);
    world.write_model_test(@Config {
        id: 0, set: true, paused: false, stocks: 3, paused_at: 0, time_offset: 30,
    });
    let salt = strong(11);
    set_block_timestamp(30);
    as_player(p1());
    actions.commit(1, rules::intent_hash(rules::intent_index(Intent::Right), salt));
    set_block_timestamp(75);
    actions.force(1, Intent::Right, salt);
    let p2_body: Body = world.read_model((1_u32, 2_u8));
    assert(p2_body.stocks == 2 && p2_body.face_right == false, 'pause debt');
}

#[test]
#[should_panic(expected: ('too soon', 'ENTRYPOINT_FAILED'))]
fn test_pause_debt_blocks_an_early_force() {
    let (mut world, actions, _) = boot();
    ready_match(actions);
    world.write_model_test(@Config {
        id: 0, set: true, paused: false, stocks: 3, paused_at: 0, time_offset: 30,
    });
    let salt = strong(11);
    set_block_timestamp(30);
    as_player(p1());
    actions.commit(1, rules::intent_hash(rules::intent_index(Intent::Right), salt));
    set_block_timestamp(74);
    actions.force(1, Intent::Right, salt);
}

#[test]
fn test_unpause_records_the_paused_span() {
    let (world, _, admin_system) = boot();
    let owner = get_caller_address();
    as_player(owner);
    set_block_timestamp(5);
    admin_system.pause(true);
    set_block_timestamp(35);
    admin_system.pause(false);
    let config: Config = world.read_model(0_u8);
    assert(config.time_offset == 30 && !config.paused, 'pause debt');
}

#[test]
fn test_second_beat_starts_clean() {
    let (world, actions, _) = boot();
    ready_match(actions);
    let salt1 = strong(9);
    let salt2 = strong(4);
    as_player(p1());
    actions.commit(1, rules::intent_hash(rules::intent_index(Intent::Right), salt1));
    as_player(p2());
    actions.commit(1, rules::intent_hash(rules::intent_index(Intent::Wait), salt2));
    as_player(p1());
    actions.reveal(1, Intent::Right, salt1);
    as_player(p2());
    actions.reveal(1, Intent::Wait, salt2);
    let salt3 = strong(6);
    let salt4 = strong(7);
    as_player(p1());
    actions.commit(1, rules::intent_hash(rules::intent_index(Intent::Right), salt3));
    as_player(p2());
    actions.commit(1, rules::intent_hash(rules::intent_index(Intent::Wait), salt4));
    as_player(p1());
    actions.reveal(1, Intent::Right, salt3);
    as_player(p2());
    actions.reveal(1, Intent::Wait, salt4);
    let body: Body = world.read_model((1_u32, 1_u8));
    let clash: Clash = world.read_model(1_u32);
    assert(body.x == -20 && clash.beat == 2 && !clash.pending, 'second beat');
}

#[test]
fn test_dodge_cooldown_survives_the_beat() {
    let (mut world, actions, _) = boot();
    ready_match(actions);
    let mut left: Body = world.read_model((1_u32, 1_u8));
    let mut right: Body = world.read_model((1_u32, 2_u8));
    left.x = 0;
    right.x = 100;
    world.write_model_test(@left);
    world.write_model_test(@right);
    let salt1 = strong(2);
    let salt2 = strong(3);
    as_player(p1());
    actions.commit(1, rules::intent_hash(rules::intent_index(Intent::Dodge), salt1));
    as_player(p2());
    actions.commit(1, rules::intent_hash(rules::intent_index(Intent::Attack), salt2));
    as_player(p1());
    actions.reveal(1, Intent::Dodge, salt1);
    as_player(p2());
    actions.reveal(1, Intent::Attack, salt2);
    let safe: Body = world.read_model((1_u32, 1_u8));
    assert(safe.percent == 0 && safe.dodged_last, 'first dodge');
    let salt3 = strong(8);
    let salt4 = strong(13);
    as_player(p1());
    actions.commit(1, rules::intent_hash(rules::intent_index(Intent::Dodge), salt3));
    as_player(p2());
    actions.commit(1, rules::intent_hash(rules::intent_index(Intent::Attack), salt4));
    as_player(p1());
    actions.reveal(1, Intent::Dodge, salt3);
    as_player(p2());
    actions.reveal(1, Intent::Attack, salt4);
    let hit: Body = world.read_model((1_u32, 1_u8));
    assert(hit.percent == 8 && !hit.dodged_last, 'second dodge');
}

#[test]
#[should_panic(expected: ('weak salt', 'ENTRYPOINT_FAILED'))]
fn test_reveal_rejects_a_short_salt() {
    let (_, actions, _) = boot();
    ready_match(actions);
    let salt: felt252 = 9;
    let hash = rules::intent_hash(rules::intent_index(Intent::Wait), salt);
    as_player(p1());
    actions.commit(1, hash);
    as_player(p2());
    actions.commit(1, hash);
    as_player(p1());
    actions.reveal(1, Intent::Wait, salt);
}
