//! TrueType fonts for the reskin UI (anti-aliased, any size), next to PoB's bitmap fonts.
//! Same text conventions as font.rs: `height` is the line height in pixels, `^N`/`^xRRGGBB`
//! color escapes change the draw color, lines split on '\n'.

use std::cell::RefCell;
use std::collections::HashMap;

use macroquad::texture::{FilterMode, Image, Texture2D};

use crate::font::{Align, color_escape_len, read_color_escape};
use crate::host::QuadSink;

const ATLAS_SIZE: u16 = 2048;
const GLYPH_PADDING: u16 = 1;

#[derive(Clone, Copy)]
struct Glyph {
    uv: [f32; 4],
    width: f32,
    height: f32,
    xmin: f32,
    ymin: f32,
    advance: f32,
}

struct Atlas {
    texture: Option<Texture2D>,
    glyphs: HashMap<(char, u32), Glyph>,
    x: u16,
    y: u16,
    row_height: u16,
}

pub struct TtfFont {
    font: fontdue::Font,
    /// Line height (ascent - descent) of a 1 px font, to turn PoB's line heights into px sizes.
    line_per_px: f32,
    ascent_per_px: f32,
    atlas: RefCell<Atlas>,
}

impl TtfFont {
    pub fn from_bytes(bytes: &[u8]) -> Result<TtfFont, String> {
        let font = fontdue::Font::from_bytes(bytes, fontdue::FontSettings::default()).map_err(str::to_string)?;
        let metrics = font.horizontal_line_metrics(1.0).ok_or("font has no horizontal metrics")?;
        Ok(TtfFont {
            font,
            line_per_px: metrics.ascent - metrics.descent,
            ascent_per_px: metrics.ascent,
            atlas: RefCell::new(Atlas { texture: None, glyphs: HashMap::new(), x: 0, y: 0, row_height: 0 }),
        })
    }

    fn px_for_height(&self, height: i32) -> f32 {
        (height as f32 / self.line_per_px).max(1.0)
    }

    /// Control characters have no glyph (the font's would be a box): a tab is four spaces, as in
    /// the bitmap fonts, and the rest take no room.
    fn advance(&self, ch: char, px: f32) -> f32 {
        match ch {
            '\t' => self.font.metrics(' ', px).advance_width * 4.0,
            ch if ch.is_control() => 0.0,
            ch => self.font.metrics(ch, px).advance_width,
        }
    }

    fn kern(&self, previous: Option<char>, ch: char, px: f32) -> f32 {
        previous.and_then(|p| self.font.horizontal_kern(p, ch, px)).unwrap_or(0.0)
    }

    fn line_width(&self, line: &[char], px: f32) -> f32 {
        let mut width = 0.0;
        let mut previous = None;
        let mut i = 0;
        while i < line.len() {
            let esc = color_escape_len(&line[i..]);
            if esc > 0 {
                i += esc;
                continue;
            }
            width += self.kern(previous, line[i], px) + self.advance(line[i], px);
            previous = Some(line[i]);
            i += 1;
        }
        width
    }

    pub fn string_width(&self, height: i32, text: &str) -> i32 {
        let px = self.px_for_height(height);
        let chars: Vec<char> = text.chars().collect();
        chars.split(|&c| c == '\n').map(|line| self.line_width(line, px).ceil() as i32).max().unwrap_or(0)
    }

    /// Byte offset of the character boundary nearest to `cur_x` on line `cur_y`.
    pub fn cursor_index(&self, height: i32, text: &str, cur_x: i32, cur_y: i32) -> usize {
        let px = self.px_for_height(height);
        let chars: Vec<char> = text.chars().collect();
        let line_number = (cur_y.max(1) - 1) / height.max(1);
        let mut line_start = 0;
        for _ in 0..line_number {
            match chars[line_start..].iter().position(|&c| c == '\n') {
                Some(offset) => line_start += offset + 1,
                None => break,
            }
        }
        let line_end = chars[line_start..].iter().position(|&c| c == '\n').map_or(chars.len(), |p| line_start + p);
        let mut x = 0.0;
        let mut index = line_start;
        while index < line_end {
            let esc = color_escape_len(&chars[index..line_end]);
            if esc > 0 {
                index += esc;
                continue;
            }
            let advance = self.advance(chars[index], px);
            if cur_x as f32 <= x + advance / 2.0 {
                break;
            }
            x += advance;
            index += 1;
        }
        text.char_indices().nth(index).map_or(text.len(), |(byte, _)| byte)
    }

    pub fn draw(&self, sink: &mut QuadSink, pos: (f32, f32), align: Align, height: i32, color: &mut [f32; 4], text: &str) {
        let px = self.px_for_height(height);
        let chars: Vec<char> = text.chars().collect();
        let mut y = pos.1;
        for line in chars.split(|&c| c == '\n') {
            if !line.is_empty() {
                self.draw_line(sink, (pos.0, y), align, px, color, line);
            }
            y += height as f32;
        }
    }

    fn draw_line(&self, sink: &mut QuadSink, pos: (f32, f32), align: Align, px: f32, color: &mut [f32; 4], line: &[char]) {
        let width = self.line_width(line, px);
        let screen_width = sink.screen_width();
        let x = match align {
            Align::Left => pos.0,
            Align::Center => (screen_width - width) / 2.0 + pos.0,
            Align::Right => screen_width - width - pos.0,
            Align::CenterX => pos.0 - width / 2.0,
            Align::RightX => pos.0 - width,
        };
        let baseline = (pos.1 + self.ascent_per_px * px).round();
        let mut pen = x.round();
        let mut previous = None;
        let mut i = 0;
        while i < line.len() {
            let esc = color_escape_len(&line[i..]);
            if esc > 0 {
                let rgb = read_color_escape(&line[i..], esc);
                *color = [rgb[0], rgb[1], rgb[2], 1.0];
                i += esc;
                continue;
            }
            let ch = line[i];
            if ch.is_control() {
                pen += self.advance(ch, px);
                previous = None;
                i += 1;
                continue;
            }
            pen += self.kern(previous, ch, px);
            if let Some((glyph, texture)) = self.glyph(ch, px) {
                if glyph.width > 0.0 {
                    let left = (pen + glyph.xmin).round();
                    let top = baseline - glyph.ymin - glyph.height;
                    let [u1, v1, u2, v2] = glyph.uv;
                    sink.push_quad(
                        Some(&texture),
                        [(left, top), (left + glyph.width, top), (left + glyph.width, top + glyph.height), (left, top + glyph.height)],
                        [(u1, v1), (u2, v1), (u2, v2), (u1, v2)],
                        *color,
                    );
                }
                pen += glyph.advance;
            }
            previous = Some(ch);
            i += 1;
        }
    }

    /// Rasterizes on first use into the shared atlas texture.
    fn glyph(&self, ch: char, px: f32) -> Option<(Glyph, Texture2D)> {
        let mut atlas = self.atlas.borrow_mut();
        let key = (ch, (px * 4.0).round() as u32);
        if let Some(glyph) = atlas.glyphs.get(&key) {
            return Some((*glyph, atlas.texture.clone()?));
        }
        let (metrics, coverage) = self.font.rasterize(ch, px);
        let (w, h) = (metrics.width as u16, metrics.height as u16);
        if atlas.texture.is_none() {
            let texture = Texture2D::from_rgba8(ATLAS_SIZE, ATLAS_SIZE, &vec![0u8; ATLAS_SIZE as usize * ATLAS_SIZE as usize * 4]);
            texture.set_filter(FilterMode::Linear);
            atlas.texture = Some(texture);
        }
        if atlas.x + w + GLYPH_PADDING > ATLAS_SIZE {
            atlas.x = 0;
            atlas.y += atlas.row_height + GLYPH_PADDING;
            atlas.row_height = 0;
        }
        if atlas.y + h + GLYPH_PADDING > ATLAS_SIZE {
            // ponytail: a full atlas starts over; old glyphs re-rasterize on demand. A 2048²
            // atlas holds thousands of glyphs, so this only happens with extreme size churn.
            atlas.glyphs.clear();
            atlas.x = 0;
            atlas.y = 0;
            atlas.row_height = 0;
        }
        let (x, y) = (atlas.x, atlas.y);
        if w > 0 && h > 0 {
            let bytes: Vec<u8> = coverage.iter().flat_map(|&a| [255, 255, 255, a]).collect();
            let image = Image { bytes, width: w, height: h };
            atlas.texture.as_ref()?.update_part(&image, x as i32, y as i32, w as i32, h as i32);
        }
        atlas.x += w + GLYPH_PADDING;
        atlas.row_height = atlas.row_height.max(h);
        let size = ATLAS_SIZE as f32;
        let glyph = Glyph {
            uv: [x as f32 / size, y as f32 / size, (x + w) as f32 / size, (y + h) as f32 / size],
            width: w as f32,
            height: h as f32,
            xmin: metrics.xmin as f32,
            ymin: metrics.ymin as f32,
            advance: metrics.advance_width,
        };
        atlas.glyphs.insert(key, glyph);
        Some((glyph, atlas.texture.clone()?))
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn ui_font() -> TtfFont {
        TtfFont::from_bytes(include_bytes!("../assets/fonts/AtkinsonHyperlegible-Regular.ttf")).unwrap()
    }

    #[test]
    fn width_grows_with_text_and_ignores_escapes() {
        let font = ui_font();
        let short = font.string_width(16, "Damage");
        assert!(short > 30 && short < 80, "{short}");
        assert!(font.string_width(16, "Damage per second") > short);
        assert_eq!(font.string_width(16, "^1Damage"), short);
        assert_eq!(font.string_width(16, "^xFF8800Damage"), short);
        assert!(font.string_width(32, "Damage") > short * 3 / 2);
    }

    #[test]
    fn tabs_are_four_spaces_and_other_controls_take_no_room() {
        let font = ui_font();
        assert_eq!(font.string_width(16, "\tAuras"), font.string_width(16, "    Auras"));
        assert_eq!(font.string_width(16, "Auras\r"), font.string_width(16, "Auras"));
    }

    #[test]
    fn cursor_index_lands_on_character_boundaries() {
        let font = ui_font();
        assert_eq!(font.cursor_index(16, "héllo", -5, 0), 0);
        assert_eq!(font.cursor_index(16, "héllo", 1000, 0), "héllo".len());
        let second_line = font.cursor_index(16, "ab\ncd", 1000, 20);
        assert_eq!(second_line, "ab\ncd".len());
    }
}
