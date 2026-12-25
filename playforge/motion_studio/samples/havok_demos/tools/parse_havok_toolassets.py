#!/usr/bin/env python3
r"""Parses ALL 10 projects, 54 .hkb behaviors, and 39 .hkc character configs from:
  d:\SDK\Havok Animation Tool 2015.1.0.0-r1\ToolAssets\
into:
  playforge/motion_studio/tools/havok_toolassets_manifest.json
"""

from __future__ import annotations

import json
import os
import re
import xml.etree.ElementTree as ET
from pathlib import Path

TOOL_ASSETS_ROOT = Path(os.environ.get("HAVOK_TOOLASSETS", r"d:\SDK\Havok Animation Tool 2015.1.0.0-r1\ToolAssets"))
OUT_PATH = Path(__file__).resolve().parent / "havok_toolassets_manifest.json"


def local_tag(tag: str) -> str:
    return tag.split("}")[-1] if "}" in tag else tag


def parse_mangled_ref(ref_str: str) -> tuple[str, str, str]:
    # Format: "__local__:HavokTools.hkState:Idle:ParentNodes" or similar
    s = (ref_str or "").strip()
    if not s or ":" not in s:
        return ("", "", "")
    parts = s.split(":")
    if len(parts) >= 3:
        ns = parts[0]
        typ = parts[1].replace("HavokTools.", "")
        port = parts[-1]
        name = ":".join(parts[2:-1])
        return (typ, name, port)
    return ("", s, "")


def extract_mangled_targets(el: ET.Element | None) -> list[str]:
    if el is None:
        return []
    out: list[str] = []
    for sub in el.iter():
        if local_tag(sub.tag) == "string" and sub.text and sub.text.strip():
            out.append(sub.text.strip())
    return out


def extract_param_list(body: ET.Element) -> dict[str, str]:
    params: dict[str, str] = {}
    plist = None
    for ch in body:
        if local_tag(ch.tag) == "ParameterList":
            plist = ch
            break
    if plist is None:
        return params
    names: list[str] = []
    values: list[str] = []
    for sub in plist:
        t = local_tag(sub.tag)
        if t == "Names":
            names = [(c.text or "").strip() for c in sub]
        elif t == "Values":
            values = [(c.text or "").strip() for c in sub]
    for k, v in zip(names, values):
        params[k] = v
    return params


def parse_hkb(hkb_path: Path, project_name: str) -> dict:
    root = ET.parse(hkb_path).getroot()
    items_by_key: dict[tuple[str, str], dict] = {}
    items_list: list[dict] = []

    for it in root.findall("HBT_ITEM"):
        typ = it.attrib.get("type", "").replace("HavokTools.", "")
        nm = it.attrib.get("name", "")
        body = list(it)[0] if len(it) else it
        fields: dict[str, object] = {}
        for ch in body:
            t = local_tag(ch.tag)
            if t in ("IncomingRefs", "ParentNodes", "Notes", "NotesPopUpAutomatically"):
                continue
            if t == "ParameterList":
                fields["ParameterList"] = extract_param_list(body)
                continue
            targets = extract_mangled_targets(ch)
            if targets:
                fields[t] = targets
            else:
                # check MangledName direct child
                mn = None
                for c in ch:
                    if local_tag(c.tag) == "MangledName" and c.text and c.text.strip():
                        mn = c.text.strip()
                        break
                if mn:
                    fields[t] = [mn]
                elif ch.text and ch.text.strip():
                    fields[t] = ch.text.strip()
        rec = {"type": typ, "name": nm, "fields": fields}
        items_by_key[(typ, nm)] = rec
        items_list.append(rec)

    states = []
    transitions = []
    clips = []
    variables = []
    events = []
    custom_nodes = []
    layers = []
    blends = []
    sequences = []
    behavior_refs = []
    curves = []
    event_payloads = []
    state_machines = []

    def resolve_targets(val) -> list[tuple[str, str, str]]:
        if not isinstance(val, list):
            return []
        return [parse_mangled_ref(v) for v in val if parse_mangled_ref(v)[1]]

    # Build StateFrom/StateTo reverse index via TransitionsIn / TransitionsOut on states
    trans_from_map: dict[str, str] = {}
    trans_to_map: dict[str, str] = {}
    for rec in items_list:
        if rec["type"] == "hkState":
            sname = rec["name"]
            for typ, tname, _ in resolve_targets(rec["fields"].get("TransitionsOut")):
                if typ == "hkTransition":
                    trans_from_map[tname] = sname
            for typ, tname, _ in resolve_targets(rec["fields"].get("TransitionsIn")):
                if typ == "hkTransition":
                    trans_to_map[tname] = sname

    # Collect groupings (sub-state machines / groups)
    sm_membership: dict[str, str] = {}
    for rec in items_list:
        if rec["type"] == "hkStateMachine":
            sm_name = rec["name"]
            state_machines.append({
                "name": sm_name,
                "start_state": [x[1] for x in resolve_targets(rec["fields"].get("StartState"))],
                "use_random_start": rec["fields"].get("UseRandomStartState") == "true",
                "sync_var": [x[1] for x in resolve_targets(rec["fields"].get("SyncVariable"))],
                "self_mode": rec["fields"].get("SelfTransitionMode", ""),
                "states": [x[1] for x in resolve_targets(rec["fields"].get("States"))],
            })
            if sm_name != hkb_path.stem:
                for _, sn, _ in resolve_targets(rec["fields"].get("States")):
                    sm_membership[sn] = sm_name
        elif rec["type"] == "hkGrouping":
            # Grouping uses ParentGrouping on child nodes
            pass

    for rec in items_list:
        t = rec["type"]
        nm = rec["name"]
        f = rec["fields"]
        if t == "hkState":
            child_refs = resolve_targets(f.get("ChildNode"))
            grp_refs = resolve_targets(f.get("ParentGrouping"))
            grp_name = grp_refs[0][1] if grp_refs else sm_membership.get(nm, "")
            states.append({
                "name": nm,
                "x": float(f.get("X", 0.0) or 0.0),
                "y": float(f.get("Y", 0.0) or 0.0),
                "state_id": int(float(f.get("StateID", 0) or 0)),
                "group": grp_name,
                "child": [f"{ct}:{cn}" for ct, cn, _ in child_refs],
                "enter_events": [x[1] for x in resolve_targets(f.get("EnterNotifyEvents")) + resolve_targets(f.get("EnterNotifyEvent"))],
                "exit_events": [x[1] for x in resolve_targets(f.get("ExitNotifyEvents")) + resolve_targets(f.get("ExitNotifyEvent"))],
            })
        elif t == "hkTransition":
            ev_refs = resolve_targets(f.get("Event"))
            cond_refs = resolve_targets(f.get("Condition"))
            eff_refs = resolve_targets(f.get("TransitionEffect"))
            transitions.append({
                "name": nm,
                "from": "*" if f.get("IsGlobalWildcard") == "true" or f.get("IsLocalWildcard") == "true" else trans_from_map.get(nm, "*"),
                "to": trans_to_map.get(nm, ""),
                "event": ev_refs[0][1] if ev_refs else "",
                "condition": f"{cond_refs[0][0]}:{cond_refs[0][1]}" if cond_refs else "",
                "effect": eff_refs[0][1] if eff_refs else "",
                "duration": float(f.get("Duration", 0.15) or 0.15),
                "priority": int(float(f.get("InterruptionPriority", 0) or 0)),
                "self_mode": str(f.get("SelfTransitionMode", "")),
                "allow_self": f.get("AllowSelfTransition") == "true",
                "abut_end": f.get("AbutAtEndOfFromState") == "true",
                "uninterruptible": f.get("DoNotInterruptWhilePlaying") == "true",
                "disabled": f.get("Disabled") == "true",
                "global_wildcard": f.get("IsGlobalWildcard") == "true",
                "local_wildcard": f.get("IsLocalWildcard") == "true",
                "triggers": [
                    float(f.get("TriggerWindowBeginTime", -1) or -1),
                    float(f.get("TriggerWindowEndTime", -1) or -1),
                ],
            })
        elif t == "hkClip":
            anim_refs = f.get("Animation", [])
            anim_file = ""
            if isinstance(anim_refs, list) and anim_refs:
                # "_wing_hkt_:HavokTools.hkAnimation:foo.hkt:ParentNodes"
                parts = anim_refs[0].split(":")
                for p in parts:
                    if ".hkt" in p.lower() or ".hkx" in p.lower():
                        anim_file = p
                        break
            triggers = []
            for _, trig_name, _ in resolve_targets(f.get("ClipEventTriggers")):
                tr_rec = items_by_key.get(("hkEventTrigger", trig_name))
                if tr_rec:
                    tf = tr_rec["fields"]
                    tev = resolve_targets(tf.get("Event"))
                    triggers.append({
                        "event": tev[0][1] if tev else trig_name,
                        "time": float(tf.get("Time", 0.0) or 0.0),
                        "relative_to_end": tf.get("UseRelativeToEnd") == "true",
                        "acyclic": tf.get("UseAcyclic") == "true",
                    })
            clips.append({
                "name": nm,
                "animation": anim_file,
                "bundle": str(f.get("AnimationBundleName", "")),
                "mode": str(f.get("PlaybackMode", "MODE_LOOPING")),
                "speed": float(f.get("PlaybackSpeedMultiplier", 1.0) or 1.0),
                "mirror": f.get("FlagMirror") == "true",
                "triggers": triggers,
            })
        elif t == "hkFloatVariable":
            variables.append({
                "name": nm,
                "type": str(f.get("VariableType", "FLOAT")),
                "default": float(f.get("InitialValue", 0.0) or 0.0),
                "min": float(f.get("MinValue", 0.0) or 0.0),
                "max": float(f.get("MaxValue", 1.0) or 1.0),
            })
        elif t == "hkEvent":
            events.append(nm)
        elif t == "hkLayerGenerator":
            layers.append({"name": nm, "fields": f})
        elif t == "hkBlend":
            blends.append({"name": nm, "fields": f})
        elif t == "hkSequence":
            sequences.append({"name": nm, "fields": f})
        elif t == "hkBehaviorFileReference":
            behavior_refs.append({"name": nm, "file": str(f.get("BehaviorFile", f.get("Filename", "")))})
        elif t == "hkFloatCurve":
            curves.append({"name": nm, "fields": f})
        elif t.startswith("hkCustom"):
            nt = str(f.get("NodeType", t))
            plist = f.get("ParameterList", {})
            custom_nodes.append({"type": t, "node_type": nt, "name": nm, "params": plist})
            if t == "hkCustomEventPayload":
                event_payloads.append({"node_type": nt, "name": nm, "params": plist})

    return {
        "project": project_name,
        "behavior": hkb_path.stem,
        "rel_path": hkb_path.relative_to(TOOL_ASSETS_ROOT).as_posix(),
        "state_machines": state_machines,
        "states": states,
        "transitions": transitions,
        "clips": clips,
        "variables": variables,
        "events": events,
        "layers": layers,
        "blends": blends,
        "sequences": sequences,
        "behavior_refs": behavior_refs,
        "curves": curves,
        "event_payloads": event_payloads,
        "custom_nodes": custom_nodes,
    }


def parse_hkc(hkc_path: Path, project_name: str) -> dict:
    txt = hkc_path.read_text(encoding="utf-8", errors="ignore")
    root = ET.fromstring(txt)
    assets: list[str] = []
    scripts: list[str] = []
    behavior_file = ""
    for el in root.iter():
        t = local_tag(el.tag)
        if not el.text or not el.text.strip():
            continue
        val = el.text.strip()
        low = val.lower()
        if t == "BehaviorFilename" or low.endswith(".hkb"):
            behavior_file = val
        elif ".lua" in low:
            scripts.append(os.path.basename(val.replace("\\", "/")))
        elif ".hkt" in low or ".hkx" in low:
            assets.append(os.path.basename(val.replace("\\", "/")))
    return {
        "project": project_name,
        "character": hkc_path.stem,
        "rel_path": hkc_path.relative_to(TOOL_ASSETS_ROOT).as_posix(),
        "behavior_file": behavior_file,
        "assets": sorted(set(assets)),
        "scripts": sorted(set(scripts)),
    }


def main() -> int:
    projects: dict[str, dict] = {}
    total_hkb = 0
    total_hkc = 0
    for pdir in sorted(TOOL_ASSETS_ROOT.iterdir()):
        if not pdir.is_dir():
            continue
        pname = pdir.name
        hkbs = []
        hkcs = []
        for path in sorted(pdir.rglob("*.hkb")):
            hkbs.append(parse_hkb(path, pname))
            total_hkb += 1
        for path in sorted(pdir.rglob("*.hkc")):
            hkcs.append(parse_hkc(path, pname))
            total_hkc += 1
        projects[pname] = {
            "hkb_count": len(hkbs),
            "hkc_count": len(hkcs),
            "behaviors": hkbs,
            "characters": hkcs,
        }

    manifest = {
        "schema": "havok-toolassets-2015.1-manifest-v1",
        "source_root": str(TOOL_ASSETS_ROOT),
        "project_count": len(projects),
        "total_hkb": total_hkb,
        "total_hkc": total_hkc,
        "projects": projects,
    }
    OUT_PATH.write_text(json.dumps(manifest, indent=2), encoding="utf-8")
    print(f"PARSED projects={len(projects)} total_hkb={total_hkb} total_hkc={total_hkc} -> {OUT_PATH}")
    for pn, pd in projects.items():
        print(f"  {pn:22s}: {pd['hkb_count']:2d} HKBs, {pd['hkc_count']:2d} HKCs")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
