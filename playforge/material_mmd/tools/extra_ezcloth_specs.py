"""EzCloth authoring settings for the remaining cartoon source GLBs."""

_SWIMSUIT_BONES = {
    "Hips": "Hips",
    "Spine": "Spine",
    "Chest": "Chest",
    "Neck": "Neck",
    "Head": "Head",
    "L_Shoulder": "Shoulder.L",
    "L_UpperArm": "UpperArm.L",
    "L_LowerArm": "LowerArm.L",
    "L_Hand": "Hand.L",
    "R_Shoulder": "Shoulder.R",
    "R_UpperArm": "UpperArm.R",
    "R_LowerArm": "LowerArm.R",
    "R_Hand": "Hand.R",
    "L_UpperLeg": "UpperLeg.L",
    "L_LowerLeg": "LowerLeg.L",
    "L_Foot": "Foot.L",
    "R_UpperLeg": "UpperLeg.R",
    "R_LowerLeg": "LowerLeg.R",
    "R_Foot": "Foot.R",
}

_SWIMSUIT_HAIR = {
    "mode": "rigged",
    "body_bone_map": _SWIMSUIT_BONES,
    "has_skirt": False,
    "hair_mats": ("Mat_Hair",),
    "skirt_mats": (),
    "face_mats": ("Mat_Face",),
    "hair_dangling_mode": "authored",
}

EXTRA_SPECS = {
    "bronya": {
        **_SWIMSUIT_HAIR,
        # This export assigns LowerArm.R to a left elbow helper.
        "body_bone_map": {**_SWIMSUIT_BONES, "R_LowerArm": "LowerArm.R_1"},
        "body_mats": ("Mat_Body", "Mat_Neck", "Mat_Face", "Mat_Swimsuit"),
        "hair_style": "pigtails",
        "hair_weight_bones": (
            "Bone_024.L", "Bone_026.R", "Bone_028.L", "Bone_029.L",
            "Bone_031.R", "Bone_032.R", "HairFront2",
        ),
        "hair_drop_offset": 0.15,
        "hair_drop_range": (0.014, 0.115),
    },
    "ellen_campus": {
        "mode": "pmx_rig",
        "pmx_path": r"D:\Github\output\mihoyo-official-toon\extracted\ellen_campus\艾莲.pmx",
        "body_bone_map": {name: name for name in _SWIMSUIT_BONES},
        "has_skirt": True,
        "hair_style": "standard",
        "hair_mats": ("Mat_13_Mat_13",),
        "skirt_mats": ("Mat_17_Mat_17",),
        "face_mats": ("Mat_00_Mat_00",),
        "body_mats": (
            "Mat_00_Mat_00", "Mat_11_Mat_11", "Mat_15_Mat_15",
            "Mat_16_2", "Mat_17_Mat_17",
        ),
        # Mat_17 is shared with shirt/shoes; exclude skirt-weighted vertices
        # from fitted body colliders instead of dropping the whole material.
        "exclude_body_vg_sub": ("裙_",),
        "hair_dangling_mode": "pmx_physics",
        "skirt_dangling_mode": "pmx_physics",
        # The skirt shares a material with the shirt and shoes.
        "pmx_skirt_bone_prefixes": ("裙_",),
        "skirt_boundary_rings": 1,
        "skirt_root_offset": 0.035,
    },
    "himeko": {
        **_SWIMSUIT_HAIR,
        "body_mats": (
            "Mat_Face", "Mat_Neck", "Mat_Part_01", "Mat_Part_03",
            "Mat_Part_04", "Mat_Body", "Mat_Swimsuit",
        ),
        "hair_style": "standard",
        # The scalp and fringe share Bone_015. The lower fringe uses a height ramp.
        "hair_drop_offset": 0.025,
        "hair_drop_range": (0.015, 0.14),
    },
    "mei": {
        **_SWIMSUIT_HAIR,
        "body_mats": ("Mat_Body", "Mat_Neck", "Mat_Face"),
        "hair_style": "long_tail",
        "hair_weight_bones": ("Bone_111", "Bone_112", "Bone_113"),
        "hair_weight_prefixes": ("fa_", "h_"),
        "hair_drop_offset": 0.12,
        "hair_drop_range": (0.015, 0.16),
    },
    "theresa": {
        **_SWIMSUIT_HAIR,
        "body_mats": ("Mat_Body", "Mat_Neck", "Mat_Face"),
        "hair_style": "standard",
        "hair_weight_bones": tuple(f"Bone_{index:03d}" for index in range(26, 36)),
        "hair_drop_offset": 0.105,
        "hair_drop_range": (0.008, 0.065),
    },
    "camellya": {
        "mode": "pmx_rig",
        "pmx_path": r"D:\Github\output\external-official-toon\extracted\camellya\Camellya.pmx",
        "body_bone_map": {name: name for name in _SWIMSUIT_BONES},
        "has_skirt": True,
        "hair_style": "long_tail",
        "hair_mats": ("Mat_11_Mat_11", "Mat_12_Mat_12"),
        "skirt_mats": ("Mat_13_Mat_13", "Mat_14_Mat_14", "Mat_15_Mat_15", "Mat_16_Mat_16"),
        "face_mats": ("Mat_00_Mat_00",),
        "body_mats": ("Mat_00_Mat_00", "Mat_13_Mat_13", "Mat_15_Mat_15"),
        "exclude_mats_collider": ("Mat_11_Mat_11", "Mat_12_Mat_12", "Mat_14_Mat_14", "Mat_16_Mat_16", "Mat_17_Mat_17"),
        "exclude_body_vg_sub": ("skirt_",),
        "hair_dangling_mode": "pmx_physics",
        "skirt_dangling_mode": "pmx_physics",
        "pmx_skirt_bone_prefixes": ("skirt_",),
        "skirt_boundary_rings": 1,
        "skirt_z_cap_offset": 0.06,
    },
    "nanally": {
        "mode": "pmx_rig",
        "pmx_path": r"D:\Github\output\external-official-toon\extracted\nanally\Nanally Coluccis.pmx",
        "body_bone_map": {name: name for name in _SWIMSUIT_BONES},
        "has_skirt": True,
        "hair_style": "long_tail",
        "hair_mats": ("Mat_00_Mat_00", "Mat_01_Mat_01"),
        "skirt_mats": ("Mat_03_Mat_03", "Mat_06_Mat_06"),
        "face_mats": ("Mat_08_Mat_08",),
        "body_mats": ("Mat_04_Mat_04", "Mat_08_Mat_08", "Mat_03_Mat_03"),
        "exclude_mats_collider": ("Mat_00_Mat_00", "Mat_01_Mat_01", "Mat_02_Mat_02", "Mat_05_Mat_05", "Mat_06_Mat_06", "Mat_07_Mat_07", "Mat_20_Mat_20"),
        "exclude_body_vg_sub": ("スカート_",),
        "hair_dangling_mode": "pmx_physics",
        "skirt_dangling_mode": "pmx_physics",
        "pmx_skirt_bone_prefixes": ("スカート_",),
        "skirt_boundary_rings": 1,
        "skirt_z_cap_offset": 0.06,
    },
    "chitose": {
        "mode": "pmx_rig",
        "pmx_path": r"D:\Github\output\external-official-toon\extracted\stellasora_pack2\Asset_Package\Chitose\Chitose.pmx",
        "body_bone_map": {name: name for name in _SWIMSUIT_BONES},
        "has_skirt": True,
        "hair_style": "long_tail",
        "hair_mats": ("Mat_10_Mat_10", "Mat_11_Mat_11"),
        "skirt_mats": ("Mat_00_1", "Mat_01_2"),
        "face_mats": ("Mat_05_Mat_05",),
        "body_mats": ("Mat_02_Mat_02", "Mat_05_Mat_05", "Mat_00_1", "Mat_01_2"),
        "exclude_mats_collider": ("Mat_10_Mat_10", "Mat_11_Mat_11", "Mat_12_Mat_12", "Mat_04_Mat_04"),
        "exclude_body_vg_sub": ("qun_",),
        "hair_dangling_mode": "pmx_physics",
        "skirt_dangling_mode": "pmx_physics",
        "pmx_skirt_bone_prefixes": ("qun_",),
        "skirt_boundary_rings": 1,
        "skirt_z_cap_offset": 0.06,
    },
    "avywenna": {
        "mode": "pmx_rig",
        "pmx_path": r"D:\Github\output\external-official-toon\extracted\avywenna\Avywenna.pmx",
        "body_bone_map": {name: name for name in _SWIMSUIT_BONES},
        "has_skirt": True,
        "hair_style": "standard",
        "hair_mats": ("Mat_08_Mat_08",),
        "skirt_mats": ("Mat_11_Cloth1",),
        "face_mats": ("Mat_00_Mat_00",),
        "body_mats": ("Mat_00_Mat_00", "Mat_10_Mat_10", "Mat_11_Cloth1"),
        "exclude_mats_collider": ("Mat_08_Mat_08",),
        "exclude_body_vg_sub": ("skirt_", "ribbon_", "tail_"),
        "hair_dangling_mode": "pmx_physics",
        "skirt_dangling_mode": "pmx_physics",
        "pmx_skirt_bone_prefixes": ("skirt_",),
        "skirt_boundary_rings": 1,
        "skirt_z_cap_offset": 0.06,
    },
    "tololo": {
        "mode": "pmx_rig",
        "pmx_path": r"D:\Github\output\external-official-toon\extracted\tololo\Tololo - Default.pmx",
        "body_bone_map": {name: name for name in _SWIMSUIT_BONES},
        "has_skirt": True,
        "hair_style": "long_tail",
        "hair_mats": ("Mat_15_Hair", "Mat_16_Hair"),
        "skirt_mats": ("Mat_01_Clothing", "Mat_02_Clothing", "Mat_17_Clothing", "Mat_18_Clothing"),
        "face_mats": ("Mat_10_Face",),
        "body_mats": ("Mat_00_BodySkin", "Mat_10_Face", "Mat_01_Clothing", "Mat_02_Clothing", "Mat_03_Socks"),
        "exclude_mats_collider": ("Mat_15_Hair", "Mat_16_Hair", "Mat_13_Eyes"),
        "exclude_body_vg_sub": ("Jacket_", "Cape", "Beg"),
        "hair_dangling_mode": "pmx_physics",
        "skirt_dangling_mode": "pmx_physics",
        "pmx_skirt_bone_prefixes": ("Jacket_",),
        "skirt_boundary_rings": 1,
        "skirt_z_cap_offset": 0.06,
    },
}


def authored_hair_weight(spec, obj, vertex_index, world_pos, head_pos, smoothstep):
    """Blend the weighted strands below their pinned roots into EzCloth."""
    drop_range = spec.get("hair_drop_range")
    if drop_range is None:
        return None
    drop = head_pos.z + spec["hair_drop_offset"] - world_pos.z
    ramp = smoothstep(*drop_range, drop)
    bones = spec.get("hair_weight_bones", ())
    prefixes = spec.get("hair_weight_prefixes", ())
    if not bones and not prefixes:
        return ramp

    source_weight = 0.0
    for group in obj.data.vertices[vertex_index].groups:
        bone = obj.vertex_groups[group.group].name
        if bone in bones or bone.startswith(prefixes):
            source_weight += group.weight
    return min(1.0, source_weight) * ramp


def filter_skirt_entries(spec, entries, hips_sub_map):
    """Use explicit source skirt influences to select a shared material's cloth."""
    if not spec.get("pmx_skirt_bone_prefixes"):
        return entries
    selected = {(obj.name, vi) for obj, vi, _ in entries
                if hips_sub_map.get((obj.name, vi), 0.0) > 0.05}
    for _ in range(int(spec.get("skirt_boundary_rings", 0))):
        additions = set()
        for obj in {o.name: o for o, _, _ in entries}.values():
            for face in obj.data.polygons:
                keys = {(obj.name, vi) for vi in face.vertices}
                inside = keys & selected
                if len(inside) >= 2:
                    additions.update(keys - selected)
        selected.update(additions)
    return [entry for entry in entries if (entry[0].name, entry[1]) in selected]
