"""Wind response overrides for generated MMD cloth metadata."""
def apply_wind_profile(slug, parts, colliders):
    # Values are bend gain, load rate (1/s), and aerodynamic damping (1/s).
    if slug == "furina":
        parts["tail"]["releaseSpeed"] = 1.15
        values = {"hair": (.187, 1.22, 22), "skirt": (.230, 1.35, 20), "tail": (.253, 1.60, 14)}
    else:
        values = {"hair": (.187, 1.22, 22), "skirt": (.165, 1.35, 20), "wing": (.115, 1.35, 18)}
        if slug in {"himeko", "ellen_campus", "hayakawa", "kiana_hof"}:
            values["hair"] = (.26, 1.25, 22)
            parts["hair"].update(edgeRestore=.65, releaseSpeed=1.27, flowTurn=.11)
        elif slug in {"mei", "theresa"}:
            parts["hair"].update(edgeRestore=.65, releaseSpeed=1.27, flowTurn=0)
        # Contact-loaded panels need extra angular response in sustained wind.
        # Keep collision radii and zero-wind spring settings intact.
        if slug in {"ellen_campus", "theresa", "himeko"}:
            parts["hair"]["flowTurn"] = .25
        if slug == "firefly":
            # Higher turn can hook the side strand around the arm after a sustained gust.
            parts["hair"]["flowTurn"] = .18
            parts["skirt"].update(flowTurn=.10, wrapThighs=True, releaseSpeed=1.35)
        if slug == "ellen_campus":
            parts["skirt"]["flowTurn"] = .20
        if slug == "hayakawa":
            parts["hair"]["releaseSpeed"] = 1.10
            parts["skirt"].update(releaseSpeed=1.55, bridgeThighs=True)
        if slug == "kiana_hof":
            values.update(skirt=(.29, 1.35, 20), tail=(.253, 1.35, 24))
            parts["skirt"].update(legGuard=True, edgeRestore=.72, releaseSpeed=1.8, flowExponent=.02, flowTurn=.05)
            parts["tail"].update(legGuard=True, edgeRestore=.03, releaseSpeed=3.25)
    for pid, (gain, rate, drag) in values.items():
        if pid in parts:
            parts[pid].update(bendDirectionGain=gain, flowRate=rate, flowDrag=drag)
    for collider in colliders:
        if collider.get("type") == "box":
            collider["hair_z_bias"] = 0  # Contact resolves on the nearest face, including the shoulder.