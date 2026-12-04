//! "Start Kinora in the background when I log in": a Linux autostart entry, a Windows Run key or a
//! macOS LaunchAgent that starts Kinora with `--background`.
use std::path::{Path, PathBuf};

/// The program to start: on Linux the bundle's launcher script when there is one (it sets up Qt).
fn program() -> std::io::Result<PathBuf> {
    let exe = std::env::current_exe()?;
    if cfg!(target_os = "linux") {
        let launcher = exe.parent().and_then(Path::parent).map(|d| d.join("kinora"));
        if let Some(l) = launcher.filter(|l| l.is_file()) {
            return Ok(l);
        }
    }
    Ok(exe)
}

/// `~/.config/autostart/kinora.desktop`.
#[cfg_attr(not(target_os = "linux"), allow(dead_code))]
fn desktop_entry(program: &str) -> String {
    // Exec quoting (Desktop Entry spec): ", `, $ and \ are escaped with a backslash, and the
    // backslash itself again because the value is a string; `%` starts a field code, so it is `%%`.
    let mut quoted = String::new();
    for c in program.chars() {
        match c {
            '"' | '`' | '$' => quoted.push_str(&format!("\\\\{c}")),
            '\\' => quoted.push_str("\\\\\\\\"),
            '%' => quoted.push_str("%%"),
            c => quoted.push(c),
        }
    }
    format!(
        "[Desktop Entry]\nType=Application\nName=Kinora\nComment=Shares your library with your other devices\n\
         Exec=\"{quoted}\" --background\nIcon=kinora\nTerminal=false\nX-GNOME-Autostart-enabled=true\n"
    )
}

/// `~/Library/LaunchAgents/app.kinora.plist`.
#[cfg_attr(not(target_os = "macos"), allow(dead_code))]
fn launch_agent(program: &str) -> String {
    let p = program.replace('&', "&amp;").replace('<', "&lt;").replace('>', "&gt;");
    format!(
        r#"<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>Label</key>
    <string>app.kinora</string>
    <key>ProgramArguments</key>
    <array>
        <string>{p}</string>
        <string>--background</string>
    </array>
    <key>RunAtLoad</key>
    <true/>
</dict>
</plist>
"#
    )
}

/// Registers (or removes) the start at login.
pub fn set(on: bool) -> std::io::Result<()> {
    let program = program()?.to_string_lossy().into_owned();
    #[cfg(target_os = "linux")]
    {
        let file = dirs::config_dir().unwrap_or_default().join("autostart").join("kinora.desktop");
        if !on {
            return std::fs::remove_file(&file).or_else(|e| if e.kind() == std::io::ErrorKind::NotFound { Ok(()) } else { Err(e) });
        }
        std::fs::create_dir_all(file.parent().unwrap_or(Path::new(".")))?;
        std::fs::write(file, desktop_entry(&program))
    }
    #[cfg(target_os = "macos")]
    {
        let file = dirs::home_dir().unwrap_or_default().join("Library/LaunchAgents/app.kinora.plist");
        if !on {
            return std::fs::remove_file(&file).or_else(|e| if e.kind() == std::io::ErrorKind::NotFound { Ok(()) } else { Err(e) });
        }
        std::fs::create_dir_all(file.parent().unwrap_or(Path::new(".")))?;
        std::fs::write(file, launch_agent(&program))
    }
    #[cfg(windows)]
    {
        use std::os::windows::process::CommandExt;
        const KEY: &str = r"HKCU\Software\Microsoft\Windows\CurrentVersion\Run";
        let value = format!("\"{program}\" --background");
        let args: Vec<&str> = if on {
            vec!["add", KEY, "/v", "Kinora", "/t", "REG_SZ", "/d", &value, "/f"]
        } else {
            vec!["delete", KEY, "/v", "Kinora", "/f"]
        };
        // CREATE_NO_WINDOW: no console flashes up. Deleting a value that is not there fails; that is fine.
        let status = std::process::Command::new("reg.exe").args(&args).creation_flags(0x0800_0000).status()?;
        if on && !status.success() {
            return Err(std::io::Error::other("reg.exe could not add the Run value"));
        }
        Ok(())
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn entries_start_in_the_background() {
        let d = desktop_entry("/opt/My Apps/kinora/kinora");
        assert!(d.starts_with("[Desktop Entry]\nType=Application\n"), "{d}");
        assert!(d.contains("\nExec=\"/opt/My Apps/kinora/kinora\" --background\n"), "{d}");
        assert_eq!(desktop_entry("/a$b").lines().find(|l| l.starts_with("Exec=")), Some(r#"Exec="/a\\$b" --background"#));
        assert_eq!(desktop_entry("/opt/100%u/kinora").lines().find(|l| l.starts_with("Exec=")), Some(r#"Exec="/opt/100%%u/kinora" --background"#));
        let p = launch_agent("/Applications/Kinora & Co.app/Contents/MacOS/kinora");
        assert!(p.contains("<string>app.kinora</string>"), "{p}");
        assert!(p.contains("<string>/Applications/Kinora &amp; Co.app/Contents/MacOS/kinora</string>\n        <string>--background</string>"), "{p}");
        assert!(p.contains("<key>RunAtLoad</key>\n    <true/>"), "{p}");
    }
}
