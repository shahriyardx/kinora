//! Saved M3U playlists for the Streams page (port of Streams.swift's StreamStore and AppModel.importPlaylist/playChannel).
use super::player::{self, Entry};
use core::pin::Pin;
use cxx_qt::{CxxQtThread, CxxQtType, Threading};
use cxx_qt_lib::QString;
use kinora_core::streams::m3u::{self, Streams as Store};
use kinora_core::library::models::Playlist;
use kinora_core::paths;
use serde_json::{Value, json};
use std::sync::OnceLock;
use uuid::Uuid;

#[cxx_qt::bridge]
pub mod qobject {
    unsafe extern "C++" {
        include!("cxx-qt-lib/qstring.h");
        type QString = cxx_qt_lib::QString;
    }

    extern "RustQt" {
        #[qobject]
        #[qml_element]
        #[qml_singleton]
        /// JSON [{id, name, groups: [{name, count}], channels: [{id, name, logo, group, live}]}].
        /// `logo` is an http(s) URL or "".
        #[qproperty(QString, playlists)]
        #[qproperty(QString, recent)]
        #[qproperty(bool, busy)]
        /// Error of the last add or refresh; "" when fine.
        #[qproperty(QString, error)]
        type Streams = super::StreamsRust;

        /// A playlist was added (the sidebar switches to Streams).
        #[qsignal]
        fn added(self: Pin<&mut Streams>);

        /// Downloads (or reads) an M3U playlist and saves it.
        #[qinvokable]
        fn add(self: Pin<&mut Streams>, source: &QString);
        #[qinvokable]
        fn refresh(self: Pin<&mut Streams>, id: &QString);
        #[qinvokable]
        fn remove(self: Pin<&mut Streams>, id: &QString);
        #[qinvokable]
        fn rename(self: Pin<&mut Streams>, id: &QString, name: &QString);
        /// Plays channel `channel` with the whole playlist as the queue.
        #[qinvokable]
        fn play(self: Pin<&mut Streams>, id: &QString, channel: &QString);
    }

    impl cxx_qt::Threading for Streams {}
    impl cxx_qt::Initialize for Streams {}
}

pub struct StreamsRust {
    playlists: QString,
    recent: QString,
    busy: bool,
    error: QString,
    store: Store,
}

impl Default for StreamsRust {
    fn default() -> Self {
        Self {
            playlists: QString::from("[]"),
            recent: QString::from("[]"),
            busy: false,
            error: QString::default(),
            store: Store::load(paths::streams_file()),
        }
    }
}

static THREAD: OnceLock<CxxQtThread<qobject::Streams>> = OnceLock::new();

/// Imports a playlist from any thread. With `play_other`, a link that is not a channel list
/// (an HLS manifest) is played instead (AppModel.openLink).
pub fn import_later(source: String, play_other: bool) {
    if let Some(t) = THREAD.get() {
        let _ = t.queue(move |s| s.fetch(source, play_other, true));
    }
}

/// Logos come from the playlist: only web addresses are loaded, never local or resource files.
fn web_url(s: &Option<String>) -> &str {
    s.as_deref().filter(|u| {
        let l = u.to_ascii_lowercase();
        l.starts_with("https://") || l.starts_with("http://")
    }).unwrap_or("")
}

/// A channel's categories: playlists like iptv-org's put several in one group-title ("Animation;Kids").
fn categories(group: &Option<String>) -> Vec<&str> {
    group.as_deref().map_or_else(Vec::new, |g| g.split(';').map(str::trim).filter(|c| !c.is_empty()).collect())
}

/// "3TV (1080p) [Geo-blocked]" -> ("3TV", ["1080p", "Geo-blocked"]): trailing quality and note tags become badges.
fn split_tags(name: &str) -> (&str, Vec<&str>) {
    let mut rest = name.trim_end();
    let mut tags = Vec::new();
    loop {
        let (open, close) = match rest.chars().last() {
            Some(')') => ('(', ')'),
            Some(']') => ('[', ']'),
            _ => break,
        };
        let Some(start) = rest.rfind(open) else { break };
        let inner = rest[start + 1..rest.len() - close.len_utf8()].trim();
        // "(720p)" yes, "(Español)" or "(2)" in a real name no; [...] notes always.
        if start == 0 || (open == '(' && !(inner.ends_with('p') && inner[..inner.len() - 1].chars().all(|c| c.is_ascii_digit()) && inner.len() > 1)) {
            break;
        }
        // "[Not 24/7;Geo-blocked]" holds two notes.
        for t in inner.rsplit(';').map(str::trim).filter(|t| !t.is_empty()) {
            tags.insert(0, t);
        }
        rest = rest[..start].trim_end();
    }
    (rest, tags)
}

fn playlist_json(p: &Playlist) -> Value {
    let mut counts: Vec<(&str, usize)> = Vec::new();
    for c in &p.channels {
        for g in categories(&c.group) {
            match counts.iter_mut().find(|(n, _)| *n == g) {
                Some(e) => e.1 += 1,
                None => counts.push((g, 1)),
            }
        }
    }
    // Biggest first, so the useful categories top the guide's column.
    counts.sort_by(|a, b| b.1.cmp(&a.1).then_with(|| a.0.cmp(b.0)));
    let groups: Vec<Value> = counts.iter().map(|(n, c)| json!({"count": c, "name": n})).collect();
    let channels: Vec<Value> = p
        .channels
        .iter()
        .map(|c| {
            let (name, tags) = split_tags(&c.name);
            json!({"id": c.id.to_string(), "name": name, "tags": tags, "logo": web_url(&c.logo),
                   "groups": categories(&c.group), "live": c.live})
        })
        .collect();
    json!({"id": p.id.to_string(), "name": p.name, "groups": groups, "channels": channels, "updated": p.updated.timestamp_millis()})
}

impl cxx_qt::Initialize for qobject::Streams {
    fn initialize(self: Pin<&mut Self>) {
        let _ = THREAD.set(self.qt_thread());
        self.publish();
    }
}

impl qobject::Streams {
    fn publish(mut self: Pin<&mut Self>) {
        let all: Vec<Value> = self.rust().store.playlists().iter().map(playlist_json).collect();
        self.as_mut().set_playlists(QString::from(&Value::Array(all).to_string()));
        self.publish_last();
    }

    /// Channels played lately across playlists, newest first: [{playlist, channel}] (ids of the current download).
    /// Apart from `playlists` so playing does not resend every channel.
    fn publish_last(self: Pin<&mut Self>) {
        let mut recent: Vec<(i64, Value)> = Vec::new();
        for p in self.rust().store.playlists() {
            for r in &p.played {
                if let Some(c) = p.channels.iter().find(|c| c.url == r.url) {
                    recent.push((r.at.timestamp_millis(), json!({"playlist": p.id.to_string(), "channel": c.id.to_string()})));
                }
            }
        }
        recent.sort_by_key(|r| std::cmp::Reverse(r.0));
        let recent: Vec<Value> = recent.into_iter().take(12).map(|(_, v)| v).collect();
        self.set_recent(QString::from(&Value::Array(recent).to_string()));
    }

    fn id(id: &QString) -> Uuid {
        Uuid::parse_str(&id.to_string()).unwrap_or_default()
    }

    /// StreamStore.add: fetch, check, save (a playlist with the same source is updated).
    fn fetch(mut self: Pin<&mut Self>, source: String, play_other: bool, announce: bool) {
        self.as_mut().set_busy(true);
        let thread = self.qt_thread();
        crate::RT.spawn(async move {
            // Run in its own task so even a panic ends in an error (and clears `busy`).
            let s = source.clone();
            let r = crate::RT.spawn(async move { m3u::fetch(&s).await }).await;
            let r = r.unwrap_or_else(|e| Err(kinora_core::Error::Message(e.to_string())));
            let _ = thread.queue(move |mut s| {
                s.as_mut().set_busy(false);
                let r = match r {
                    // mpv opens every entry of a playlist it plays itself. From the web, mpv's own rules
                    // keep it to network streams; a file from this disk must pass ours. (mpv reads the
                    // file again: someone who can change files on this computer could swap it in between.)
                    Ok(text) if play_other && !m3u::is_channel_list(&text) && !m3u::is_remote(&source) && !m3u::local_playlist_ok(&text) => {
                        Err(kinora_core::Error::Message("This playlist points to places Kinora does not open (another computer or a special address).".into()))
                    }
                    Ok(text) if play_other && !m3u::is_channel_list(&text) => {
                        if let Some(t) = player::THREAD.get() {
                            let _ = t.queue(move |p| p.open_targets(vec![source]));
                        }
                        return;
                    }
                    Ok(text) => s.as_mut().rust_mut().store.add(&source, None, &text),
                    Err(e) => Err(e),
                };
                match r {
                    Ok(_) => {
                        s.as_mut().set_error(QString::default());
                        s.as_mut().publish();
                        if announce {
                            s.added();
                        }
                    }
                    Err(e) => s.set_error(QString::from(&e.to_string())),
                }
            });
        });
    }

    pub fn add(self: Pin<&mut Self>, source: &QString) {
        let source = player::normalize_target(source.to_string().trim());
        if !source.is_empty() {
            self.fetch(source, false, true);
        }
    }

    pub fn refresh(self: Pin<&mut Self>, id: &QString) {
        if let Some(p) = self.rust().store.playlist(Self::id(id)) {
            let source = p.source.clone();
            self.fetch(source, false, false);
        }
    }

    pub fn remove(mut self: Pin<&mut Self>, id: &QString) {
        self.as_mut().rust_mut().store.remove(Self::id(id));
        self.publish();
    }

    pub fn rename(mut self: Pin<&mut Self>, id: &QString, name: &QString) {
        let name = name.to_string();
        if !name.trim().is_empty() {
            self.as_mut().rust_mut().store.rename(Self::id(id), name.trim());
            self.publish();
        }
    }

    pub fn play(mut self: Pin<&mut Self>, id: &QString, channel: &QString) {
        let pid = Self::id(id);
        let Some(p) = self.rust().store.playlist(pid) else { return };
        let channel = Self::id(channel);
        // Checked again here (also done on add and load): a web playlist must not open local files.
        let remote = m3u::is_remote(&p.source);
        let channels: Vec<_> = p.channels.iter().filter(|c| m3u::allowed_channel(&c.url, remote)).collect();
        let Some(index) = channels.iter().position(|c| c.id == channel) else { return };
        let entries: Vec<Entry> = channels
            .iter()
            .map(|c| Entry { name: split_tags(&c.name).0.to_string(), target: c.url.clone(), start: 0.0, live: c.live, library: false })
            .collect();
        let url = channels[index].url.clone();
        if let Some(t) = player::THREAD.get() {
            let _ = t.queue(move |p| p.play_entries(entries, index, 0.0));
        }
        self.as_mut().rust_mut().store.played(pid, &url);
        self.publish_last();
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn view_fields_and_logo_schemes() {
        let text = "#EXTM3U\n#EXTINF:-1 tvg-logo=\"https://x/a.png\" group-title=\"News\",A\nhttp://a\n\
                    #EXTINF:-1 tvg-logo=\"file:///etc/passwd\" group-title=\"News\",B\nhttp://b\n\
                    #EXTINF:120 tvg-logo=\"qrc:/x.png\",C\nhttp://c\n";
        let p = Playlist {
            id: Uuid::new_v4(),
            name: "TV".into(),
            source: "s".into(),
            channels: m3u::parse(text),
            updated: Default::default(),
            played: Vec::new(),
        };
        let v = playlist_json(&p);
        assert_eq!(v["groups"], json!([{"name": "News", "count": 2}]));
        assert_eq!(v["channels"][0]["logo"], "https://x/a.png");
        assert_eq!(v["channels"][1]["logo"], "");
        assert_eq!(v["channels"][2]["logo"], "");
        assert_eq!(v["channels"][2]["live"], false);
    }

    #[test]
    fn categories_and_name_tags() {
        assert_eq!(categories(&Some("Animation;Kids; Music".into())), ["Animation", "Kids", "Music"]);
        assert_eq!(split_tags("3TV (1080p) [Geo-blocked]"), ("3TV", vec!["1080p", "Geo-blocked"]));
        assert_eq!(split_tags("3ABN English (720p)"), ("3ABN English", vec!["720p"]));
        assert_eq!(split_tags("CN [Not 24/7;Geo-blocked]"), ("CN", vec!["Not 24/7", "Geo-blocked"]));
        assert_eq!(split_tags("Canal (Español)"), ("Canal (Español)", vec![]));
        assert_eq!(split_tags("[Info]"), ("[Info]", vec![]));
    }
}
