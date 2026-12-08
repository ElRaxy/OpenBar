"""Finish the chalk grids (after grids.py):

  python3 gridfix.py grid.json <out dir>

- does what grids.py leaves out (the terminals' title rules re-spaced for the real font,
  icons nested as <svg x= y=> get the same treatment as the others);
- draws the family's own black panel and per-cell tiles from grid.json "sheet" (glass
  tiles and white hand-drawn strokes, see STYLE below), so grids.py gets no "tile"/"panel";
- the light files are the dark ones: the family keeps its black sheet in both themes, so
  the mono icons need their dark-mode colours there too.
"""
import json
import math
import os
import random
import re
import shutil
import sys

cfg = json.load(open(sys.argv[1]))
out = sys.argv[2]
sheet = cfg.get("sheet", {})
ROOT = os.path.dirname(os.path.abspath(__file__))   # grid.json font paths are relative to this folder


def f(v):
    return f"{v:.1f}".rstrip("0").rstrip(".")


def rough_line(rnd, x1, y1, x2, y2, r):
    """A slightly bowed hand line as an SVG path (one stroke)."""
    L = math.hypot(x2 - x1, y2 - y1) or 1
    j = lambda: (rnd.random() - 0.5) * 2 * r
    bow = (rnd.random() - 0.5) * r * min(1.0, L / 80) * 1.6
    nx, ny = -(y2 - y1) / L, (x2 - x1) / L
    mx, my = (x1 + x2) / 2 + nx * bow, (y1 + y2) / 2 + ny * bow
    return f"M{f(x1 + j())} {f(y1 + j())} Q{f(mx)} {f(my)} {f(x2 + j())} {f(y2 + j())}"


def rough_ellipse(rnd, cx, cy, rx, ry, r, turns=1.08):
    """A loose hand-drawn ellipse that overruns its start a little."""
    n, a0 = 36, rnd.random() * math.pi * 2
    p1, p2, p3 = (rnd.random() * 6.28 for _ in range(3))
    pts = []
    for i in range(int(n * turns) + 1):
        a = a0 + i / n * math.pi * 2
        k = 1 + r * 0.01 * (0.6 * math.sin(2 * a + p1) + 0.4 * math.sin(3 * a + p2)) + r * 0.006 * (i / n) * math.sin(p3)
        pts.append((cx + math.cos(a) * rx * k, cy + math.sin(a) * ry * k))
    return "M" + " L".join(f"{f(x)} {f(y)}" for x, y in pts)


def cell_markup(x, y, i, rnd, uid):
    """Markup drawn under one icon whose 40 px box starts at (x, y)."""
    st = sheet.get("style", "overshoot")
    tw, th = sheet.get("w", 124), sheet.get("h", 96)
    cx = x + 20
    rx, ry = cx - tw / 2, y - 12
    col, a, w = sheet.get("stroke", "#FFFFFF"), sheet.get("alpha", 0.55), sheet.get("width", 1.2)
    rad = sheet.get("radius", 14)
    o = ""
    if sheet.get("glass"):
        o += (f'<rect x="{f(rx)}" y="{f(ry)}" width="{tw}" height="{th}" rx="{rad}" fill="url(#gs-glass)"/>'
              f'<rect x="{f(rx + 0.75)}" y="{f(ry + 0.75)}" width="{tw - 1.5}" height="{th - 1.5}" rx="{rad - 0.75}" fill="none" stroke="url(#gs-rim)" stroke-width="1.5"/>')
    sa = f'fill="none" stroke="{col}" stroke-opacity="{a}" stroke-width="{w}" stroke-linecap="round"'
    if st == "overshoot":
        ov, r = sheet.get("over", 6), sheet.get("rough", 0.8)
        x0, y0, x1, y1 = rx, ry, rx + tw, ry + th
        d = " ".join(rough_line(rnd, *seg, r) for seg in [
            (x0 - ov, y0, x1 + ov, y0), (x1, y0 - ov, x1, y1 + ov), (x1 + ov, y1, x0 - ov, y1), (x0, y1 + ov, x0, y0 - ov)])
        o += f'<path d="{d}" {sa}/>'
    elif st == "chalk":
        r = sheet.get("rough", 1.6)
        d = " ".join(rough_ellipse(rnd, cx, y + 20, sheet.get("rx", 31), sheet.get("ry", 29), r * 4, 1.1) for _ in range(2))
        o += f'<path d="{d}" {sa} filter="url(#gs-chalk)"/>'
    elif st == "tech":
        t = sheet.get("tick", 9)
        x0, y0, x1, y1 = rx, ry, rx + tw, ry + th
        d = ""
        for (px, py, sx, sy) in [(x0, y0, 1, 1), (x1, y0, -1, 1), (x1, y1, -1, -1), (x0, y1, 1, -1)]:
            d += f"M{f(px)} {f(py + sy * t)} V{f(py)} H{f(px + sx * t)} "
        o += f'<path d="{d}" {sa.replace("round", "square")}/>'
        if sheet.get("index"):
            o += (f'<text x="{f(x0 + 5)}" y="{f(y0 + 13)}" font-family="{sheet.get("index_font", "monospace")}" font-size="9" '
                  f'fill="{col}" fill-opacity="{a}" letter-spacing="0.5">{i + 1:02d}</text>')
    elif st == "circle":
        r = sheet.get("rough", 1.2)
        d = rough_ellipse(rnd, cx, y + 20, sheet.get("rx", 33) + rnd.random() * 4, sheet.get("ry", 30) + rnd.random() * 4, r * 4, 1.18)
        o += f'<path d="{d}" {sa}/>'
    elif st == "hair":
        pass
    return o


def defs():
    g = sheet.get("glass") or {}
    if not g:
        g = {}
    top, bot = g.get("top", "#1C1D20"), g.get("bottom", "#0A0A0B")
    rim = g.get("rim", 0.35)
    return ('<defs>'
            f'<linearGradient id="gs-glass" x1="0" y1="0" x2="0" y2="1"><stop offset="0" stop-color="{top}" stop-opacity="{g.get("op", 0.95)}"/>'
            f'<stop offset="1" stop-color="{bot}" stop-opacity="{g.get("op", 0.95)}"/></linearGradient>'
            '<linearGradient id="gs-rim" x1="0" y1="0" x2="0.6" y2="1">'
            f'<stop offset="0" stop-color="#FFFFFF" stop-opacity="{rim}"/><stop offset="0.45" stop-color="#FFFFFF" stop-opacity="{rim * 0.15}"/>'
            f'<stop offset="1" stop-color="#FFFFFF" stop-opacity="{rim * 0.45}"/></linearGradient>'
            '<filter id="gs-chalk" x="-10%" y="-10%" width="120%" height="120%"><feTurbulence type="fractalNoise" baseFrequency="1.1" numOctaves="2" seed="4" result="n"/>'
            '<feColorMatrix in="n" type="matrix" values="0 0 0 0 1  0 0 0 0 1  0 0 0 0 1  0 0 0 -2.2 1.5" result="m"/>'
            '<feComposite in="SourceGraphic" in2="m" operator="in"/></filter>'
            '</defs>')


for kind in ("agents", "terminals"):
    p = os.path.join(out, f"{kind}-dark.svg")
    s = open(p).read()
    W, H = map(float, re.search(r'viewBox="0 0 ([\d.]+) ([\d.]+)"', s).groups())
    has_fx = 'id="rs-icon"' in s
    # Title rules: measure with the real font.
    fc = cfg.get("font", {})
    m = re.search(r'(<g id="section-label">)(.*?)(</g>)', s, re.S)
    if m and fc.get("file"):
        from PIL import ImageFont
        title = re.search(r">([^<]+)</text>", m.group(2)).group(1)
        fnt = ImageFont.truetype(os.path.join(ROOT, fc["file"]), fc.get("title_size", 18))
        tw = fnt.getlength(title) * 1.04 + len(title) * fc.get("title_spacing", 0)
        gap = tw / 2 + 18
        head = re.sub(r'(<line x1="40" y1="[\d.]+" x2=")[\d.]+"', rf'\g<1>{W/2-gap:.1f}"', m.group(2), count=1)
        head = re.sub(r'(<line x1=")[\d.]+(" y1="[\d.]+" x2="800")', rf'\g<1>{W/2+gap:.1f}\2', head, count=1)
        if sheet.get("rule_caps"):
            # a short tick at each rule's ends, like a dimension line
            y = float(re.search(r'<line x1="40" y1="([\d.]+)"', head).group(1))
            c = cfg["dark"].get("rule", "#FFFFFF")
            head += ''.join(f'<line x1="{f(x)}" y1="{f(y - 5)}" x2="{f(x)}" y2="{f(y + 5)}" stroke="{c}" stroke-width="1.2"/>'
                            for x in (40, W / 2 - gap, W / 2 + gap, 800))
        s = s[:m.start(2)] + head + s[m.end(2):]
    # Cells: tiles and strokes under every icon, both kinds of icon markup.
    body = s.index('<g id="section-body"')
    rnd = random.Random(sheet.get("seed", 7) + (0 if kind == "agents" else 100))
    count = [0]

    def g_icon(mm):
        x, y = float(mm.group(1)), float(mm.group(2))
        i = count[0]; count[0] += 1
        return cell_markup(x, y, i, rnd, kind) + mm.group(0)

    def svg_icon(mm):
        x, y = float(mm.group(1)), float(mm.group(2))
        i = count[0]; count[0] += 1
        tag = mm.group(0)
        if has_fx:
            tag = tag.replace("<svg ", '<svg filter="url(#rs-icon)" ', 1)
        return cell_markup(x, y, i, rnd, kind) + tag

    pat = re.compile(r'<g (?:filter="[^"]*" )?transform="translate\(([\d.]+) ([\d.]+)\) scale\([\d.]+\)">|<svg x="([\d.]+)" y="([\d.]+)" width="40" height="40"')

    def any_icon(mm):
        if mm.group(1) is not None:
            return g_icon(mm)
        class M:  # adapt groups
            def __init__(s2, mm): s2.mm = mm
            def group(s2, k): return s2.mm.group(0) if k == 0 else s2.mm.group(k + 2)
        return svg_icon(M(mm))
    s = s[:body] + pat.sub(any_icon, s[body:])
    # Panel: black sheet, rounded, with a hand-drawn white border (or a hairline).
    pr, pa = sheet.get("panel_radius", 22), sheet.get("panel_alpha", 0.6)
    pc, pw = sheet.get("panel_fill", "#050505"), sheet.get("panel_width", 1.4)
    panel = f'<rect x="2" y="2" width="{f(W - 4)}" height="{f(H - 4)}" rx="{pr}" fill="{pc}"/>'
    bst = sheet.get("panel_border", "rough")
    if bst == "rough":
        prnd = random.Random(3)
        ins = sheet.get("panel_inset", 10)
        x0, y0, x1, y1 = ins, ins, W - ins, H - ins
        ov = sheet.get("panel_over", 8)
        d = " ".join(rough_line(prnd, *seg, 1.0) for seg in [
            (x0 - ov, y0, x1 + ov, y0), (x1, y0 - ov, x1, y1 + ov), (x1 + ov, y1, x0 - ov, y1), (x0, y1 + ov, x0, y0 - ov)])
        if sheet.get("panel_double"):
            d += " " + " ".join(rough_line(prnd, *seg, 1.4) for seg in [
                (x0 - ov, y0, x1 + ov, y0), (x1, y0 - ov, x1, y1 + ov), (x1 + ov, y1, x0 - ov, y1), (x0, y1 + ov, x0, y0 - ov)])
        flt = ' filter="url(#gs-chalk)"' if sheet.get("panel_filter") == "chalk" else ""
        panel += f'<path d="{d}" fill="none" stroke="#FFFFFF" stroke-opacity="{pa}" stroke-width="{pw}" stroke-linecap="round"{flt}/>'
    elif bst == "hair":
        panel += f'<rect x="10.5" y="10.5" width="{f(W - 21)}" height="{f(H - 21)}" rx="{max(0, pr - 8)}" fill="none" stroke="#FFFFFF" stroke-opacity="{pa}" stroke-width="{pw}"/>'
    elif bst == "double":
        panel += (f'<rect x="10" y="10" width="{f(W - 20)}" height="{f(H - 20)}" rx="{max(0, pr - 8)}" fill="none" stroke="#FFFFFF" stroke-opacity="{pa}" stroke-width="{pw}"/>'
                  f'<rect x="15" y="15" width="{f(W - 30)}" height="{f(H - 30)}" rx="{max(0, pr - 13)}" fill="none" stroke="#FFFFFF" stroke-opacity="{pa * 0.5}" stroke-width="0.8"/>')
    if sheet.get("grid"):
        st, ga = sheet["grid"], sheet.get("grid_alpha", 0.05)
        lines = "".join(f'M{x} 12 V{f(H - 12)} ' for x in range(20, int(W) - 10, st)) + "".join(f'M12 {y} H{f(W - 12)} ' for y in range(20, int(H) - 10, st))
        panel += f'<path d="{lines}" stroke="#FFFFFF" stroke-opacity="{ga}" stroke-width="1"/>'
    if sheet.get("dots"):
        st, da, r = sheet["dots"], sheet.get("dots_alpha", 0.16), 1.1
        d = "".join(f"M{x - r} {y}a{r} {r} 0 1 0 {2 * r} 0a{r} {r} 0 1 0 {-2 * r} 0" for y in range(18, int(H) - 10, st) for x in range(18, int(W) - 10, st))
        panel += f'<path d="{d}" fill="#FFFFFF" fill-opacity="{da}"/>'
    s = re.sub(r"(</title>)", lambda k: k.group(1) + defs() + panel, s, count=1)
    if sheet.get("extra"):
        s = s.replace("</svg>", sheet["extra"].replace("{W}", f(W)).replace("{H}", f(H)) + "</svg>")
    open(p, "w").write(s)
    shutil.copyfile(p, os.path.join(out, f"{kind}-light.svg"))
print("gridfix ->", out)
