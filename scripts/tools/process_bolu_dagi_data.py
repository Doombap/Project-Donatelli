import json
import math
import os
import numpy as np
from PIL import Image

RAW_DIR = r"c:\Users\memo\Desktop\car\data\maps\bolu_dagi\raw"
OUT_DIR = r"c:\Users\memo\Desktop\car\data\maps\bolu_dagi"
os.makedirs(OUT_DIR, exist_ok=True)

DEM_PATH = os.path.join(RAW_DIR, "Copernicus_N40_E031.tif")
OSM_PATH = os.path.join(RAW_DIR, "bolu_dagi_roads.osm.json")

CENTER_LAT = 40.750
CENTER_LON = 31.4075
METERS_PER_DEG_LAT = 111048.0
METERS_PER_DEG_LON = 111320.0 * math.cos(math.radians(CENTER_LAT))

VERTEX_SPACING = 8.0
GRID_W = 2560
GRID_H = 1280
WORLD_W = GRID_W * VERTEX_SPACING  # 20,480 m
WORLD_H = GRID_H * VERTEX_SPACING  # 10,240 m
BASE_ELEV_M = 250.0


def latlon_to_xz(lat: float, lon: float) -> tuple[float, float]:
    x = (lon - CENTER_LON) * METERS_PER_DEG_LON
    z = -(lat - CENTER_LAT) * METERS_PER_DEG_LAT
    return x, z


def sample_dem_bilinear(dem_arr: np.ndarray, lat: float, lon: float) -> float:
    h, w = dem_arr.shape
    fx = max(0.0, min(w - 1.001, (lon - 31.0) * (w - 1)))
    fy = max(0.0, min(h - 1.001, (41.0 - lat) * (h - 1)))
    x0, y0 = int(fx), int(fy)
    tx, ty = fx - x0, fy - y0
    v0 = float(dem_arr[y0, x0]) * (1.0 - tx) + float(dem_arr[y0, x0 + 1]) * tx
    v1 = float(dem_arr[y0 + 1, x0]) * (1.0 - tx) + float(dem_arr[y0 + 1, x0 + 1]) * tx
    return v0 * (1.0 - ty) + v1 * ty


def catmull_rom_resample(pts_xz: list[tuple[float, float]], step_m: float = 14.0) -> list[tuple[float, float]]:
    """Smoothly resample a 2D polyline using centripetal Catmull-Rom interpolation."""
    n = len(pts_xz)
    if n < 2:
        return pts_xz
    out = [pts_xz[0]]
    for i in range(n - 1):
        p0 = pts_xz[max(0, i - 1)]
        p1 = pts_xz[i]
        p2 = pts_xz[i + 1]
        p3 = pts_xz[min(n - 1, i + 2)]
        seg_len = math.hypot(p2[0] - p1[0], p2[1] - p1[1])
        if seg_len < 0.5:
            continue
        steps = max(1, int(round(seg_len / step_m)))
        for s in range(1, steps + 1):
            t = s / steps
            t2 = t * t
            t3 = t2 * t
            x = 0.5 * (
                (2.0 * p1[0])
                + (-p0[0] + p2[0]) * t
                + (2.0 * p0[0] - 5.0 * p1[0] + 4.0 * p2[0] - p3[0]) * t2
                + (-p0[0] + 3.0 * p1[0] - 3.0 * p2[0] + p3[0]) * t3
            )
            z = 0.5 * (
                (2.0 * p1[1])
                + (-p0[1] + p2[1]) * t
                + (2.0 * p0[1] - 5.0 * p1[1] + 4.0 * p2[1] - p3[1]) * t2
                + (-p0[1] + 3.0 * p1[1] - 3.0 * p2[1] + p3[1]) * t3
            )
            out.append((x, z))
    return out


def smooth_elevation_series(ys: list[float], passes: int = 4, window: int = 9) -> list[float]:
    arr = list(ys)
    n = len(arr)
    if n < 3:
        return arr
    half = window // 2
    for _ in range(passes):
        nxt = [arr[0]]
        for i in range(1, n - 1):
            a = max(0, i - half)
            b = min(n, i + half + 1)
            nxt.append(sum(arr[a:b]) / (b - a))
        nxt.append(arr[-1])
        arr = nxt
    return arr


def stitch_ways(ways: list[dict]) -> list[dict]:
    """Merge contiguous OSM ways sharing endpoint node IDs & same road attributes."""
    buckets: dict[tuple, list[dict]] = {}
    for w in ways:
        tags = w.get("tags", {})
        hw = tags.get("highway", "")
        ref = tags.get("ref", "")
        is_tunnel = tags.get("tunnel") in ("yes", "building_passage")
        is_bridge = tags.get("bridge") in ("yes", "viaduct")
        if "O-4" in ref or hw in ("motorway", "motorway_link"):
            group = "O4"
        elif "D100" in ref or "D-100" in ref or hw in ("trunk", "trunk_link"):
            group = "D100"
        else:
            group = "OTHER"
        key = (group, hw, is_tunnel, is_bridge)
        buckets.setdefault(key, []).append(w)

    stitched = []
    for key, wlist in buckets.items():
        group, hw, is_tunnel, is_bridge = key
        # Build chains by matching end node -> start node
        chains = []
        for w in wlist:
            nids = list(w.get("nodes", []))
            if len(nids) < 2:
                continue
            tags = w.get("tags", {})
            lanes_raw = str(tags.get("lanes", "")).strip()
            try:
                lanes = int(lanes_raw) if lanes_raw else (3 if hw == "motorway" else (2 if hw == "trunk" else 1))
            except ValueError:
                lanes = 2
            chains.append({
                "id": w["id"],
                "group": group,
                "highway": hw,
                "ref": tags.get("ref", ""),
                "name": tags.get("name", ""),
                "lanes": lanes,
                "tunnel": is_tunnel,
                "bridge": is_bridge,
                "nodes": nids,
            })

        merged = True
        while merged:
            merged = False
            for i in range(len(chains)):
                if chains[i] is None:
                    continue
                for j in range(len(chains)):
                    if i == j or chains[j] is None:
                        continue
                    ni = chains[i]["nodes"]
                    nj = chains[j]["nodes"]
                    if ni[-1] == nj[0]:
                        chains[i]["nodes"] = ni + nj[1:]
                        chains[j] = None
                        merged = True
                        break
                    elif nj[-1] == ni[0]:
                        chains[i]["nodes"] = nj + ni[1:]
                        chains[j] = None
                        merged = True
                        break
                if merged:
                    break

        for c in chains:
            if c is not None:
                stitched.append(c)
    return stitched


def road_half_width(hw: String if False else str, lanes: int) -> float:
    if hw == "motorway":
        return max(lanes * 3.75 * 0.5 + 1.2, 6.5)
    if hw == "trunk":
        return max(lanes * 3.55 * 0.5 + 1.0, 5.5)
    if hw in ("motorway_link", "trunk_link"):
        return 3.8
    return 4.2


def carve_roads_into_heightmap(hm: np.ndarray, road_items: list[dict]) -> None:
    """Smoothly sculpt the Terrain3D heightmap under every surface road so terrain never pokes through
    and roads never float in mid-air."""
    h, w = hm.shape
    # Accumulate weighted target heights for roadbed + shoulder blend
    target_sum = np.zeros_like(hm, dtype=np.float64)
    weight_sum = np.zeros_like(hm, dtype=np.float64)
    max_blend = np.zeros_like(hm, dtype=np.float32)

    half_w_world = WORLD_W * 0.5
    half_h_world = WORLD_H * 0.5

    for r in road_items:
        if r["tunnel"] or r["bridge"]:
            continue
        pts = r["pts"]
        hw_m = road_half_width(r["highway"], r["lanes"])
        flat_r = hw_m + 5.0       # Flat roadbed shelf
        outer_r = flat_r + 28.0   # Smooth cosine embankment blend into mountain
        outer_px = int(math.ceil(outer_r / VERTEX_SPACING)) + 1

        for p in pts:
            px, py, pz = p[0], p[1] - 0.35, p[2]  # Sit 35cm below road asphalt to prevent z-fighting
            gx = (px + half_w_world) / VERTEX_SPACING
            gz = (pz + half_h_world) / VERTEX_SPACING
            cx, cz = int(round(gx)), int(round(gz))
            x0 = max(0, cx - outer_px)
            x1 = min(w - 1, cx + outer_px)
            z0 = max(0, cz - outer_px)
            z1 = min(h - 1, cz + outer_px)
            if x0 > x1 or z0 > z1:
                continue

            xs_idx = np.arange(x0, x1 + 1, dtype=np.float32)
            zs_idx = np.arange(z0, z1 + 1, dtype=np.float32)
            dx = (xs_idx[None, :] - gx) * VERTEX_SPACING
            dz = (zs_idx[:, None] - gz) * VERTEX_SPACING
            dist = np.hypot(dx, dz)

            mask = dist < outer_r
            if not np.any(mask):
                continue

            # Smooth cosine falloff: 1.0 inside flat_r, smoothly 0.0 at outer_r
            t = np.clip((dist - flat_r) / max(outer_r - flat_r, 1.0), 0.0, 1.0)
            blend = (0.5 * (1.0 + np.cos(t * math.pi))).astype(np.float32)
            blend[~mask] = 0.0

            sub_w = blend * blend + 1e-6 * mask
            target_sum[z0:z1 + 1, x0:x1 + 1] += py * sub_w
            weight_sum[z0:z1 + 1, x0:x1 + 1] += sub_w
            max_blend[z0:z1 + 1, x0:x1 + 1] = np.maximum(max_blend[z0:z1 + 1, x0:x1 + 1], blend)

    affected = max_blend > 0.001
    road_target = np.where(affected, target_sum / np.maximum(weight_sum, 1e-6), hm)
    hm[affected] = (hm[affected] * (1.0 - max_blend[affected]) + road_target[affected] * max_blend[affected]).astype(np.float32)
    print(f"Carved {int(np.sum(affected)):,} terrain vertices along surface roads.")


def compute_yaw_from_pts(pts: list[list[float]], idx: int) -> float:
    """Godot car forward is -Z; yaw_rad around +Y that faces from pts[idx] to pts[idx+1]."""
    i0 = max(0, min(len(pts) - 2, idx))
    dx = pts[i0 + 1][0] - pts[i0][0]
    dz = pts[i0 + 1][2] - pts[i0][2]
    return round(math.atan2(-dx, -dz), 4)


def main() -> None:
    print("Loading Copernicus DEM GeoTIFF...")
    dem_arr = np.array(Image.open(DEM_PATH), dtype=np.float32)

    # 1. Build base heightmap
    xs = np.linspace(-WORLD_W * 0.5, WORLD_W * 0.5, GRID_W, dtype=np.float64)
    zs = np.linspace(-WORLD_H * 0.5, WORLD_H * 0.5, GRID_H, dtype=np.float64)
    lons = CENTER_LON + xs / METERS_PER_DEG_LON
    lats = CENTER_LAT - zs / METERS_PER_DEG_LAT

    h_src, w_src = dem_arr.shape
    fx = np.clip((lons - 31.0) * (w_src - 1), 0.0, w_src - 1.001)
    fy = np.clip((41.0 - lats) * (h_src - 1), 0.0, h_src - 1.001)
    x0 = fx.astype(np.int32)
    y0 = fy.astype(np.int32)
    tx = (fx - x0).astype(np.float32)[None, :]
    ty = (fy - y0).astype(np.float32)[:, None]

    v00 = dem_arr[y0[:, None], x0[None, :]]
    v10 = dem_arr[y0[:, None], x0[None, :] + 1]
    v01 = dem_arr[y0[:, None] + 1, x0[None, :]]
    v11 = dem_arr[y0[:, None] + 1, x0[None, :] + 1]
    hm = ((v00 * (1.0 - tx) + v10 * tx) * (1.0 - ty) + (v01 * (1.0 - tx) + v11 * tx) * ty - BASE_ELEV_M).astype(np.float32)

    # 2. Stitch & smooth OSM roads
    with open(OSM_PATH, "r", encoding="utf-8") as f:
        osm = json.load(f)

    nodes = {e["id"]: (e["lat"], e["lon"]) for e in osm["elements"] if e["type"] == "node"}
    raw_ways = [e for e in osm["elements"] if e["type"] == "way"]
    stitched = stitch_ways(raw_ways)
    print(f"Stitched {len(raw_ways)} OSM ways -> {len(stitched)} continuous polylines.")

    road_items = []
    for c in stitched:
        pts_xz = []
        for nid in c["nodes"]:
            if nid in nodes:
                lat, lon = nodes[nid]
                pts_xz.append(latlon_to_xz(lat, lon))
        if len(pts_xz) < 2:
            continue

        # Smooth Catmull-Rom resample every 14m
        smooth_xz = catmull_rom_resample(pts_xz, step_m=14.0)
        ys = []
        for x, z in smooth_xz:
            lat = CENTER_LAT - z / METERS_PER_DEG_LAT
            lon = CENTER_LON + x / METERS_PER_DEG_LON
            ys.append(sample_dem_bilinear(dem_arr, lat, lon) - BASE_ELEV_M)

        if c["tunnel"] or c["bridge"]:
            # Linear grade between start and end portals/abutments
            y_start, y_end = ys[0], ys[-1]
            dists = [0.0]
            for i in range(1, len(smooth_xz)):
                dists.append(dists[-1] + math.hypot(smooth_xz[i][0] - smooth_xz[i - 1][0], smooth_xz[i][1] - smooth_xz[i - 1][1]))
            tot = max(dists[-1], 1e-3)
            ys = [y_start + (y_end - y_start) * (d / tot) for d in dists]
        else:
            ys = smooth_elevation_series(ys, passes=5, window=11)

        pts_3d = [[round(smooth_xz[i][0], 2), round(ys[i], 2), round(smooth_xz[i][1], 2)] for i in range(len(smooth_xz))]
        length_m = sum(
            math.hypot(pts_3d[i][0] - pts_3d[i - 1][0], pts_3d[i][2] - pts_3d[i - 1][2])
            for i in range(1, len(pts_3d))
        )

        road_items.append({
            "id": c["id"],
            "group": c["group"],
            "highway": c["highway"],
            "ref": c["ref"],
            "name": c["name"],
            "lanes": c["lanes"],
            "tunnel": c["tunnel"],
            "bridge": c["bridge"],
            "length_m": round(length_m, 1),
            "pts": pts_3d,
        })

    # 3. Carve surface roads into heightmap BEFORE saving R32!
    carve_roads_into_heightmap(hm, road_items)

    r32_path = os.path.join(OUT_DIR, "bolu_dagi_heightmap.r32")
    hm.astype("<f4").tofile(r32_path)
    print(f"Wrote carved heightmap {r32_path} ({os.path.getsize(r32_path):,} bytes)")

    # Pick clean, well-centered spawn points with exact road yaw!
    d100_trunks = [r for r in road_items if r["group"] == "D100" and r["highway"] == "trunk" and r["length_m"] > 800]
    d100_trunks.sort(key=lambda r: -r["length_m"])
    # D-100 Kaynasli start (inside terrain bounds, X around -6000..-4000)
    spawn_d100 = {"pos": [0.0, 200.0, 0.0], "yaw": 0.0}
    spawn_summit = {"pos": [0.0, 600.0, 0.0], "yaw": 0.0}
    best_summit_y = -9999.0
    for r in d100_trunks:
        for i, p in enumerate(r["pts"]):
            if -8500.0 < p[0] < -4500.0 and spawn_d100["pos"][0] == 0.0:
                spawn_d100 = {"pos": p, "yaw": compute_yaw_from_pts(r["pts"], i)}
            if -7000.0 < p[0] < 7000.0 and p[1] > best_summit_y:
                best_summit_y = p[1]
                spawn_summit = {"pos": p, "yaw": compute_yaw_from_pts(r["pts"], i)}

    # O-4 Tunnel entrance (just outside the north/west portal facing into the tunnel)
    tunnels = [r for r in road_items if r["tunnel"]]
    spawn_o4 = {"pos": [3553.0, 536.0, -900.0], "yaw": 0.0}
    if tunnels:
        t0 = tunnels[0]
        # Start 35m inside/near the portal facing along the bore
        idx = min(3, len(t0["pts"]) - 2)
        spawn_o4 = {"pos": t0["pts"][idx], "yaw": compute_yaw_from_pts(t0["pts"], idx)}

    d100_len = sum(r["length_m"] for r in road_items if r["group"] == "D100")
    o4_len = sum(r["length_m"] for r in road_items if r["group"] == "O4")
    bridges = [r for r in road_items if r["bridge"]]

    meta = {
        "center_lat": CENTER_LAT,
        "center_lon": CENTER_LON,
        "vertex_spacing_m": VERTEX_SPACING,
        "grid_w": GRID_W,
        "grid_h": GRID_H,
        "world_w_m": WORLD_W,
        "world_h_m": WORLD_H,
        "base_elev_m": BASE_ELEV_M,
        "d100_total_km": round(d100_len / 1000.0, 2),
        "o4_total_km": round(o4_len / 1000.0, 2),
        "tunnel_count": len(tunnels),
        "bridge_count": len(bridges),
        "spawn_d100": spawn_d100,
        "spawn_o4": spawn_o4,
        "spawn_summit": spawn_summit,
        "ways": road_items,
    }

    json_path = os.path.join(OUT_DIR, "bolu_dagi_roads.json")
    with open(json_path, "w", encoding="utf-8") as f:
        json.dump(meta, f, ensure_ascii=False)

    print(f"Wrote {json_path} ({os.path.getsize(json_path):,} bytes)")
    print(f"Spawns: D-100={spawn_d100} | O-4={spawn_o4} | Summit={spawn_summit}")


if __name__ == "__main__":
    main()
