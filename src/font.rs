//! Port of SimpleGraphic's bitmap font renderer (engine/render/r_font.cpp).
//! Metrics must match the original exactly: PoB's layout code depends on
//! DrawStringWidth / DrawStringCursorIndex returning the same pixel values.

use std::path::Path;

use macroquad::texture::Texture2D;

use crate::host::{QuadSink, TexFlags, load_texture};

const TOFU_SIZE_REDUCTION: i32 = 3;

#[derive(Clone, Copy, PartialEq)]
pub enum Align {
    Left,
    Center,
    Right,
    CenterX,
    RightX,
}

impl Align {
    pub fn parse(name: Option<&str>) -> Align {
        match name {
            Some("CENTER") => Align::Center,
            Some("RIGHT") => Align::Right,
            Some("CENTER_X") => Align::CenterX,
            Some("RIGHT_X") => Align::RightX,
            _ => Align::Left,
        }
    }
}

#[derive(Clone, Copy, Default)]
struct Glyph {
    tc_left: f32,
    tc_right: f32,
    tc_top: f32,
    tc_bottom: f32,
    width: i32,
    sp_left: i32,
    sp_right: i32,
}

impl Glyph {
    fn advance(&self) -> i32 {
        self.width + self.sp_left + self.sp_right
    }
}

struct FontHeight {
    tex: Option<Texture2D>,
    height: i32,
    glyphs: Vec<Glyph>,
}

impl FontHeight {
    fn glyph(&self, cp: char) -> Glyph {
        // SimpleGraphic truncates the codepoint to a byte before the lookup.
        let index = (cp as u32 & 0xFF) as usize;
        self.glyphs.get(index).copied().unwrap_or_default()
    }

    fn has_glyph(&self, cp: char) -> bool {
        (cp as u32) < self.glyphs.len() as u32
    }
}

pub struct Font {
    heights: Vec<FontHeight>,
    height_map: Vec<usize>,
}

pub fn color_escape_len(s: &[char]) -> usize {
    if s.len() < 2 || s[0] != '^' {
        return 0;
    }
    if s[1].is_ascii_digit() {
        return 2;
    }
    if s.len() >= 8 && (s[1] == 'x' || s[1] == 'X') && s[2..8].iter().all(|c| c.is_ascii_hexdigit()) {
        return 8;
    }
    0
}

const ESCAPE_COLORS: [[f32; 3]; 10] = [
    [0.0, 0.0, 0.0],
    [1.0, 0.0, 0.0],
    [0.0, 1.0, 0.0],
    [0.0, 0.0, 1.0],
    [1.0, 1.0, 0.0],
    [1.0, 0.0, 1.0],
    [0.0, 1.0, 1.0],
    [1.0, 1.0, 1.0],
    [0.7, 0.7, 0.7],
    [0.4, 0.4, 0.4],
];

/// Parses an escape whose length was already validated by `color_escape_len`.
pub fn read_color_escape(s: &[char], len: usize) -> [f32; 3] {
    if len == 2 {
        return ESCAPE_COLORS[s[1].to_digit(10).unwrap_or(7) as usize];
    }
    let hex: String = s[2..8].iter().collect();
    let channel = |i: usize| u8::from_str_radix(&hex[i..i + 2], 16).unwrap_or(0) as f32 / 255.0;
    [channel(0), channel(2), channel(4)]
}

fn tofu_string(cp: char) -> Vec<char> {
    format!("[U+{:04X}]", cp as u32).chars().collect()
}

impl Font {
    pub fn load(fonts_dir: &Path, name: &str) -> Font {
        let mut heights: Vec<FontHeight> = Vec::new();
        let info = std::fs::read_to_string(fonts_dir.join(format!("{name}.tgf"))).unwrap_or_else(|err| {
            eprintln!("font \"{name}\" not found: {err}");
            String::new()
        });
        let mut tex_size = (1.0f32, 1.0f32);
        for line in info.lines() {
            let line = line.split(';').next().unwrap_or("").trim();
            let mut parts = line.split_whitespace();
            match parts.next() {
                Some("HEIGHT") => {
                    let height: i32 = parts.next().and_then(|h| h.parse().ok()).unwrap_or(0);
                    let tex = load_texture(&fonts_dir.join(format!("{name}.{height}.tga")), TexFlags { clamp: true, mipmap: false });
                    tex_size = tex.as_ref().map_or((1.0, 1.0), |t| (t.width(), t.height()));
                    heights.push(FontHeight { tex, height, glyphs: Vec::new() });
                }
                Some("GLYPH") => {
                    let Some(fh) = heights.last_mut() else { continue };
                    let v: Vec<i32> = parts.filter_map(|p| p.parse().ok()).collect();
                    if v.len() != 5 || fh.glyphs.len() >= 128 {
                        continue;
                    }
                    let (x, y, w) = (v[0] as f32, v[1] as f32, v[2] as f32);
                    fh.glyphs.push(Glyph {
                        tc_left: x / tex_size.0,
                        tc_right: (x + w) / tex_size.0,
                        tc_top: y / tex_size.1,
                        tc_bottom: (y + fh.height as f32) / tex_size.1,
                        width: v[2],
                        sp_left: v[3],
                        sp_right: v[4],
                    });
                }
                _ => {}
            }
        }
        if heights.is_empty() {
            heights.push(FontHeight { tex: None, height: 1, glyphs: Vec::new() });
        }
        let height_map = build_height_map(&heights);
        Font { heights, height_map }
    }

    fn find_height(&self, height: i32) -> usize {
        if height < 0 {
            return 0;
        }
        self.height_map.get(height as usize).copied().unwrap_or(self.heights.len() - 1)
    }

    fn find_smaller(&self, height: i32, index: usize) -> (usize, i32) {
        for candidate in (0..index).rev() {
            let diff = height - self.heights[candidate].height;
            if diff >= TOFU_SIZE_REDUCTION {
                return (candidate, (diff as f32 / 2.0).ceil() as i32);
            }
        }
        (index, 0)
    }

    fn line_width(&self, index: usize, line: &[char], height: i32, scale: f32) -> i32 {
        let fh = &self.heights[index];
        let tofu = &self.heights[self.find_smaller(height, index).0];
        let mut width = 0.0f32;
        let mut i = 0;
        while i < line.len() {
            let ch = line[i];
            let esc = color_escape_len(&line[i..]);
            if esc > 0 {
                i += esc;
                continue;
            }
            if !fh.has_glyph(ch) {
                for cp in tofu_string(ch) {
                    width = (width + tofu.glyph(cp).advance() as f32).ceil();
                }
            } else if ch == '\t' {
                width = (width + fh.glyph(' ').advance() as f32 * 4.0 * scale).ceil();
            } else {
                width = (width + fh.glyph(ch).advance() as f32 * scale).ceil();
            }
            i += 1;
        }
        width as i32
    }

    pub fn string_width(&self, height: i32, text: &str) -> i32 {
        let chars: Vec<char> = text.chars().collect();
        let index = self.find_height(height);
        let scale = height as f32 / self.heights[index].height as f32;
        chars
            .split(|&c| c == '\n')
            .map(|line| self.line_width(index, line, height, scale))
            .max()
            .unwrap_or(0)
    }

    fn line_cursor(&self, index: usize, line: &[char], height: i32, scale: f32, cur_x: i32) -> usize {
        let fh = &self.heights[index];
        let tofu = &self.heights[self.find_smaller(height, index).0];
        let cur_x = cur_x as f32;
        let mut x = 0.0f32;
        let mut i = 0;
        while i < line.len() {
            let ch = line[i];
            let esc = color_escape_len(&line[i..]);
            if esc > 0 {
                i += esc;
                continue;
            }
            if !fh.has_glyph(ch) {
                for cp in tofu_string(ch) {
                    x = (x + tofu.glyph(cp).advance() as f32).ceil();
                    if cur_x <= x {
                        return i;
                    }
                }
            } else if ch == '\t' {
                let full = fh.glyph(' ').advance() as f32 * 4.0 * scale;
                let half = (full / 2.0).ceil();
                x = (x + half).ceil();
                if cur_x <= x {
                    return i;
                }
                x = (x + full - half).ceil();
                if cur_x <= x {
                    return i;
                }
            } else {
                x = (x + fh.glyph(ch).advance() as f32 * scale).ceil();
                if cur_x <= x {
                    return i;
                }
            }
            i += 1;
        }
        i
    }

    /// Returns a byte offset into `text`, like SimpleGraphic does.
    pub fn cursor_index(&self, height: i32, text: &str, cur_x: i32, cur_y: i32) -> usize {
        let chars: Vec<char> = text.chars().collect();
        let index = self.find_height(height);
        let scale = height as f32 / self.heights[index].height as f32;
        let mut line_start = 0;
        let mut line_y = height;
        let char_index = loop {
            let line_end = chars[line_start..].iter().position(|&c| c == '\n').map_or(chars.len(), |p| line_start + p);
            let in_line = self.line_cursor(index, &chars[line_start..line_end], height, scale, cur_x);
            if cur_y <= line_y || line_end == chars.len() {
                break line_start + in_line;
            }
            line_start = line_end + 1;
            line_y += height;
        };
        text.char_indices().nth(char_index).map_or(text.len(), |(byte, _)| byte)
    }

    /// Draws text; color escapes permanently change `color`, as in SimpleGraphic.
    pub fn draw(&self, sink: &mut QuadSink, pos: (f32, f32), align: Align, height: i32, color: &mut [f32; 4], text: &str) {
        let chars: Vec<char> = text.chars().collect();
        let mut y = pos.1;
        for line in chars.split(|&c| c == '\n') {
            if !line.is_empty() {
                self.draw_line(sink, (pos.0, y), align, height, color, line);
            }
            y += height as f32;
        }
    }

    fn draw_line(&self, sink: &mut QuadSink, pos: (f32, f32), align: Align, height: i32, color: &mut [f32; 4], line: &[char]) {
        let index = self.find_height(height);
        let fh = &self.heights[index];
        let scale = height as f32 / fh.height as f32;
        let (tofu_index, tofu_pad) = self.find_smaller(height, index);
        let tofu = &self.heights[tofu_index];

        let screen_width = sink.screen_width();
        let width = self.line_width(index, line, height, scale) as f32;
        let x = match align {
            Align::Left => pos.0,
            Align::Center => ((screen_width - width) / 2.0 + pos.0).floor(),
            Align::Right => (screen_width - width - pos.0).floor(),
            Align::CenterX => (pos.0 - width / 2.0).floor(),
            Align::RightX => (pos.0 - width).floor(),
        };
        let mut pen = GlyphPen { x: x.round(), y: pos.1.floor() };

        let mut i = 0;
        while i < line.len() {
            let ch = line[i];
            if !fh.has_glyph(ch) {
                for cp in tofu_string(ch) {
                    pen.draw(sink, tofu, tofu.height, 1.0, tofu_pad, cp, *color);
                }
                i += 1;
                continue;
            }
            let esc = color_escape_len(&line[i..]);
            if esc > 0 {
                let rgb = read_color_escape(&line[i..], esc);
                *color = [rgb[0], rgb[1], rgb[2], 1.0];
                i += esc;
                continue;
            }
            if ch == '\t' {
                pen.x += (fh.glyph(' ').advance() * 4) as f32 * scale;
            } else {
                pen.draw(sink, fh, height, scale, 0, ch, *color);
            }
            i += 1;
        }
    }
}

struct GlyphPen {
    x: f32,
    y: f32,
}

impl GlyphPen {
    #[allow(clippy::too_many_arguments)]
    fn draw(&mut self, sink: &mut QuadSink, fh: &FontHeight, height: i32, scale: f32, y_shift: i32, cp: char, color: [f32; 4]) {
        let glyph = fh.glyph(cp);
        self.x += glyph.sp_left as f32 * scale;
        if glyph.width > 0 {
            let w = glyph.width as f32 * scale;
            let top = self.y + y_shift as f32;
            let bottom = top + height as f32;
            sink.push_quad(
                fh.tex.as_ref(),
                [(self.x, top), (self.x + w, top), (self.x + w, bottom), (self.x, bottom)],
                [
                    (glyph.tc_left, glyph.tc_top),
                    (glyph.tc_right, glyph.tc_top),
                    (glyph.tc_right, glyph.tc_bottom),
                    (glyph.tc_left, glyph.tc_bottom),
                ],
                color,
            );
            self.x += w;
        }
        self.x = (self.x + glyph.sp_right as f32 * scale).ceil();
    }
}

fn build_height_map(heights: &[FontHeight]) -> Vec<usize> {
    let max_height = heights.iter().map(|h| h.height).max().unwrap_or(0).max(0) as usize;
    let mut map = vec![0usize; max_height + 1];
    for (i, fh) in heights.iter().enumerate() {
        let gh = fh.height.max(0) as usize;
        for slot in map.iter_mut().skip(gh) {
            *slot = i;
        }
        if i > 0 {
            let below = heights[i - 1].height.max(0) as usize;
            let limit = gh.saturating_sub(below + 1) / 2;
            for b in 0..limit {
                map[gh - b - 1] = i;
            }
        }
    }
    map
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn escapes() {
        let s: Vec<char> = "^x1A2B3Cabc".chars().collect();
        assert_eq!(color_escape_len(&s), 8);
        let rgb = read_color_escape(&s, 8);
        assert!((rgb[0] - 0x1A as f32 / 255.0).abs() < 1e-6);
        let d: Vec<char> = "^7x".chars().collect();
        assert_eq!(color_escape_len(&d), 2);
        assert_eq!(read_color_escape(&d, 2), [1.0, 1.0, 1.0]);
        let bad: Vec<char> = "^xZZ".chars().collect();
        assert_eq!(color_escape_len(&bad), 0);
    }

    #[test]
    fn height_map_prefers_nearest_larger_within_half_gap() {
        let mk = |h| FontHeight { tex: None, height: h, glyphs: Vec::new() };
        let map = build_height_map(&[mk(10), mk(16)]);
        // gap 10..16: (16-10-1)/2 = 2 slots below 16 map up to it.
        assert_eq!(map[11], 0);
        assert_eq!(map[13], 0);
        assert_eq!(map[14], 1);
        assert_eq!(map[16], 1);
    }
}
