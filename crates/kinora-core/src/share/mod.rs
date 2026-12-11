//! LAN sharing (docs/lan-sharing-design.md): watch another computer's library on the home network.
pub mod client;
pub mod discovery;
pub mod download;
pub mod export;
pub mod identity;
pub mod merge;
pub mod net;
pub mod pairing;
pub mod peers;
pub mod progress;
pub mod relay;
pub mod server;
pub mod tls;

use std::path::PathBuf;

pub const PORT: u16 = 47821;
pub const PROTOCOL: u32 = 1;

pub fn dir() -> PathBuf {
    crate::paths::data_dir().join("share")
}
