//! Map linear scRGB capture to the recorder's opaque SDR BGRA pixels on the GPU.
//! Keep the white scale and highlight curve in sync with Quickshell's capture_color.cpp.

use windows::Win32::Devices::Display::*;
use windows::Win32::Foundation::*;
use windows::Win32::Graphics::Direct3D::Fxc::D3DCompile;
use windows::Win32::Graphics::Direct3D11::*;
use windows::Win32::Graphics::Dxgi::Common::*;
use windows::Win32::Graphics::Dxgi::{CreateDXGIFactory1, IDXGIFactory1, IDXGIOutput6};
use windows::Win32::Graphics::Gdi::*;
use windows::core::*;

pub fn white_scale(monitor: HMONITOR) -> Option<f32> {
    // The capture device and monitor may belong to different adapters.
    unsafe {
        let factory: IDXGIFactory1 = CreateDXGIFactory1().ok()?;
        for i in 0.. {
            let adapter = factory.EnumAdapters1(i).ok()?;
            for j in 0.. {
                let Ok(output) = adapter.EnumOutputs(j) else { break };
                let Ok(desc) = output.cast::<IDXGIOutput6>().and_then(|o| o.GetDesc1()) else { continue };
                if desc.AttachedToDesktop.as_bool() && desc.Monitor == monitor {
                    if desc.ColorSpace != DXGI_COLOR_SPACE_RGB_FULL_G2084_NONE_P2020 {
                        return None;
                    }
                    // DisplayConfig uses thousandths of scRGB reference white (80 nits).
                    return Some(sdr_white_level(monitor).unwrap_or(1000).max(1000) as f32 / 1000.0);
                }
            }
        }
    }
    None
}

fn sdr_white_level(monitor: HMONITOR) -> Option<u32> {
    unsafe {
        let mut info = MONITORINFOEXW::default();
        info.monitorInfo.cbSize = size_of::<MONITORINFOEXW>() as u32;
        if !GetMonitorInfoW(monitor, &mut info.monitorInfo).as_bool() {
            return None;
        }
        for _ in 0..3 {
            let (mut np, mut nm) = (0, 0);
            if GetDisplayConfigBufferSizes(QDC_ONLY_ACTIVE_PATHS, &mut np, &mut nm) != ERROR_SUCCESS || np == 0 {
                return None;
            }
            let mut paths = vec![DISPLAYCONFIG_PATH_INFO::default(); np as usize];
            let mut modes = vec![DISPLAYCONFIG_MODE_INFO::default(); nm as usize];
            let result = QueryDisplayConfig(
                QDC_ONLY_ACTIVE_PATHS,
                &mut np,
                paths.as_mut_ptr(),
                &mut nm,
                modes.as_mut_ptr(),
                None,
            );
            if result == ERROR_INSUFFICIENT_BUFFER {
                continue;
            }
            if result != ERROR_SUCCESS {
                return None;
            }
            let mut target = None;
            for path in &paths[..np as usize] {
                let mut source = DISPLAYCONFIG_SOURCE_DEVICE_NAME::default();
                source.header = DISPLAYCONFIG_DEVICE_INFO_HEADER {
                    r#type: DISPLAYCONFIG_DEVICE_INFO_GET_SOURCE_NAME,
                    size: size_of_val(&source) as u32,
                    adapterId: path.sourceInfo.adapterId,
                    id: path.sourceInfo.id,
                };
                if DisplayConfigGetDeviceInfo(&mut source.header) != 0 {
                    return None;
                }
                if source.viewGdiDeviceName != info.szDevice {
                    continue;
                }
                // A cloned source has no unique physical white level.
                if target.replace(path.targetInfo).is_some() {
                    return None;
                }
            }
            let target = target?;
            let mut white = DISPLAYCONFIG_SDR_WHITE_LEVEL::default();
            white.header = DISPLAYCONFIG_DEVICE_INFO_HEADER {
                r#type: DISPLAYCONFIG_DEVICE_INFO_GET_SDR_WHITE_LEVEL,
                size: size_of_val(&white) as u32,
                adapterId: target.adapterId,
                id: target.id,
            };
            return (DisplayConfigGetDeviceInfo(&mut white.header) == 0).then_some(white.SDRWhiteLevel);
        }
    }
    None
}

const SHADER: &str = r#"
Texture2D<float4> source : register(t0);
RWTexture2D<unorm float4> dest : register(u0);

float srgb(float v) {
    return v <= 0.0031308 ? 12.92 * v : 1.055 * pow(v, 1.0 / 2.4) - 0.055;
}

[numthreads(8, 8, 1)]
void main(uint3 id : SV_DispatchThreadID) {
    uint w, h;
    dest.GetDimensions(w, h);
    if (id.x >= w || id.y >= h) return;

    float3 rgb = clamp(source.Load(int3(id.xy, 0)).rgb, 0.0, 65504.0) / whiteScale;
    float peak = max(rgb.r, max(rgb.g, rgb.b));
    // Roll off highlights together to preserve channel ratios above the knee.
    if (peak > 0.75) {
        float mapped = 1.0 - 0.25 / (1.0 + (peak - 0.75) / 0.25);
        rgb *= mapped / peak;
    }
    // R8G8B8A8 supports typed UAV stores. Media Foundation RGB32 expects B first.
    dest[id.xy] = float4(srgb(rgb.b), srgb(rgb.g), srgb(rgb.r), 1.0);
}
"#;

pub struct ToneMapper {
    input: ID3D11Texture2D,
    output: ID3D11Texture2D,
    srv: ID3D11ShaderResourceView,
    uav: ID3D11UnorderedAccessView,
    shader: ID3D11ComputeShader,
    size: (u32, u32),
}

impl ToneMapper {
    pub fn new(device: &ID3D11Device, width: u32, height: u32, scale: f32) -> Result<Self> {
        unsafe {
            // One shader and two crop-sized textures for the entire recording.
            let source = format!("static const float whiteScale = {scale:.6};\n{SHADER}");
            let mut blob = None;
            D3DCompile(
                source.as_ptr().cast(),
                source.len(),
                None,
                None,
                None,
                s!("main"),
                s!("cs_5_0"),
                0,
                0,
                &mut blob,
                None,
            )?;
            let blob = blob.unwrap();
            let code = std::slice::from_raw_parts(blob.GetBufferPointer().cast(), blob.GetBufferSize());
            let mut shader = None;
            device.CreateComputeShader(code, None, Some(&mut shader))?;
            let texture = |format, bind: D3D11_BIND_FLAG| -> Result<ID3D11Texture2D> {
                let mut tex = None;
                device.CreateTexture2D(
                    &D3D11_TEXTURE2D_DESC {
                        Width: width,
                        Height: height,
                        MipLevels: 1,
                        ArraySize: 1,
                        Format: format,
                        BindFlags: bind.0 as u32,
                        SampleDesc: DXGI_SAMPLE_DESC { Count: 1, Quality: 0 },
                        ..Default::default()
                    },
                    None,
                    Some(&mut tex),
                )?;
                Ok(tex.unwrap())
            };
            // WGC surfaces need not have shader-resource binding.
            let input = texture(DXGI_FORMAT_R16G16B16A16_FLOAT, D3D11_BIND_SHADER_RESOURCE)?;
            let output = texture(DXGI_FORMAT_R8G8B8A8_UNORM, D3D11_BIND_UNORDERED_ACCESS)?;
            let (mut srv, mut uav) = (None, None);
            device.CreateShaderResourceView(&input, None, Some(&mut srv))?;
            device.CreateUnorderedAccessView(&output, None, Some(&mut uav))?;
            Ok(Self {
                input,
                output,
                srv: srv.unwrap(),
                uav: uav.unwrap(),
                shader: shader.unwrap(),
                size: (width, height),
            })
        }
    }

    pub fn convert(
        &self,
        context: &ID3D11DeviceContext,
        frame: &ID3D11Texture2D,
        crop: &D3D11_BOX,
        staging: &ID3D11Texture2D,
    ) {
        unsafe {
            context.CopySubresourceRegion(&self.input, 0, 0, 0, 0, frame, 0, Some(crop));
            context.CSSetShader(&self.shader, None);
            context.CSSetShaderResources(0, Some(&[Some(self.srv.clone())]));
            context.CSSetUnorderedAccessViews(0, 1, Some(&Some(self.uav.clone())), None);
            context.Dispatch(self.size.0.div_ceil(8), self.size.1.div_ceil(8), 1);
            context.CSSetShaderResources(0, Some(&[None]));
            context.CSSetUnorderedAccessViews(0, 1, Some(&None), None);
            context.CopyResource(staging, &self.output);
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use windows::Win32::Graphics::Direct3D::D3D_DRIVER_TYPE_WARP;

    #[test]
    fn maps_cropped_scrgb_to_bgra_on_warp() -> Result<()> {
        // An in-memory software device only. No capture session or physical display.
        unsafe {
            let (mut device, mut context) = (None, None);
            D3D11CreateDevice(
                None,
                D3D_DRIVER_TYPE_WARP,
                HMODULE::default(),
                D3D11_CREATE_DEVICE_FLAG(0),
                None,
                D3D11_SDK_VERSION,
                Some(&mut device),
                None,
                Some(&mut context),
            )?;
            let (device, context) = (device.unwrap(), context.unwrap());
            let mapper = ToneMapper::new(&device, 4, 1, 2.0)?;
            let mut desc = D3D11_TEXTURE2D_DESC {
                Width: 6,
                Height: 1,
                MipLevels: 1,
                ArraySize: 1,
                Format: DXGI_FORMAT_R16G16B16A16_FLOAT,
                SampleDesc: DXGI_SAMPLE_DESC { Count: 1, Quality: 0 },
                ..Default::default()
            };
            let (mut frame, mut staging) = (None, None);
            device.CreateTexture2D(&desc, None, Some(&mut frame))?;
            desc.Width = 4;
            desc.Format = DXGI_FORMAT_R8G8B8A8_UNORM;
            desc.Usage = D3D11_USAGE_STAGING;
            desc.CPUAccessFlags = D3D11_CPU_ACCESS_READ.0 as u32;
            device.CreateTexture2D(&desc, None, Some(&mut staging))?;
            let (frame, staging) = (frame.unwrap(), staging.unwrap());
            // FP16 RGBA. Skip the guards, then test black, midtones, diffuse white, HDR.
            let mut pixels = [
                [0x3c00u16; 4],
                [0xbc00, 0, 0, 0],
                [0x3c00, 0x3800, 0, 0],
                [0x4000; 4],
                [0x4400, 0x4000, 0, 0],
                [0x3c00; 4],
            ];
            let crop = D3D11_BOX { left: 1, top: 0, front: 0, right: 5, bottom: 1, back: 1 };
            for red in [188u8, 0] {
                context.UpdateSubresource(&frame, 0, None, pixels.as_ptr().cast(), 6 * 8, 0);
                mapper.convert(&context, &frame, &crop, &staging);
                let mut mapped = D3D11_MAPPED_SUBRESOURCE::default();
                context.Map(&staging, 0, D3D11_MAP_READ, 0, Some(&mut mapped))?;
                let actual = mapped.pData.cast::<[u8; 16]>().read_unaligned();
                context.Unmap(&staging, 0);
                let expected = [0, 0, 0, 255, 0, 137, red, 255, 240, 240, 240, 255, 0, 184, 250, 255];
                assert!(actual.iter().zip(expected).all(|(a, b)| a.abs_diff(b) <= 1), "{actual:?}");
                pixels[2][0] = 0;
            }
        }
        Ok(())
    }
}
