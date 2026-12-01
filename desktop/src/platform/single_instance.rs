//! One Kinora at a time: a second launch sends its files to the running one over a local socket.
use interprocess::local_socket::{ListenerOptions, Name, Stream, prelude::*};
use std::io::{Read, Write};

#[cfg(unix)]
fn name() -> std::io::Result<Name<'static>> {
    use interprocess::local_socket::GenericFilePath;
    // A socket file in the user's private runtime folder (mode 0700), so other users can
    // neither send files to this Kinora nor take the name first. Abstract (namespaced)
    // sockets on Linux are reachable by every user, which is why they are not used here.
    let dir = std::env::var_os("XDG_RUNTIME_DIR")
        .map(std::path::PathBuf::from)
        .unwrap_or_else(kinora_core::paths::cache_dir);
    std::fs::create_dir_all(&dir)?;
    dir.join("kinora.sock").to_fs_name::<GenericFilePath>().map(|n| n.into_owned())
}

#[cfg(windows)]
fn name() -> std::io::Result<Name<'static>> {
    use interprocess::local_socket::GenericNamespaced;
    // Named pipes are per machine; the user name keeps accounts apart. The default pipe
    // security only lets other accounts read, so they cannot send files in.
    let user = std::env::var("USERNAME").unwrap_or_default();
    format!("kinora-{user}.sock").to_ns_name::<GenericNamespaced>().map(|n| n.into_owned())
}

/// Sends `targets` (one per line) to a running Kinora. True when one took them.
pub fn hand_off(targets: &[String]) -> bool {
    let Ok(mut s) = name().and_then(Stream::connect) else { return false };
    s.write_all(targets.join("\n").as_bytes()).is_ok()
}

/// Receives later launches' targets on a background thread.
pub fn listen(open: impl Fn(Vec<String>) + Send + 'static) {
    #[allow(unused_mut)]
    let mut opts = ListenerOptions::new();
    #[cfg(unix)]
    {
        use interprocess::os::unix::local_socket::ListenerOptionsExt;
        // Only called after hand_off found nobody listening, so an existing file is stale.
        opts = opts.mode(0o600).try_overwrite(true);
    }
    let Ok(listener) = name().and_then(|n| opts.name(n).create_sync()) else { return };
    std::thread::spawn(move || {
        for mut conn in listener.incoming().flatten() {
            let mut text = String::new();
            if conn.read_to_string(&mut text).is_ok() {
                open(text.lines().filter(|l| !l.is_empty()).map(str::to_owned).collect());
            }
        }
    });
}
