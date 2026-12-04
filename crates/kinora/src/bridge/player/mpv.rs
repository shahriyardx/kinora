//! Talking to libmpv: property access, the event loop and prefs.

use super::*;

/// mpv's string value of property `name` ("" when unset). Blocks until mpv's core answers, so it
/// must not run on the GUI thread during playback (see `Player::set_str`).
pub(super) fn read_string(ctx: usize, name: &str) -> String {
    let Ok(n) = CString::new(name) else { return String::new() };
    // SAFETY: `ctx` is a live mpv handle (see `read_later`); the returned string is freed by mpv_free.
    unsafe {
        let p = libmpv2_sys::mpv_get_property_string(ctx as *mut libmpv2_sys::mpv_handle, n.as_ptr());
        if p.is_null() {
            return String::new();
        }
        let s = std::ffi::CStr::from_ptr(p).to_string_lossy().into_owned();
        libmpv2_sys::mpv_free(p.cast());
        s
    }
}


impl qobject::Player {
    pub(super) fn mpv(&self) -> Option<&Mpv> {
        self.rust().mpv.as_ref()
    }

    // Never wait for mpv's core on this (GUI) thread: the core can be waiting for the video output,
    // which waits for Qt's render thread, which waits for this thread to request the next frame
    // (MpvItem's update callback). So writes are asynchronous and the automatic reads run on a
    // worker thread (`read_later`). Only reads the user triggers from a menu stay synchronous.

    pub(super) fn set_str(&self, name: &str, value: &str) {
        let Some(m) = self.mpv() else { return };
        let (Ok(n), Ok(v)) = (CString::new(name), CString::new(value)) else { return };
        let mut p = v.as_ptr();
        // SAFETY: mpv copies the name and the string before returning.
        unsafe {
            libmpv2_sys::mpv_set_property_async(
                m.ctx.as_ptr(), 0, n.as_ptr(), libmpv2_sys::mpv_format_MPV_FORMAT_STRING,
                (&mut p as *mut *const std::ffi::c_char).cast(),
            );
        }
    }

    pub(super) fn string(&self, name: &str) -> String {
        self.mpv().map(|m| read_string(m.ctx.as_ptr() as usize, name)).unwrap_or_default()
    }

    /// Queues an mpv command; false only when the arguments are invalid.
    pub(super) fn cmd(&self, args: &[&str]) -> bool {
        let Some(m) = self.mpv() else { return false };
        let Ok(owned) = args.iter().map(|a| CString::new(*a)).collect::<Result<Vec<_>, _>>() else { return false };
        if owned.is_empty() {
            return false;
        }
        let mut ptrs: Vec<*const std::ffi::c_char> = owned.iter().map(|a| a.as_ptr()).collect();
        ptrs.push(std::ptr::null());
        // SAFETY: mpv copies the arguments before returning.
        unsafe { libmpv2_sys::mpv_command_async(m.ctx.as_ptr(), 0, ptrs.as_mut_ptr()) >= 0 }
    }

    /// Reads `names` on a worker thread and hands the values (same order) to `done` on this thread.
    pub(super) fn read_later(&self, names: &'static [&'static str], done: impl FnOnce(Pin<&mut Self>, Vec<String>) + Send + 'static) {
        let Some(m) = self.mpv() else { return };
        // The handle stays valid: mpv lives until the process ends (`main` exits without tearing it down).
        let ctx = m.ctx.as_ptr() as usize;
        let thread = self.qt_thread();
        std::thread::spawn(move || {
            let values = names.iter().map(|n| read_string(ctx, n)).collect();
            let _ = thread.queue(move |p| done(p, values));
        });
    }

    /// Pushes the settings into mpv (MPVPlayer.applyPrefs), skipping options that did not change.
    pub fn apply_prefs(mut self: Pin<&mut Self>) {
        let opts = kinora_core::prefs::mpv_options(&settings());
        for (k, v) in &opts {
            if !self.rust().applied.iter().any(|(ak, av)| ak == k && av == v) {
                self.set_str(k, v);
            }
        }
        self.as_mut().rust_mut().applied = opts;
    }

    pub(super) fn drain_events(mut self: Pin<&mut Self>) {
        let mut evs = Vec::new();
        if let Some(mpv) = self.mpv() {
            while let Some(ev) = mpv.wait_event(0.0) {
                evs.push(match ev {
                    Ok(Event::PropertyChange { name, change, .. }) => Ev::Prop(
                        name.to_owned(),
                        match change {
                            PropertyData::Double(v) => Val::Double(v),
                            PropertyData::Flag(v) => Val::Flag(v),
                            PropertyData::Int64(v) => Val::Int(v),
                            PropertyData::Str(v) | PropertyData::OsdStr(v) => Val::Str(v.to_owned()),
                            PropertyData::None => Val::None,
                        },
                    ),
                    Ok(Event::LogMessage { prefix, level, text, .. }) => {
                        eprintln!("mpv: {prefix}: {}", text.trim_end());
                        if level != "error" && level != "fatal" {
                            continue;
                        }
                        Ev::Error(text.trim().to_owned())
                    }
                    Ok(Event::FileLoaded) => Ev::FileLoaded,
                    Ok(Event::ClientMessage(args)) => Ev::Message(args.into_iter().map(str::to_owned).collect()),
                    Ok(Event::VideoReconfig) => Ev::VideoReconfig,
                    Ok(Event::PlaybackRestart) => Ev::PlaybackRestart,
                    Ok(Event::Seek) => Ev::Seek,
                    // libmpv2 reports an end-file error as Err.
                    Err(libmpv2::Error::Raw(code)) => Ev::Failed(code),
                    _ => continue,
                });
            }
        }
        for ev in evs {
            match ev {
                Ev::Prop(name, v) => self.as_mut().property(&name, v),
                Ev::Error(text) => self.as_mut().rust_mut().last_error = text,
                Ev::PlaybackRestart => {
                    let started = !self.rust().loading;
                    {
                        let mut r = self.as_mut().rust_mut();
                        r.file_ready = started;
                        r.seek_landed = r.seek_from.is_some();
                    }
                    if started {
                        self.as_mut().set_waiting(false);
                    }
                }
                Ev::Seek => {
                    // Only seeks while a file plays (not the resume seek while loading).
                    if self.rust().file_ready && !self.rust().loading && self.rust().seek_from.is_none() {
                        let from = *self.position();
                        self.as_mut().rust_mut().seek_from = Some(from);
                    }
                }
                Ev::FileLoaded => {
                    self.as_mut().rust_mut().loading = false;
                    self.set_str("start", "none");
                    self.set_str("pause", "no");
                    self.set_str("speed", &settings().default_speed.to_string());
                    self.as_mut().restore_file_prefs();
                    // Subtitles next to a paired device's video (mpv cannot list that folder).
                    for (url, name) in share::sub_urls(&self.target().to_string()) {
                        self.cmd(&["sub-add", &url, "auto", &name]);
                    }
                    self.as_mut().refresh_tags();
                    self.as_mut().refresh_info();
                }
                Ev::VideoReconfig => self.as_mut().refresh_info(),
                Ev::Message(args) => self.as_mut().plugin_message(&args),
                Ev::Failed(code) => {
                    let mut why = self.rust().last_error.clone();
                    if why.is_empty() {
                        // SAFETY: mpv returns a static string for any code.
                        why = unsafe { std::ffi::CStr::from_ptr(libmpv2_sys::mpv_error_string(code)) }
                            .to_string_lossy()
                            .into_owned();
                    }
                    // When a stream URL fails, mpv's yt-dlp fallback reports its own useless error last.
                    if why.contains("youtube-dl failed") || why.contains("[generic]") {
                        why = "the stream did not open (it may be offline, or blocked outside its country)".into();
                    }
                    if device_lost(&self.target().to_string(), share::reachable) {
                        self.as_mut().lost();
                        continue;
                    }
                    self.as_mut().fail(&why);
                }
            }
        }
        self.sync_system();
    }

    pub(super) fn property(mut self: Pin<&mut Self>, name: &str, v: Val) {
        match (name, v) {
            ("time-pos", Val::Double(_)) if self.rust().loading => {}
            ("time-pos", Val::Double(t)) => {
                if self.rust().seek_landed {
                    self.as_mut().learn_intro(t);
                }
                // Publishing every frame re-renders the whole UI. 4 Hz is plenty.
                if (t - self.position()).abs() >= 0.25 {
                    self.as_mut().set_position(t);
                }
                if self.rust().file_ready && (t - self.rust().last_saved).abs() > 5.0 {
                    let (target, d) = (self.target().clone(), *self.duration());
                    {
                        // Going back to this entry later resumes here, like the library does (Item.inProgress).
                        let mut r = self.as_mut().rust_mut();
                        r.last_saved = t;
                        let i = r.queue_index as usize;
                        if let Some(e) = r.entries.get_mut(i).filter(|e| e.library) {
                            e.start = if t > 30.0 && d > 0.0 && t / d < 0.92 { t } else { 0.0 };
                        }
                    }
                    self.as_mut().progress(&target, t, d);
                }
            }
            ("duration", Val::Double(d)) => self.set_duration(d),
            ("duration", Val::None) => self.set_duration(0.0),
            ("pause", Val::Flag(b)) => self.set_paused(b),
            ("mute", Val::Flag(b)) => self.set_muted(b),
            ("paused-for-cache", Val::Flag(b)) if !self.rust().loading => self.set_waiting(b),
            ("volume", Val::Double(v)) => {
                self.as_mut().set_volume(v);
                // Dragging the slider sends many changes: save once it settles (and on stop).
                let n = {
                    let mut r = self.as_mut().rust_mut();
                    r.volume_changes += 1;
                    r.volume_changes
                };
                let thread = self.qt_thread();
                crate::RT.spawn(async move {
                    tokio::time::sleep(std::time::Duration::from_millis(500)).await;
                    let _ = thread.queue(move |p| {
                        if p.rust().volume_changes == n {
                            p.save_volume();
                        }
                    });
                });
            }
            ("speed", Val::Double(v)) => self.set_speed(v),
            ("chapter", Val::Int(c)) => self.set_chapter(c as i32),
            ("chapter", Val::None) => self.set_chapter(-1),
            ("track-list", Val::Str(s)) => self.set_tracks(QString::from(&s)),
            ("chapter-list", Val::Str(s)) => self.set_chapters(QString::from(&s)),
            // A stream from a paired device that broke off looks like an early end: keep the place.
            ("eof-reached", Val::Flag(true))
                if self.rust().file_ready && is_remote(&self.target().to_string()) && *self.duration() - *self.position() > 10.0 =>
            {
                if device_lost(&self.target().to_string(), share::reachable) {
                    self.lost()
                } else {
                    self.fail("the stream from the other device broke off")
                }
            }
            ("eof-reached", Val::Flag(true)) if self.rust().file_ready => {
                // Save "finished" before auto-advance changes the current entry.
                let (target, d) = (self.target().clone(), *self.duration());
                self.as_mut().progress(&target, d, d);
                self.as_mut().forget_if_finished(true);
                self.advance();
            }
            _ => {}
        }
    }

    /// "Could not play “<name>”: <why>." and stop.
    fn fail(mut self: Pin<&mut Self>, why: &str) {
        let name = self.name().to_string();
        self.as_mut().set_failure(QString::from(&format!("Could not play “{name}”: {why}.")));
        self.stop();
    }

    pub(super) fn refresh_tags(self: Pin<&mut Self>) {
        const NAMES: &[&str] = &["metadata/by-key/title", "media-title", "metadata/by-key/artist", "metadata/by-key/album"];
        self.read_later(NAMES, |mut p, v| {
            let title = if v[0].is_empty() { &v[1] } else { &v[0] };
            p.as_mut().set_tag_title(QString::from(title));
            p.as_mut().set_tag_artist(QString::from(&v[2]));
            p.set_tag_album(QString::from(&v[3]));
        });
    }

    pub(super) fn refresh_info(self: Pin<&mut Self>) {
        const NAMES: &[&str] =
            &["video-params/h", "video-codec", "video-params/colormatrix", "video-params/gamma", "audio-params/hr-channels"];
        self.read_later(NAMES, |p, v| {
            let mut parts = Vec::new();
            if let Ok(h) = v[0].parse::<i64>() {
                parts.push(if h >= 2000 { "4K".to_owned() } else { format!("{h}p") });
            }
            if let Some(c) = v[1].split(' ').next().filter(|c| !c.is_empty()) {
                parts.push(c.to_uppercase());
            }
            if v[2] == "bt.2020-ncl" || v[3] == "pq" {
                parts.push("HDR".to_owned());
            }
            if !v[4].is_empty() {
                parts.push(v[4].clone());
            }
            p.set_media_info(QString::from(&parts.join(" · ")));
        });
    }
}
