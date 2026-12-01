//! Keeps the display and system awake while a video plays (AppModel.updateAwake). Dropping it lets them sleep again.

/// Linux: `org.freedesktop.ScreenSaver.Inhibit` (desktops, hypridle) plus a logind "idle" lock (anything that
/// honours systemd inhibitors). Each one is optional; whatever the system offers is used.
#[cfg(not(windows))]
pub struct KeepAwake {
    screensaver: Option<(zbus::blocking::Connection, u32)>,
    _idle: Option<zbus::zvariant::OwnedFd>,
}

#[cfg(not(windows))]
impl KeepAwake {
    pub fn new() -> Self {
        use zbus::blocking::Connection;
        let screensaver = (|| {
            let c = Connection::session().ok()?;
            let reply = c
                .call_method(Some("org.freedesktop.ScreenSaver"), "/org/freedesktop/ScreenSaver",
                             Some("org.freedesktop.ScreenSaver"), "Inhibit", &("Kinora", "Playing video"))
                .ok()?;
            let cookie: u32 = reply.body().deserialize().ok()?;
            Some((c, cookie))
        })();
        let idle = (|| {
            let c = Connection::system().ok()?;
            let reply = c
                .call_method(Some("org.freedesktop.login1"), "/org/freedesktop/login1",
                             Some("org.freedesktop.login1.Manager"), "Inhibit", &("idle", "Kinora", "Playing video", "block"))
                .ok()?;
            reply.body().deserialize::<zbus::zvariant::OwnedFd>().ok()
        })();
        Self { screensaver, _idle: idle }
    }
}

#[cfg(not(windows))]
impl Drop for KeepAwake {
    fn drop(&mut self) {
        if let Some((c, cookie)) = &self.screensaver {
            let _ = c.call_method(Some("org.freedesktop.ScreenSaver"), "/org/freedesktop/ScreenSaver",
                                  Some("org.freedesktop.ScreenSaver"), "UnInhibit", &(*cookie,));
        }
    }
}

/// Windows: `SetThreadExecutionState` (display and system required), via the keepawake crate.
#[cfg(windows)]
pub struct KeepAwake(#[allow(dead_code)] Option<keepawake::KeepAwake>);

#[cfg(windows)]
impl KeepAwake {
    pub fn new() -> Self {
        Self(keepawake::Builder::default().display(true).idle(true).reason("Playing video").app_name("Kinora").create().ok())
    }
}
