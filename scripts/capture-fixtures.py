#!/usr/bin/env python3
# Spoolman for iOS. Copyright (c) 2026 Shikkie. Personal use and modification allowed;
# no redistribution of modified versions; revenue-generating use needs a license. See LICENSE.
#
# Seeds an EMPTY throwaway Spoolman and saves its real responses as SpoolmanKit test fixtures.
#
#   scripts/capture-fixtures.py http://127.0.0.1:17912 SpoolmanKit/Tests/SpoolmanKitTests/Fixtures
#
# Never point this at a Spoolman you care about: it creates and deletes data.
import json, sys, urllib.request, urllib.error
from pathlib import Path

base = sys.argv[1].rstrip("/") + "/api/v1"
out = Path(sys.argv[2])
out.mkdir(parents=True, exist_ok=True)

def call(method, path, body=None, name=None, headers_name=None):
    data = None if body is None else json.dumps(body).encode()
    req = urllib.request.Request(base + path, data=data, method=method,
                                 headers={"Accept": "application/json", "Content-Type": "application/json"})
    try:
        with urllib.request.urlopen(req) as r:
            status, raw, hdrs = r.status, r.read(), dict(r.headers)
    except urllib.error.HTTPError as e:
        status, raw, hdrs = e.code, e.read(), dict(e.headers)
    parsed = json.loads(raw) if raw else None
    if name:
        (out / f"{name}.json").write_text(json.dumps(parsed, indent=2, ensure_ascii=False) + "\n")
    if headers_name:
        keep = {k: v for k, v in hdrs.items() if k.lower().startswith("x-total")}
        (out / f"{headers_name}.json").write_text(json.dumps({"status": status, "headers": keep}, indent=2) + "\n")
    return status, parsed

existing = call("GET", "/spool?allow_archived=true")[1]
if existing:
    sys.exit("refusing: this Spoolman already has spools")

call("GET", "/info", name="info")
call("GET", "/health", name="health")
call("GET", "/setting/currency", name="setting_currency")
call("POST", "/field/spool/nozzle", {"name": "Nozzle", "field_type": "text", "order": 1})
call("POST", "/field/spool/dried", {"name": "Dried", "field_type": "boolean", "order": 2})
call("GET", "/field/spool", name="fields_spool")

_, v1 = call("POST", "/vendor", {"name": "Polymaker", "empty_spool_weight": 140}, name="vendor_created")
_, v2 = call("POST", "/vendor", {"name": "Prusament", "comment": "Cardboard spools"})
_, f1 = call("POST", "/filament", {"name": "PolyTerra Charcoal Black", "vendor_id": v1["id"], "material": "PLA",
                                    "density": 1.24, "diameter": 1.75, "weight": 1000, "spool_weight": 140,
                                    "color_hex": "2B2B2B", "price": 19.99, "settings_extruder_temp": 210,
                                    "settings_bed_temp": 60, "article_number": "6938936716549"}, name="filament_created")
_, f2 = call("POST", "/filament", {"name": "Galaxy Black", "vendor_id": v2["id"], "material": "PETG",
                                    "density": 1.27, "diameter": 1.75, "weight": 1000, "color_hex": "1A1A2E"})
_, f3 = call("POST", "/filament", {"name": "Rainbow Silk", "material": "PLA", "density": 1.24, "diameter": 1.75,
                                    "multi_color_hexes": "FF0000,00FF00,0000FF", "multi_color_direction": "longitudinal"})
call("GET", f"/filament/{f1['id']}", name="filament")
call("GET", "/filament", name="filaments", headers_name="filaments_headers")
call("GET", "/vendor", name="vendors")

_, s1 = call("POST", "/spool", {"filament_id": f1["id"], "location": "Shelf A", "lot_nr": "LOT-2026-11",
                                 "comment": "Opened Dec 1", "extra": {"nozzle": json.dumps("0.4 hardened"), "dried": "true"}},
             name="spool_created")
_, s2 = call("POST", "/spool", {"filament_id": f2["id"], "location": "Dry box 1", "remaining_weight": 420, "price": 24.5})
_, s3 = call("POST", "/spool", {"filament_id": f3["id"], "initial_weight": 250, "spool_weight": 80})
_, s4 = call("POST", "/spool", {"filament_id": f1["id"], "location": "Shelf A"})

call("PUT", f"/spool/{s1['id']}/use", {"use_weight": 12.5}, name="spool_use_weight")
call("PUT", f"/spool/{s1['id']}/use", {"use_length": 1000}, name="spool_use_length")
call("PUT", f"/spool/{s1['id']}/measure", {"weight": 1000}, name="spool_measure")
call("PUT", f"/spool/{s1['id']}/use", {"use_weight": 1, "use_length": 1}, name="error_use_both")
call("PUT", f"/spool/{s1['id']}/use", {}, name="error_use_neither")
call("PUT", f"/spool/{s3['id']}/use", {"use_weight": 5})
call("PATCH", f"/spool/{s4['id']}", {"archived": True}, name="spool_archived")
call("PATCH", f"/spool/{s2['id']}", {"location": "Dry box 2", "comment": "Moved"}, name="spool_patched")
call("GET", f"/spool/{s1['id']}", name="spool")
call("GET", "/spool", name="spools", headers_name="spools_headers")
call("GET", "/spool?allow_archived=true", name="spools_all")
call("GET", "/spool/999999", name="error_404")
call("POST", "/spool", {"location": "x"}, name="error_422")
call("GET", "/material", name="materials")
call("GET", "/location", name="locations")
call("GET", "/lot-number", name="lot_numbers")
call("DELETE", f"/filament/{f1['id']}", name="error_filament_in_use")
_, s5 = call("POST", "/spool", {"filament_id": f2["id"]})
call("DELETE", f"/spool/{s5['id']}", name="spool_deleted")
print("fixtures written to", out)
