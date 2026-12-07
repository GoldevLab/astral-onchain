use starknet::ContractAddress;

#[derive(Serde, Copy, Drop, Introspect, PartialEq, Debug, DojoStore, Default)]
pub enum Phase {
    #[default]
    None,
    Lobby,
    Play,
    Over,
}

/// Same four kits as `motor` `arena::specials::Kit`, in the same order.
#[derive(Serde, Copy, Drop, Introspect, PartialEq, Debug, DojoStore, Default)]
pub enum Kit {
    #[default]
    Blade,
    Fox,
    Sentinel,
    Striker,
}

/// One decision per beat. Index 0 is `Wait`, matching `sozo execute` calldata.
#[derive(Serde, Copy, Drop, Introspect, PartialEq, Debug, DojoStore, Default)]
pub enum Intent {
    #[default]
    Wait,
    Left,
    Right,
    Jump,
    Attack,
    Shield,
    Special,
    Dodge,
}

#[derive(Copy, Drop, Serde)]
#[dojo::model]
pub struct Config {
    #[key]
    pub id: u8,
    pub set: bool,
    pub paused: bool,
    pub stocks: u8,
    /// Timestamp of the current pause. Meaningful while `paused` is true.
    pub paused_at: u64,
    /// Seconds the game has spent paused. Deadlines use time minus this debt.
    pub time_offset: u64,
}

#[derive(Copy, Drop, Serde)]
#[dojo::model]
pub struct Counter {
    #[key]
    pub id: u8,
    pub set: bool,
    pub next_match: u32,
}

#[derive(Copy, Drop, Serde)]
#[dojo::model]
pub struct Clash {
    #[key]
    pub match_id: u32,
    pub opened: bool,
    pub phase: Phase,
    pub p1: ContractAddress,
    pub p2: ContractAddress,
    pub beat: u32,
    pub winner: u8,
    pub beat_started: u64,
    pub pending: bool,
    /// Both players have committed. The reveal clock starts at that moment.
    pub locked: bool,
}

#[derive(Copy, Drop, Serde)]
#[dojo::model]
pub struct Seat {
    #[key]
    pub match_id: u32,
    #[key]
    pub slot: u8,
    pub player: ContractAddress,
    pub kit: Kit,
    pub ready: bool,
    pub spawned: bool,
}

/// Positions are centimetres. +x is east, +y is up, the same axes as the Motor stage.
#[derive(Copy, Drop, Serde)]
#[dojo::model]
pub struct Body {
    #[key]
    pub match_id: u32,
    #[key]
    pub slot: u8,
    pub spawned: bool,
    pub x: i32,
    pub y: i32,
    pub percent: u16,
    pub stocks: u8,
    pub face_right: bool,
    pub alive: bool,
    /// The previous beat was a dodge, so this beat cannot dodge again.
    pub dodged_last: bool,
}

#[derive(Copy, Drop, Serde)]
#[dojo::model]
pub struct Commitment {
    #[key]
    pub match_id: u32,
    #[key]
    pub slot: u8,
    pub hash: felt252,
    pub revealed: bool,
    pub intent: Intent,
}
