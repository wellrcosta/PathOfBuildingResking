//! Host state shared with the Lua API: draw command buffer, fonts, images, input.

use std::cell::RefCell;
use std::collections::{BTreeMap, HashMap, HashSet};
use std::path::{Path, PathBuf};
use std::rc::Rc;
use std::time::Instant;

use macroquad::color::Color;
use macroquad::math::{Mat4, vec3};
use macroquad::miniquad::{MipmapFilterMode, TextureWrap};
use macroquad::models::Vertex;
use macroquad::texture::{FilterMode, Texture2D};
use macroquad::window::get_internal_gl;

use crate::dds::{self, DdsImage};
use crate::font::{Align, Font};
use crate::subscript::SubScripts;
use crate::ttf::TtfFont;

/// SimpleGraphic's font names in its enum order, then the reskin's TrueType fonts.
pub const FONT_NAMES: [&str; 10] =
    ["FIXED", "VAR", "VAR BOLD", "FONTIN SC", "FONTIN SC ITALIC", "FONTIN", "FONTIN ITALIC", "UI", "UI BOLD", "UI DISPLAY"];
pub(crate) const TTF_FONTS: [&[u8]; 3] = [
    include_bytes!("../assets/fonts/Inter-Regular.ttf"),
    include_bytes!("../assets/fonts/Inter-SemiBold.ttf"),
    // "UI DISPLAY": titles, in the same weight as "UI BOLD".
    include_bytes!("../assets/fonts/Inter-SemiBold.ttf"),
];
const FONT_FILES: [&str; 7] = [
    "Bitstream Vera Sans Mono",
    "Liberation Sans",
    "Liberation Sans Bold",
    "Fontin SmallCaps",
    "Fontin SmallCaps Italic",
    "Fontin",
    "Fontin Italic",
];

#[derive(Clone, Copy, PartialEq)]
pub struct Rect {
    pub x: i32,
    pub y: i32,
    pub w: i32,
    pub h: i32,
}

struct Quad {
    tex: Option<Texture2D>,
    verts: [Vertex; 4],
    clip: Rect,
}

/// Collects quads per (layer, subLayer); flushed in sorted order at frame end.
pub struct QuadSink {
    layers: BTreeMap<(i32, i32), Vec<Quad>>,
    pub layer: (i32, i32),
    pub viewport: Rect,
    screen: (f32, f32),
}

impl QuadSink {
    fn new() -> QuadSink {
        QuadSink {
            layers: BTreeMap::new(),
            layer: (0, 0),
            viewport: Rect { x: 0, y: 0, w: 0, h: 0 },
            screen: (0.0, 0.0),
        }
    }

    pub fn screen_width(&self) -> f32 {
        self.screen.0
    }

    pub fn full_screen(&self) -> Rect {
        Rect { x: 0, y: 0, w: self.screen.0 as i32, h: self.screen.1 as i32 }
    }

    /// Positions are relative to the current viewport, which also clips.
    pub fn push_quad(&mut self, tex: Option<&Texture2D>, pos: [(f32, f32); 4], uv: [(f32, f32); 4], color: [f32; 4]) {
        let vp = self.viewport;
        let color = Color::new(color[0], color[1], color[2], color[3]);
        let vertex = |i: usize| Vertex::new(pos[i].0 + vp.x as f32, pos[i].1 + vp.y as f32, 0.0, uv[i].0, uv[i].1, color);
        let quad = Quad { tex: tex.cloned(), verts: [vertex(0), vertex(1), vertex(2), vertex(3)], clip: vp };
        self.layers.entry(self.layer).or_default().push(quad);
    }

    pub fn begin_frame(&mut self, screen: (f32, f32)) {
        self.screen = screen;
        self.layers.clear();
        self.layer = (0, 0);
        self.viewport = self.full_screen();
    }

    /// Draws the frame: a full-screen background first, then the layers in order.
    /// The background is a quad, not a GL clear: glClear honors whatever scissor rect the
    /// previous frame left active, which leaves the rest of the screen uncleared.
    pub fn flush(&mut self, background: [f32; 4]) {
        // SAFETY: called from the macroquad main loop, where the GL context is live.
        let gl = unsafe { get_internal_gl() }.quad_gl;
        // Quads are in framebuffer pixels; macroquad's default projection is in window points.
        let dpi = macroquad::miniquad::window::dpi_scale();
        gl.push_model_matrix(Mat4::from_scale(vec3(1.0 / dpi, 1.0 / dpi, 1.0)));
        let (w, h) = self.screen;
        let color = Color::new(background[0], background[1], background[2], background[3]);
        let corner = |x: f32, y: f32| Vertex::new(x, y, 0.0, 0.0, 0.0, color);
        gl.texture(None);
        gl.scissor(Some((0, 0, w as i32, h as i32)));
        gl.geometry(&[corner(0.0, 0.0), corner(w, 0.0), corner(w, h), corner(0.0, h)], &[0, 1, 2, 0, 2, 3]);
        for quads in self.layers.values() {
            for quad in quads {
                gl.texture(quad.tex.as_ref());
                gl.scissor(Some((quad.clip.x, quad.clip.y, quad.clip.w, quad.clip.h)));
                gl.geometry(&quad.verts, &[0, 1, 2, 0, 2, 3]);
            }
        }
        gl.scissor(None);
        gl.texture(None);
        gl.pop_model_matrix();
    }
}

#[derive(Clone, Copy, PartialEq, Eq, Hash)]
pub struct TexFlags {
    pub clamp: bool,
    pub mipmap: bool,
}

enum Layer {
    Pending,
    Ready(Texture2D),
    Failed,
}

/// A loaded image, shared between handles that load the same file.
/// DDS arrays keep their compressed data and upload a layer the first time it is drawn.
pub struct ImageSlot {
    pub size: (u32, u32),
    layers: RefCell<Vec<Layer>>,
    dds: Option<DdsImage>,
    flags: TexFlags,
}

impl ImageSlot {
    fn load(path: &Path, flags: TexFlags) -> ImageSlot {
        if dds::is_dds(path) {
            return match dds::load(path) {
                Ok(image) => ImageSlot {
                    size: (image.width, image.height),
                    layers: RefCell::new((0..image.layers).map(|_| Layer::Pending).collect()),
                    dds: Some(image),
                    flags,
                },
                Err(err) => {
                    eprintln!("failed to load image {}: {err}", path.display());
                    ImageSlot { size: (0, 0), layers: RefCell::new(vec![Layer::Failed]), dds: None, flags }
                }
            };
        }
        let tex = load_texture(path, flags);
        let size = tex.as_ref().map_or((0, 0), |t| (t.width() as u32, t.height() as u32));
        let layer = tex.map_or(Layer::Failed, Layer::Ready);
        ImageSlot { size, layers: RefCell::new(vec![layer]), dds: None, flags }
    }

    /// Texture for a 0-based stack layer (clamped, as SimpleGraphic does).
    pub fn texture(&self, layer: usize) -> Option<Texture2D> {
        let mut layers = self.layers.borrow_mut();
        let index = layer.min(layers.len().saturating_sub(1));
        let entry = layers.get_mut(index)?;
        if matches!(entry, Layer::Pending) {
            *entry = self.decode_layer(index).map_or(Layer::Failed, Layer::Ready);
        }
        match entry {
            Layer::Ready(tex) => Some(tex.clone()),
            _ => None,
        }
    }

    fn decode_layer(&self, index: usize) -> Option<Texture2D> {
        let dds = self.dds.as_ref()?;
        if let Some(tex) = dds.upload_compressed(index, self.flags.clamp) {
            return Some(tex);
        }
        match dds.decode_layer(index) {
            Ok(rgba) => make_texture(dds.width, dds.height, &rgba, TexFlags { mipmap: true, ..self.flags }),
            Err(err) => {
                eprintln!("failed to decode DDS layer {index}: {err}");
                None
            }
        }
    }
}

pub struct Host {
    pub sink: QuadSink,
    pub draw_color: [f32; 4],
    pub clear_color: [f32; 4],
    pub fonts: Vec<UiFont>,
    corner_texture: Option<Texture2D>,
    images: HashMap<(PathBuf, TexFlags), Rc<ImageSlot>>,
    pub held_keys: HashSet<String>,
    pub cursor: (f32, f32),
    /// Lua coordinates are logical; drawing happens in framebuffer pixels (logical * scale).
    pub scale: f32,
    pub dpi_override_percent: i32,
    pub start: Instant,
    pub script_dir: PathBuf,
    pub runtime_dir: PathBuf,
    pub user_dir: Option<PathBuf>,
    pub subscripts: SubScripts,
    pub restart_requested: bool,
    /// Set after a runtime update was applied in-process: PoB then calls Exit(), which restarts.
    pub restart_after_exit: bool,
    pub exit_requested: bool,
}

impl Host {
    pub fn new(script_dir: PathBuf, runtime_dir: PathBuf) -> Host {
        let fonts_dir = runtime_dir.join("SimpleGraphic/Fonts");
        let bitmap = FONT_FILES.iter().map(|name| UiFont::Bitmap(Font::load(&fonts_dir, name)));
        let ttf = TTF_FONTS.iter().map(|bytes| UiFont::Ttf(Box::new(TtfFont::from_bytes(bytes).expect("bundled font is valid"))));
        let fonts = bitmap.chain(ttf).collect();
        Host {
            sink: QuadSink::new(),
            draw_color: [1.0; 4],
            clear_color: [0.0, 0.0, 0.0, 1.0],
            fonts,
            corner_texture: None,
            images: HashMap::new(),
            held_keys: HashSet::new(),
            cursor: (0.0, 0.0),
            scale: 1.0,
            dpi_override_percent: 0,
            start: Instant::now(),
            script_dir,
            runtime_dir,
            user_dir: dirs::document_dir().or_else(dirs::home_dir),
            subscripts: SubScripts::default(),
            restart_requested: false,
            restart_after_exit: false,
            exit_requested: false,
        }
    }

    pub fn font(&self, name: &str) -> &UiFont {
        let index = FONT_NAMES.iter().position(|&n| n == name).unwrap_or(0);
        &self.fonts[index]
    }

    /// Filled rectangle with anti-aliased rounded corners, in framebuffer pixels relative to the
    /// viewport, using the current draw color.
    pub fn rounded_rect(&mut self, x: f32, y: f32, w: f32, h: f32, radius: f32) {
        let color = self.draw_color;
        let r = radius.min(w / 2.0).min(h / 2.0).max(0.0);
        let quad = |sink: &mut QuadSink, tex: Option<&Texture2D>, x: f32, y: f32, w: f32, h: f32, uv: [f32; 4]| {
            let [u1, v1, u2, v2] = uv;
            sink.push_quad(tex, [(x, y), (x + w, y), (x + w, y + h), (x, y + h)], [(u1, v1), (u2, v1), (u2, v2), (u1, v2)], color);
        };
        if r < 0.5 {
            quad(&mut self.sink, None, x, y, w, h, [0.0, 0.0, 1.0, 1.0]);
            return;
        }
        let corner = self.corner_texture.get_or_insert_with(make_corner_texture).clone();
        let full = [0.0, 0.0, 1.0, 1.0];
        quad(&mut self.sink, None, x + r, y, w - 2.0 * r, h, full);
        quad(&mut self.sink, None, x, y + r, r, h - 2.0 * r, full);
        quad(&mut self.sink, None, x + w - r, y + r, r, h - 2.0 * r, full);
        quad(&mut self.sink, Some(&corner), x, y, r, r, [0.0, 0.0, 0.5, 0.5]);
        quad(&mut self.sink, Some(&corner), x + w - r, y, r, r, [0.5, 0.0, 1.0, 0.5]);
        quad(&mut self.sink, Some(&corner), x, y + h - r, r, r, [0.0, 0.5, 0.5, 1.0]);
        quad(&mut self.sink, Some(&corner), x + w - r, y + h - r, r, r, [0.5, 0.5, 1.0, 1.0]);
    }

    // ponytail: synchronous decode, even for "ASYNC" loads. Tree sprites are small
    // (~1k px); move decoding to a worker thread if startup gets slow.
    pub fn load_image(&mut self, path: PathBuf, flags: TexFlags) -> Rc<ImageSlot> {
        let key = (path, flags);
        if let Some(slot) = self.images.get(&key) {
            return slot.clone();
        }
        let slot = Rc::new(ImageSlot::load(&key.0, flags));
        self.images.insert(key, slot.clone());
        slot
    }
}

pub fn load_texture(path: &Path, flags: TexFlags) -> Option<Texture2D> {
    let decoded = image::ImageReader::open(path)
        .and_then(|reader| reader.with_guessed_format())
        .map_err(image::ImageError::IoError)
        .and_then(|reader| reader.decode());
    let rgba = match decoded {
        Ok(img) => img.to_rgba8(),
        Err(err) => {
            eprintln!("failed to load image {}: {err}", path.display());
            return None;
        }
    };
    let (w, h) = rgba.dimensions();
    let tex = make_texture(w, h, rgba.as_raw(), flags);
    if tex.is_none() {
        eprintln!("image too large: {}", path.display());
    }
    tex
}

fn make_texture(w: u32, h: u32, rgba: &[u8], flags: TexFlags) -> Option<Texture2D> {
    if w > u16::MAX as u32 || h > u16::MAX as u32 {
        return None;
    }
    let tex = Texture2D::from_rgba8(w as u16, h as u16, rgba);
    tex.set_filter(FilterMode::Linear);
    // SAFETY: GL context is live on the main thread.
    let ctx = unsafe { get_internal_gl() }.quad_context;
    let id = tex.raw_miniquad_id();
    if !flags.clamp {
        ctx.texture_set_wrap(id, TextureWrap::Repeat, TextureWrap::Repeat);
    }
    if flags.mipmap {
        ctx.texture_generate_mipmaps(id);
        ctx.texture_set_min_filter(id, FilterMode::Linear, MipmapFilterMode::Linear);
    }
    Some(tex)
}

/// A white anti-aliased disc; its quadrants are the four rounded corners.
fn make_corner_texture() -> Texture2D {
    const SIZE: u16 = 128;
    let radius = SIZE as f32 / 2.0;
    let mut bytes = Vec::with_capacity(SIZE as usize * SIZE as usize * 4);
    for y in 0..SIZE {
        for x in 0..SIZE {
            let (dx, dy) = (x as f32 + 0.5 - radius, y as f32 + 0.5 - radius);
            let coverage = (radius - (dx * dx + dy * dy).sqrt() + 0.5).clamp(0.0, 1.0);
            bytes.extend([255, 255, 255, (coverage * 255.0) as u8]);
        }
    }
    let texture = Texture2D::from_rgba8(SIZE, SIZE, &bytes);
    texture.set_filter(FilterMode::Linear);
    texture
}

/// PoB's bitmap fonts and the reskin's TrueType fonts behind one interface.
pub enum UiFont {
    Bitmap(Font),
    Ttf(Box<TtfFont>),
}

impl UiFont {
    pub fn string_width(&self, height: i32, text: &str) -> i32 {
        match self {
            UiFont::Bitmap(font) => font.string_width(height, text),
            UiFont::Ttf(font) => font.string_width(height, text),
        }
    }

    pub fn cursor_index(&self, height: i32, text: &str, x: i32, y: i32) -> usize {
        match self {
            UiFont::Bitmap(font) => font.cursor_index(height, text, x, y),
            UiFont::Ttf(font) => font.cursor_index(height, text, x, y),
        }
    }

    pub fn draw(&self, sink: &mut QuadSink, pos: (f32, f32), align: Align, height: i32, color: &mut [f32; 4], text: &str) {
        match self {
            UiFont::Bitmap(font) => font.draw(sink, pos, align, height, color, text),
            UiFont::Ttf(font) => font.draw(sink, pos, align, height, color, text),
        }
    }
}
