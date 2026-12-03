//! Discover (TMDB trending and search) and the Wishlist (port of DiscoverView.swift and Wishlist.swift).
use super::settings::settings;
use core::pin::Pin;
use cxx_qt::{CxxQtType, Threading};
use cxx_qt_lib::QString;
use kinora_core::library::models::{Kind, WishItem};
use kinora_core::services::tmdb::{SearchResult, Tmdb};
use kinora_core::{paths, library::wishlist::Wishlist};
use serde_json::{Value, json};
use std::collections::HashMap;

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
        /// JSON [{id, kind, name, year, overview, rating, poster}]; `poster` is an https URL or "".
        #[qproperty(QString, movies)]
        #[qproperty(QString, shows)]
        #[qproperty(bool, loading)]
        /// Error of the last load; "" when fine.
        #[qproperty(QString, error)]
        /// JSON of the saved titles (wishlist.json fields plus `id`, e.g. "movie-603").
        #[qproperty(QString, wishlist)]
        /// JSON {key, genres, cast} for the detail sheet; key is "kind-id".
        #[qproperty(QString, detail)]
        type Discover = super::DiscoverRust;

        /// Trending titles for "", else search results for `query` (movies and series at once).
        #[qinvokable]
        fn load(self: Pin<&mut Discover>, query: &QString);
        /// Fills `detail` with genres and cast of a title from the last results.
        #[qinvokable]
        #[cxx_name = "wantDetail"]
        fn want_detail(self: Pin<&mut Discover>, kind: &QString, id: i64);
        #[qinvokable]
        #[cxx_name = "addWish"]
        fn add_wish(self: Pin<&mut Discover>, kind: &QString, id: i64);
        #[qinvokable]
        #[cxx_name = "removeWish"]
        fn remove_wish(self: Pin<&mut Discover>, kind: &QString, id: i64);
    }

    impl cxx_qt::Threading for Discover {}
    impl cxx_qt::Initialize for Discover {}
}

pub struct DiscoverRust {
    movies: QString,
    shows: QString,
    loading: bool,
    error: QString,
    wishlist: QString,
    detail: QString,

    store: Wishlist,
    /// Results shown now, to add them to the wishlist.
    results: HashMap<(Kind, i64), SearchResult>,
    /// Only the newest load is shown.
    run: u64,
}

impl Default for DiscoverRust {
    fn default() -> Self {
        Self {
            movies: QString::from("[]"),
            shows: QString::from("[]"),
            loading: false,
            error: QString::default(),
            wishlist: QString::from("[]"),
            detail: QString::from("{}"),
            store: Wishlist::load(paths::wishlist_file()),
            results: HashMap::new(),
            run: 0,
        }
    }
}

fn tmdb() -> Tmdb {
    let s = settings();
    Tmdb::new(&s.tmdb_key, &s.tmdb_language, paths::images_dir())
}

fn kind(k: &QString) -> Kind {
    if k.to_string() == "series" { Kind::Series } else { Kind::Movie }
}

/// A TMDB image URL; paths start with "/" and the fixed https prefix keeps images on TMDB's server.
fn image(path: Option<&str>, size: &str) -> String {
    path.filter(|p| p.starts_with('/')).map(|p| format!("https://image.tmdb.org/t/p/{size}{p}")).unwrap_or_default()
}

fn result_json(r: &SearchResult, kind: Kind) -> Value {
    // TMDB paths start with "/"; the fixed https prefix keeps posters on TMDB's image server.
    let poster = r.poster_path.as_deref().filter(|p| p.starts_with('/')).map(|p| format!("https://image.tmdb.org/t/p/w342{p}"));
    json!({
        "id": r.id, "kind": kind.as_str(), "name": r.display_name(), "year": r.year(),
        "overview": r.overview.clone().unwrap_or_default(), "rating": r.vote_average.filter(|v| *v > 0.0),
        "poster": poster.unwrap_or_default(),
    })
}

impl cxx_qt::Initialize for qobject::Discover {
    fn initialize(self: Pin<&mut Self>) {
        self.publish_wishlist();
    }
}

impl qobject::Discover {
    fn publish_wishlist(self: Pin<&mut Self>) {
        let all: Vec<Value> = self
            .rust()
            .store
            .items()
            .iter()
            .map(|w| {
                let mut v = serde_json::to_value(w).unwrap_or_default();
                v["id"] = w.id().into();
                v
            })
            .collect();
        self.set_wishlist(QString::from(&Value::Array(all).to_string()));
    }

    pub fn load(mut self: Pin<&mut Self>, query: &QString) {
        let query = query.to_string().trim().to_owned();
        let tmdb = tmdb();
        if !tmdb.has_key() {
            return;
        }
        let run = {
            let mut r = self.as_mut().rust_mut();
            r.run += 1;
            r.run
        };
        self.as_mut().set_loading(true);
        let thread = self.qt_thread();
        crate::RT.spawn(async move {
            let list = |kind| {
                let (tmdb, query) = (tmdb.clone(), query.clone());
                async move { if query.is_empty() { tmdb.trending(kind).await } else { tmdb.search(&query, kind, None).await } }
            };
            let (m, s) = tokio::join!(list(Kind::Movie), list(Kind::Series));
            let _ = thread.queue(move |mut d| {
                if d.rust().run != run {
                    return;
                }
                d.as_mut().set_loading(false);
                match (m, s) {
                    (Ok(m), Ok(s)) => {
                        let mut r = d.as_mut().rust_mut();
                        r.results = m.iter().map(|x| ((Kind::Movie, x.id), x.clone())).collect();
                        r.results.extend(s.iter().map(|x| ((Kind::Series, x.id), x.clone())));
                        let movies: Vec<Value> = m.iter().map(|x| result_json(x, Kind::Movie)).collect();
                        let shows: Vec<Value> = s.iter().map(|x| result_json(x, Kind::Series)).collect();
                        d.as_mut().set_movies(QString::from(&Value::Array(movies).to_string()));
                        d.as_mut().set_shows(QString::from(&Value::Array(shows).to_string()));
                        d.set_error(QString::default());
                    }
                    (Err(e), _) | (_, Err(e)) => d.set_error(QString::from(&e.to_string())),
                }
            });
        });
    }

    pub fn want_detail(mut self: Pin<&mut Self>, kind_name: &QString, id: i64) {
        let k = kind(kind_name);
        let key = format!("{}-{id}", k.as_str());
        self.as_mut().set_detail(QString::from(&json!({"key": key}).to_string()));
        let tmdb = tmdb();
        let thread = self.qt_thread();
        crate::RT.spawn(async move {
            let d = match tmdb.full_detail(id, k).await {
                Ok(d) => d,
                Err(e) => return eprintln!("discover detail {key}: {e}"),
            };
            let trailer = d.trailer();
            let credits = d.credits.clone();
            let cast: Vec<Value> = credits.as_ref().map(|c| c.cast.as_slice()).unwrap_or_default().iter().take(16)
                .map(|p| json!({"name": p.name, "character": p.character, "photo": image(p.profile_path.as_deref(), "w185")}))
                .collect();
            let crew = |jobs: &[&str]| -> Vec<String> {
                let mut out: Vec<String> = Vec::new();
                for p in credits.as_ref().map(|c| c.crew.as_slice()).unwrap_or_default() {
                    if p.job.as_deref().is_some_and(|j| jobs.contains(&j)) && !out.contains(&p.name) {
                        out.push(p.name.clone());
                    }
                }
                out.truncate(3);
                out
            };
            let directors = if k == Kind::Series { d.created_by.iter().map(|p| p.name.clone()).take(3).collect() } else { crew(&["Director"]) };
            let writers = crew(&["Screenplay", "Writer", "Story", "Novel"]);
            let recs: Vec<SearchResult> = d.recommendations.clone().map(|p| p.results).unwrap_or_default().into_iter().take(18).collect();
            let region = d.providers.as_ref().and_then(|p| p.results.get(tmdb.region())).cloned().unwrap_or_default();
            let mut providers: Vec<Value> = Vec::new();
            for (how, list) in [("Stream", &region.flatrate), ("Free", &region.free), ("Free with ads", &region.ads), ("Rent", &region.rent), ("Buy", &region.buy)] {
                for p in list {
                    if !providers.iter().any(|v| v["name"] == p.provider_name.as_str()) {
                        providers.push(json!({"name": p.provider_name, "logo": image(p.logo_path.as_deref(), "w92"), "how": how}));
                    }
                }
            }
            let runtime = d.runtime.filter(|m| *m > 0).or(d.episode_run_time.first().copied());
            let genres: Vec<String> = d.genres.clone().unwrap_or_default().into_iter().map(|g| g.name).collect();
            let date = d.release_date.clone().or(d.first_air_date.clone()).unwrap_or_default();
            let v = json!({
                "key": key, "genres": genres, "cast": cast, "trailer": trailer,
                "directors": directors, "writers": writers,
                "tagline": d.tagline.clone().filter(|t| !t.is_empty()), "status": d.status, "date": date,
                "runtime": runtime, "seasons": d.number_of_seasons, "episodes": d.number_of_episodes,
                "rating": d.vote_average.filter(|v| *v > 0.0), "votes": d.vote_count,
                "overview": d.overview.clone().unwrap_or_default(),
                "backdrop": image(d.backdrop_path.as_deref(), "w1280"), "poster": image(d.poster_path.as_deref(), "w500"),
                "recommendations": recs.iter().map(|r| result_json(r, k)).collect::<Vec<_>>(),
                "providers": providers, "providersLink": region.link, "region": tmdb.region(),
            });
            let _ = thread.queue(move |mut q| {
                // Similar titles can be added to the wishlist like search results.
                for r in recs {
                    q.as_mut().rust_mut().results.insert((k, r.id), r);
                }
                q.set_detail(QString::from(&v.to_string()));
            });
        });
    }

    /// Wishlist.add: saves the poster to disk first so the wishlist works offline.
    pub fn add_wish(self: Pin<&mut Self>, kind_name: &QString, id: i64) {
        let k = kind(kind_name);
        let Some(r) = self.rust().results.get(&(k, id)).cloned() else { return };
        let tmdb = tmdb();
        let thread = self.qt_thread();
        crate::RT.spawn(async move {
            let poster = tmdb.download_image(r.poster_path.as_deref(), "w500").await;
            let _ = thread.queue(move |mut d| {
                d.as_mut().rust_mut().store.add(WishItem::from_result(&r, k, poster));
                d.publish_wishlist();
            });
        });
    }

    pub fn remove_wish(mut self: Pin<&mut Self>, kind_name: &QString, id: i64) {
        self.as_mut().rust_mut().store.remove(id, kind(kind_name));
        self.publish_wishlist();
    }
}
