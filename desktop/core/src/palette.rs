//! Ambient colours from a poster: the most common saturated hue becomes a light accent (readable on dark
//! backgrounds) and a dark background tint. Cache results per title in the UI.

#[derive(Clone, Debug, PartialEq)]
pub struct Palette {
    /// "#rrggbb", light.
    pub accent: String,
    /// "#rrggbb", dark.
    pub tint: String,
}

/// None when the bytes are not a decodable image (JPEG, PNG or WebP).
pub fn from_image(bytes: &[u8]) -> Option<Palette> {
    let img = image::load_from_memory(bytes)
        .ok()?
        .thumbnail_exact(32, 32)
        .to_rgb8();
    // 12 hue buckets of 30°: (pixel count, rgb sums).
    let mut buckets = [(0u32, [0f64; 3]); 12];
    let mut all = [0f64; 3];
    let n = img.pixels().len() as f64;
    for p in img.pixels() {
        let rgb = p.0.map(|c| c as f64 / 255.0);
        (0..3).for_each(|i| all[i] += rgb[i]);
        let (h, s, l) = to_hsl(rgb);
        if s >= 0.3 && (0.15..=0.85).contains(&l) {
            let b = &mut buckets[((h / 30.0) as usize).min(11)];
            b.0 += 1;
            (0..3).for_each(|i| b.1[i] += rgb[i]);
        }
    }
    let best = buckets
        .iter()
        .max_by_key(|b| b.0)
        .filter(|b| b.0 as f64 >= n * 0.02);
    let (h, s, _) = match best {
        Some((count, sum)) => to_hsl(sum.map(|v| v / *count as f64)),
        None => to_hsl(all.map(|v| v / n)), // greyscale poster: use the average colour
    };
    let accent_s = if best.is_some() {
        s.clamp(0.4, 0.8)
    } else {
        s.min(0.25)
    };
    Some(Palette {
        accent: hex(from_hsl(h, accent_s, 0.72)),
        tint: hex(from_hsl(h, s.min(0.5), 0.12)),
    })
}

fn to_hsl([r, g, b]: [f64; 3]) -> (f64, f64, f64) {
    let (max, min) = (r.max(g).max(b), r.min(g).min(b));
    let l = (max + min) / 2.0;
    let d = max - min;
    if d == 0.0 {
        return (0.0, 0.0, l);
    }
    let s = d / (1.0 - (2.0 * l - 1.0).abs());
    let h = if max == r {
        60.0 * ((g - b) / d).rem_euclid(6.0)
    } else if max == g {
        60.0 * ((b - r) / d + 2.0)
    } else {
        60.0 * ((r - g) / d + 4.0)
    };
    (h, s, l)
}

fn from_hsl(h: f64, s: f64, l: f64) -> [f64; 3] {
    let c = (1.0 - (2.0 * l - 1.0).abs()) * s;
    let x = c * (1.0 - ((h / 60.0).rem_euclid(2.0) - 1.0).abs());
    let (r, g, b) = match (h / 60.0) as u32 {
        0 => (c, x, 0.0),
        1 => (x, c, 0.0),
        2 => (0.0, c, x),
        3 => (0.0, x, c),
        4 => (x, 0.0, c),
        _ => (c, 0.0, x),
    };
    let m = l - c / 2.0;
    [r + m, g + m, b + m]
}

fn hex(c: [f64; 3]) -> String {
    let [r, g, b] = c.map(|v| (v.clamp(0.0, 1.0) * 255.0).round() as u8);
    format!("#{r:02x}{g:02x}{b:02x}")
}

#[cfg(test)]
mod tests {
    use super::*;
    use image::{ImageFormat, Rgb, RgbImage};

    fn png(f: impl Fn(u32, u32) -> [u8; 3]) -> Vec<u8> {
        let img = RgbImage::from_fn(200, 300, |x, y| Rgb(f(x, y)));
        let mut out = std::io::Cursor::new(vec![]);
        img.write_to(&mut out, ImageFormat::Png).unwrap();
        out.into_inner()
    }

    fn rgb(hex: &str) -> [f64; 3] {
        let v = u32::from_str_radix(&hex[1..], 16).unwrap();
        [(v >> 16) & 255, (v >> 8) & 255, v & 255].map(|c| c as f64 / 255.0)
    }

    #[test]
    fn most_common_saturated_colour_wins() {
        // 70% blue, 20% red, 10% white.
        let p = from_image(&png(|_, y| {
            if y < 210 {
                [30, 60, 200]
            } else if y < 270 {
                [200, 20, 20]
            } else {
                [255, 255, 255]
            }
        }))
        .unwrap();
        let (h, _, l) = to_hsl(rgb(&p.accent));
        assert!((200.0..250.0).contains(&h), "{p:?}");
        assert!(l > 0.6, "accent is light: {p:?}");
        let (th, _, tl) = to_hsl(rgb(&p.tint));
        assert!(
            (200.0..250.0).contains(&th) && tl < 0.2,
            "tint is dark: {p:?}"
        );
    }

    #[test]
    fn red_poster_gives_red_accent() {
        let p = from_image(&png(|_, _| [180, 30, 30])).unwrap();
        let [r, g, b] = rgb(&p.accent);
        assert!(r > g && r > b);
    }

    #[test]
    fn greyscale_poster_falls_back_to_average() {
        let p = from_image(&png(|x, _| {
            if x < 100 {
                [20, 20, 20]
            } else {
                [200, 200, 200]
            }
        }))
        .unwrap();
        let [r, g, b] = rgb(&p.accent);
        assert!(r == g && g == b && r > 0.6, "{p:?}");
        assert!(rgb(&p.tint)[0] < 0.2);
    }

    #[test]
    fn junk_bytes_give_none() {
        assert_eq!(from_image(b"not an image"), None);
    }

    #[test]
    fn hsl_round_trip() {
        for c in [[0.2, 0.4, 0.8], [0.9, 0.1, 0.3], [0.5, 0.5, 0.5]] {
            let (h, s, l) = to_hsl(c);
            let back = from_hsl(h, s, l);
            assert!(
                (0..3).all(|i| (back[i] - c[i]).abs() < 1e-9),
                "{c:?} → {back:?}"
            );
        }
    }
}
