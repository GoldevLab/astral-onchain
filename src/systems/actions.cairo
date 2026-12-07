use astral::models::{Intent, Kit};

#[starknet::interface]
pub trait IActions<T> {
    fn open_match(ref self: T);
    fn join(ref self: T, match_id: u32);
    fn pick(ref self: T, match_id: u32, kit: Kit);
    fn ready(ref self: T, match_id: u32);
    fn commit(ref self: T, match_id: u32, hash: felt252);
    fn reveal(ref self: T, match_id: u32, intent: Intent, salt: felt252);
    fn force(ref self: T, match_id: u32, intent: Intent, salt: felt252);
}

#[dojo::contract]
pub mod actions {
    use core::num::traits::Zero;
    use dojo::event::EventStorage;
    use dojo::model::ModelStorage;
    use dojo::world::WorldStorage;
    use starknet::{ContractAddress, get_block_timestamp, get_caller_address};
    use super::{IActions, Intent, Kit};
    use astral::models::{Body, Clash, Commitment, Config, Counter, Phase, Seat};
    use astral::rules::{self, Duelist, REVEAL_GAP};

    const ROW: u8 = 0;

    #[derive(Copy, Drop, Serde)]
    #[dojo::event]
    pub struct Opened {
        #[key]
        pub match_id: u32,
        #[key]
        pub player: ContractAddress,
        pub slot: u8,
    }

    #[derive(Copy, Drop, Serde)]
    #[dojo::event]
    pub struct Joined {
        #[key]
        pub match_id: u32,
        #[key]
        pub player: ContractAddress,
        pub slot: u8,
    }

    #[derive(Copy, Drop, Serde)]
    #[dojo::event]
    pub struct Beat {
        #[key]
        pub match_id: u32,
        #[key]
        pub beat: u32,
        pub winner: u8,
    }

    fn dojo_init(ref self: ContractState) {
        let mut world = self.world_default();
        let existing: Counter = world.read_model(ROW);
        assert(!existing.set, 'already init');
        world.write_model(@Counter { id: ROW, set: true, next_match: 1 });
    }

    #[abi(embed_v0)]
    impl ActionsImpl of IActions<ContractState> {
        fn open_match(ref self: ContractState) {
            let mut world = self.world_default();
            assert_live(@world);
            let player = get_caller_address();
            let mut counter: Counter = world.read_model(ROW);
            assert(counter.set, 'not init');
            let match_id = counter.next_match;
            assert(match_id != 0, 'id overflow');
            counter.next_match += 1;
            world.write_model(@counter);

            let config: Config = world.read_model(ROW);
            world.write_model(@Clash {
                match_id,
                opened: true,
                phase: Phase::Lobby,
                p1: player,
                p2: Zero::zero(),
                beat: 0,
                winner: 0,
                beat_started: 0,
                pending: false,
                locked: false,
            });
            world.write_model(@Seat {
                match_id,
                slot: 1,
                player,
                kit: Kit::Blade,
                ready: false,
                spawned: true,
            });
            write_duelist(ref world, match_id, 1, rules::spawn_body(1, config.stocks));
            world.emit_event(@Opened { match_id, player, slot: 1 });
        }

        fn join(ref self: ContractState, match_id: u32) {
            let mut world = self.world_default();
            assert_live(@world);
            let player = get_caller_address();
            let mut clash: Clash = world.read_model(match_id);
            assert(clash.opened, 'not open');
            assert(clash.phase == Phase::Lobby, 'not lobby');
            assert(player != clash.p1, 'self join');
            assert(clash.p2.is_zero(), 'match full');
            let config: Config = world.read_model(ROW);
            clash.p2 = player;
            world.write_model(@clash);
            world.write_model(@Seat {
                match_id,
                slot: 2,
                player,
                kit: Kit::Blade,
                ready: false,
                spawned: true,
            });
            write_duelist(ref world, match_id, 2, rules::spawn_body(2, config.stocks));
            world.emit_event(@Joined { match_id, player, slot: 2 });
        }

        fn pick(ref self: ContractState, match_id: u32, kit: Kit) {
            let mut world = self.world_default();
            assert_live(@world);
            let player = get_caller_address();
            let clash: Clash = world.read_model(match_id);
            assert(clash.opened && clash.phase == Phase::Lobby, 'not lobby');
            let slot = slot_of(@world, match_id, player);
            let mut seat: Seat = world.read_model((match_id, slot));
            assert(seat.spawned, 'not seated');
            assert(!seat.ready, 'already ready');
            seat.kit = kit;
            world.write_model(@seat);
        }

        fn ready(ref self: ContractState, match_id: u32) {
            let mut world = self.world_default();
            assert_live(@world);
            let player = get_caller_address();
            let mut clash: Clash = world.read_model(match_id);
            assert(clash.opened && clash.phase == Phase::Lobby, 'not lobby');
            assert(!clash.p2.is_zero(), 'need rival');
            let slot = slot_of(@world, match_id, player);
            let mut seat: Seat = world.read_model((match_id, slot));
            assert(seat.spawned, 'not seated');
            assert(!seat.ready, 'already ready');
            seat.ready = true;
            world.write_model(@seat);
            let other: u8 = if slot == 1 {
                2
            } else {
                1
            };
            let rival: Seat = world.read_model((match_id, other));
            if rival.spawned && rival.ready {
                clash.phase = Phase::Play;
                world.write_model(@clash);
            }
        }

        fn commit(ref self: ContractState, match_id: u32, hash: felt252) {
            let mut world = self.world_default();
            assert_live(@world);
            assert(hash != 0, 'bad hash');
            let player = get_caller_address();
            let mut clash: Clash = world.read_model(match_id);
            assert(clash.opened && clash.phase == Phase::Play, 'not playing');
            let slot = slot_of(@world, match_id, player);
            let mut row: Commitment = world.read_model((match_id, slot));
            assert(row.hash == 0, 'already in');
            row.hash = hash;
            row.revealed = false;
            row.intent = Intent::Wait;
            world.write_model(@row);
            let other: u8 = if slot == 1 {
                2
            } else {
                1
            };
            let rival: Commitment = world.read_model((match_id, other));
            // The reveal clock starts when the second hash lands, not the first.
            // Paused seconds are not part of that clock.
            let now = played_now(@world);
            if rival.hash != 0 {
                clash.pending = true;
                clash.locked = true;
                clash.beat_started = now;
                world.write_model(@clash);
            } else if !clash.pending {
                clash.pending = true;
                clash.locked = false;
                clash.beat_started = now;
                world.write_model(@clash);
            }
        }

        fn reveal(ref self: ContractState, match_id: u32, intent: Intent, salt: felt252) {
            let mut world = self.world_default();
            assert_live(@world);
            let player = get_caller_address();
            let clash: Clash = world.read_model(match_id);
            assert(clash.opened && clash.phase == Phase::Play, 'not playing');
            let slot = slot_of(@world, match_id, player);
            let mut mine: Commitment = world.read_model((match_id, slot));
            assert(mine.hash != 0, 'no commit');
            assert(!mine.revealed, 'already shown');
            let other: u8 = if slot == 1 {
                2
            } else {
                1
            };
            let rival: Commitment = world.read_model((match_id, other));
            assert(rival.hash != 0, 'wait commit');
            rules::assert_strong_salt(salt);
            assert(
                rules::intent_hash(rules::intent_index(intent), salt) == mine.hash, 'bad reveal',
            );
            mine.revealed = true;
            mine.intent = intent;
            world.write_model(@mine);
            if rival.revealed {
                let (ia, ib) = if slot == 1 {
                    (intent, rival.intent)
                } else {
                    (rival.intent, intent)
                };
                finish(ref world, match_id, ia, ib);
            }
        }

        fn force(ref self: ContractState, match_id: u32, intent: Intent, salt: felt252) {
            let mut world = self.world_default();
            assert_live(@world);
            let player = get_caller_address();
            let clash: Clash = world.read_model(match_id);
            assert(clash.opened && clash.phase == Phase::Play, 'not playing');
            assert(clash.pending, 'no beat');
            assert(played_now(@world) >= clash.beat_started + REVEAL_GAP, 'too soon');
            let slot = slot_of(@world, match_id, player);
            let mut mine: Commitment = world.read_model((match_id, slot));
            assert(mine.hash != 0, 'no commit');
            // A junk hash cannot collect the timeout. The caller has to open their commit.
            if !mine.revealed {
                rules::assert_strong_salt(salt);
                assert(
                    rules::intent_hash(rules::intent_index(intent), salt) == mine.hash,
                    'bad reveal',
                );
                mine.revealed = true;
                mine.intent = intent;
                world.write_model(@mine);
            }
            let other: u8 = if slot == 1 {
                2
            } else {
                1
            };
            // One player never committed. Their stock is the penalty; the beat is discarded.
            if !clash.locked {
                forfeit(ref world, match_id, other);
                return;
            }
            let rival: Commitment = world.read_model((match_id, other));
            if !rival.revealed {
                forfeit(ref world, match_id, other);
                return;
            }
            let shown = mine.intent;
            let (ia, ib) = if slot == 1 {
                (shown, rival.intent)
            } else {
                (rival.intent, shown)
            };
            finish(ref world, match_id, ia, ib);
        }
    }

    #[generate_trait]
    impl InternalImpl of InternalTrait {
        fn world_default(self: @ContractState) -> WorldStorage {
            self.world(@"astral")
        }
    }

    fn assert_live(world: @WorldStorage) {
        let config: Config = world.read_model(ROW);
        assert(config.set, 'not init');
        assert(!config.paused, 'paused');
        assert(config.stocks > 0, 'no stocks');
    }

    fn played_now(world: @WorldStorage) -> u64 {
        let config: Config = world.read_model(ROW);
        rules::live_now(
            get_block_timestamp(), config.paused, config.paused_at, config.time_offset,
        )
    }

    fn write_duelist(ref world: WorldStorage, match_id: u32, slot: u8, d: Duelist) {
        world.write_model(@Body {
            match_id,
            slot,
            spawned: true,
            x: d.x,
            y: d.y,
            percent: d.percent,
            stocks: d.stocks,
            face_right: d.face_right,
            alive: d.alive,
            dodged_last: d.dodged_last,
        });
    }

    fn read_duelist(body: Body) -> Duelist {
        assert(body.spawned, 'not spawned');
        Duelist {
            x: body.x,
            y: body.y,
            percent: body.percent,
            stocks: body.stocks,
            face_right: body.face_right,
            alive: body.alive,
            dodged_last: body.dodged_last,
        }
    }

    /// Missing commit or reveal costs one stock. The committed attack is not applied.
    fn forfeit(ref world: WorldStorage, match_id: u32, slot: u8) {
        let body: Body = world.read_model((match_id, slot));
        let d = read_duelist(body);
        assert(d.alive && d.stocks > 0, 'no stock');
        let spawn_x = if slot == 1 {
            -rules::SPAWN_X
        } else {
            rules::SPAWN_X
        };
        let (next, gone) = rules::lose_stock(d, spawn_x);
        write_duelist(ref world, match_id, slot, next);
        let mut clash: Clash = world.read_model(match_id);
        if gone {
            clash.phase = Phase::Over;
            clash.winner = if slot == 1 {
                2
            } else {
                1
            };
        }
        assert(clash.beat < 0xffffffff, 'beat overflow');
        clash.beat += 1;
        clash.pending = false;
        clash.locked = false;
        clash.beat_started = 0;
        world.write_model(@clash);
        let c1: Commitment = world.read_model((match_id, 1_u8));
        let c2: Commitment = world.read_model((match_id, 2_u8));
        world.erase_model(@c1);
        world.erase_model(@c2);
        world.emit_event(@Beat { match_id, beat: clash.beat, winner: clash.winner });
    }

    fn finish(ref world: WorldStorage, match_id: u32, ia: Intent, ib: Intent) {
        let seat1: Seat = world.read_model((match_id, 1_u8));
        let seat2: Seat = world.read_model((match_id, 2_u8));
        let body1: Body = world.read_model((match_id, 1_u8));
        let body2: Body = world.read_model((match_id, 2_u8));
        let resolved = rules::resolve(
            read_duelist(body1), read_duelist(body2), ia, ib, seat1.kit, seat2.kit,
        );
        write_duelist(ref world, match_id, 1, resolved.a);
        write_duelist(ref world, match_id, 2, resolved.b);
        let mut clash: Clash = world.read_model(match_id);
        assert(clash.beat < 0xffffffff, 'beat overflow');
        clash.beat += 1;
        clash.pending = false;
        clash.locked = false;
        clash.beat_started = 0;
        if resolved.over {
            clash.phase = Phase::Over;
            clash.winner = resolved.winner;
        }
        world.write_model(@clash);
        let c1: Commitment = world.read_model((match_id, 1_u8));
        let c2: Commitment = world.read_model((match_id, 2_u8));
        world.erase_model(@c1);
        world.erase_model(@c2);
        world.emit_event(@Beat { match_id, beat: clash.beat, winner: clash.winner });
    }

    fn slot_of(world: @WorldStorage, match_id: u32, player: ContractAddress) -> u8 {
        let s1: Seat = world.read_model((match_id, 1_u8));
        if s1.spawned && s1.player == player {
            return 1;
        }
        let s2: Seat = world.read_model((match_id, 2_u8));
        if s2.spawned && s2.player == player {
            return 2;
        }
        assert(false, 'not seated');
        0
    }
}
