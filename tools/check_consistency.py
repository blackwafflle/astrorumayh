#!/usr/bin/env python3
"""Cross-checks generated assets against the Swift source of truth.

* every subclass list in tools/build_style.py matches IconSystem.BlipKind.openMapTilesSubclasses
* every icon image a style can reference exists in the asset catalog
* every BlipKind has normal + selected imagesets
Exit code 1 on any mismatch (run in CI).
"""
import json
import pathlib
import re
import sys

ROOT = pathlib.Path(__file__).resolve().parent.parent
sys.path.insert(0, str(ROOT / "tools"))
import build_style  # noqa: E402

swift = (ROOT / "Packages/RumayhKit/Sources/IconSystem/BlipCatalog.swift").read_text()
errors = []

# Swift case name -> raw value
raw = {}
enum_body = swift.split("public enum BlipKind")[1].split("public func imageName")[0]
for line in re.findall(r"^\s*case (.+)$", enum_body, flags=re.M):
    for item in line.split(","):
        m = re.match(r'\s*([a-zA-Z]+)(?:\s*=\s*"([a-z]+)")?', item)
        if m:
            raw[m.group(1)] = m.group(2) or m.group(1)

swift_subclasses = {}
section = swift.split("public var openMapTilesSubclasses")[1].split("public static var tilePOIKinds")[0]
for m in re.finditer(r"case \.(\w+): return \[([^\]]*)\]", section):
    swift_subclasses[raw.get(m.group(1), m.group(1))] = sorted(re.findall(r'"([^"]+)"', m.group(2)))

style_subclasses = {kind: sorted(subs) for cat in build_style.BLIPS.values() for kind, subs in cat.items()}
for kind, subs in style_subclasses.items():
    if swift_subclasses.get(kind) != subs:
        errors.append(f"subclass mismatch for {kind}: style={subs} swift={swift_subclasses.get(kind)}")

assets = ROOT / "App/Resources/Assets.xcassets/Blips"
names = {p.name[: -len(".imageset")] for p in assets.glob("*.imageset")}
for value in set(raw.values()):
    for n in (f"blip.{value}", f"blip.{value}.selected"):
        if n not in names:
            errors.append(f"missing imageset {n}")

for style in (ROOT / "App/Resources/Styles").glob("*.json"):
    text = style.read_text()
    for ref in set(re.findall(r'"(blip\.[a-z]+(?:\.selected)?)"', text)):
        if ref not in names:
            errors.append(f"{style.name} references missing image {ref}")

if errors:
    print("\n".join(errors))
    sys.exit(1)
print(f"consistent: {len(style_subclasses)} tile blip kinds, {len(names)} images, {len(raw)} BlipKinds")
