# Liquid Glass

Settings › General › Design picks the classic black island or Liquid Glass. The choice is the pref
`island.design` (`classic` or `glass`); on the Mac it is the `appDesign` key (`classic` or `liquidGlass`,
`AppDesign.swift`).

Liquid Glass follows macOS 26's Control Center in Openbar's dark: what is behind the open island shows through,
blurred and dimmed to about a quarter, and every tile, card, round button and menu on it is a pane of glass of
its own. Active controls are solid white.

## How the page draws it

- `src/shared/glass/design.ts` puts `data-design` on the root element of every window, from the same
  preferences handshake that sets the language, so nothing flashes in the classic look. Mirrors on other displays
  show the closed island, which is near-black in both designs, so they keep the classic markup.
- Every glass rule in `src/shared/glass/glass.css` starts from `:root[data-design="glass"]`. The classic design
  keeps exactly the rules it had.
- `data-glass-backdrop` says who draws what is behind the glass: `native` (the compositor, below), `css` (a
  browser over `?desktop`, where the page blurs its own backdrop) or `none` (a darker, solid plate).
- `src/shared/glass/pointer.ts` lights a pane where the pointer is; pressed glass swells a little.

## How the desktop shows through on Windows

A web view cannot see other windows, and DWM's Mica and Acrylic fill a whole window rectangle, while the
island's window covers the display. So `src-tauri/src/glass.rs`:

1. sets `DWMWA_USE_HOSTBACKDROPBRUSH` on the window and puts a `Windows.UI.Composition` visual under the
   web view (`CreateDesktopWindowTarget`, not topmost), filled with `CreateHostBackdropBrush()`, which DWM
   fills with the blurred desktop behind the window;
2. clips each visual to an outline the page sends with `glass_set_shapes`: the SVG path the page paints
   (`M`, `L`, `C`, `Z`), turned into a Direct2D path geometry, so a notch, a capsule on a side edge and the round
   buttons get exactly their shape. Only outlines painted as glass are sent: the strip that keeps the pointer
   between the taskbar widget and its panel never shows the desktop;
3. lets the page paint the tint on top.

The island (`island/surface/hits.ts`), the taskbar panel, the tray's sessions panel, a screenshot preview in
its own window and the island's context menu, which reaches past the island, send their outlines
(`useGlassOutline`; the menu once it has materialized). A hidden island (Hidden until hover) sends none. A
backdrop that comes in fades in over 170 ms with the tint the page paints over it, so the blurred desktop never
shows bare; outlines go again when the window moves to a display of another scale. The Settings window is transparent on Windows; in Liquid
Glass it is Acrylic with a dark title bar.

The island stays in screenshots and recordings: DWM composes the backdrop like any window content.

## Where there is no glass

Windows draws its materials as flat colour with Transparency effects off, in a remote session and without
graphics acceleration (the Basic Render Driver of a VM without a GPU); Windows 10 has no host backdrop at all.
`glass_backdrop` reports `none` there and the page paints a solid, opaque plate; `glass_solid_reason` lets Settings say
which. Turning Transparency effects on or off while Openbar runs sends `glass://backdrop`, and every window asks
again, and an open Settings window gains or loses its Acrylic. If composition fails, the backdrops go and the
pages paint the plate until the design is picked again.

Linux reports `none`: WebKitGTK can't see behind its window, and blur behind a window is the compositor's to give
(`_KDE_NET_WM_BLUR_BEHIND_REGION` on KWin X11, `ext-background-effect-v1` or `org_kde_kwin_blur` on Wayland,
picom's own rules). Asking for it, cut to the strips `linux/island.rs` already shapes the window to, is the next
step; until then Linux has the panes on the solid plate.

Reduce motion turns off the press swell and the materialize animation of menus; Increase contrast darkens the
plate and brightens the edges.
