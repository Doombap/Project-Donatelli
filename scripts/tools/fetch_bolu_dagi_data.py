import json
import os
import sys
import urllib.parse
import urllib.request

RAW_DIR = r"c:\Users\memo\Desktop\car\data\maps\bolu_dagi\raw"
os.makedirs(RAW_DIR, exist_ok=True)

# Bolu Dagi bounding box (Kaynasli west -> Bolu Dagi Tunnel + Old D-100 summit -> Elmalik/Bolu east)
# ~18 km E-W x ~7.8 km N-S
SOUTH, WEST, NORTH, EAST = 40.715, 31.300, 40.785, 31.515

OVERPASS_QUERY = f"""[out:json][timeout:60];
(
  way["highway"~"^(motorway|motorway_link|trunk|trunk_link|primary|primary_link|secondary|secondary_link)$"]({SOUTH},{WEST},{NORTH},{EAST});
);
out body;
>;
out skel qt;"""

ENDPOINTS = [
    "https://overpass-api.de/api/interpreter",
    "https://overpass.kumi.systems/api/interpreter",
    "https://maps.mail.ru/osm/tools/overpass/api/interpreter",
]

out_path = os.path.join(RAW_DIR, "bolu_dagi_roads.osm.json")
data = urllib.parse.urlencode({"data": OVERPASS_QUERY}).encode("utf-8")

for url in ENDPOINTS:
    try:
        print(f"Trying {url} ...")
        req = urllib.request.Request(
            url,
            data=data,
            headers={
                "User-Agent": "ProjectDonatelli-BoluDagiBuilder/1.0 (contact: local-dev)",
                "Accept": "application/json",
                "Content-Type": "application/x-www-form-urlencoded",
            },
        )
        with urllib.request.urlopen(req, timeout=75) as resp:
            raw = resp.read()
        parsed = json.loads(raw.decode("utf-8"))
        elems = parsed.get("elements", [])
        ways = [e for e in elems if e.get("type") == "way"]
        nodes = [e for e in elems if e.get("type") == "node"]
        if len(ways) > 0:
            with open(out_path, "wb") as f:
                f.write(raw)
            print(f"SUCCESS: {url} -> {len(raw):,} bytes ({len(ways)} ways, {len(nodes)} nodes)")
            # Summary by ref/highway
            refs = {}
            tunnels = 0
            bridges = 0
            for w in ways:
                tags = w.get("tags", {})
                key = f"{tags.get('highway', '?')} ref={tags.get('ref', '-')}"
                refs[key] = refs.get(key, 0) + 1
                if tags.get("tunnel") in ("yes", "building_passage"):
                    tunnels += 1
                if tags.get("bridge") in ("yes", "viaduct"):
                    bridges += 1
            print(f"Tunnels: {tunnels} ways, Bridges/Viaducts: {bridges} ways")
            for k, v in sorted(refs.items(), key=lambda x: -x[1])[:15]:
                print(f"  {k}: {v}")
            sys.exit(0)
        else:
            print(f"Empty result from {url}")
    except Exception as e:
        print(f"FAIL: {url} -> {e}")

sys.exit(1)
