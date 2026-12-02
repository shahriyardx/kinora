//! Scrub-preview pictures (port of Thumbnailer.swift): a second, headless mpv on the same file
//! takes keyframe screenshots on a worker thread. Only the newest request is kept.
use libmpv2::{Mpv, events::Event};
use std::ffi::CStr;
use std::sync::{Arc, Condvar, Mutex};
use std::time::{Duration, Instant};

#[derive(Default)]
struct State {
    target: Option<String>,
    target_changed: bool,
    wanted: Option<f64>,
}

type Shared = Arc<(Mutex<State>, Condvar)>;

pub struct Thumbnailer {
    shared: Shared,
}

impl Thumbnailer {
    /// `notify(has_image)` runs on the worker thread after the picture changed.
    pub fn new(notify: impl Fn(bool) + Send + 'static) -> Self {
        let shared: Shared = Default::default();
        let s = shared.clone();
        std::thread::spawn(move || worker(s, notify));
        Self { shared }
    }

    /// Call when a new file starts (None for live streams and when stopping).
    pub fn use_target(&self, target: Option<String>) {
        let (lock, cv) = &*self.shared;
        let mut s = lock.lock().unwrap();
        if s.target != target {
            s.target = target;
            s.target_changed = true;
            s.wanted = None;
            cv.notify_one();
        }
    }

    pub fn request(&self, t: f64) {
        let (lock, cv) = &*self.shared;
        lock.lock().unwrap().wanted = Some(t);
        cv.notify_one();
    }
}

fn worker(shared: Shared, notify: impl Fn(bool)) {
    let mut mpv: Option<Mpv> = None;
    let mut target: Option<String> = None;
    loop {
        let (changed, wanted) = {
            let (lock, cv) = &*shared;
            let mut s = cv
                .wait_while(lock.lock().unwrap(), |s| !s.target_changed && s.wanted.is_none())
                .unwrap();
            if s.target_changed {
                s.target_changed = false;
                target = s.target.clone();
                (true, None)
            } else {
                (false, s.wanted.take())
            }
        };
        if changed {
            mpv = None;
            super::native::ffi::kinora_clear_thumb();
            notify(false);
            continue;
        }
        let (Some(t), Some(file)) = (wanted, target.as_deref()) else { continue };
        if mpv.is_none() {
            mpv = setup(file);
            if mpv.is_none() {
                target = None; // give up on this file
                continue;
            }
        }
        if let Some(m) = &mpv
            && shoot(m, t)
        {
            notify(true);
        }
    }
}

/// Saves one frame of `file`, 20 % in, as a 480 px wide JPEG at `out`: the picture for an episode
/// TMDB has no still for. Returns the file's length in seconds (0 when unknown), or None when no frame could be taken.
/// Blocks for up to ~20 s; call it off the UI thread.
pub fn grab_frame(file: &str, out: &std::path::Path) -> Option<f64> {
    let Ok(mpv) = Mpv::with_initializer(|i| {
        for (k, v) in [
            ("vo", "null"), ("ao", "null"), ("aid", "no"), ("sid", "no"), ("pause", "yes"),
            ("hwdec", "no"), ("load-scripts", "no"), ("ytdl", "no"), ("input-default-bindings", "no"),
            ("hr-seek", "no"), ("vf", "scale=480:-2"), ("demuxer-max-bytes", "16MiB"), ("terminal", "no"),
            ("start", "20%"), ("screenshot-jpeg-quality", "85"),
        ] {
            i.set_option(k, v)?;
        }
        Ok(())
    }) else {
        return None;
    };
    let tmp = out.with_extension("part.jpg");
    let tmp_s = tmp.to_str()?;
    let ok = mpv.command("loadfile", &[file]).is_ok()
        && wait(&mpv, |e| matches!(e, Event::PlaybackRestart), 20.0)
        && mpv.command("screenshot-to-file", &[tmp_s, "video"]).is_ok()
        && std::fs::rename(&tmp, out).is_ok();
    if !ok {
        let _ = std::fs::remove_file(&tmp);
        return None;
    }
    Some(mpv.get_property::<f64>("duration").unwrap_or(0.0).max(0.0))
}

fn setup(target: &str) -> Option<Mpv> {
    let mpv = Mpv::with_initializer(|i| {
        for (k, v) in [
            ("vo", "null"), ("ao", "null"), ("aid", "no"), ("sid", "no"), ("pause", "yes"),
            ("hwdec", "auto-copy"), ("load-scripts", "no"), ("ytdl", "no"),
            ("input-default-bindings", "no"), ("hr-seek", "no"), ("vf", "scale=240:-2"),
            ("demuxer-max-bytes", "32MiB"), ("terminal", "no"),
        ] {
            i.set_option(k, v)?;
        }
        Ok(())
    })
    .ok()?;
    mpv.command("loadfile", &[target]).ok()?;
    wait(&mpv, |e| matches!(e, Event::FileLoaded), 15.0).then_some(mpv)
}

/// Waits for an event; false on timeout, end of file or shutdown.
fn wait(mpv: &Mpv, want: impl Fn(&Event) -> bool, seconds: f64) -> bool {
    let deadline = Instant::now() + Duration::from_secs_f64(seconds);
    while Instant::now() < deadline {
        match mpv.wait_event(0.25) {
            Some(Ok(e)) if want(&e) => return true,
            Some(Ok(Event::EndFile(_) | Event::Shutdown)) | Some(Err(_)) => return false,
            _ => {}
        }
    }
    false
}

/// Seeks to `t` and hands the frame (BGR0 from screenshot-raw) to the image provider.
fn shoot(mpv: &Mpv, t: f64) -> bool {
    if mpv.command("seek", &[&t.to_string(), "absolute+keyframes"]).is_err()
        || !wait(mpv, |e| matches!(e, Event::PlaybackRestart), 3.0)
    {
        return false;
    }
    use libmpv2_sys::*;
    let args = [c"screenshot-raw", c"video"];
    let mut ptrs: Vec<*const _> = args.iter().map(|a| a.as_ptr()).collect();
    ptrs.push(std::ptr::null());
    // SAFETY: `node` is only read according to its format and freed once.
    unsafe {
        let mut node: mpv_node = std::mem::zeroed();
        if mpv_command_ret(mpv.ctx.as_ptr(), ptrs.as_mut_ptr(), &mut node) < 0 {
            return false;
        }
        let mut ok = false;
        if node.format == mpv_format_MPV_FORMAT_NODE_MAP && !node.u.list.is_null() {
            let list = &*node.u.list;
            let (mut w, mut h, mut stride, mut data) = (0i64, 0i64, 0i64, None);
            for i in 0..list.num as usize {
                let key = CStr::from_ptr(*list.keys.add(i)).to_bytes();
                let v = &*list.values.add(i);
                match key {
                    b"w" => w = v.u.int64,
                    b"h" => h = v.u.int64,
                    b"stride" => stride = v.u.int64,
                    b"data" if v.format == mpv_format_MPV_FORMAT_BYTE_ARRAY && !v.u.ba.is_null() => {
                        let ba = &*v.u.ba;
                        data = Some(std::slice::from_raw_parts(ba.data as *const u8, ba.size));
                    }
                    _ => {}
                }
            }
            if let Some(d) = data
                && w > 0
                && h > 0
                && stride >= w * 4
                && d.len() as i64 >= stride * h
            {
                super::native::ffi::kinora_set_thumb(w as i32, h as i32, stride as i32, d);
                ok = true;
            }
        }
        mpv_free_node_contents(&mut node);
        ok
    }
}
