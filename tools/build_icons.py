#!/usr/bin/env python3
"""Generates the ORIGINAL Rumayh blip icon set.

Visual grammar (design/ICON_SYSTEM.md):
  * pointy-top hexagon badge, dark core, 2 px rim in the category colour, light glyph;
  * selected state: core filled with the category colour, dark glyph, white outer ring;
  * destination / waypoint: the same hexagon on a short pin tail (anchored at the tip).
All glyphs are drawn from scratch on a 32-unit grid. Nothing is traced from any game or icon font.

Outputs:
  design/icons/*.svg                                    — source of truth for review
  App/Resources/Assets.xcassets/Blips/*.imageset        — vector assets for the iOS app
  design/icon-sheet.html                                — review sheet (day + night backgrounds)

Usage: python3 tools/build_icons.py
"""
import json
import math
import pathlib
import shutil

ROOT = pathlib.Path(__file__).resolve().parent.parent
TOKENS = json.loads((ROOT / "design" / "tokens.json").read_text())
CAT = TOKENS["blip"]["categories"]
CORE = TOKENS["blip"]["core"]
GLYPH = TOKENS["blip"]["glyph"]
RING = TOKENS["blip"]["selected_ring"]


def star(cx=16, cy=16, R=7.6, r=3.3):
    pts = []
    for i in range(10):
        a = math.radians(-90 + i * 36)
        rad = R if i % 2 == 0 else r
        pts.append(f"{cx + rad * math.cos(a):.2f} {cy + rad * math.sin(a):.2f}")
    return f'<path d="M{" L".join(pts)} Z" fill="{{G}}"/>'


# {G} = glyph colour, {B} = badge core colour (used for cut-outs).
GLYPHS = {
    "home": '<path d="M16 8.5 L23.5 15 H21.5 V23 H17.8 V18.6 H14.2 V23 H10.5 V15 H8.5 Z" fill="{G}"/>',
    "vehicle": '<path d="M9 21.5 V17.2 L11 12.6 Q11.4 11.5 12.6 11.5 H19.4 Q20.6 11.5 21 12.6 L23 17.2 V21.5 Z" fill="{G}"/>'
               '<path d="M12.2 16.6 L13.2 13.6 H18.8 L19.8 16.6 Z" fill="{B}"/>'
               '<circle cx="12.3" cy="22" r="1.9" fill="{G}"/><circle cx="19.7" cy="22" r="1.9" fill="{G}"/>',
    "saved": star(),
    "custom": '<path d="M16 9 L23 16 L16 23 L9 16 Z" fill="{G}"/><circle cx="16" cy="16" r="2.4" fill="{B}"/>',
    "fuel": '<rect x="9.5" y="9" width="9" height="14" rx="1.2" fill="{G}"/><rect x="11.2" y="10.8" width="5.6" height="4.2" fill="{B}"/>'
            '<path d="M18.5 12 H20.6 L22.5 14 V20.5 Q22.5 22 21.2 22 Q20 22 20 20.5 V17 H18.5" fill="none" stroke="{G}" stroke-width="1.5" stroke-linejoin="round"/>'
            '<rect x="8.5" y="22.2" width="11" height="1.6" fill="{G}"/>',
    "ev": '<path d="M17.6 7.5 L10.5 17.2 H15 L14.2 24.5 L21.5 14.6 H17 Z" fill="{G}"/>',
    "repair": '<path d="M21.8 9.2 A4.6 4.6 0 0 0 16.6 15.3 L9.6 22.3 A1.5 1.5 0 0 0 11.7 24.4 L18.7 17.4 A4.6 4.6 0 0 0 24.8 12.2 L22.3 14.7 L19.9 14.1 L19.3 11.7 Z" fill="{G}"/>',
    "carwash": '<path d="M9 23 V19.4 L10.7 16 H21.3 L23 19.4 V23 Z" fill="{G}"/>'
               + "".join(f'<path d="M{x} {y} Q{x + 1.5} {y + 2.4} {x + 1.5} {y + 3.3} A1.5 1.5 0 0 1 {x - 1.5} {y + 3.3} Q{x - 1.5} {y + 2.4} {x} {y} Z" fill="{{G}}"/>'
                         for x, y in ((12, 8.2), (16, 7.2), (20, 8.2))),
    "parking": '<path fill-rule="evenodd" d="M11.5 8.5 H17 A4.5 4.5 0 0 1 17 17.5 H14.6 V23.5 H11.5 Z M14.6 11.3 V14.7 H16.8 A1.7 1.7 0 0 0 16.8 11.3 Z" fill="{G}"/>',
    "restaurant": '<path d="M10.5 8.5 V13.2 Q10.5 15 12.2 15.4 V23.5 H13.8 V15.4 Q15.5 15 15.5 13.2 V8.5 H14.4 V12.6 H13.6 V8.5 H12.4 V12.6 H11.6 V8.5 Z" fill="{G}"/>'
                  '<path d="M19 8.5 Q22 10 22 15.5 H20.6 V23.5 H19 Z" fill="{G}"/>',
    "fastfood": '<path d="M9.5 14 Q9.5 9 16 9 Q22.5 9 22.5 14 Z" fill="{G}"/><rect x="9" y="15.2" width="14" height="2.4" rx="1.2" fill="{G}"/>'
                '<path d="M9.5 18.8 H22.5 V20.5 Q22.5 22.8 20.2 22.8 H11.8 Q9.5 22.8 9.5 20.5 Z" fill="{G}"/>',
    "cafe": '<path d="M9.5 13 H20 V18 Q20 22.5 15.6 22.5 H13.9 Q9.5 22.5 9.5 18 Z" fill="{G}"/>'
            '<path d="M20 14.2 H21.2 A2.3 2.3 0 0 1 21.2 18.8 H19.8" fill="none" stroke="{G}" stroke-width="1.5"/>'
            '<path d="M12.5 8 Q11.5 9.5 12.5 11 M15.5 8 Q14.5 9.5 15.5 11" fill="none" stroke="{G}" stroke-width="1.3" stroke-linecap="round"/>'
            '<rect x="8.5" y="23.2" width="13" height="1.4" rx="0.7" fill="{G}"/>',
    "clothing": '<path d="M12.6 8.5 L8.5 11.6 L10.5 15 L12 14.1 V23.5 H20 V14.1 L21.5 15 L23.5 11.6 L19.4 8.5 Q18.6 10.6 16 10.6 Q13.4 10.6 12.6 8.5 Z" fill="{G}"/>',
    "barber": '<circle cx="11.6" cy="20.5" r="2.6" fill="none" stroke="{G}" stroke-width="1.6"/>'
              '<circle cx="20.4" cy="20.5" r="2.6" fill="none" stroke="{G}" stroke-width="1.6"/>'
              '<path d="M13.3 18.5 L20.5 8.5 M18.7 18.5 L11.5 8.5" stroke="{G}" stroke-width="1.8" stroke-linecap="round"/>',
    "convenience": '<path d="M8.5 13.5 H23.5 L21.8 22.5 Q21.6 23.5 20.6 23.5 H11.4 Q10.4 23.5 10.2 22.5 Z" fill="{G}"/>'
                   '<path d="M12 13.5 L14.5 8.8 M20 13.5 L17.5 8.8" stroke="{G}" stroke-width="1.6" stroke-linecap="round"/>'
                   '<path d="M13 16 V21 M16 16 V21 M19 16 V21" stroke="{B}" stroke-width="1.2"/>',
    "supermarket": '<path d="M8 9.5 H10.6 L12.8 19 H21.4 L23.4 12.2 H11.4" fill="none" stroke="{G}" stroke-width="1.7" stroke-linejoin="round" stroke-linecap="round"/>'
                   '<path d="M12 12.2 H23.4 L21.4 19 H13.6 Z" fill="{G}"/>'
                   '<circle cx="13.8" cy="22.2" r="1.5" fill="{G}"/><circle cx="20.4" cy="22.2" r="1.5" fill="{G}"/>',
    "hospital": '<path d="M13.6 8.5 H18.4 V13.6 H23.5 V18.4 H18.4 V23.5 H13.6 V18.4 H8.5 V13.6 H13.6 Z" fill="{G}"/>',
    "pharmacy": '<g transform="rotate(-45 16 16)"><rect x="9" y="12.6" width="14" height="6.8" rx="3.4" fill="{G}"/>'
                '<path d="M16 13.8 H19.4 A2.2 2.2 0 0 1 19.4 18.2 H16 Z" fill="{B}"/></g>',
    "atm": '<rect x="8" y="11" width="16" height="10" rx="1.4" fill="{G}"/><circle cx="16" cy="16" r="2.6" fill="{B}"/>'
           '<circle cx="10.8" cy="16" r="0.9" fill="{B}"/><circle cx="21.2" cy="16" r="0.9" fill="{B}"/>',
    "gym": '<rect x="8" y="12" width="2.6" height="8" rx="0.8" fill="{G}"/><rect x="10.9" y="10" width="2.6" height="12" rx="0.8" fill="{G}"/>'
           '<rect x="18.5" y="10" width="2.6" height="12" rx="0.8" fill="{G}"/><rect x="21.4" y="12" width="2.6" height="8" rx="0.8" fill="{G}"/>'
           '<rect x="13.5" y="14.9" width="5" height="2.2" fill="{G}"/>',
    "golf": '<path d="M14 8 V22" stroke="{G}" stroke-width="1.6" stroke-linecap="round"/><path d="M14.6 8.2 L21.5 11 L14.6 13.8 Z" fill="{G}"/>'
            '<ellipse cx="15" cy="22.6" rx="5.5" ry="1.6" fill="{G}"/>',
    "hotel": '<path d="M8.5 10 V23 M8.5 19.5 H23.5 V23" fill="none" stroke="{G}" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round"/>'
             '<circle cx="12.4" cy="15.4" r="2.1" fill="{G}"/><path d="M15.5 13.4 H21 Q23.5 13.4 23.5 15.9 V18 H15.5 Z" fill="{G}"/>',
    "entertainment": '<path d="M8.5 11 H23.5 V14 A2 2 0 0 0 23.5 18 V21 H8.5 V18 A2 2 0 0 0 8.5 14 Z" fill="{G}"/>'
                     '<path d="M18.5 11.8 V20.2" stroke="{B}" stroke-width="1.1" stroke-dasharray="1.4 1.2"/>',
    "landmark": '<path d="M14.6 8 L16 6.5 L17.4 8 L18.6 21 H13.4 Z" fill="{G}"/><rect x="11" y="21.2" width="10" height="2.4" rx="0.6" fill="{G}"/>',
    "mosque": '<path d="M9.5 23.5 V18.6 Q9.5 13.6 14.5 12.4 Q19.5 13.6 19.5 18.6 V23.5 Z" fill="{G}"/>'
              '<rect x="20.8" y="11" width="2.4" height="12.5" fill="{G}"/><path d="M20.8 11 L22 8.2 L23.2 11 Z" fill="{G}"/>'
              '<path d="M14.5 9.6 V12.4" stroke="{G}" stroke-width="1.2"/><circle cx="14.5" cy="9.2" r="0.95" fill="{G}"/>',
    "airport": '<path d="M16 7.5 Q17.1 7.5 17.1 9.2 V13.6 L23.8 17.6 V19.4 L17.1 17.4 V21.2 L19.2 22.8 V24 L16 23.1 L12.8 24 V22.8 L14.9 21.2 V17.4 L8.2 19.4 V17.6 L14.9 13.6 V9.2 Q14.9 7.5 16 7.5 Z" fill="{G}"/>',
    "transit": '<rect x="10" y="8" width="12" height="13.5" rx="3" fill="{G}"/><rect x="11.8" y="10.4" width="8.4" height="4.6" rx="0.8" fill="{B}"/>'
               '<circle cx="13.2" cy="18.2" r="1.1" fill="{B}"/><circle cx="18.8" cy="18.2" r="1.1" fill="{B}"/>'
               '<path d="M12 21.5 L10.5 24 M20 21.5 L21.5 24" stroke="{G}" stroke-width="1.6" stroke-linecap="round"/>',
    "destination": '<path d="M12 8.5 V23.5" stroke="{G}" stroke-width="1.7" stroke-linecap="round"/><path d="M12.8 9 H22 L19.8 12.3 L22 15.6 H12.8 Z" fill="{G}"/>',
    "waypoint": '<circle cx="16" cy="16" r="5.2" fill="none" stroke="{G}" stroke-width="2"/><circle cx="16" cy="16" r="2" fill="{G}"/>',
}

CATEGORY_OF = {
    "home": "personal", "vehicle": "personal", "saved": "personal", "custom": "personal",
    "destination": "route", "waypoint": "route",
    "fuel": "vehicle", "ev": "vehicle", "repair": "vehicle", "carwash": "vehicle", "parking": "vehicle",
    "restaurant": "food", "fastfood": "food", "cafe": "food",
    "clothing": "shopping", "barber": "shopping", "convenience": "shopping", "supermarket": "shopping",
    "hospital": "services", "pharmacy": "services", "atm": "services",
    "gym": "leisure", "golf": "leisure", "hotel": "leisure", "entertainment": "leisure",
    "landmark": "places", "mosque": "places", "airport": "places", "transit": "places",
}
PINNED = {"destination", "waypoint"}


def hexagon(cx, cy, r):
    pts = [f"{cx + r * math.cos(math.radians(a)):.2f} {cy + r * math.sin(math.radians(a)):.2f}" for a in (-90, -30, 30, 90, 150, 210)]
    return "M" + " L".join(pts) + " Z"


def blip_svg(name, selected):
    rim = CAT[CATEGORY_OF[name]]
    core = rim if selected else CORE
    glyph = CORE if selected else GLYPH
    pinned = name in PINNED
    w, h = 36, (44 if pinned else 36)
    cx, cy = 18, 18
    parts = [f'<svg xmlns="http://www.w3.org/2000/svg" width="{w}" height="{h}" viewBox="0 0 {w} {h}">']
    if selected:
        parts.append(f'<path d="{hexagon(cx, cy, 17)}" fill="none" stroke="{RING}" stroke-width="1.6" stroke-linejoin="round"/>')
    if pinned:
        parts.append(f'<path d="M12.5 28 L18 42 L23.5 28 Z" fill="{rim}" stroke="{CORE}" stroke-width="1" stroke-linejoin="round"/>')
    # Soft dark outline keeps the badge legible on light sand and on dark slate alike.
    parts.append(f'<path d="{hexagon(cx, cy, 14.2)}" fill="{core}" fill-opacity="{1 if selected else 0.94}" stroke="{CORE}" stroke-width="3.2" stroke-linejoin="round"/>')
    parts.append(f'<path d="{hexagon(cx, cy, 14.2)}" fill="none" stroke="{rim}" stroke-width="1.9" stroke-linejoin="round"/>')
    parts.append(f'<g transform="translate(2 2)">{GLYPHS[name].replace("{G}", glyph).replace("{B}", core)}</g>')
    parts.append("</svg>")
    return "".join(parts)


PLAYER_ARROW = ('<svg xmlns="http://www.w3.org/2000/svg" width="44" height="44" viewBox="0 0 44 44">'
                f'<circle cx="22" cy="22" r="19" fill="{CAT["route"]}" fill-opacity="0.18"/>'
                f'<path d="M22 6 L34.5 36 L22 29.5 L9.5 36 Z" fill="{GLYPH}" stroke="{CORE}" stroke-width="2.2" stroke-linejoin="round"/>'
                f'<path d="M22 11.5 L22 29.5" stroke="{CAT["route"]}" stroke-width="2" stroke-linecap="round"/></svg>')


def write_imageset(dir_, filename, svg):
    dir_.mkdir(parents=True, exist_ok=True)
    (dir_ / filename).write_text(svg)
    (dir_ / "Contents.json").write_text(json.dumps({
        "images": [{"filename": filename, "idiom": "universal"}],
        "info": {"author": "xcode", "version": 1},
        "properties": {"preserves-vector-representation": True, "template-rendering-intent": "original"},
    }, indent=2) + "\n")


def main():
    icons_dir = ROOT / "design" / "icons"
    assets = ROOT / "App" / "Resources" / "Assets.xcassets"
    blips_dir = assets / "Blips"
    shutil.rmtree(icons_dir, ignore_errors=True)
    shutil.rmtree(blips_dir, ignore_errors=True)
    icons_dir.mkdir(parents=True)
    blips_dir.mkdir(parents=True)
    (blips_dir / "Contents.json").write_text(json.dumps({"info": {"author": "xcode", "version": 1},
                                                         "properties": {"provides-namespace": False}}, indent=2) + "\n")
    names = []
    for name in GLYPHS:
        for selected in (False, True):
            image = f"blip.{name}" + (".selected" if selected else "")
            svg = blip_svg(name, selected)
            (icons_dir / f"{image}.svg").write_text(svg)
            write_imageset(blips_dir / f"{image}.imageset", f"{image}.svg", svg)
            names.append(image)
    (icons_dir / "player.arrow.svg").write_text(PLAYER_ARROW)
    write_imageset(blips_dir / "player.arrow.imageset", "player.arrow.svg", PLAYER_ARROW)
    (ROOT / "design" / "icon-names.json").write_text(json.dumps(sorted(names + ["player.arrow"]), indent=1) + "\n")

    # Review sheet
    rows = []
    for name in GLYPHS:
        cells = "".join(
            f'<td><img src="icons/blip.{name}{sfx}.svg" width="{size}"></td>' for sfx in ("", ".selected") for size in (24, 36, 54))
        rows.append(f"<tr><th>{name}<br><small>{CATEGORY_OF[name]}</small></th>{cells}</tr>")
    table = "".join(rows)
    day, night = TOKENS["themes"]["day"]["background"], TOKENS["themes"]["night"]["background"]
    html = f"""<!doctype html><meta charset="utf-8"><title>Rumayh blip sheet</title>
<style>body{{font:13px -apple-system,Segoe UI,sans-serif;margin:20px;color:#222}} .wrap{{display:flex;gap:24px;flex-wrap:wrap}}
table{{border-collapse:collapse}} td,th{{padding:5px 8px;text-align:center}} th{{text-align:left;font-weight:600}}
.day{{background:{day}}} .night{{background:{night};color:#ddd}} small{{opacity:.6;font-weight:400}} h2{{margin:4px 0}}</style>
<h1>Rumayh HUD — map blips (original artwork)</h1>
<p>All icons are drawn for this project from scratch (tools/build_icons.py). Columns: normal 24/36/54 px, selected 24/36/54 px.
No reference images from any commercial game were traced or sampled.</p>
<div class="wrap"><div class="day"><h2>&nbsp;Day</h2><table>{table}</table></div>
<div class="night"><h2>&nbsp;Night</h2><table>{table}</table></div>
<div><h2>Player arrow</h2><img src="icons/player.arrow.svg" width="88" style="background:{day}"> <img src="icons/player.arrow.svg" width="88" style="background:{night}"></div></div>
"""
    (ROOT / "design" / "icon-sheet.html").write_text(html)
    print(f"wrote {len(names) + 1} icons")


if __name__ == "__main__":
    main()
