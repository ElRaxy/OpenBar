// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MF DEV, Adrian and the Openbar contributors

//! Liquid Glass: what is behind the island, shown through the shapes it draws.
//!
//! The page cannot see past its own window, so the desktop under the glass
//! comes from the system compositor. On Windows that is Windows.UI.Composition's
//! host backdrop: a visual under the transparent web view, clipped to each
//! shape the page reports, that DWM fills with the blurred desktop behind the
//! window. The page paints the tint, rim and highlights on top. The island
//! stays in screenshots: DWM composes the backdrop like any window content.

use serde::Serialize;
use serde_json::Value;
use std::sync::atomic::{AtomicBool, AtomicU8, Ordering};
use tauri::{AppHandle, Manager, Runtime, WebviewWindow};

use crate::island::Drawn;

/// Settings › General › Design is Liquid Glass.
static ON: AtomicBool = AtomicBool::new(false);
/// `backdrop()` asked once while the glass is on (0 not yet, 1 native, 2 none):
/// enumerating the adapters every frame would cost more than the frame.
static NATIVE: AtomicU8 = AtomicU8::new(0);

fn native() -> bool {
    match NATIVE.load(Ordering::Relaxed) {
        1 => true,
        2 => false,
        _ => {
            let yes = backdrop() == Backdrop::Native;
            NATIVE.store(if yes { 1 } else { 2 }, Ordering::Relaxed);
            yes
        }
    }
}

/// Who draws what is behind the glass, as the page's `data-glass-backdrop`.
#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize)]
#[serde(rename_all = "lowercase")]
pub enum Backdrop {
    /// The system compositor shows the blurred desktop under each shape.
    Native,
    /// Nothing behind can be shown: the page paints a darker, solid plate.
    None,
}

/// The compositor's materials need a real GPU, transparency effects on and a
/// local session: Windows draws Mica and host backdrops as flat colour in a
/// remote session, on the Basic Render Driver (a VM without a GPU) and with
/// transparency effects or the energy saver turning them off.
fn backdrop_for(remote: bool, effects: bool, gpu: bool) -> Backdrop {
    if remote || !effects || !gpu {
        Backdrop::None
    } else {
        Backdrop::Native
    }
}

pub fn backdrop() -> Backdrop {
    let (remote, effects, gpu) = platform::conditions();
    backdrop_for(remote, effects, gpu)
}

/// What the page shows behind its glass; asked again on `glass://backdrop`.
#[tauri::command]
pub fn glass_backdrop() -> Backdrop {
    backdrop()
}

pub fn wants_glass(prefs: &Value) -> bool {
    prefs.pointer("/island/design").and_then(Value::as_str) == Some("glass")
}

/// Turns the backdrop on or off with the design (prefs::apply; `before` is None at launch).
pub fn apply_prefs<R: Runtime>(app: &AppHandle<R>, before: Option<&Value>, value: &Value) {
    let on = wants_glass(value);
    if before.is_some_and(|b| wants_glass(b) == on) {
        return;
    }
    ON.store(on, Ordering::Relaxed);
    NATIVE.store(0, Ordering::Relaxed);
    if !on {
        if let Some(window) = app.get_webview_window(crate::island::LABEL) {
            let w = window.clone();
            let _ = window.run_on_main_thread(move || platform::clear(&w));
        }
    }
}

/// The shapes the island draws this frame, in its CSS pixels. Main thread only.
pub fn island_drawn<R: Runtime>(window: &WebviewWindow<R>, shapes: &[Drawn]) {
    if ON.load(Ordering::Relaxed) && native() {
        platform::set_shapes(window, shapes);
    }
}

/// A shape in the window's physical pixels: where its backdrop goes and how it is rounded.
#[derive(Clone, Copy, Debug, PartialEq)]
#[cfg_attr(not(windows), allow(dead_code))]
struct Plate {
    x: f32,
    y: f32,
    width: f32,
    height: f32,
    radius: f32,
}

/// The backdrop for one drawn shape. The compositor rounds all four corners
/// alike, so a shape with square top corners (a notch against the screen's
/// top edge) is lifted by its radius: the rounded corners it gains are above
/// the window, where nothing shows.
#[cfg_attr(not(windows), allow(dead_code))]
fn plate(shape: &Drawn, scale: f64) -> Option<Plate> {
    let r = shape.rect;
    if !(r.width > 0.5 && r.height > 0.5) {
        return None;
    }
    let limit = (r.width / 2.0).min(r.height / 2.0);
    let bottom = r.bottom_radius.clamp(0.0, limit);
    let top = r.top_radius.clamp(0.0, limit);
    let lift = if top + 0.5 < bottom { bottom } else { 0.0 };
    let radius = if lift > 0.0 { bottom } else { top.max(bottom) };
    Some(Plate {
        x: (r.x * scale) as f32,
        y: ((r.y - lift) * scale) as f32,
        width: (r.width * scale) as f32,
        height: ((r.height + lift) * scale) as f32,
        radius: (radius * scale) as f32,
    })
}

#[cfg(windows)]
mod platform {
    use std::cell::RefCell;
    use std::collections::HashMap;

    use tauri::{Runtime, WebviewWindow};
    use windows::System::{DispatcherQueue, DispatcherQueueController};
    use windows::UI::Composition::Desktop::DesktopWindowTarget;
    use windows::UI::Composition::{
        CompositionBackdropBrush, CompositionRoundedRectangleGeometry, Compositor, ContainerVisual,
        SpriteVisual,
    };
    use windows::UI::ViewManagement::UISettings;
    use windows::Win32::Foundation::HWND;
    use windows::Win32::Graphics::Dwm::{DWMWINDOWATTRIBUTE, DwmSetWindowAttribute};
    use windows::Win32::Graphics::Dxgi::{
        CreateDXGIFactory1, DXGI_ADAPTER_FLAG_SOFTWARE, IDXGIFactory1,
    };
    use windows::Win32::UI::WindowsAndMessaging::{GetSystemMetrics, SM_REMOTESESSION};
    use windows::Win32::System::WinRT::Composition::ICompositorDesktopInterop;
    use windows::Win32::System::WinRT::{
        CreateDispatcherQueueController, DQTAT_COM_NONE, DQTYPE_THREAD_CURRENT,
        DispatcherQueueOptions,
    };
    use windows::core::{BOOL, Interface, Result};
    use windows_numerics::{Vector2, Vector3};

    use super::{Plate, plate};
    use crate::island::Drawn;

    /// (remote session, transparency effects on, a GPU that draws them).
    pub fn conditions() -> (bool, bool, bool) {
        let remote = unsafe { GetSystemMetrics(SM_REMOTESESSION) } != 0;
        let effects = UISettings::new()
            .and_then(|u| u.AdvancedEffectsEnabled())
            .unwrap_or(true);
        (remote, effects, has_gpu())
    }

    /// Some adapter is real hardware: not a software one and not the Basic
    /// Render Driver (vendor 0x1414, device 0x8C) a VM without a GPU has.
    fn has_gpu() -> bool {
        let Ok(factory) = (unsafe { CreateDXGIFactory1::<IDXGIFactory1>() }) else {
            return true;
        };
        let mut i = 0;
        while let Ok(adapter) = unsafe { factory.EnumAdapters1(i) } {
            i += 1;
            let Ok(desc) = (unsafe { adapter.GetDesc1() }) else {
                continue;
            };
            let software = desc.Flags & DXGI_ADAPTER_FLAG_SOFTWARE.0 as u32 != 0;
            let basic = desc.VendorId == 0x1414 && desc.DeviceId == 0x8C;
            if !software && !basic {
                return true;
            }
        }
        false
    }

    /// Lets a desktop (non-UWP) window use host backdrop brushes. Windows 11.
    const DWMWA_USE_HOSTBACKDROPBRUSH: DWMWINDOWATTRIBUTE = DWMWINDOWATTRIBUTE(17);

    struct Glass {
        /// Kept alive: the compositor needs a dispatcher queue on its thread.
        _queue: Option<DispatcherQueueController>,
        compositor: Compositor,
        brush: CompositionBackdropBrush,
        windows: HashMap<isize, Surface>,
        /// Composition failed once; the page falls back to its own tint.
        broken: bool,
    }

    struct Surface {
        _target: DesktopWindowTarget,
        root: ContainerVisual,
        shapes: Vec<Shape>,
        last: Vec<Plate>,
    }

    struct Shape {
        visual: SpriteVisual,
        geometry: CompositionRoundedRectangleGeometry,
    }

    thread_local! {
        static GLASS: RefCell<Option<Glass>> = const { RefCell::new(None) };
    }

    fn start() -> Result<Glass> {
        let queue = if DispatcherQueue::GetForCurrentThread().is_ok() {
            None
        } else {
            Some(unsafe {
                CreateDispatcherQueueController(DispatcherQueueOptions {
                    dwSize: size_of::<DispatcherQueueOptions>() as u32,
                    threadType: DQTYPE_THREAD_CURRENT,
                    apartmentType: DQTAT_COM_NONE,
                })?
            })
        };
        let compositor = Compositor::new()?;
        let brush = compositor.CreateHostBackdropBrush()?;
        Ok(Glass {
            _queue: queue,
            compositor,
            brush,
            windows: HashMap::new(),
            broken: false,
        })
    }

    fn surface(compositor: &Compositor, hwnd: HWND) -> Result<Surface> {
        let on = BOOL(1);
        unsafe {
            DwmSetWindowAttribute(
                hwnd,
                DWMWA_USE_HOSTBACKDROPBRUSH,
                &on as *const BOOL as *const _,
                size_of::<BOOL>() as u32,
            )?;
        }
        let interop: ICompositorDesktopInterop = compositor.cast()?;
        // Not topmost: the visuals go under the web view's child window.
        let target = unsafe { interop.CreateDesktopWindowTarget(hwnd, false)? };
        let root = compositor.CreateContainerVisual()?;
        root.SetRelativeSizeAdjustment(Vector2 { X: 1.0, Y: 1.0 })?;
        target.SetRoot(&root)?;
        Ok(Surface {
            _target: target,
            root,
            shapes: Vec::new(),
            last: Vec::new(),
        })
    }

    fn shape(compositor: &Compositor, brush: &CompositionBackdropBrush) -> Result<Shape> {
        let visual = compositor.CreateSpriteVisual()?;
        visual.SetBrush(brush)?;
        let geometry = compositor.CreateRoundedRectangleGeometry()?;
        visual.SetClip(&compositor.CreateGeometricClipWithGeometry(&geometry)?)?;
        Ok(Shape { visual, geometry })
    }

    fn place(shape: &Shape, p: &Plate) -> Result<()> {
        shape.visual.SetOffset(Vector3 {
            X: p.x,
            Y: p.y,
            Z: 0.0,
        })?;
        let size = Vector2 {
            X: p.width,
            Y: p.height,
        };
        shape.visual.SetSize(size)?;
        shape.geometry.SetSize(size)?;
        shape.geometry.SetCornerRadius(Vector2 {
            X: p.radius,
            Y: p.radius,
        })?;
        Ok(())
    }

    fn update(glass: &mut Glass, hwnd: HWND, plates: &[Plate]) -> Result<()> {
        let key = hwnd.0 as isize;
        if !glass.windows.contains_key(&key) {
            let s = surface(&glass.compositor, hwnd)?;
            glass.windows.insert(key, s);
        }
        let Glass {
            compositor,
            brush,
            windows,
            ..
        } = glass;
        let surface = windows.get_mut(&key).expect("inserted above");
        if surface.last == plates {
            return Ok(());
        }
        while surface.shapes.len() < plates.len() {
            let s = shape(compositor, brush)?;
            surface.root.Children()?.InsertAtTop(&s.visual)?;
            surface.shapes.push(s);
        }
        for (i, s) in surface.shapes.iter().enumerate() {
            match plates.get(i) {
                Some(p) => {
                    place(s, p)?;
                    s.visual.SetIsVisible(true)?;
                }
                None => s.visual.SetIsVisible(false)?,
            }
        }
        surface.last = plates.to_vec();
        Ok(())
    }

    pub fn set_shapes<R: Runtime>(window: &WebviewWindow<R>, shapes: &[Drawn]) {
        let Ok(handle) = window.hwnd() else { return };
        let hwnd = HWND(handle.0 as _);
        let scale = window.scale_factor().unwrap_or(1.0);
        let plates: Vec<Plate> = shapes.iter().filter_map(|s| plate(s, scale)).collect();
        GLASS.with_borrow_mut(|glass| {
            if glass.is_none() {
                match start() {
                    Ok(g) => *glass = Some(g),
                    Err(e) => {
                        eprintln!("glass: no compositor: {e}");
                        return;
                    }
                }
            }
            let Some(g) = glass.as_mut() else { return };
            if g.broken {
                return;
            }
            if let Err(e) = update(g, hwnd, &plates) {
                eprintln!("glass: backdrop failed: {e}");
                g.broken = true;
                g.windows.remove(&(hwnd.0 as isize));
            }
        });
    }

    /// Drops the window's backdrop: its visuals go with the target.
    pub fn clear<R: Runtime>(window: &WebviewWindow<R>) {
        let Ok(handle) = window.hwnd() else { return };
        GLASS.with_borrow_mut(|glass| {
            if let Some(g) = glass.as_mut() {
                g.windows.remove(&(handle.0 as isize));
                g.broken = false;
            }
        });
    }
}

#[cfg(not(windows))]
mod platform {
    use crate::island::Drawn;
    use tauri::{Runtime, WebviewWindow};

    /// Linux asks its compositor for blur in its own module; until then the page paints the plate.
    pub fn conditions() -> (bool, bool, bool) {
        (false, true, false)
    }


    pub fn set_shapes<R: Runtime>(_window: &WebviewWindow<R>, _shapes: &[Drawn]) {}

    pub fn clear<R: Runtime>(_window: &WebviewWindow<R>) {}
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::island::HitRect;

    fn drawn(x: f64, y: f64, w: f64, h: f64, top: f64, bottom: f64) -> Drawn {
        Drawn::from(HitRect {
            x,
            y,
            width: w,
            height: h,
            top_radius: top,
            bottom_radius: bottom,
        })
    }

    #[test]
    fn the_desktop_shows_through_only_with_a_gpu_effects_and_a_local_session() {
        assert_eq!(backdrop_for(false, true, true), Backdrop::Native);
        assert_eq!(backdrop_for(true, true, true), Backdrop::None);
        assert_eq!(backdrop_for(false, false, true), Backdrop::None);
        assert_eq!(backdrop_for(false, true, false), Backdrop::None);
        assert_eq!(serde_json::to_string(&Backdrop::Native).unwrap(), "\"native\"");
    }

    #[test]
    fn design_reads_the_island_pref() {
        assert!(wants_glass(&serde_json::json!({"island": {"design": "glass"}})));
        assert!(!wants_glass(&serde_json::json!({"island": {"design": "classic"}})));
        assert!(!wants_glass(&serde_json::json!({})));
    }

    #[test]
    fn a_capsule_keeps_its_place_and_radius_in_physical_pixels() {
        let p = plate(&drawn(100.0, 8.0, 200.0, 36.0, 18.0, 18.0), 1.5).unwrap();
        assert_eq!(
            p,
            Plate {
                x: 150.0,
                y: 12.0,
                width: 300.0,
                height: 54.0,
                radius: 27.0
            }
        );
    }

    #[test]
    fn a_notch_is_lifted_so_its_top_corners_stay_square_on_screen() {
        let p = plate(&drawn(10.0, 0.0, 400.0, 200.0, 0.0, 28.0), 1.0).unwrap();
        assert_eq!(p.y, -28.0);
        assert_eq!(p.height, 228.0);
        assert_eq!(p.radius, 28.0);
    }

    #[test]
    fn radii_never_pass_half_the_shape_and_empty_shapes_draw_nothing() {
        let p = plate(&drawn(0.0, 0.0, 40.0, 40.0, 30.0, 30.0), 1.0).unwrap();
        assert_eq!(p.radius, 20.0);
        assert!(plate(&drawn(0.0, 0.0, 0.0, 40.0, 0.0, 0.0), 1.0).is_none());
    }
}
