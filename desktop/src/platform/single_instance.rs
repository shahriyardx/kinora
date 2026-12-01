//! One Kinora at a time: a second launch sends its files to the running one over a local socket.
use interprocess::local_socket::{GenericNamespaced, ListenerOptions, Name, Stream, prelude::*};
use std::io::{Read, Write};

fn name() -> std::io::Result<Name<'static>> {
    // Namespaced sockets are shared by all users on Linux, so the user name is part of it.
    let user = std::env::var("USER").or_else(|_| std::env::var("USERNAME")).unwrap_or_default();
    format!("kinora-{user}.sock").to_ns_name::<GenericNamespaced>()
}

/// Sends `targets` (one per line) to a running Kinora. True when one took them.
pub fn hand_off(targets: &[String]) -> bool {
    let Ok(mut s) = name().and_then(Stream::connect) else { return false };
    s.write_all(targets.join("\n").as_bytes()).is_ok()
}

/// Receives later launches' targets on a background thread.
pub fn listen(open: impl Fn(Vec<String>) + Send + 'static) {
    let Ok(listener) = name().and_then(|n| ListenerOptions::new().name(n).create_sync()) else { return };
    std::thread::spawn(move || {
        for mut conn in listener.incoming().flatten() {
            let mut text = String::new();
            if conn.read_to_string(&mut text).is_ok() {
                open(text.lines().filter(|l| !l.is_empty()).map(str::to_owned).collect());
            }
        }
    });
}
