//! Compress: a smaller copy of a video, made by the bundled `ffmpeg`. The picture is re-encoded
//! (AV1 on the processor, or H.265 on the graphics card); every audio track, subtitle and font is
//! copied as it is. The copy is "<name> (compressed).mkv" next to the original, written as
//! "….mkv.part" until it is complete.
use crate::{Result, msg};
use serde::Serialize;
use std::io::{BufRead, BufReader, Read};
use std::path::{Path, PathBuf};
use std::process::{Command, Stdio};
use std::sync::Arc;
use std::sync::atomic::{AtomicBool, Ordering};

/// How small: the three choices of the Compress window.
#[derive(Clone, Copy, Debug, PartialEq)]
pub enum Level {
    Smallest,
    Balanced,
    Best,
}

impl Level {
    pub const ALL: [Level; 3] = [Level::Smallest, Level::Balanced, Level::Best];

    pub fn parse(s: &str) -> Level {
        match s {
            "smallest" => Level::Smallest,
            "best" => Level::Best,
            _ => Level::Balanced,
        }
    }
}

/// What the Compress window shows about a file before it starts.
#[derive(Clone, Debug, Default, Serialize)]
pub struct Info {
    pub size: u64,
    /// Seconds (0 when ffmpeg does not know).
    pub duration: f64,
    /// The picture's codec as ffmpeg names it ("h264", "hevc", "av1", …).
    pub codec: String,
    pub width: u32,
    pub height: u32,
    /// Kilobits per second of all audio tracks together (a guess where ffmpeg gives none).
    pub audio_kbps: f64,
    /// How many audio tracks it has.
    #[serde(skip)]
    pub audio: usize,
    /// Which video stream is the picture (its number among the video streams; cover art is skipped).
    #[serde(skip)]
    pub video: usize,
    /// The container as ffmpeg names it ("matroska,webm", "mov,mp4,m4a,3gp,3g2,mj2", …).
    #[serde(skip)]
    pub format: String,
    /// The subtitle codecs, in order (mov_text cannot go into an .mkv as it is).
    #[serde(skip)]
    pub subtitles: Vec<String>,
}

impl Info {
    /// A modern codec already: a new copy gains little.
    pub fn efficient(&self) -> bool {
        matches!(self.codec.as_str(), "hevc" | "av1" | "vp9")
    }

    fn video_kbps(&self) -> f64 {
        if self.duration <= 0.0 {
            return 0.0;
        }
        let total = self.size as f64 * 8.0 / self.duration / 1000.0;
        (total - self.audio_kbps).max(total * 0.3)
    }

    /// The expected size of the copy in bytes (0 when the length is unknown).
    // ponytail: a rule of thumb (a share of the old bitrate, capped by picture size); the real size
    // shows while it runs. Upgrade path: encode a few seconds and measure.
    pub fn estimate(&self, level: Level, hardware: bool) -> u64 {
        if self.duration <= 0.0 {
            return 0;
        }
        let (share, cap_1080p) = match level {
            Level::Smallest => (0.25, 1200.0),
            Level::Balanced => (0.40, 2000.0),
            Level::Best => (0.60, 3500.0),
        };
        let share = if self.efficient() { (share * 2.4_f64).min(0.95) } else { share };
        let pixels = (f64::from(self.width) * f64::from(self.height)).max(1.0) / (1920.0 * 1080.0);
        let cap = cap_1080p * pixels.max(0.15);
        // The graphics card's H.265 needs about 40% more for the same look.
        let video = (self.video_kbps() * share).min(cap) * if hardware { 1.4 } else { 1.0 };
        let bytes = (video + self.audio_kbps) * 1000.0 / 8.0 * self.duration * 1.01;
        (bytes as u64).min(self.size)
    }

    /// Worth it: the Balanced copy would be at least 15% smaller and the codec is an old one.
    pub fn worth_it(&self) -> bool {
        !self.efficient() && (self.duration <= 0.0 || self.estimate(Level::Balanced, false) < self.size * 85 / 100)
    }
}

/// Reads `ffmpeg -i`'s description of a file (its stderr) into an `Info`.
pub fn parse_probe(text: &str, size: u64) -> Info {
    let mut info = Info { size, ..Info::default() };
    let (mut videos, mut audio_known, mut audio_unknown) = (0, 0.0, 0);
    for line in text.lines().map(str::trim) {
        // Only the first: a file name or a tag cannot add a second one in front of it.
        if let Some(rest) = line.strip_prefix("Input #0, ").filter(|_| info.format.is_empty()) {
            info.format = rest.split(", from ").next().unwrap_or("").to_string();
            continue;
        }
        if let Some(rest) = line.strip_prefix("Duration: ") {
            info.duration = parse_duration(rest.split(',').next().unwrap_or("")).unwrap_or(0.0);
            continue;
        }
        if !line.starts_with("Stream #") {
            continue;
        }
        if let Some(desc) = after(line, "Video: ") {
            if !line.contains("(attached pic)") && info.codec.is_empty() {
                info.codec = first_word(desc);
                info.video = videos;
                if let Some((w, h)) = desc.split([',', ' ']).find_map(resolution) {
                    (info.width, info.height) = (w, h);
                }
            }
            videos += 1;
        } else if let Some(desc) = after(line, "Audio: ") {
            info.audio += 1;
            let kbps = desc.find(" kb/s").and_then(|end| desc[..end].rsplit([',', ' ']).next()?.parse::<f64>().ok());
            match kbps {
                Some(kbps) => audio_known += kbps,
                None => audio_unknown += 1,
            }
        } else if let Some(desc) = after(line, "Subtitle: ") {
            info.subtitles.push(first_word(desc));
        }
    }
    // ponytail: a track ffmpeg gives no bitrate for counts as 192 kb/s (typical film audio).
    info.audio_kbps = audio_known + 192.0 * f64::from(audio_unknown);
    info
}

fn after<'a>(line: &'a str, key: &str) -> Option<&'a str> {
    line.find(key).map(|i| &line[i + key.len()..])
}

fn first_word(s: &str) -> String {
    s.split([' ', ',']).next().unwrap_or("").to_string()
}

fn resolution(s: &str) -> Option<(u32, u32)> {
    let (w, h) = s.split_once('x')?;
    Some((w.parse().ok()?, h.parse().ok()?))
}

fn parse_duration(s: &str) -> Option<f64> {
    let mut parts = s.trim().split(':');
    let h: f64 = parts.next()?.parse().ok()?;
    let m: f64 = parts.next()?.parse().ok()?;
    let sec: f64 = parts.next()?.parse().ok()?;
    Some(h * 3600.0 + m * 60.0 + sec)
}

/// `ffmpeg` next to the executable, then `<exe dir>/../helper/`, then `$KINORA_FFMPEG`, then the PATH
/// (a development build). None: Compress is not offered.
pub fn find_ffmpeg() -> Option<PathBuf> {
    let name = format!("ffmpeg{}", std::env::consts::EXE_SUFFIX);
    let exe_dir = std::env::current_exe().ok().and_then(|e| e.parent().map(Path::to_path_buf));
    let mut candidates: Vec<PathBuf> =
        exe_dir.iter().flat_map(|d| [d.join(&name), d.join("..").join("helper").join(&name)]).collect();
    candidates.extend(std::env::var_os("KINORA_FFMPEG").map(PathBuf::from));
    if let Some(found) = candidates.into_iter().find(|p| p.is_file()) {
        return Some(found);
    }
    if cfg!(debug_assertions) || std::env::var_os("KINORA_FFMPEG_FROM_PATH").is_some() {
        let path = std::env::var_os("PATH")?;
        return std::env::split_paths(&path).map(|d| d.join(&name)).find(|p| p.is_file());
    }
    None
}

fn command(ffmpeg: &Path) -> Command {
    let mut cmd = Command::new(ffmpeg);
    cmd.stdin(Stdio::null());
    #[cfg(windows)]
    {
        use std::os::windows::process::CommandExt;
        cmd.creation_flags(0x0800_0000); // CREATE_NO_WINDOW
    }
    cmd
}

/// The only containers ffmpeg may open (enforced by ffmpeg itself): ones that hold the video.
/// Anything else, such as a playlist named like a video, could point ffmpeg at other files.
const CONTAINERS: &str = "matroska,mov,avi,mpegts,flv,asf,mpeg,ogg,rm";

/// A local file for ffmpeg: only the file protocol, only those containers, and the path can never
/// be read as a URL.
fn input(path: &Path) -> Vec<String> {
    let mut a: Vec<String> = ["-protocol_whitelist", "file", "-format_whitelist", CONTAINERS, "-i"].map(String::from).to_vec();
    a.push(format!("file:{}", path.display()));
    a
}

/// Describes `path` (runs `ffmpeg -i`, which reads only the file's header).
pub fn probe(ffmpeg: &Path, path: &Path) -> Result<Info> {
    let size = std::fs::metadata(path)?.len();
    let out = command(ffmpeg).arg("-hide_banner").args(input(path)).stdout(Stdio::null()).output()?;
    let info = parse_probe(&String::from_utf8_lossy(&out.stderr), size);
    if info.codec.is_empty() {
        return Err(msg("This file has no picture Kinora can compress."));
    }
    Ok(info)
}

/// The graphics card encoders to try, best first.
const HARDWARE: &[&str] = if cfg!(target_os = "macos") {
    &["hevc_videotoolbox"]
} else if cfg!(windows) {
    &["hevc_nvenc", "hevc_qsv", "hevc_amf"]
} else {
    &["hevc_nvenc", "hevc_vaapi"]
};

const VAAPI_DEVICE: &str = "/dev/dri/renderD128";

/// The first graphics card encoder that works here (each is tried on a tiny made-up picture).
pub fn detect_hardware(ffmpeg: &Path) -> Option<&'static str> {
    HARDWARE.iter().copied().find(|enc| {
        let mut cmd = command(ffmpeg);
        cmd.args(["-hide_banner", "-loglevel", "error"]);
        if *enc == "hevc_vaapi" {
            cmd.args(["-vaapi_device", VAAPI_DEVICE]);
        }
        cmd.args(["-f", "lavfi", "-i", "color=c=black:s=640x360:d=0.2"]);
        if *enc == "hevc_vaapi" {
            cmd.args(["-vf", "format=nv12,hwupload"]);
        }
        cmd.args(["-c:v", enc, "-frames:v", "3", "-f", "null", "-"]).stdout(Stdio::null()).stderr(Stdio::null());
        cmd.status().is_ok_and(|s| s.success())
    })
}

/// "<name> (compressed).mkv" next to `input`, or "(compressed 2)" and up when that is taken.
pub fn output_path(input: &Path) -> PathBuf {
    let stem = input.file_stem().map_or_else(|| "video".into(), |s| s.to_string_lossy().into_owned());
    let dir = input.parent().unwrap_or(Path::new("."));
    (1..)
        .map(|n| {
            let tag = if n == 1 { "compressed".to_string() } else { format!("compressed {n}") };
            dir.join(format!("{stem} ({tag}).mkv"))
        })
        .find(|p| !p.exists() && !part_path(p).exists())
        .unwrap_or_else(|| dir.join(format!("{stem} (compressed).mkv")))
}

/// Where the copy is written until it is complete.
pub fn part_path(output: &Path) -> PathBuf {
    PathBuf::from(format!("{}.part", output.display()))
}

/// ffmpeg's arguments: `encoder` None is AV1 on the processor, else a graphics card encoder.
pub fn args(input: &Path, part: &Path, info: &Info, level: Level, encoder: Option<&str>) -> Vec<String> {
    let mut a: Vec<String> = ["-hide_banner", "-nostdin", "-y", "-loglevel", "error"].map(String::from).to_vec();
    if encoder == Some("hevc_vaapi") {
        a.extend(["-vaapi_device".into(), VAAPI_DEVICE.into()]);
    }
    a.extend(self::input(input));
    let v = info.video;
    a.extend(
        ["-map", &format!("0:v:{v}"), "-map", "0:a?", "-map", "0:s?", "-map", "0:t?", "-c", "copy"].map(String::from),
    );
    // mov_text (MP4 subtitles) cannot go into an .mkv as it is; as SRT it keeps its text.
    for (n, codec) in info.subtitles.iter().enumerate() {
        if codec == "mov_text" {
            a.extend([format!("-c:s:{n}"), "srt".into()]);
        }
    }
    let pick = |s: &str, b: &str, q: &str| match level {
        Level::Smallest => s.to_string(),
        Level::Balanced => b.to_string(),
        Level::Best => q.to_string(),
    };
    let enc: Vec<String> = match encoder {
        None => vec![
            "libsvtav1".into(),
            "-preset".into(),
            "8".into(),
            "-crf".into(),
            pick("40", "33", "27"),
            "-pix_fmt".into(),
            "yuv420p10le".into(),
        ],
        Some("hevc_nvenc") => {
            vec!["hevc_nvenc".into(), "-preset".into(), "p5".into(), "-rc".into(), "vbr".into(), "-cq".into(), pick("32", "28", "24"), "-b:v".into(), "0".into()]
        }
        Some("hevc_vaapi") => vec!["hevc_vaapi".into(), "-rc_mode".into(), "CQP".into(), "-qp".into(), pick("32", "27", "23")],
        Some("hevc_qsv") => vec!["hevc_qsv".into(), "-global_quality".into(), pick("30", "26", "22")],
        Some("hevc_amf") => vec!["hevc_amf".into(), "-rc".into(), "cqp".into(), "-qp_i".into(), pick("32", "27", "23"), "-qp_p".into(), pick("32", "27", "23")],
        Some(other) => vec![other.into(), "-q:v".into(), pick("45", "58", "70")], // hevc_videotoolbox: higher is better
    };
    a.push("-c:v:0".into());
    a.extend(enc);
    if encoder == Some("hevc_vaapi") {
        a.extend(["-filter:v:0".into(), "format=nv12,hwupload".into()]);
    }
    // Sparse subtitle tracks must not stall the copy; progress comes on stdout.
    a.extend(["-max_muxing_queue_size", "4096", "-f", "matroska", "-progress", "pipe:1", "-nostats"].map(String::from));
    a.push(format!("file:{}", part.display()));
    a
}

/// Runs ffmpeg with `args` until it finishes, `stop` is set (Err "stopped"), or it fails.
/// `progress` gets (0–1, bytes written so far).
pub fn run(ffmpeg: &Path, args: &[String], duration: f64, stop: &Arc<AtomicBool>, mut progress: impl FnMut(f64, u64)) -> Result<()> {
    let mut child = command(ffmpeg).args(args).stdout(Stdio::piped()).stderr(Stdio::piped()).spawn()?;
    let mut stderr = child.stderr.take().expect("piped");
    let errors = std::thread::spawn(move || {
        let mut s = String::new();
        let _ = stderr.read_to_string(&mut s);
        s
    });
    let (mut at, mut bytes) = (0.0, 0);
    for line in BufReader::new(child.stdout.take().expect("piped")).lines() {
        if stop.load(Ordering::Relaxed) {
            let _ = child.kill();
            let _ = child.wait();
            return Err(msg("stopped"));
        }
        let Ok(line) = line else { break };
        if let Some(us) = line.strip_prefix("out_time_us=").and_then(|v| v.parse::<f64>().ok()) {
            at = us / 1e6;
        } else if let Some(b) = line.strip_prefix("total_size=").and_then(|v| v.parse().ok()) {
            bytes = b;
        } else if line.starts_with("progress=") && duration > 0.0 {
            progress((at / duration).clamp(0.0, 1.0), bytes);
        }
    }
    let status = child.wait()?;
    if stop.load(Ordering::Relaxed) {
        return Err(msg("stopped"));
    }
    if !status.success() {
        let text = errors.join().unwrap_or_default();
        let last = text.lines().rev().find(|l| !l.trim().is_empty()).unwrap_or("ffmpeg stopped with an error.");
        return Err(msg(format!("Could not compress: {last}")));
    }
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;

    const MKV: &str = "Input #0, matroska,webm, from 'Big Film (2021).mkv':
  Duration: 02:05:00.00, start: 0.000000, bitrate: 3200 kb/s
  Stream #0:0(eng): Video: h264 (High), yuv420p(progressive), 1920x1080 [SAR 1:1 DAR 16:9], 23.98 fps, 23.98 tbr, 1k tbn (default)
  Stream #0:1(eng): Audio: aac (LC), 48000 Hz, 5.1, fltp, 384 kb/s (default)
  Stream #0:2(fre): Audio: ac3, 48000 Hz, stereo, fltp (default)
  Stream #0:3(eng): Subtitle: subrip
  Stream #0:4: Video: mjpeg (Baseline), yuvj420p(pc), 600x900, 90k tbr (attached pic)
  Stream #0:5: Attachment: ttf
";

    #[test]
    fn reads_the_picture_audio_and_subtitles() {
        let i = parse_probe(MKV, 3_000_000_000);
        assert_eq!(i.codec, "h264");
        assert_eq!((i.width, i.height, i.video), (1920, 1080, 0));
        assert_eq!(i.duration, 7500.0);
        assert_eq!(i.audio_kbps, 384.0 + 192.0);
        assert_eq!(i.subtitles, ["subrip"]);
        assert!(!i.efficient() && i.worth_it());
    }

    #[test]
    fn estimates_shrink_by_level_and_never_exceed_the_file() {
        let i = parse_probe(MKV, 3_000_000_000);
        let [s, b, q] = Level::ALL.map(|l| i.estimate(l, false));
        assert!(s < b && b < q && q < i.size, "{s} {b} {q}");
        assert!(i.estimate(Level::Best, true) > q);
        let unknown = Info { duration: 0.0, ..i };
        assert_eq!(unknown.estimate(Level::Balanced, false), 0);
    }

    #[test]
    fn modern_codecs_and_cover_art_first() {
        let text = "  Duration: 00:48:00.00, start: 0.0, bitrate: 3000 kb/s
  Stream #0:0: Video: mjpeg, yuvj420p, 600x900 (attached pic)
  Stream #0:1: Video: hevc (Main 10), yuv420p10le(tv), 3840x2160, 24 fps";
        let i = parse_probe(text, 1_100_000_000);
        assert_eq!((i.codec.as_str(), i.video, i.width), ("hevc", 1, 3840));
        assert!(i.efficient() && !i.worth_it());
    }

    #[test]
    fn arguments_copy_every_track_and_fix_mp4_subtitles() {
        let mut i = parse_probe(MKV, 3_000_000_000);
        i.subtitles = vec!["subrip".into(), "mov_text".into()];
        let a = args(Path::new("/m/in.mp4"), Path::new("/m/out.mkv.part"), &i, Level::Balanced, None);
        let s = a.join(" ");
        assert!(s.contains("-map 0:v:0 -map 0:a? -map 0:s? -map 0:t? -c copy -c:s:1 srt"), "{s}");
        assert!(s.contains("-c:v:0 libsvtav1 -preset 8 -crf 33"), "{s}");
        assert!(s.contains("-protocol_whitelist file -format_whitelist matroska,mov,avi,mpegts,flv,asf,mpeg,ogg,rm -i file:/m/in.mp4 -map"), "{s}");
        assert!(s.ends_with("-f matroska -progress pipe:1 -nostats file:/m/out.mkv.part"), "{s}");
        let hw = args(Path::new("/m/in.mkv"), Path::new("/m/o.part"), &i, Level::Best, Some("hevc_vaapi")).join(" ");
        assert!(hw.starts_with("-hide_banner -nostdin -y -loglevel error -vaapi_device /dev/dri/renderD128 -protocol_whitelist file -format_whitelist"), "{hw}");
        assert!(hw.contains("-qp 23") && hw.contains("-filter:v:0 format=nv12,hwupload"), "{hw}");
    }

    #[test]
    fn playlists_posing_as_videos_are_refused() {
        let Some(ffmpeg) = std::env::var_os("PATH").and_then(|p| std::env::split_paths(&p).map(|d| d.join("ffmpeg")).find(|p| p.is_file())) else {
            return;
        };
        let dir = tempfile::tempdir().unwrap();
        let fake = dir.path().join("Film.mkv");
        std::fs::write(&fake, "#EXTM3U\n#EXT-X-MEDIA-SEQUENCE:0\n#EXTINF:10.0,\nhttp://example.invalid/x.ts\n#EXT-X-ENDLIST\n").unwrap();
        assert!(probe(&ffmpeg, &fake).is_err());
        // A crafted second "Input #0" line (from a file name) does not replace the real one.
        assert_eq!(parse_probe("Input #0, matroska,webm, from 'a\nInput #0, hls, from 'x':", 0).format, "matroska,webm");
    }

    #[test]
    fn output_names_do_not_overwrite() {
        let dir = tempfile::tempdir().unwrap();
        let input = dir.path().join("Film (2020).mp4");
        assert_eq!(output_path(&input), dir.path().join("Film (2020) (compressed).mkv"));
        std::fs::write(dir.path().join("Film (2020) (compressed).mkv"), b"").unwrap();
        assert_eq!(output_path(&input), dir.path().join("Film (2020) (compressed 2).mkv"));
    }

    /// A real run with the PATH's ffmpeg (skipped without one): a 2 s test video with two audio
    /// tracks and a subtitle comes out as an AV1 .mkv with all of them.
    #[test]
    fn compresses_a_real_file_keeping_every_track() {
        let Some(ffmpeg) = std::env::var_os("PATH").and_then(|p| std::env::split_paths(&p).map(|d| d.join("ffmpeg")).find(|p| p.is_file())) else {
            return;
        };
        let dir = tempfile::tempdir().unwrap();
        let srt = dir.path().join("s.srt");
        std::fs::write(&srt, "1\n00:00:00,000 --> 00:00:01,000\nHello\n").unwrap();
        let input = dir.path().join("in.mkv");
        let made = Command::new(&ffmpeg)
            .args(["-hide_banner", "-loglevel", "error", "-f", "lavfi", "-i", "testsrc2=s=320x240:d=2", "-f", "lavfi", "-i", "sine=d=2", "-f", "lavfi", "-i", "sine=f=880:d=2", "-i"])
            .arg(&srt)
            .args(["-map", "0", "-map", "1", "-map", "2", "-map", "3", "-c:v", "libx264", "-c:a", "aac", "-c:s", "srt"])
            .arg(&input)
            .status()
            .unwrap();
        assert!(made.success());
        let info = probe(&ffmpeg, &input).unwrap();
        assert_eq!(info.codec, "h264");
        let out = output_path(&input);
        let part = part_path(&out);
        let stop = Arc::new(AtomicBool::new(false));
        let mut last = 0.0;
        run(&ffmpeg, &args(&input, &part, &info, Level::Balanced, None), info.duration, &stop, |p, _| last = p).unwrap();
        assert!(last > 0.9, "{last}");
        let done = parse_probe(
            &String::from_utf8_lossy(&command(&ffmpeg).args(["-hide_banner", "-f", "matroska", "-i"]).arg(&part).output().unwrap().stderr),
            0,
        );
        assert_eq!(done.codec, "av1");
        assert_eq!(done.subtitles, ["subrip"]);
        assert_eq!(done.audio, 2);
    }
}
