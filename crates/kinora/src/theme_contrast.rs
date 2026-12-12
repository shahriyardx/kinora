//! Checks the colours of every theme in qml/Theme.qml against docs/themes-design.md ("The themes").
use serde_json::{Map, Value};

const THEME_QML: &str = include_str!("../qml/Theme.qml");
/// Ambient's background: the player keeps it in every theme.
const PLAYER_BG: &str = "#0b141b";

fn themes() -> Map<String, Value> {
    let begin = "// themes:begin";
    let start = THEME_QML.find(begin).expect("Theme.qml has no `// themes:begin` line") + begin.len();
    let end = THEME_QML.find("// themes:end").expect("Theme.qml has no `// themes:end` line");
    serde_json::from_str(&THEME_QML[start..end]).expect("the themes block in Theme.qml is strict JSON")
}

fn luminance(hex: &str) -> f64 {
    let v = u32::from_str_radix(hex.trim_start_matches('#'), 16).unwrap_or_else(|_| panic!("bad colour {hex}"));
    let channel = |shift: u32| {
        let c = ((v >> shift) & 0xff) as f64 / 255.0;
        if c <= 0.03928 { c / 12.92 } else { ((c + 0.055) / 1.055).powf(2.4) }
    };
    0.2126 * channel(16) + 0.7152 * channel(8) + 0.0722 * channel(0)
}

/// WCAG contrast ratio, 1 to 21.
fn contrast(a: &str, b: &str) -> f64 {
    let (a, b) = (luminance(a), luminance(b));
    (a.max(b) + 0.05) / (a.min(b) + 0.05)
}

#[test]
fn the_ten_themes_are_there() {
    let all = themes();
    let mut ids: Vec<&str> = all.keys().map(String::as_str).collect();
    ids.sort();
    let mut want = ["ambient", "midnight", "ember", "forest", "plum", "rose", "slate", "daylight", "paper", "mint"];
    want.sort();
    assert_eq!(ids, want);
    for (id, t) in &all {
        assert!(t["name"].is_string(), "{id}: no name");
        assert!(t["light"].is_boolean(), "{id}: no light");
    }
    let mut light: Vec<&str> = all.iter().filter(|(_, t)| t["light"] == true).map(|(id, _)| id.as_str()).collect();
    light.sort();
    assert_eq!(light, ["daylight", "mint", "paper"]);
}

/// Settings shows the themes in the table's order. QML sorts an object's keys, so the order is a
/// separate list in Theme.qml.
#[test]
fn settings_order_is_the_table_order() {
    let line = THEME_QML.lines().find(|l| l.contains("property var order:")).expect("Theme.qml has no `order` list");
    let list = &line[line.find('[').expect("order is not a list")..=line.rfind(']').expect("order is not a list")];
    let order: Vec<String> = serde_json::from_str(list).expect("order is a JSON list of ids");
    assert_eq!(order, ["ambient", "midnight", "ember", "forest", "plum", "rose", "slate", "daylight", "paper", "mint"]);
}

#[test]
fn every_colour_pair_is_readable() {
    let mut bad = Vec::new();
    for (id, t) in themes() {
        let c = |k: &str| t[k].as_str().unwrap_or_else(|| panic!("{id}: no {k}")).to_string();
        for bg in ["bg", "side"] {
            for (k, min) in [("text", 7.0), ("soft", 4.5), ("muted", 4.5), ("dim", 3.0), ("accent", 3.0)] {
                let r = contrast(&c(k), &c(bg));
                if r < min {
                    bad.push(format!("{id}: {k} on {bg} = {r:.2}, needs {min}"));
                }
            }
        }
        let r = contrast(&c("onAccent"), &c("accent"));
        if r < 4.5 {
            bad.push(format!("{id}: onAccent on accent = {r:.2}, needs 4.5"));
        }
        let r = contrast(&c("accent"), PLAYER_BG);
        if r < 3.0 {
            bad.push(format!("{id}: accent in the player = {r:.2}, needs 3"));
        }
    }
    assert!(bad.is_empty(), "{}", bad.join("\n"));
}
