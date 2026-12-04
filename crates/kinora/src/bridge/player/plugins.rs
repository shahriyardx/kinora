//! Plugins (mpv scripts): loading newly enabled ones while Kinora runs, and the messages they send
//! Kinora with `script-message kinora-…` (documented in plugins/llms.txt).

use super::*;

impl qobject::Player {
    pub fn load_plugins(mut self: Pin<&mut Self>) -> bool {
        let enabled = plugin_paths();
        let new: Vec<String> = enabled.iter().filter(|p| !self.rust().scripts.contains(p)).cloned().collect();
        for p in new {
            self.cmd(&["load-script", &p]);
            self.as_mut().rust_mut().scripts.push(p);
        }
        let any = !self.rust().scripts.is_empty();
        self.as_mut().set_plugins(any);
        self.rust().scripts.iter().any(|p| !enabled.contains(p))
    }

    /// `kinora-toast <text> [icon]`, `kinora-menu <id> <label> [yes|no]`, `kinora-menu-remove <id>`.
    /// Other script messages are between scripts and ignored here.
    pub(super) fn plugin_message(mut self: Pin<&mut Self>, args: &[String]) {
        let args: Vec<&str> = args.iter().map(String::as_str).collect();
        match args.as_slice() {
            ["kinora-toast", text, rest @ ..] => {
                let icon = rest.first().copied().unwrap_or("puzzle");
                self.toast(&QString::from(*text), &QString::from(icon));
            }
            ["kinora-menu", id, label, rest @ ..] => {
                let checked = match rest.first() {
                    Some(&"yes") => serde_json::Value::Bool(true),
                    Some(&"no") => serde_json::Value::Bool(false),
                    _ => serde_json::Value::Null,
                };
                let item = serde_json::json!({"id": id, "label": label, "checked": checked});
                let menu = &mut self.as_mut().rust_mut().get_mut().menu;
                match menu.iter_mut().find(|m| m["id"] == *id) {
                    Some(m) => *m = item,
                    None => menu.push(item),
                }
                self.publish_menu();
            }
            ["kinora-menu-remove", id] => {
                self.as_mut().rust_mut().get_mut().menu.retain(|m| m["id"] != *id);
                self.publish_menu();
            }
            _ => {}
        }
    }

    fn publish_menu(mut self: Pin<&mut Self>) {
        let json = serde_json::Value::Array(self.rust().menu.clone()).to_string();
        self.as_mut().set_plugin_menu(QString::from(&json));
    }
}
