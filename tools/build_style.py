#!/usr/bin/env python3
"""Generates the app's MapLibre styles (day/night × English/Arabic) from design/tokens.json.

Output: App/Resources/Styles/rumayh-<theme>-<lang>.json
Schema: OpenMapTiles v3 vector tiles (https://openmaptiles.org/schema/).

The style is ORIGINAL ("Rumayh HUD", see design/STYLE_GUIDE.md). Source/glyph URLs written here are
development defaults; the app's StyleLoader rewrites them from AppConfiguration at runtime.

Usage: python3 tools/build_style.py
"""
import json
import pathlib

ROOT = pathlib.Path(__file__).resolve().parent.parent
TOKENS = json.loads((ROOT / "design" / "tokens.json").read_text())
OUT = ROOT / "App" / "Resources" / "Styles"

DEV_TILES = "https://tiles.openfreemap.org/planet"
DEV_GLYPHS = "https://tiles.openfreemap.org/fonts/{fontstack}/{range}.pbf"
FONT_REGULAR = [TOKENS["typography"]["map_regular"]]
FONT_BOLD = [TOKENS["typography"]["map_bold"]]

# Must stay in sync with IconSystem.BlipKind.openMapTilesSubclasses (unit-tested on the Swift side,
# cross-checked by tools/check_consistency.py).
BLIPS = {
    "vehicle": {"fuel": ["fuel"], "ev": ["charging_station"], "repair": ["car_repair", "tyres", "car_parts"],
                "carwash": ["car_wash"], "parking": ["parking", "parking_entrance"]},
    "food": {"restaurant": ["restaurant", "food_court"], "fastfood": ["fast_food"], "cafe": ["cafe", "coffee", "tea"]},
    "shopping": {"clothing": ["clothes", "fashion", "shoes", "boutique"], "barber": ["hairdresser", "beauty", "barber"],
                 "convenience": ["convenience", "kiosk"], "supermarket": ["supermarket", "mall", "department_store"]},
    "services": {"hospital": ["hospital", "clinic"], "pharmacy": ["pharmacy", "chemist"], "atm": ["atm", "bank", "bureau_de_change"]},
    "leisure": {"gym": ["fitness_centre", "sports_centre"], "golf": ["golf_course", "golf", "miniature_golf"],
                "hotel": ["hotel", "motel", "guest_house", "hostel", "apartment"],
                "entertainment": ["cinema", "theatre", "theme_park", "amusement_arcade", "bowling_alley", "water_park", "zoo", "stadium"]},
    "places": {"landmark": ["attraction", "monument", "museum", "viewpoint", "memorial", "castle", "artwork"],
               "mosque": ["place_of_worship"], "transit": ["station", "subway", "bus_station", "halt", "tram_stop"]},
}


def name_expr(lang):
    if lang == "ar":
        return ["coalesce", ["get", "name:ar"], ["get", "name"]]
    return ["coalesce", ["get", "name:en"], ["get", "name_en"], ["get", "name:latin"], ["get", "name"]]


def zoom_interp(stops, base=1.4):
    expr = ["interpolate", ["exponential", base], ["zoom"]]
    for z, v in stops:
        expr += [z, v]
    return expr


# Road widths (px) by class: (zoom, width) stops for the fill. Casing adds an outline.
ROAD_WIDTHS = {
    "motorway": [(6, 0.8), (10, 2.2), (14, 6.5), (18, 30)],
    "trunk": [(7, 0.6), (10, 1.8), (14, 5.5), (18, 26)],
    "primary": [(8, 0.5), (11, 1.4), (14, 4.5), (18, 22)],
    "secondary": [(10, 0.5), (13, 1.6), (15, 4.5), (18, 17)],
    "minor": [(12, 0.4), (14, 1.6), (16, 4.5), (18, 13)],
    "service": [(14, 0.5), (16, 1.8), (18, 7)],
}
ROAD_CLASSES = {
    "motorway": ["motorway"], "trunk": ["trunk"], "primary": ["primary"],
    "secondary": ["secondary", "tertiary"], "minor": ["minor"], "service": ["service", "track"],
}
ROAD_MINZOOM = {"motorway": 5, "trunk": 6, "primary": 8, "secondary": 10, "minor": 12, "service": 14}


def width(cls, scale=1.0, extra=0.0):
    stops = []
    for z, w in ROAD_WIDTHS[cls]:
        normal = w * scale + extra * (z / 18)
        # Ramps/links are drawn narrower.
        stops.append((z, ["case", ["==", ["get", "ramp"], 1], round(normal * 0.6, 2), round(normal, 2)]))
    return zoom_interp(stops)


def road_layers(t, brunnel):
    """Casing + fill per class for a brunnel group ('tunnel', 'bridge' or None for surface)."""
    layers = []
    if brunnel is None:
        brunnel_filter = ["!", ["match", ["get", "brunnel"], ["tunnel", "bridge"], True, False]]
    else:
        brunnel_filter = ["==", ["get", "brunnel"], brunnel]
    order = ["service", "minor", "secondary", "primary", "trunk", "motorway"]
    suffix = brunnel or "road"
    for part in ("casing", "fill"):
        for cls in order:
            colors = t["road"][cls]
            paint = {
                "line-color": colors[part],
                "line-width": width(cls, extra=3.0) if part == "casing" else width(cls),
            }
            if brunnel == "tunnel":
                paint["line-opacity"] = 0.55
                if part == "casing":
                    paint["line-dasharray"] = [1.2, 0.8]
            layers.append({
                "id": f"{suffix}-{cls}-{part}",
                "type": "line",
                "source": "openmaptiles",
                "source-layer": "transportation",
                "minzoom": ROAD_MINZOOM[cls],
                "filter": ["all", brunnel_filter, ["match", ["get", "class"], ROAD_CLASSES[cls], True, False]],
                "layout": {"line-cap": "butt" if brunnel == "tunnel" else "round", "line-join": "round"},
                "paint": paint,
            })
    return layers


def blip_layer(category, kinds, lang, t):
    subclasses = sorted({s for subs in kinds.values() for s in subs})
    icon_match = ["match", ["get", "subclass"]]
    for kind, subs in kinds.items():
        icon_match += [subs, f"blip.{kind}"]
    icon_match.append("blip.custom")
    return {
        "id": f"blips-{category}",
        "type": "symbol",
        "source": "openmaptiles",
        "source-layer": "poi",
        "minzoom": 14,
        "filter": ["match", ["get", "subclass"], subclasses, True, False],
        "layout": {
            "icon-image": icon_match,
            "icon-size": zoom_interp([(14, 0.62), (16, 0.82), (18, 1.0)], base=1),
            "icon-allow-overlap": False,
            "icon-padding": 3,
            "symbol-sort-key": ["coalesce", ["get", "rank"], 99],
            "text-field": ["step", ["zoom"], "", 16, name_expr(lang)],
            "text-font": FONT_REGULAR,
            "text-size": 11,
            "text-offset": [0, 1.3],
            "text-anchor": "top",
            "text-max-width": 8,
            "text-optional": True,
        },
        "paint": {"text-color": t["label"], "text-halo-color": t["label_halo"], "text-halo-width": 1.4},
    }


def build(theme, lang):
    t = TOKENS["themes"][theme]
    L = []
    L.append({"id": "background", "type": "background", "paint": {"background-color": t["background"]}})

    def fill(id_, layer, filt, color, minzoom=0, opacity=1.0):
        d = {"id": id_, "type": "fill", "source": "openmaptiles", "source-layer": layer, "minzoom": minzoom,
             "paint": {"fill-color": color, "fill-opacity": opacity, "fill-antialias": True}}
        if filt is not None:
            d["filter"] = filt
        return d

    L += [
        fill("landcover-sand", "landcover", ["==", ["get", "class"], "sand"], t["sand"]),
        fill("landcover-farmland", "landcover", ["==", ["get", "class"], "farmland"], t["farmland"], opacity=0.7),
        fill("landcover-grass", "landcover", ["match", ["get", "class"], ["grass", "wetland"], True, False], t["grass"], opacity=0.8),
        fill("landcover-wood", "landcover", ["==", ["get", "class"], "wood"], t["wood"], opacity=0.85),
        fill("landuse-residential", "landuse", ["match", ["get", "class"], ["residential", "suburb", "neighbourhood"], True, False],
             t["landuse_residential"], minzoom=10),
        fill("landuse-commercial", "landuse", ["match", ["get", "class"], ["commercial", "retail"], True, False], t["landuse_commercial"], minzoom=11),
        fill("landuse-industrial", "landuse", ["match", ["get", "class"], ["industrial", "railway"], True, False], t["landuse_industrial"], minzoom=11),
        fill("park", "park", None, t["grass"], minzoom=9, opacity=0.75),
        fill("water", "water", ["!=", ["get", "brunnel"], "tunnel"], t["water"]),
        {"id": "waterway", "type": "line", "source": "openmaptiles", "source-layer": "waterway", "minzoom": 11,
         "paint": {"line-color": t["waterway"], "line-width": zoom_interp([(11, 0.5), (18, 5)])}},
        fill("aeroway-area", "aeroway", ["match", ["geometry-type"], ["Polygon", "MultiPolygon"], True, False], t["aeroway"], minzoom=11),
        {"id": "aeroway-runway", "type": "line", "source": "openmaptiles", "source-layer": "aeroway", "minzoom": 11,
         "filter": ["match", ["get", "class"], ["runway", "taxiway"], True, False],
         "paint": {"line-color": t["road"]["service"]["fill"], "line-width": zoom_interp([(11, 1), (17, 40)])}},
        {"id": "building-flat", "type": "fill", "source": "openmaptiles", "source-layer": "building", "minzoom": 13, "maxzoom": 15.5,
         "paint": {"fill-color": t["building"], "fill-outline-color": t["building_outline"],
                   "fill-opacity": zoom_interp([(13, 0.0), (14, 1.0)], base=1)}},
    ]
    L += road_layers(t, "tunnel")
    L += road_layers(t, None)
    L.append({"id": "rail", "type": "line", "source": "openmaptiles", "source-layer": "transportation", "minzoom": 11,
              "filter": ["match", ["get", "class"], ["rail", "transit"], True, False],
              "paint": {"line-color": t["rail"], "line-width": zoom_interp([(11, 0.6), (18, 3)]), "line-dasharray": [3, 2]}})
    L.append({"id": "path", "type": "line", "source": "openmaptiles", "source-layer": "transportation", "minzoom": 15,
              "filter": ["==", ["get", "class"], "path"],
              "paint": {"line-color": t["path"], "line-width": zoom_interp([(15, 0.6), (18, 2)]), "line-dasharray": [2, 1.5]}})
    L += road_layers(t, "bridge")
    # 3D buildings. OpenMapTiles' render_height = OSM height, else building:levels × ~3.66 m, else a
    # default; the schema doesn't say which, so the UI notes that heights may be estimated.
    L.append({"id": "building-3d", "type": "fill-extrusion", "source": "openmaptiles", "source-layer": "building", "minzoom": 15,
              "paint": {"fill-extrusion-color": t["building_extrusion"],
                        "fill-extrusion-height": ["interpolate", ["linear"], ["zoom"], 15, 0, 15.6, ["coalesce", ["get", "render_height"], 0]],
                        "fill-extrusion-base": ["coalesce", ["get", "render_min_height"], 0],
                        "fill-extrusion-opacity": 0.88}})

    # Overlays: route (below labels so street names stay readable on top of it).
    L += [
        {"id": "rm-route-alt", "type": "line", "source": "rm-route", "filter": ["==", ["get", "selected"], False],
         "layout": {"line-cap": "round", "line-join": "round"},
         "paint": {"line-color": t["route_alternative"], "line-width": zoom_interp([(10, 3), (18, 14)]), "line-opacity": 0.8}},
        {"id": "rm-route-casing", "type": "line", "source": "rm-route", "filter": ["==", ["get", "selected"], True],
         "layout": {"line-cap": "round", "line-join": "round"},
         "paint": {"line-color": t["route_casing"], "line-width": zoom_interp([(10, 6), (18, 22)])}},
        {"id": "rm-route-travelled", "type": "line", "source": "rm-route",
         "filter": ["all", ["==", ["get", "selected"], True], ["==", ["get", "travelled"], True]],
         "layout": {"line-cap": "round", "line-join": "round"},
         "paint": {"line-color": t["route_travelled"], "line-width": zoom_interp([(10, 3.5), (18, 15)])}},
        {"id": "rm-route-line", "type": "line", "source": "rm-route",
         "filter": ["all", ["==", ["get", "selected"], True], ["==", ["get", "travelled"], False]],
         "layout": {"line-cap": "round", "line-join": "round"},
         "paint": {"line-color": t["route"], "line-width": zoom_interp([(10, 3.5), (18, 15)])}},
    ]

    label_paint = {"text-color": t["label"], "text-halo-color": t["label_halo"], "text-halo-width": 1.6}
    L += [
        {"id": "label-water", "type": "symbol", "source": "openmaptiles", "source-layer": "water_name", "minzoom": 10,
         "layout": {"text-field": name_expr(lang), "text-font": FONT_REGULAR, "text-size": 12},
         "paint": {"text-color": t["water_label"], "text-halo-color": t["label_halo"], "text-halo-width": 1.2}},
        {"id": "label-road", "type": "symbol", "source": "openmaptiles", "source-layer": "transportation_name", "minzoom": 13,
         "filter": ["match", ["get", "class"], ["motorway", "trunk", "primary", "secondary", "tertiary", "minor"], True, False],
         "layout": {"symbol-placement": "line", "text-field": name_expr(lang), "text-font": FONT_REGULAR,
                    "text-size": zoom_interp([(13, 10), (18, 14)], base=1), "text-max-angle": 30, "symbol-spacing": 320,
                    "text-rotation-alignment": "map", "text-pitch-alignment": "viewport"},
         "paint": label_paint},
    ]
    for category, kinds in BLIPS.items():
        L.append(blip_layer(category, kinds, lang, t))
    L.append({"id": "blips-airport", "type": "symbol", "source": "openmaptiles", "source-layer": "aerodrome_label", "minzoom": 9,
              "layout": {"icon-image": "blip.airport", "icon-size": zoom_interp([(9, 0.7), (14, 1.0)], base=1),
                         "text-field": ["step", ["zoom"], "", 11, name_expr(lang)], "text-font": FONT_BOLD, "text-size": 12,
                         "text-offset": [0, 1.4], "text-anchor": "top", "text-optional": True},
              "paint": label_paint})
    L.append({"id": "label-place-minor", "type": "symbol", "source": "openmaptiles", "source-layer": "place", "minzoom": 12,
              "filter": ["match", ["get", "class"], ["suburb", "neighbourhood", "quarter", "hamlet", "village"], True, False],
              "layout": {"text-field": name_expr(lang), "text-font": FONT_BOLD, "text-size": zoom_interp([(12, 11), (16, 14)], base=1),
                         "text-transform": "uppercase", "text-letter-spacing": 0.08, "text-max-width": 8},
              "paint": {"text-color": t["place_label"], "text-halo-color": t["label_halo"], "text-halo-width": 1.6, "text-opacity": 0.85}})
    L.append({"id": "label-place-major", "type": "symbol", "source": "openmaptiles", "source-layer": "place", "maxzoom": 14,
              "filter": ["match", ["get", "class"], ["city", "town"], True, False],
              "layout": {"text-field": name_expr(lang), "text-font": FONT_BOLD, "text-size": zoom_interp([(4, 12), (12, 20)], base=1),
                         "text-transform": "uppercase", "text-letter-spacing": 0.12},
              "paint": {"text-color": t["place_label"], "text-halo-color": t["label_halo"], "text-halo-width": 2}})
    L.append({"id": "rm-markers", "type": "symbol", "source": "rm-markers",
              "layout": {"icon-image": ["get", "icon"], "icon-allow-overlap": True, "icon-ignore-placement": True,
                         "icon-anchor": ["match", ["get", "kind"], ["destination", "waypoint"], "bottom", "center"],
                         "symbol-sort-key": ["get", "sort"], "icon-size": 1.0}})

    empty = {"type": "geojson", "data": {"type": "FeatureCollection", "features": []}}
    return {
        "version": 8,
        "name": f"Rumayh HUD {theme} ({lang})",
        "metadata": {"rumayh:theme": theme, "rumayh:language": lang, "rumayh:generator": "tools/build_style.py"},
        "glyphs": DEV_GLYPHS,
        "sources": {
            "openmaptiles": {"type": "vector", "url": DEV_TILES},
            "rm-route": dict(empty, lineMetrics=False),
            "rm-markers": dict(empty),
        },
        "layers": L,
    }


def main():
    OUT.mkdir(parents=True, exist_ok=True)
    for theme in ("day", "night"):
        for lang in ("en", "ar"):
            path = OUT / f"rumayh-{theme}-{lang}.json"
            path.write_text(json.dumps(build(theme, lang), ensure_ascii=False, indent=1) + "\n")
            print("wrote", path.relative_to(ROOT))


if __name__ == "__main__":
    main()
