//! Loader for PoE2's `.dds.zst` texture arrays (zstd-compressed DDS, DX10 header).
//! Layers are decoded to RGBA on demand: the full arrays would take ~700 MB as RGBA,
//! while a frame only ever shows a handful of layers.

use std::ffi::{CStr, c_char};
use std::io::Read;
use std::path::Path;
use std::sync::OnceLock;

use macroquad::miniquad::{RawId, TextureId};
use macroquad::texture::Texture2D;

const DATA_OFFSET_LEGACY: usize = 128;
const DATA_OFFSET_DX10: usize = 148;

#[derive(Clone, Copy, Debug, PartialEq)]
enum Format {
    Bc1,
    Bc7,
    Rgba8,
    Bgra8,
}

impl Format {
    fn from_dxgi(code: u32) -> Option<Format> {
        match code {
            71 | 72 => Some(Format::Bc1),
            98 | 99 => Some(Format::Bc7),
            28 | 29 => Some(Format::Rgba8),
            87 | 91 => Some(Format::Bgra8),
            _ => None,
        }
    }

    fn mip_size(self, width: usize, height: usize) -> usize {
        let blocks = width.div_ceil(4).max(1) * height.div_ceil(4).max(1);
        match self {
            Format::Bc1 => blocks * 8,
            Format::Bc7 => blocks * 16,
            Format::Rgba8 | Format::Bgra8 => width * height * 4,
        }
    }
}

pub struct DdsImage {
    pub width: u32,
    pub height: u32,
    pub layers: usize,
    format: Format,
    mips: usize,
    data: Vec<u8>,
    layer_stride: usize,
}

fn read_u32(bytes: &[u8], offset: usize) -> Result<u32, String> {
    bytes
        .get(offset..offset + 4)
        .map(|b| u32::from_le_bytes([b[0], b[1], b[2], b[3]]))
        .ok_or_else(|| "truncated DDS header".to_string())
}

pub fn is_dds(path: &Path) -> bool {
    let name = path.to_string_lossy().to_ascii_lowercase();
    name.ends_with(".dds.zst") || name.ends_with(".dds")
}

pub fn load(path: &Path) -> Result<DdsImage, String> {
    let file = std::fs::read(path).map_err(|e| e.to_string())?;
    let bytes = if path.extension().is_some_and(|ext| ext.eq_ignore_ascii_case("zst")) {
        let mut out = Vec::new();
        ruzstd::decoding::StreamingDecoder::new(file.as_slice())
            .map_err(|e| e.to_string())?
            .read_to_end(&mut out)
            .map_err(|e| e.to_string())?;
        out
    } else {
        file
    };
    parse(bytes)
}

fn parse(bytes: Vec<u8>) -> Result<DdsImage, String> {
    if bytes.get(0..4) != Some(b"DDS ") {
        return Err("not a DDS file".into());
    }
    let height = read_u32(&bytes, 12)?;
    let width = read_u32(&bytes, 16)?;
    let mips = read_u32(&bytes, 28)?.max(1) as usize;
    let (format, layers, offset) = match bytes.get(84..88) {
        Some(b"DX10") => {
            let dxgi = read_u32(&bytes, 128)?;
            let format = Format::from_dxgi(dxgi).ok_or(format!("unsupported DXGI format {dxgi}"))?;
            (format, read_u32(&bytes, 140)?.max(1) as usize, DATA_OFFSET_DX10)
        }
        Some(b"DXT1") => (Format::Bc1, 1, DATA_OFFSET_LEGACY),
        _ => return Err("unsupported DDS pixel format".into()),
    };
    let layer_stride: usize = (0..mips)
        .map(|mip| format.mip_size((width as usize >> mip).max(1), (height as usize >> mip).max(1)))
        .sum();
    let data = bytes[offset..].to_vec();
    if data.len() < layer_stride * layers {
        return Err(format!("DDS data too short: {} < {}", data.len(), layer_stride * layers));
    }
    Ok(DdsImage { width, height, layers, format, mips, data, layer_stride })
}

const GL_COMPRESSED_RGBA_S3TC_DXT1_EXT: u32 = 0x83F1;
const GL_COMPRESSED_RGBA_BPTC_UNORM: u32 = 0x8E8C;
const GL_TEXTURE_BINDING_2D: u32 = 0x8069;

/// Which block-compressed formats the GPU driver accepts (macOS OpenGL has no BC7).
fn gpu_supports(format: Format) -> bool {
    static SUPPORT: OnceLock<(bool, bool)> = OnceLock::new();
    let (bc1, bc7) = *SUPPORT.get_or_init(|| {
        let extensions = gl_extensions();
        let has = |name: &str| extensions.iter().any(|e| e == name);
        let bc1 = has("GL_EXT_texture_compression_s3tc");
        let bc7 = has("GL_ARB_texture_compression_bptc") || has("GL_EXT_texture_compression_bptc");
        eprintln!("GPU texture compression: BC1={bc1} BC7={bc7}");
        (bc1, bc7)
    });
    match format {
        Format::Bc1 => bc1,
        Format::Bc7 => bc7,
        Format::Rgba8 | Format::Bgra8 => false,
    }
}

fn gl_extensions() -> Vec<String> {
    use macroquad::miniquad::native::gl::*;
    // SAFETY: called on the main thread with the GL context current.
    unsafe {
        let mut count: GLint = 0;
        glGetIntegerv(GL_NUM_EXTENSIONS, &mut count);
        (0..count.max(0) as u32)
            .filter_map(|i| {
                let name = glGetStringi(GL_EXTENSIONS, i);
                (!name.is_null()).then(|| CStr::from_ptr(name as *const c_char).to_string_lossy().into_owned())
            })
            .collect()
    }
}

impl DdsImage {
    /// Uploads one layer, mip chain included, still block-compressed, like SimpleGraphic does.
    /// Returns None when the driver lacks the format; callers then decode on the CPU.
    pub fn upload_compressed(&self, layer: usize, clamp: bool) -> Option<Texture2D> {
        use macroquad::miniquad::native::gl::*;
        let internal_format = match self.format {
            Format::Bc1 => GL_COMPRESSED_RGBA_S3TC_DXT1_EXT,
            Format::Bc7 => GL_COMPRESSED_RGBA_BPTC_UNORM,
            Format::Rgba8 | Format::Bgra8 => return None,
        };
        if !gpu_supports(self.format) {
            return None;
        }
        let wrap = if clamp { GL_CLAMP_TO_EDGE } else { GL_REPEAT } as GLint;
        // SAFETY: main thread, GL context current. The previous texture binding is restored
        // so miniquad's binding cache stays valid.
        unsafe {
            while glGetError() != GL_NO_ERROR {}
            let mut previous: GLint = 0;
            glGetIntegerv(GL_TEXTURE_BINDING_2D, &mut previous);
            let mut id: GLuint = 0;
            glGenTextures(1, &mut id);
            glBindTexture(GL_TEXTURE_2D, id);
            let mut offset = layer * self.layer_stride;
            for mip in 0..self.mips {
                let (w, h) = ((self.width as usize >> mip).max(1), (self.height as usize >> mip).max(1));
                let size = self.format.mip_size(w, h);
                let bytes = &self.data[offset..offset + size];
                glCompressedTexImage2D(GL_TEXTURE_2D, mip as GLint, internal_format, w as GLsizei, h as GLsizei, 0, size as GLsizei, bytes.as_ptr() as *const _);
                offset += size;
            }
            glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_BASE_LEVEL, 0);
            glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_MAX_LEVEL, self.mips as GLint - 1);
            glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_MIN_FILTER, GL_LINEAR_MIPMAP_LINEAR as GLint);
            glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_MAG_FILTER, GL_LINEAR as GLint);
            glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_WRAP_S, wrap);
            glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_WRAP_T, wrap);
            let error = glGetError();
            glBindTexture(GL_TEXTURE_2D, previous as GLuint);
            if error != GL_NO_ERROR {
                eprintln!("compressed texture upload failed (GL error {error:#x}), decoding on CPU");
                glDeleteTextures(1, &id);
                return None;
            }
            // ponytail: unmanaged textures are never freed; images are cached for the whole
            // session anyway. Only a script restart (F5 in dev mode) leaks them.
            Some(Texture2D::from_miniquad_texture(TextureId::from_raw_id(RawId::OpenGl(id))))
        }
    }

    /// Decodes the top mip of one array layer to RGBA8.
    pub fn decode_layer(&self, layer: usize) -> Result<Vec<u8>, String> {
        let (w, h) = (self.width as usize, self.height as usize);
        let start = layer * self.layer_stride;
        let src = &self.data[start..start + self.format.mip_size(w, h)];
        match self.format {
            Format::Rgba8 => Ok(src.to_vec()),
            Format::Bgra8 => Ok(src.chunks_exact(4).flat_map(|p| [p[2], p[1], p[0], p[3]]).collect()),
            Format::Bc1 | Format::Bc7 => {
                let mut pixels = vec![0u32; w * h];
                let result = if self.format == Format::Bc1 {
                    texture2ddecoder::decode_bc1a(src, w, h, &mut pixels)
                } else {
                    texture2ddecoder::decode_bc7(src, w, h, &mut pixels)
                };
                result.map_err(str::to_string)?;
                // The decoder packs pixels as little-endian BGRA.
                Ok(pixels.iter().flat_map(|p| {
                    let [b, g, r, a] = p.to_le_bytes();
                    [r, g, b, a]
                }).collect())
            }
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn header(width: u32, height: u32, mips: u32, dxgi: u32, layers: u32) -> Vec<u8> {
        let mut h = vec![0u8; DATA_OFFSET_DX10];
        h[0..4].copy_from_slice(b"DDS ");
        h[12..16].copy_from_slice(&height.to_le_bytes());
        h[16..20].copy_from_slice(&width.to_le_bytes());
        h[28..32].copy_from_slice(&mips.to_le_bytes());
        h[84..88].copy_from_slice(b"DX10");
        h[128..132].copy_from_slice(&dxgi.to_le_bytes());
        h[140..144].copy_from_slice(&layers.to_le_bytes());
        h
    }

    #[test]
    fn rgba_array_layers_skip_mip_chains() {
        // 2x2 RGBA, 2 mips (16 + 4 bytes per layer), 2 layers.
        let mut bytes = header(2, 2, 2, 28, 2);
        bytes.extend([1u8; 16]);
        bytes.extend([9u8; 4]);
        bytes.extend([2u8; 16]);
        bytes.extend([9u8; 4]);
        let dds = parse(bytes).unwrap();
        assert_eq!(dds.layers, 2);
        assert_eq!(dds.decode_layer(1).unwrap(), vec![2u8; 16]);
    }

    #[test]
    fn bc1_solid_block_decodes_to_rgba() {
        // One BC1 block: color0 = pure red (RGB565 0xF800), all indices 0.
        let mut bytes = header(4, 4, 1, 71, 1);
        bytes.extend([0x00, 0xF8, 0x00, 0x00, 0, 0, 0, 0]);
        let rgba = parse(bytes).unwrap().decode_layer(0).unwrap();
        assert_eq!(&rgba[0..4], &[255, 0, 0, 255]);
    }

    #[test]
    fn rejects_short_data() {
        let bytes = header(4, 4, 1, 98, 3);
        assert!(parse(bytes).is_err());
    }
}
