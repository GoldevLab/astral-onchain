#[starknet::interface]
pub trait IAdmin<T> {
    fn pause(ref self: T, paused: bool);
}

#[dojo::contract]
pub mod admin {
    use dojo::model::ModelStorage;
    use dojo::world::IWorldDispatcherTrait;
    use starknet::{get_block_timestamp, get_caller_address};
    use super::IAdmin;
    use astral::models::Config;

    const ROW: u8 = 0;

    fn dojo_init(ref self: ContractState) {
        let mut world = self.world(@"astral");
        let existing: Config = world.read_model(ROW);
        assert(!existing.set, 'already init');
        world.write_model(@Config {
            id: ROW, set: true, paused: false, stocks: 3, paused_at: 0, time_offset: 0,
        });
    }

    #[abi(embed_v0)]
    impl AdminImpl of IAdmin<ContractState> {
        fn pause(ref self: ContractState, paused: bool) {
            let mut world = self.world(@"astral");
            let caller = get_caller_address();
            assert(world.dispatcher.is_owner(world.namespace_hash, caller), 'not admin');
            let mut config: Config = world.read_model(ROW);
            assert(config.set, 'not init');
            if paused == config.paused {
                return;
            }
            let now = get_block_timestamp();
            if paused {
                config.paused = true;
                config.paused_at = now;
            } else {
                let held = if now >= config.paused_at {
                    now - config.paused_at
                } else {
                    0
                };
                config.time_offset += held;
                config.paused = false;
            }
            world.write_model(@config);
        }
    }
}
