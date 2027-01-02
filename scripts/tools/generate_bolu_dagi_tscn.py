import json
import math
import os

ROADS_JSON = r"c:\Users\memo\Desktop\car\data\maps\bolu_dagi\bolu_dagi_roads.json"
OUT_TSCN = r"c:\Users\memo\Desktop\car\scenes\maps\bolu_dagi.tscn"


def simplify_polyline_by_dist(pts: list[list[float]], min_dist: float = 95.0) -> list[list[float]]:
    """Keep start, end, and points spaced at least min_dist apart for clean RoadPoint Bezier splines."""
    if len(pts) <= 2:
        return pts
    out = [pts[0]]
    accum = 0.0
    for i in range(1, len(pts) - 1):
        d = math.hypot(pts[i][0] - out[-1][0], pts[i][2] - out[-1][2])
        if d >= min_dist:
            out.append(pts[i])
    if math.hypot(pts[-1][0] - out[-1][0], pts[-1][2] - out[-1][2]) < min_dist * 0.35 and len(out) > 2:
        out[-1] = pts[-1]
    else:
        out.append(pts[-1])
    return out


def basis_from_forward(fwd_x: float, fwd_y: float, fwd_z: float) -> tuple:
    """Return 3x3 Godot Transform3D basis where -Z points along (fwd_x, fwd_y, fwd_z) and +Y is up."""
    length = math.sqrt(fwd_x * fwd_x + fwd_y * fwd_y + fwd_z * fwd_z)
    if length < 1e-5:
        return (1, 0, 0, 0, 1, 0, 0, 0, 1)
    # RoadPoint +Z is forward in road-generator (prior -> next along +Z, or -Z; road-generator uses -Z for prior, +Z for next)
    zx, zy, zz = fwd_x / length, fwd_y / length, fwd_z / length
    # Right = cross(UP, Z) = (zz, 0, -zx)
    rx, ry, rz = zz, 0.0, -zx
    rl = math.hypot(rx, rz)
    if rl < 1e-5:
        rx, rz = 1.0, 0.0
    else:
        rx, rz = rx / rl, rz / rl
    # Recompute ortho Up = cross(Z, R)
    ux = zy * rz - zz * ry
    uy = zz * rx - zx * rz
    uz = zx * ry - zy * rx
    return (rx, ux, zx, ry, uy, zy, rz, uz, zz)


def main() -> None:
    with open(ROADS_JSON, "r", encoding="utf-8") as f:
        meta = json.load(f)

    ways = meta["ways"]
    # Select main continuous carriageways (D-100 trunk & O-4 motorway, >= 250m) for road-generator
    main_ways = [
        w for w in ways
        if w["highway"] in ("motorway", "trunk") and w["length_m"] >= 250.0
    ]
    main_ways.sort(key=lambda w: -w["length_m"])
    # Cap at 16 longest main corridors (covers ~95% of D-100 + O-4 cleanly with fast editor/runtime load)
    main_ways = main_ways[:16]

    sp_d100_d = meta.get("spawn_d100", {})
    sp_d100 = sp_d100_d.get("pos", [-4502.0, 304.33, -906.41])
    sp_yaw_deg = math.degrees(float(sp_d100_d.get("yaw", 0.0)))
    sx, sy, sz = sp_d100[0], sp_d100[1] + 2.35, sp_d100[2]

    lines = [
        '[gd_scene format=3]',
        '',
        '[ext_resource type="Script" path="res://scripts/main.gd" id="1_main"]',
        '[ext_resource type="Script" path="res://addons/road-generator/nodes/road_manager.gd" id="2_rm"]',
        '[ext_resource type="Script" path="res://addons/road-generator/nodes/road_container.gd" id="3_rc"]',
        '[ext_resource type="Script" path="res://addons/road-generator/nodes/road_point.gd" id="4_rp"]',
        '[ext_resource type="Script" path="res://scripts/world/bolu_dagi_builder.gd" id="5_builder"]',
        '[ext_resource type="Terrain3DMaterial" path="res://scenes/maps/tsukuba_terrain_data/material.tres" id="6_t3dmat"]',
        '[ext_resource type="Terrain3DAssets" path="res://scenes/maps/bolu_dagi_terrain_data/assets.tres" id="7_t3dassets"]',
        '',
        '[sub_resource type="ProceduralSkyMaterial" id="SkyMat_bolu"]',
        'sky_top_color = Color(0.24, 0.44, 0.72, 1)',
        'sky_horizon_color = Color(0.76, 0.82, 0.88, 1)',
        'ground_bottom_color = Color(0.14, 0.20, 0.14, 1)',
        'ground_horizon_color = Color(0.68, 0.74, 0.78, 1)',
        'sun_angle_max = 28.0',
        '',
        '[sub_resource type="Sky" id="Sky_bolu"]',
        'sky_material = SubResource("SkyMat_bolu")',
        '',
        '[sub_resource type="Environment" id="Env_bolu"]',
        'background_mode = 2',
        'sky = SubResource("Sky_bolu")',
        'ambient_light_source = 3',
        'ambient_light_energy = 0.9',
        'tonemap_mode = 3',
        'fog_enabled = true',
        'fog_light_color = Color(0.76, 0.82, 0.87, 1)',
        'fog_density = 0.00018',
        'fog_sky_affect = 0.18',
        '',
        '[node name="BoluDagi1to1" type="Node3D"]',
        'script = ExtResource("1_main")',
        'load_test_world = false',
        f'spawn_origin = Vector3({sx:.3f}, {sy:.3f}, {sz:.3f})',
        f'spawn_yaw_deg = {sp_yaw_deg:.2f}',
        '',
        '[node name="WorldEnvironment" type="WorldEnvironment" parent="."]',
        'environment = SubResource("Env_bolu")',
        '',
        '[node name="DirectionalLight3D" type="DirectionalLight3D" parent="."]',
        'transform = Transform3D(0.766044, -0.454519, 0.454519, 0, 0.707107, 0.707107, -0.642788, -0.541675, 0.541675, 0, 1200, 0)',
        'light_color = Color(1, 0.95, 0.86, 1)',
        'light_energy = 1.35',
        'shadow_enabled = true',
        'directional_shadow_max_distance = 350.0',
        '',
        '[node name="Terrain3D" type="Terrain3D" parent="."]',
        'data_directory = "res://scenes/maps/bolu_dagi_terrain_data"',
        'vertex_spacing = 8.0',
        'material = ExtResource("6_t3dmat")',
        'assets = ExtResource("7_t3dassets")',
        'collision_mode = 1',
        'collision_radius = 128',
        'collision_shape_size = 32',
        'displacement_sharpness = 0.5',
        'show_checkered = false',
        'top_level = true',
        'metadata/_edit_lock_ = true',
        '',
        '[node name="RoadManager" type="Node3D" parent="."]',
        'script = ExtResource("2_rm")',
        '',
    ]

    total_rps = 0
    for c_idx, w in enumerate(main_ways):
        step = 140.0 if w["highway"] == "motorway" else 85.0
        pts = simplify_polyline_by_dist(w["pts"], min_dist=step)
        if len(pts) < 2:
            continue
        grp = w["group"]
        rc_name = f"Road_{grp}_{c_idx:02d}"
        lines.append(f'[node name="{rc_name}" type="Node3D" parent="RoadManager"]')
        lines.append('script = ExtResource("3_rc")')
        lines.append('density = 8.0')
        lines.append('create_edge_curves = true')
        lines.append('')

        # OSM already splits D-100 & O-4 into separate one-way carriageways!
        # Match real-world single-carriageway lane counts so opposite lanes never overlap.
        lanes_str = 'Array[int]([3])' if w["highway"] == "motorway" else 'Array[int]([2])'
        tdir_str = 'Array[int]([2])'
        lw = 3.6 if w["highway"] == "motorway" else 3.5

        n = len(pts)
        for i in range(n):
            p = pts[i]
            if i == 0:
                dx, dy, dz = pts[1][0] - p[0], pts[1][1] - p[1], pts[1][2] - p[2]
            elif i == n - 1:
                dx, dy, dz = p[0] - pts[i - 1][0], p[1] - pts[i - 1][1], p[2] - pts[i - 1][2]
            else:
                dx = pts[i + 1][0] - pts[i - 1][0]
                dy = pts[i + 1][1] - pts[i - 1][1]
                dz = pts[i + 1][2] - pts[i - 1][2]

            b = basis_from_forward(dx, dy, dz)
            d_prev = math.hypot(p[0] - pts[i - 1][0], p[2] - pts[i - 1][2]) if i > 0 else step
            d_next = math.hypot(pts[i + 1][0] - p[0], pts[i + 1][2] - p[2]) if i < n - 1 else step
            pmag = max(8.0, min(65.0, d_prev * 0.34))
            nmag = max(8.0, min(65.0, d_next * 0.34))

            rp_name = f"RP_{i:03d}"
            lines.append(f'[node name="{rp_name}" type="Node3D" parent="RoadManager/{rc_name}"]')
            lines.append(
                f'transform = Transform3D({b[0]:.6f}, {b[1]:.6f}, {b[2]:.6f}, '
                f'{b[3]:.6f}, {b[4]:.6f}, {b[5]:.6f}, '
                f'{b[6]:.6f}, {b[7]:.6f}, {b[8]:.6f}, '
                f'{p[0]:.3f}, {p[1] + 1.50:.3f}, {p[2]:.3f})'
            )
            lines.append('script = ExtResource("4_rp")')
            lines.append(f'traffic_dir = {tdir_str}')
            lines.append(f'lanes = {lanes_str}')
            lines.append(f'lane_width = {lw}')
            lines.append(f'prior_mag = {pmag:.2f}')
            lines.append(f'next_mag = {nmag:.2f}')
            if i > 0:
                lines.append(f'prior_pt_init = NodePath("../RP_{i - 1:03d}")')
            if i < n - 1:
                lines.append(f'next_pt_init = NodePath("../RP_{i + 1:03d}")')
            lines.append('')
            total_rps += 1

    lines.append('[node name="BoluDagiBuilder" type="Node3D" parent="."]')
    lines.append('script = ExtResource("5_builder")')
    lines.append('build_custom_road_mesh = false')
    lines.append('')

    with open(OUT_TSCN, "w", encoding="utf-8") as f:
        f.write("\n".join(lines))

    print(f"Generated {OUT_TSCN} with {len(main_ways)} RoadContainers ({total_rps} RoadPoints)!")


if __name__ == "__main__":
    main()
