// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 MF DEV, Adrian and the Openbar contributors

//! Liquid Glass: what is behind the island, shown through the shapes it draws.
//!
//! The page cannot see past its own window, so the desktop under the glass
//! comes from the system compositor. On Windows that is Windows.UI.Composition's
//! host backdrop: a visual under the transparent web view, which DWM fills with
//! the blurred desktop behind the window, clipped to the exact outline the page
//! paints (its SVG path, turned into a Direct2D geometry). Only the outlines the
//! page paints as glass are sent, so nothing shows where the page draws nothing
//! (the strip that keeps the pointer between the taskbar widget and its panel).
//! The page paints the tint on top. The island stays in screenshots: DWM
//! composes the backdrop like any window content.

use serde::{Deserialize, Serialize};
use serde_json::Value;
use std::sync::atomic::{AtomicBool, AtomicU8, Ordering};
use tauri::{AppHandle, Emitter, Runtime, WebviewWindow};

/// Settings › General › Design is Liquid Glass.
static ON: AtomicBool = AtomicBool::new(false);
/// `backdrop()` asked once while the glass is on (0 not yet, 1 native, 2 none):
/// enumerating the adapters every frame would cost more than the frame.
static NATIVE: AtomicU8 = AtomicU8::new(0);
/// Composition failed in this window session (it does on Windows 10, which has
/// no host backdrop): the pages paint their solid plate until the design is
/// picked again.
static BROKEN: AtomicBool = AtomicBool::new(false);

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
/// transparency effects turned off.
fn backdrop_for(remote: bool, effects: bool, gpu: bool) -> Backdrop {
    if remote || !effects || !gpu {
        Backdrop::None
    } else {
        Backdrop::Native
    }
}

pub fn backdrop() -> Backdrop {
    let (remote, effects, gpu) = platform::conditions();
    backdrop_for(remote, effects, gpu && !BROKEN.load(Ordering::Relaxed))
}

/// Sent when transparency effects are turned on or off: every window asks
/// `glass_backdrop` again and sends its outlines again.
pub const BACKDROP_EVENT: &str = "glass://backdrop";

/// What the page shows behind its glass; asked again on `BACKDROP_EVENT`.
#[tauri::command]
pub fn glass_backdrop() -> Backdrop {
    backdrop()
}

/// Why nothing behind can show, for Settings to say so: transparency effects
/// are off ("effects"), or the session or the graphics can't draw them
/// ("hardware"). None where the desktop shows through.
fn solid_reason_for(remote: bool, effects: bool, gpu: bool) -> Option<&'static str> {
    match backdrop_for(remote, effects, gpu) {
        Backdrop::Native => None,
        // Turning effects on helps only where the rest is there (not on Windows 10 or without a GPU).
        Backdrop::None if !effects && !remote && gpu => Some("effects"),
        Backdrop::None => Some("hardware"),
    }
}

#[tauri::command]
pub fn glass_solid_reason() -> Option<&'static str> {
    let (remote, effects, gpu) = platform::conditions();
    solid_reason_for(remote, effects, gpu && !BROKEN.load(Ordering::Relaxed))
}

pub fn wants_glass(prefs: &Value) -> bool {
    prefs.pointer("/island/design").and_then(Value::as_str) == Some("glass")
}

/// The material behind a glass window (Settings): Acrylic, the desktop blurred
/// behind it, where the compositor draws it; nothing where it would be flat.
pub fn window_effects() -> Option<tauri::utils::config::WindowEffectsConfig> {
    (backdrop() == Backdrop::Native).then(|| {
        tauri::window::EffectsBuilder::new()
            .effect(tauri::window::Effect::Acrylic)
            .build()
    })
}

/// Turns the backdrop on or off with the design (prefs::apply; `before` is None at launch).
pub fn apply_prefs<R: Runtime>(app: &AppHandle<R>, before: Option<&Value>, value: &Value) {
    let on = wants_glass(value);
    if before.is_some_and(|b| wants_glass(b) == on) {
        return;
    }
    ON.store(on, Ordering::Relaxed);
    NATIVE.store(0, Ordering::Relaxed);
    BROKEN.store(false, Ordering::Relaxed);
    if before.is_some() {
        crate::settings::apply_design(app, on);
    } else {
        watch(app);
    }
    if !on {
        // Every window's backdrop goes: the island's, the taskbar panel's, the
        // sessions panel's and a screenshot preview's.
        let _ = app.run_on_main_thread(platform::clear_all);
    }
}

/// Follows Windows' Transparency effects while the app runs: turned off, the
/// backdrops go and the pages paint their solid plate; turned on, they come back.
fn watch<R: Runtime>(app: &AppHandle<R>) {
    static WATCHING: std::sync::Once = std::sync::Once::new();
    WATCHING.call_once(|| {
        let app = app.clone();
        platform::on_effects_changed(move || {
            NATIVE.store(0, Ordering::Relaxed);
            if !native() {
                let _ = app.run_on_main_thread(platform::clear_all);
            }
            // An open Settings window gains or loses its Acrylic too.
            if ON.load(Ordering::Relaxed) {
                crate::settings::apply_design(&app, true);
            }
            let _ = app.emit(BACKDROP_EVENT, ());
        });
    });
}

/// One outline the page paints as glass: an SVG path in its CSS pixels, drawn at `x`, `y`.
#[derive(Clone, Debug, Default, Deserialize, Serialize, PartialEq)]
#[cfg_attr(not(windows), allow(dead_code))]
pub struct GlassPath {
    pub d: String,
    pub x: f64,
    pub y: f64,
}

/// The outlines the window paints as glass this frame, every one of them; an
/// empty list takes the backdrop away. A synchronous command, so it runs on the
/// main thread, where the compositor lives.
#[tauri::command]
pub fn glass_set_shapes<R: Runtime>(window: WebviewWindow<R>, shapes: Vec<GlassPath>) {
    if ON.load(Ordering::Relaxed) && native() && !platform::set_shapes(&window, &shapes) {
        // The pages paint their solid plate from now on.
        BROKEN.store(true, Ordering::Relaxed);
        NATIVE.store(0, Ordering::Relaxed);
        let _ = window.emit(BACKDROP_EVENT, ());
    }
}

/// A piece of an outline in the window's physical pixels.
#[derive(Clone, Copy, Debug, PartialEq)]
#[cfg_attr(not(windows), allow(dead_code))]
enum Seg {
    Move(f32, f32),
    Line(f32, f32),
    Cubic([f32; 6]),
    Close,
}

#[derive(Clone, Copy, Debug, PartialEq)]
#[cfg_attr(not(windows), allow(dead_code))]
enum Tok {
    Cmd(char),
    Num(f64),
}

#[cfg_attr(not(windows), allow(dead_code))]
fn tokens(d: &str) -> Option<Vec<Tok>> {
    // Paths are ASCII; anything else is not one of the island's outlines.
    if !d.is_ascii() {
        return None;
    }
    let b = d.as_bytes();
    let mut out = Vec::new();
    let mut i = 0;
    while i < b.len() {
        let c = b[i] as char;
        if c.is_whitespace() || c == ',' {
            i += 1;
        } else if c.is_ascii_alphabetic() && c != 'e' && c != 'E' {
            out.push(Tok::Cmd(c));
            i += 1;
        } else {
            let start = i;
            i += 1;
            while i < b.len() {
                let ch = b[i] as char;
                let exponent_sign = (ch == '-' || ch == '+') && matches!(b[i - 1], b'e' | b'E');
                if ch.is_ascii_digit() || ch == '.' || ch == 'e' || ch == 'E' || exponent_sign {
                    i += 1;
                } else {
                    break;
                }
            }
            out.push(Tok::Num(d[start..i].parse().ok()?));
        }
    }
    Some(out)
}

/// The commands the island's outlines are made of (geometry.ts): absolute M, L,
/// C and Z, moved by `dx`, `dy` and scaled to physical pixels. None for
/// anything else, so a path the parser does not know draws no glass rather
/// than a wrong one.
#[cfg_attr(not(windows), allow(dead_code))]
fn segments(d: &str, dx: f64, dy: f64, scale: f64) -> Option<Vec<Seg>> {
    let at = |x: f64, y: f64| (((x + dx) * scale) as f32, ((y + dy) * scale) as f32);
    let mut out = Vec::new();
    let mut cmd = ' ';
    let mut nums: Vec<f64> = Vec::new();
    for tok in tokens(d)? {
        match tok {
            Tok::Cmd('Z') | Tok::Cmd('z') => {
                if !nums.is_empty() {
                    return None;
                }
                out.push(Seg::Close);
                cmd = ' ';
            }
            Tok::Cmd(c @ ('M' | 'L' | 'C')) => {
                if !nums.is_empty() {
                    return None;
                }
                cmd = c;
            }
            Tok::Cmd(_) => return None,
            Tok::Num(n) => {
                if cmd == ' ' {
                    return None;
                }
                nums.push(n);
                let need = if cmd == 'C' { 6 } else { 2 };
                if nums.len() == need {
                    match cmd {
                        'M' => {
                            let (x, y) = at(nums[0], nums[1]);
                            out.push(Seg::Move(x, y));
                            // Pairs after a move are lines (SVG).
                            cmd = 'L';
                        }
                        'L' => {
                            let (x, y) = at(nums[0], nums[1]);
                            out.push(Seg::Line(x, y));
                        }
                        _ => {
                            let (a, b) = at(nums[0], nums[1]);
                            let (c, e) = at(nums[2], nums[3]);
                            let (f, g) = at(nums[4], nums[5]);
                            out.push(Seg::Cubic([a, b, c, e, f, g]));
                        }
                    }
                    nums.clear();
                }
            }
        }
    }
    let starts = matches!(out.first(), Some(Seg::Move(..)));
    (starts && nums.is_empty() && out.iter().all(Seg::is_finite)).then_some(out)
}

#[cfg_attr(not(windows), allow(dead_code))]
impl Seg {
    fn is_finite(&self) -> bool {
        match self {
            Seg::Move(x, y) | Seg::Line(x, y) => x.is_finite() && y.is_finite(),
            Seg::Cubic(p) => p.iter().all(|v| v.is_finite()),
            Seg::Close => true,
        }
    }
}

/// The box around every point of an outline (control points included), whole pixels.
#[cfg_attr(not(windows), allow(dead_code))]
fn bounds(segs: &[Seg]) -> Option<(f32, f32, f32, f32)> {
    let mut points = segs.iter().flat_map(|s| match *s {
        Seg::Move(x, y) | Seg::Line(x, y) => vec![(x, y)],
        Seg::Cubic(p) => vec![(p[0], p[1]), (p[2], p[3]), (p[4], p[5])],
        Seg::Close => vec![],
    });
    let first = points.next()?;
    let (mut l, mut t, mut r, mut b) = (first.0, first.1, first.0, first.1);
    for (x, y) in points {
        l = l.min(x);
        t = t.min(y);
        r = r.max(x);
        b = b.max(y);
    }
    let (l, t) = (l.floor(), t.floor());
    let (w, h) = (r.ceil() - l, b.ceil() - t);
    (w >= 1.0 && h >= 1.0).then_some((l, t, w, h))
}

#[cfg(windows)]
mod platform {
    use std::cell::RefCell;
    use std::collections::HashMap;
    use std::time::Duration;

    use tauri::{Runtime, WebviewWindow};
    use windows::Foundation::TypedEventHandler;
    use windows::Graphics::IGeometrySource2D;
    use windows::System::{DispatcherQueue, DispatcherQueueController};
    use windows::UI::Composition::Desktop::DesktopWindowTarget;
    use windows::UI::Composition::{
        CompositionBackdropBrush, CompositionPath, CompositionPathGeometry, Compositor,
        ContainerVisual, SpriteVisual,
    };
    use windows::UI::ViewManagement::UISettings;
    use windows::Win32::Foundation::{E_NOTIMPL, HWND};
    use windows::Win32::Graphics::Direct2D::Common::{
        D2D1_BEZIER_SEGMENT, D2D1_FIGURE_BEGIN_FILLED, D2D1_FIGURE_END_CLOSED,
        D2D1_FIGURE_END_OPEN, D2D1_FILL_MODE_WINDING,
    };
    use windows::Win32::Graphics::Direct2D::{
        D2D1_FACTORY_TYPE_SINGLE_THREADED, D2D1CreateFactory, ID2D1Factory, ID2D1Geometry,
        ID2D1PathGeometry,
    };
    use windows::Win32::Graphics::Dwm::{DWMWINDOWATTRIBUTE, DwmSetWindowAttribute};
    use windows::Win32::Graphics::Dxgi::{
        CreateDXGIFactory1, DXGI_ADAPTER_FLAG_SOFTWARE, IDXGIFactory1,
    };
    use windows::Win32::System::WinRT::Composition::ICompositorDesktopInterop;
    use windows::Win32::System::WinRT::Graphics::Direct2D::{
        IGeometrySource2DInterop, IGeometrySource2DInterop_Impl,
    };
    use windows::Win32::System::WinRT::{
        CreateDispatcherQueueController, DQTAT_COM_NONE, DQTYPE_THREAD_CURRENT,
        DispatcherQueueOptions,
    };
    use windows::Win32::UI::WindowsAndMessaging::{GetSystemMetrics, IsWindow, SM_REMOTESESSION};
    use windows::core::{BOOL, HSTRING, Interface, Ref, Result, implement};
    use windows_numerics::{Vector2, Vector3};

    use super::{GlassPath, Seg, bounds, segments};

    /// (remote session, transparency effects on, graphics that draw them:
    /// a GPU and Windows 11, where host backdrops came in).
    pub fn conditions() -> (bool, bool, bool) {
        let remote = unsafe { GetSystemMetrics(SM_REMOTESESSION) } != 0;
        let effects = UISettings::new()
            .and_then(|u| u.AdvancedEffectsEnabled())
            .unwrap_or(true);
        (remote, effects, windows_11() && has_gpu())
    }

    /// Settings › Accessibility › Visual effects › Animation effects.
    fn animations() -> bool {
        UISettings::new()
            .and_then(|u| u.AnimationsEnabled())
            .unwrap_or(true)
    }

    fn windows_11() -> bool {
        crate::diagnostics::registry(
            r"SOFTWARE\Microsoft\Windows NT\CurrentVersion",
            "CurrentBuild",
        )
        .and_then(|build| build.parse::<u32>().ok())
        .is_none_or(|build| build >= 22000)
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

    /// A Direct2D outline handed to the compositor as a `CompositionPath`.
    #[implement(IGeometrySource2D, IGeometrySource2DInterop)]
    struct Outline(ID2D1Geometry);

    impl windows::Graphics::IGeometrySource2D_Impl for Outline_Impl {}

    impl IGeometrySource2DInterop_Impl for Outline_Impl {
        fn GetGeometry(&self) -> Result<ID2D1Geometry> {
            Ok(self.0.clone())
        }

        fn TryGetGeometryUsingFactory(&self, _factory: Ref<ID2D1Factory>) -> Result<ID2D1Geometry> {
            Err(E_NOTIMPL.into())
        }
    }

    struct Glass {
        /// Kept alive: the compositor needs a dispatcher queue on its thread.
        _queue: Option<DispatcherQueueController>,
        compositor: Compositor,
        brush: CompositionBackdropBrush,
        d2d: ID2D1Factory,
        windows: HashMap<isize, Surface>,
        /// Composition failed once; the page's own tint is all there is.
        broken: bool,
    }

    struct Surface {
        _target: DesktopWindowTarget,
        root: ContainerVisual,
        shapes: Vec<Shape>,
        last: Vec<GlassPath>,
        last_scale: f64,
    }

    struct Shape {
        visual: SpriteVisual,
        geometry: CompositionPathGeometry,
        shown: bool,
    }

    /// How long a backdrop takes to come in: the panels' own fade (taskbar.css).
    const FADE_IN: Duration = Duration::from_millis(170);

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
        let d2d = unsafe { D2D1CreateFactory(D2D1_FACTORY_TYPE_SINGLE_THREADED, None)? };
        Ok(Glass {
            _queue: queue,
            compositor,
            brush,
            d2d,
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
            last_scale: 0.0,
        })
    }

    fn shape(compositor: &Compositor, brush: &CompositionBackdropBrush) -> Result<Shape> {
        let visual = compositor.CreateSpriteVisual()?;
        visual.SetBrush(brush)?;
        let geometry = compositor.CreatePathGeometry()?;
        visual.SetClip(&compositor.CreateGeometricClipWithGeometry(&geometry)?)?;
        visual.SetIsVisible(false)?;
        Ok(Shape {
            visual,
            geometry,
            shown: false,
        })
    }

    /// The outline as a Direct2D path, relative to its box's corner at `ox`, `oy`.
    fn outline(d2d: &ID2D1Factory, segs: &[Seg], ox: f32, oy: f32) -> Result<ID2D1PathGeometry> {
        let v = |x: f32, y: f32| Vector2 {
            X: x - ox,
            Y: y - oy,
        };
        let geometry = unsafe { d2d.CreatePathGeometry()? };
        let sink = unsafe { geometry.Open()? };
        let mut open = false;
        unsafe {
            sink.SetFillMode(D2D1_FILL_MODE_WINDING);
            for seg in segs {
                match *seg {
                    Seg::Move(x, y) => {
                        if open {
                            sink.EndFigure(D2D1_FIGURE_END_OPEN);
                        }
                        sink.BeginFigure(v(x, y), D2D1_FIGURE_BEGIN_FILLED);
                        open = true;
                    }
                    Seg::Line(x, y) if open => sink.AddLine(v(x, y)),
                    Seg::Cubic(p) if open => sink.AddBezier(&D2D1_BEZIER_SEGMENT {
                        point1: v(p[0], p[1]),
                        point2: v(p[2], p[3]),
                        point3: v(p[4], p[5]),
                    }),
                    Seg::Close if open => {
                        sink.EndFigure(D2D1_FIGURE_END_CLOSED);
                        open = false;
                    }
                    _ => {}
                }
            }
            if open {
                sink.EndFigure(D2D1_FIGURE_END_OPEN);
            }
            sink.Close()?;
        }
        Ok(geometry)
    }

    fn place(d2d: &ID2D1Factory, shape: &Shape, segs: &[Seg]) -> Result<bool> {
        let Some((l, t, w, h)) = bounds(segs) else {
            return Ok(false);
        };
        let geometry: ID2D1Geometry = outline(d2d, segs, l, t)?.cast()?;
        let source: IGeometrySource2D = Outline(geometry).into();
        shape.geometry.SetPath(&CompositionPath::Create(&source)?)?;
        // The visual covers only the outline's box: DWM blurs what the visual covers.
        shape.visual.SetOffset(Vector3 { X: l, Y: t, Z: 0.0 })?;
        shape.visual.SetSize(Vector2 { X: w, Y: h })?;
        Ok(true)
    }

    fn update(glass: &mut Glass, hwnd: HWND, shapes: &[GlassPath], scale: f64) -> Result<()> {
        let key = hwnd.0 as isize;
        if !glass.windows.contains_key(&key) {
            // Screenshot previews come and go: a closed window's visuals go with it.
            glass
                .windows
                .retain(|k, _| unsafe { IsWindow(Some(HWND(*k as _))) }.as_bool());
            let s = surface(&glass.compositor, hwnd)?;
            glass.windows.insert(key, s);
        }
        let Glass {
            compositor,
            brush,
            d2d,
            windows,
            ..
        } = glass;
        let surface = windows.get_mut(&key).expect("inserted above");
        if surface.last == shapes && surface.last_scale == scale {
            return Ok(());
        }
        let outlines: Vec<Vec<Seg>> = shapes
            .iter()
            .filter_map(|s| segments(&s.d, s.x, s.y, scale))
            .collect();
        while surface.shapes.len() < outlines.len() {
            let s = shape(compositor, brush)?;
            surface.root.Children()?.InsertAtTop(&s.visual)?;
            surface.shapes.push(s);
        }
        for (i, s) in surface.shapes.iter_mut().enumerate() {
            let shown = match outlines.get(i) {
                Some(segs) => place(d2d, s, segs)?,
                None => false,
            };
            // Windows' "Animation effects" off: the backdrop comes at once, as the page's tint does.
            if shown && !s.shown && animations() {
                // Fades in with the tint the page paints over it, so the
                // blurred desktop never shows bare.
                let fade = compositor.CreateScalarKeyFrameAnimation()?;
                fade.InsertKeyFrame(0.0, 0.0)?;
                fade.InsertKeyFrame(1.0, 1.0)?;
                fade.SetDuration(FADE_IN.into())?;
                s.visual.StartAnimation(&HSTRING::from("Opacity"), &fade)?;
            }
            s.visual.SetIsVisible(shown)?;
            s.shown = shown;
        }
        surface.last = shapes.to_vec();
        surface.last_scale = scale;
        Ok(())
    }

    /// False once composition has failed: nothing behind can show.
    pub fn set_shapes<R: Runtime>(window: &WebviewWindow<R>, shapes: &[GlassPath]) -> bool {
        let Ok(handle) = window.hwnd() else {
            return true;
        };
        let hwnd = HWND(handle.0 as _);
        let scale = window.scale_factor().unwrap_or(1.0);
        GLASS.with_borrow_mut(|glass| {
            if glass.is_none() {
                match start() {
                    Ok(g) => *glass = Some(g),
                    Err(e) => {
                        eprintln!("glass: no compositor: {e}");
                        return false;
                    }
                }
            }
            let Some(g) = glass.as_mut() else {
                return false;
            };
            if g.broken {
                return false;
            }
            if let Err(e) = update(g, hwnd, shapes, scale) {
                eprintln!("glass: backdrop failed: {e}");
                g.broken = true;
                g.windows.clear();
                return false;
            }
            true
        })
    }

    /// Drops every window's backdrop: the visuals go with their targets. On the main thread.
    pub fn clear_all() {
        GLASS.with_borrow_mut(|glass| {
            if let Some(g) = glass.as_mut() {
                g.windows.clear();
                g.broken = false;
            }
        });
    }

    /// Calls `changed` (on a thread of the system's) whenever Transparency effects
    /// are turned on or off. The settings object lives as long as the app.
    pub fn on_effects_changed(changed: impl Fn() + Send + 'static) {
        let Ok(settings) = UISettings::new() else {
            return;
        };
        let handler = TypedEventHandler::new(move |_, _| {
            changed();
            Ok(())
        });
        if settings.AdvancedEffectsEnabledChanged(&handler).is_ok() {
            std::mem::forget(settings);
        }
    }
}

#[cfg(not(windows))]
mod platform {
    use super::GlassPath;
    use tauri::{Runtime, WebviewWindow};

    /// Linux asks its compositor for blur in its own module; until then the page paints the plate.
    pub fn conditions() -> (bool, bool, bool) {
        (false, true, false)
    }

    pub fn set_shapes<R: Runtime>(_window: &WebviewWindow<R>, _shapes: &[GlassPath]) -> bool {
        true
    }

    pub fn clear_all() {}

    pub fn on_effects_changed(_changed: impl Fn() + Send + 'static) {}
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn the_desktop_shows_through_only_with_a_gpu_effects_and_a_local_session() {
        assert_eq!(backdrop_for(false, true, true), Backdrop::Native);
        assert_eq!(backdrop_for(true, true, true), Backdrop::None);
        assert_eq!(backdrop_for(false, false, true), Backdrop::None);
        assert_eq!(backdrop_for(false, true, false), Backdrop::None);
        assert_eq!(
            serde_json::to_string(&Backdrop::Native).unwrap(),
            "\"native\""
        );
    }

    #[test]
    fn settings_names_why_the_glass_is_solid() {
        assert_eq!(solid_reason_for(false, true, true), None);
        assert_eq!(solid_reason_for(false, false, true), Some("effects"));
        assert_eq!(solid_reason_for(false, true, false), Some("hardware"));
        assert_eq!(solid_reason_for(true, true, true), Some("hardware"));
        assert_eq!(solid_reason_for(false, false, false), Some("hardware"));
    }

    #[test]
    fn design_reads_the_island_pref() {
        assert!(wants_glass(
            &serde_json::json!({"island": {"design": "glass"}})
        ));
        assert!(!wants_glass(
            &serde_json::json!({"island": {"design": "classic"}})
        ));
        assert!(!wants_glass(&serde_json::json!({})));
    }

    #[test]
    fn an_outline_is_moved_to_its_place_and_scaled_to_physical_pixels() {
        let segs = segments("M0 0 L10 0 C10 5 5 10 0 10 Z", 100.0, 8.0, 1.5).unwrap();
        assert_eq!(
            segs,
            vec![
                Seg::Move(150.0, 12.0),
                Seg::Line(165.0, 12.0),
                Seg::Cubic([165.0, 19.5, 157.5, 27.0, 150.0, 27.0]),
                Seg::Close,
            ]
        );
        assert_eq!(bounds(&segs), Some((150.0, 12.0, 15.0, 15.0)));
    }

    #[test]
    fn numbers_keep_their_signs_and_exponents() {
        let segs = segments("M-1.5 2e-3 L3E1 -4", 0.0, 0.0, 1.0).unwrap();
        assert_eq!(segs, vec![Seg::Move(-1.5, 0.002), Seg::Line(30.0, -4.0)]);
    }

    #[test]
    fn the_islands_real_outline_parses() {
        // A side-edge capsule as edgePath turns it (geometry.ts), with its curves.
        let d = "M35.08 23.5852 L35.08 115.46480000000003 C35.08 124.59958976500002 27.674789765 132.00480000000002 18.54 132.00480000000002 L18.54 132.00480000000002 C9.405210234999998 132.00480000000002 2 124.599589 2 115.4648 L2 23.5852 C2 14.45 9.4 7.04 18.54 7.04 C27.67 7.04 35.08 14.45 35.08 23.5852 Z";
        let segs = segments(d, 0.0, 0.0, 1.0).unwrap();
        assert_eq!(segs.len(), 9);
        assert_eq!(segs.last(), Some(&Seg::Close));
    }

    #[test]
    fn paths_the_parser_does_not_know_draw_nothing() {
        assert_eq!(segments("m0 0 l10 10", 0.0, 0.0, 1.0), None);
        assert_eq!(segments("M0 0 A5 5 0 0 1 10 10", 0.0, 0.0, 1.0), None);
        assert_eq!(segments("L10 10", 0.0, 0.0, 1.0), None);
        assert_eq!(segments("M0 0 L10", 0.0, 0.0, 1.0), None);
        assert_eq!(segments("M0 0 L10 Z", 0.0, 0.0, 1.0), None);
        assert_eq!(segments("", 0.0, 0.0, 1.0), None);
        // Not ASCII: refused whole rather than cut inside a character.
        assert_eq!(segments("M0 0 L\u{e9}1 1", 0.0, 0.0, 1.0), None);
        assert_eq!(bounds(&[Seg::Move(1.0, 1.0)]), None);
    }
}
