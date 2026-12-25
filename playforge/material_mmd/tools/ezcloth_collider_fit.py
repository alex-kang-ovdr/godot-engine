"""Rest-space measurements in metres for the shipped MMD rigs (Godot axes)."""


def fit_contact_surfaces(slug, colliders):
    shapes = {c["id"]: c for c in colliders}
    if slug == "firefly":
        for side in ("l", "r"):
            shapes[f"leg_{side}_thigh"].update(radius_a=.073, radius_b=.061)
    if slug == "hayakawa":
        # At waist height the previous spherical cap extended past the
        # visible hip. Keep the narrow knee and seat the cap below the belt.
        for side, sign in (("l", 1), ("r", -1)):
            thigh = shapes[f"leg_{side}_thigh"]
            thigh.update(radius_a=.075, radius_b=.042)
            thigh["p0_rest"] = [sign * .069, .842, .06135]
            x, y, z = thigh["p1_rest"]
            thigh["p1_rest"] = [round(x + sign * .001, 5), y, round(z - .007, 5)]
        shapes["neck"].update(radius_a=.036, radius_b=.032)
    if slug == "himeko":
        shapes["torso_upper"].update(center_rest=[0, 1.233, .052], half_extents=[.066, .071, .047], pitch_deg=-16.)
        shapes["neck"]["radius_b"] = .032
        shapes["head_cranium"]["center_rest"][1] = 1.509
    if slug == "theresa":
        shapes["torso_upper"].update(center_rest=[0, 1.039, -.003], half_extents=[.073, .063, .043], pitch_deg=-16.)
    if slug == "mei":
        shapes["torso_upper"]["half_extents"][0] = .071
        shapes["torso_upper"]["pitch_deg"] = -13.0
    if slug == "ellen_campus":
        shapes["head_cranium"]["center_rest"][2] = .600
        shapes["head_cranium"]["radius"] = .066
        # The skirt rail follows Mat_17 across the rear corner of the box.
        # Do not shrink the previously measured hips when raising the skirt.
        shapes["torso_lower"]["half_extents"] = [.11401, .09117, .060]
        shapes["leg_l_thigh"].update(radius_a=.06847, radius_b=.05803)
        shapes["leg_r_thigh"].update(radius_a=.07227, radius_b=.06125)


def fit_root_rails(slug, parts):
    """Render triangle projections, indexed by ribbon chain in model space."""
    if slug == "firefly":
        # Both rows of the first quad are pinned. Keep the diagonal clear
        # of the upper arm as well as the vertices on the Mat_15 surface.
        parts["wing"]["rootRails"] = {
            "0": [
                [-0.078512, 1.359249, 0.075367],
                [-0.062531, 1.357455, 0.07266],
                [-0.098983, 1.313388, 0.05947],
                [-0.076944, 1.296247, 0.049304],
            ],
            "1": [
                [0.077505, 1.359383, 0.075287],
                [0.062563, 1.357525, 0.072741],
                [0.099008, 1.313528, 0.059519],
                [0.076875, 1.296088, 0.04925],
            ],
        }
    elif slug == "himeko":
        parts["hair"]["rootRails"] = {
            "5": [[.0337, 1.4538, -.0329], [.0350, 1.4418, -.0198]],
            "6": [[.0361, 1.4549, -.0323], [.0363, 1.4532, -.0241]],
        }
    elif slug == "mei":
        parts["hair"]["rootRails"] = {
            "7": [[-.0777, 1.4816, .0650], [-.0643, 1.4725, .0792]],
        }