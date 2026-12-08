"""Draw the README's agent and terminal grids in chalk.

  python3 grids.py grid.json <out dir>      (build.sh runs it, then gridfix.py)
  (no -I: fontTools may live in the user site-packages)

The plain grids in base/ are the inputs; gridfix.py adds what this script
misses (tiles and filters for the icons drawn as nested <svg>, title rules
re-spaced to the real title width).

Reads base/{agents,terminals}-{dark,light}.svg (plain grids: 40 px icons
in 140 px cells, label under each icon, a "31 agents" rule on top) and writes
the same four files into the assets folder with the style's labels, rules,
optional panel and per-icon tiles. Fonts are embedded (subset, base64) so the
SVG looks the same inside GitHub's <img>.

grid.json (every key optional):
{
  "font": {"file": "kit/fonts/X.ttf", "family": "X", "weight": 500, "size": 16,
           "title_size": 18, "title_weight": 600, "upper": false, "title_upper": true,
           "spacing": 0, "title_spacing": 2, "fit": 118, "cw": 0.6},
  "title": {"agents": "31 agents", "terminals": "16 terminals, editors and containers"},
  "dark":  {"label": "#hex", "title": "#hex", "rule": "#hex", "rule_width": 1, "rule_dash": "4 4",
            "panel": "#hex", "panel_stroke": "#hex", "tile": "#hex", "tile_stroke": "#hex",
            "shadow": "#hex", "duotone": ["#dark", "#light"] or "saturate": 0, "bg": "#hex" (full background)},
  "light": {...same...},
  "panel": {"pad": 24, "radius": 0, "stroke": 2, "shadow": [6, 6]},
  "tile":  {"radius": 0, "stroke": 2, "shadow": [4, 4], "w": 126, "h": 96},
  "extra_dark": "<svg markup appended on top>", "extra_light": "..."
}
"""
import base64
import io
import json
import os
import re
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
KIT = os.path.join(HERE, "base")
FAMILY = "-apple-system, BlinkMacSystemFont, 'Segoe UI', 'Noto Sans', Helvetica, Arial, sans-serif"


def font_face(cfg, text):
    f = cfg.get("file")
    if not f:
        return ""
    from fontTools import subset
    from fontTools.ttLib import TTFont
    path = f if os.path.isabs(f) else os.path.join(HERE, f)
    font = TTFont(path)
    opts = subset.Options()
    opts.flavor = "woff"
    opts.layout_features = ["*"]
    opts.name_IDs = []
    if "fvar" in font and cfg.get("weight"):
        from fontTools.varLib import instancer
        font = instancer.instantiateVariableFont(font, {"wght": cfg["weight"]})
    s = subset.Subsetter(opts)
    s.populate(text=text + text.upper() + text.lower() + "0123456789 ,.")
    s.subset(font)
    buf = io.BytesIO()
    font.flavor = "woff"
    font.save(buf)
    b64 = base64.b64encode(buf.getvalue()).decode()
    return (f"<style>@font-face{{font-family:'{cfg['family']}';src:url(data:font/woff;base64,{b64}) format('woff');"
            f"font-weight:100 900;}}</style>")


def restyle(svg, cfg, mode, kind):
    c = cfg.get(mode, {})
    fc = cfg.get("font", {})
    fam = f"'{fc['family']}', {FAMILY}" if fc.get("family") else FAMILY
    fam_attr = fam.replace('"', "'")
    W, H = map(float, re.search(r'viewBox="0 0 ([\d.]+) ([\d.]+)"', svg).groups())

    # Title text and rules.
    title = cfg.get("title", {}).get(kind)
    m = re.search(r'(<g id="section-label">)(.*?)(</g>)', svg, re.S)
    head = m.group(2)
    old_title = re.search(r">([^<]+)</text>", head).group(1)
    t = title or old_title
    if fc.get("title_upper"):
        t = t.upper()
    head = re.sub(r">[^<]+</text>", f">{t}</text>", head)
    tsize = fc.get("title_size", 18)
    # Keep the rules clear of the (possibly wider) title.
    est = len(t) * tsize * (0.62 if fc.get("title_upper") else 0.55) + len(t) * fc.get("title_spacing", 0)
    gap = est / 2 + 16
    head = re.sub(r'<line x1="40" y1="36" x2="[\d.]+"', f'<line x1="40" y1="36" x2="{W/2-gap:.1f}"', head)
    head = re.sub(r'<line x1="[\d.]+" y1="36" x2="800"', f'<line x1="{W/2+gap:.1f}" y1="36" x2="800"', head)
    if c.get("rule"):
        rw = c.get("rule_width", 1)
        dash = f' stroke-dasharray="{c["rule_dash"]}"' if c.get("rule_dash") else ""
        head = re.sub(r'stroke="#[0-9A-Fa-f]+"', f'stroke="{c["rule"]}" stroke-width="{rw}"{dash}', head)
    head = re.sub(r'(<text[^>]*?)fill="#[0-9A-Fa-f]+"', rf'\1fill="{c.get("title", c.get("label", "#9198A1"))}"', head)
    head = re.sub(r'font-family="[^"]*"', f'font-family="{fam_attr}"', head)
    head = re.sub(r'font-size="\d+"', f'font-size="{tsize}"', head)
    head = re.sub(r'font-weight="\d+"', f'font-weight="{fc.get("title_weight", 600)}"', head)
    if fc.get("title_spacing"):
        head = head.replace("<text ", f'<text letter-spacing="{fc["title_spacing"]}" ', 1)
    svg = svg[:m.start(2)] + head + svg[m.end(2):]

    # Labels.
    lab = c.get("label")
    size = fc.get("size", 16)

    def fix_label(mm):
        s = mm.group(0)
        if lab:
            s = re.sub(r'fill="#[0-9A-Fa-f]+"', f'fill="{lab}"', s, count=1)
        s = re.sub(r'font-family="[^"]*"', f'font-family="{fam_attr}"', s)
        s = re.sub(r'font-size="16"', f'font-size="{size}"', s)
        s = re.sub(r'font-weight="500"', f'font-weight="{fc.get("weight", 500)}"', s)
        if fc.get("spacing"):
            s = s.replace("<text ", f'<text letter-spacing="{fc["spacing"]}" ', 1)
        if fc.get("upper"):
            s = re.sub(r">([^<]+)</text>", lambda k: ">" + k.group(1).upper() + "</text>", s)
        # "fit": squeeze labels wider than this many px ("cw" = average glyph width / size).
        if fc.get("fit"):
            txt = re.search(r">([^<]+)</text>", s).group(1)
            est = len(txt) * size * fc.get("cw", 0.6) + len(txt) * fc.get("spacing", 0)
            if est > fc["fit"]:
                s = s.replace("<text ", f'<text textLength="{fc["fit"]}" lengthAdjust="spacingAndGlyphs" ', 1)
        return s

    body_start = svg.index('<g id="section-body"')
    body = svg[body_start:]
    body = re.sub(r'<text [^>]*font-size="16"[^>]*>[^<]*</text>', fix_label, body)

    # Tiles behind each cell.
    tile = cfg.get("tile")
    if tile and (c.get("tile") or c.get("tile_stroke")):
        tw, th = tile.get("w", 126), tile.get("h", 96)
        r = tile.get("radius", 0)
        sw = tile.get("stroke", 0)
        sh = tile.get("shadow")

        def add_tile(mm):
            x, y = float(mm.group(1)), float(mm.group(2))
            cx = x + 20
            rx, ry = cx - tw / 2, y - 12
            out = ""
            if sh and c.get("shadow"):
                out += f'<rect x="{rx+sh[0]}" y="{ry+sh[1]}" width="{tw}" height="{th}" rx="{r}" fill="{c["shadow"]}"/>'
            st = f' stroke="{c["tile_stroke"]}" stroke-width="{sw}"' if c.get("tile_stroke") and sw else ""
            out += f'<rect x="{rx}" y="{ry}" width="{tw}" height="{th}" rx="{r}" fill="{c.get("tile", "none")}"{st}/>'
            return out + mm.group(0)
        body = re.sub(r'<g (?:filter="[^"]*" )?transform="translate\(([\d.]+) ([\d.]+)\) scale\([\d.]+\)">', add_tile, body)
    # Icon treatment: "duotone": [shadow, highlight] maps each icon's luminance
    # onto two colours (keeps glyphs inside coloured icon tiles readable);
    # "saturate": 0..1 just greys them.
    if c.get("duotone") or c.get("saturate") is not None:
        if c.get("duotone"):
            def rgb(h):
                h = h.lstrip("#")
                return [int(h[i:i+2], 16) / 255 for i in (0, 2, 4)]
            a, b = rgb(c["duotone"][0]), rgb(c["duotone"][1])
            fx = ('<filter id="rs-icon" color-interpolation-filters="sRGB"><feColorMatrix type="saturate" values="0"/>'
                  '<feComponentTransfer>' + "".join(
                      f'<feFunc{ch} type="table" tableValues="{a[i]:.3f} {b[i]:.3f}"/>' for i, ch in enumerate("RGB"))
                  + '</feComponentTransfer></filter>')
        else:
            fx = f'<filter id="rs-icon" color-interpolation-filters="sRGB"><feColorMatrix type="saturate" values="{c["saturate"]}"/></filter>'
        body = body.replace("<defs>", "<defs>" + fx, 1) if "<defs>" in body else body.replace(">", "><defs>" + fx + "</defs>", 1)
        body = re.sub(r'<g transform="(translate\([\d.]+ [\d.]+\) scale\([\d.]+\))">', r'<g filter="url(#rs-icon)" transform="\1">', body)

    svg = svg[:body_start] + body

    # Panel / background.
    pre = ""
    panel = cfg.get("panel")
    if c.get("bg"):
        pre += f'<rect x="0" y="0" width="{W}" height="{H}" fill="{c["bg"]}"/>'
    if panel and (c.get("panel") or c.get("panel_stroke")):
        p = panel.get("pad", 20)
        r = panel.get("radius", 0)
        sw = panel.get("stroke", 0)
        x0, y0, x1, y1 = 40 - p, 10, W - 40 + p, H - 4
        if panel.get("shadow") and c.get("shadow"):
            dx, dy = panel["shadow"]
            pre += f'<rect x="{x0+dx}" y="{y0+dy}" width="{x1-x0}" height="{y1-y0-dy}" rx="{r}" fill="{c["shadow"]}"/>'
        st = f' stroke="{c["panel_stroke"]}" stroke-width="{sw}"' if c.get("panel_stroke") and sw else ""
        pre += f'<rect x="{x0}" y="{y0}" width="{x1-x0}" height="{y1-y0-(panel.get("shadow") or [0,0])[1]}" rx="{r}" fill="{c.get("panel", "none")}"{st}/>'
    texts = " ".join(re.findall(r">([^<>]+)</text>", svg))
    ff = font_face(fc, texts) if fc.get("file") else ""
    extra = cfg.get(f"extra_{mode}", "")
    svg = re.sub(r"(</title>)", r"\1" + ff.replace("\\", "\\\\") + pre, svg, count=1)
    svg = svg.replace("</svg>", extra + "</svg>")
    return svg


def main():
    cfg = json.load(open(sys.argv[1]))
    out = sys.argv[2]
    os.makedirs(out, exist_ok=True)
    for kind in ("agents", "terminals"):
        for mode in ("dark", "light"):
            src = open(os.path.join(KIT, f"{kind}-{mode}.svg")).read()
            open(os.path.join(out, f"{kind}-{mode}.svg"), "w").write(restyle(src, cfg, mode, kind))
    print("grids ->", out)


if __name__ == "__main__":
    main()
