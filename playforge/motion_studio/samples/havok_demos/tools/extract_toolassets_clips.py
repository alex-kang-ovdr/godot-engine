#!/usr/bin/env python3
"""Extracts ALL remaining Havok 2015.1 GameAssets .hkt animations (including
hkaPredictiveCompressedAnimation via --skel) into bone-named JSON packs under:
  playforge/motion_studio/.local-assets/_extracted_clips/<family>.json
for embedding into MotionStudio's 17 self-contained character GLBs.
"""

from __future__ import annotations

import json
import os
import subprocess
import sys
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

SDK_ROOT = Path(os.environ.get("HAVOK_SDK_ROOT", r"D:\SDK\hk2015_1_0\hk2015_1_0_r1"))
GAME_ASSETS = Path(os.environ.get("HAVOK_GAMEASSETS", r"d:\SDK\Havok Animation Tool 2015.1.0.0-r1\GameAssets"))
OUT_DIR = Path(__file__).resolve().parent.parent / ".local-assets" / "_extracted_clips"
ORACLE_DIR = Path(os.environ.get("TEMP", r"C:\Temp")) / "codex_havok_oracle"
ORACLE_CPP = ORACLE_DIR / "toolassets_oracle.cpp"
ORACLE_EXE = ORACLE_DIR / "toolassets_oracle.exe"

CPP_SOURCE = r"""#define HK_FEATURE_PRODUCT_ANIMATION

#include <Common/Base/hkBase.h>
#include <Common/Base/Memory/System/Util/hkMemoryInitUtil.h>
#include <Common/Base/Memory/Allocator/Malloc/hkMallocAllocator.h>
#include <Common/Base/System/Io/IStream/hkIStream.h>
#include <Common/Base/Serialize/hkSerialize.h>
#include <Common/Base/Serialize/Resource/hkResource.h>
#include <Common/Base/Serialize/Util/hkRootLevelContainer.h>
#include <Animation/Animation/hkaAnimationContainer.h>
#include <Animation/Animation/Animation/hkaAnimationBinding.h>
#include <Animation/Animation/Rig/hkaSkeleton.h>
#include <Common/Base/KeyCode.h>

#undef HK_FEATURE_PRODUCT_AI
#undef HK_FEATURE_PRODUCT_BEHAVIOR
#undef HK_FEATURE_PRODUCT_CHARACTER_PROXY
#undef HK_FEATURE_PRODUCT_CLOTH
#undef HK_FEATURE_PRODUCT_DESTRUCTION
#undef HK_FEATURE_PRODUCT_DESTRUCTION_2012
#undef HK_FEATURE_PRODUCT_FX
#undef HK_FEATURE_PRODUCT_MILSIM
#undef HK_FEATURE_PRODUCT_PHYSICS
#undef HK_FEATURE_PRODUCT_PHYSICS_2012

#include <Common/Base/Config/hkProductFeatures.cxx>
#include <Common/Base/KeyCode.cxx>
#include <Common/Base/System/Init/PlatformInit.cxx>

#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <io.h>
#include <vector>

static void jsonString(const char* value)
{
	std::putchar('"');
	for (const unsigned char* p = reinterpret_cast<const unsigned char*>(value ? value : ""); *p; ++p)
	{
		if (*p == '"' || *p == '\\') { std::putchar('\\'); std::putchar(*p); }
		else if (*p < 0x20) std::printf("\\u%04x", *p);
		else std::putchar(*p);
	}
	std::putchar('"');
}

static void printTransform(const hkQsTransform& t)
{
	const hkVector4& p = t.getTranslation();
	const hkQuaternion& q = t.getRotation();
	const hkVector4& s = t.getScale();
	std::printf("[%.9g,%.9g,%.9g,%.9g,%.9g,%.9g,%.9g,%.9g,%.9g,%.9g]",
		(double)p(0), (double)p(1), (double)p(2), (double)q.m_vec(0), (double)q.m_vec(1), (double)q.m_vec(2), (double)q.m_vec(3), (double)s(0), (double)s(1), (double)s(2));
}

static void printArray(const hkArray<hkInt16>& values)
{
	std::putchar('[');
	for (int i = 0; i < values.getSize(); ++i) std::printf("%s%d", i ? "," : "", int(values[i]));
	std::putchar(']');
}

static void HK_CALL reportError(const char* message, void*)
{
	std::fprintf(stderr, "%s\n", message);
}

static const hkaSkeleton* extractSkeleton(hkResource* res)
{
	if (!res) return HK_NULL;
	hkaAnimationContainer* cont = res->getContents<hkaAnimationContainer>();
	hkRootLevelContainer* root = res->getContents<hkRootLevelContainer>();
	if (!cont && root) cont = root->findObject<hkaAnimationContainer>();
	if (cont && cont->m_skeletons.getSize() > 0) return cont->m_skeletons[0].val();
	hkaSkeleton* sk = res->getContents<hkaSkeleton>();
	if (!sk && root) sk = root->findObject<hkaSkeleton>();
	return sk;
}

int main(int argc, const char** argv)
{
	if (argc < 2) return 2;
	PlatformInit();
	hkMemoryRouter* router = hkMemoryInitUtil::initDefault(hkMallocAllocator::m_defaultMallocAllocator, hkMemorySystem::FrameInfo(2 * 1024 * 1024));
	if (!router) return 3;
	std::fflush(stdout);
	const int stdoutFd = _dup(_fileno(stdout));
	FILE* nullOutput = std::fopen("NUL", "w");
	_dup2(_fileno(nullOutput), _fileno(stdout));
	const hkResult initResult = hkBaseSystem::init(router, reportError);
	std::fflush(stdout);
	_dup2(stdoutFd, _fileno(stdout)); _close(stdoutFd); std::fclose(nullOutput);
	std::clearerr(stdout);
	if (initResult != HK_SUCCESS) return 3;

	bool sampleGrid = false;
	const char* skelPath = HK_NULL;
	for (int i = 2; i < argc; ++i)
	{
		if (std::strcmp(argv[i], "--grid") == 0) sampleGrid = true;
		else if (std::strcmp(argv[i], "--skel") == 0 && i + 1 < argc) { skelPath = argv[++i]; }
	}

	{
		hkIstream input(argv[1]);
		if (!input.isOk()) return 4;
		hkRefNew<hkResource> resourceOwner = hkSerialize::Load(input.getStreamReader()).withVersioning(true).toOwnedResource();
		hkResource* resource = resourceOwner.val();
		if (!resource) return 4;
		hkaAnimationContainer* container = resource->getContents<hkaAnimationContainer>();
		hkRootLevelContainer* root = resource->getContents<hkRootLevelContainer>();
		if (!container && root) container = root->findObject<hkaAnimationContainer>();
		hkaSkeleton* standaloneSkeleton = resource->getContents<hkaSkeleton>();
		if (!standaloneSkeleton && root) standaloneSkeleton = root->findObject<hkaSkeleton>();
		if (!container && !standaloneSkeleton) return 5;

		hkIstream skelInput(skelPath ? skelPath : argv[1]);
		hkRefNew<hkResource> skelOwner = hkSerialize::Load(skelInput.getStreamReader()).withVersioning(true).toOwnedResource();
		const hkaSkeleton* overrideSkel = skelPath ? extractSkeleton(skelOwner.val()) : HK_NULL;
		const hkaSkeleton* inlineSkel = standaloneSkeleton ? standaloneSkeleton : (container && container->m_skeletons.getSize() > 0 ? container->m_skeletons[0].val() : HK_NULL);
		const hkaSkeleton* activeSkel = overrideSkel ? overrideSkel : inlineSkel;

		std::printf("{\"asset\":"); jsonString(argv[1]); std::printf(",\"containers\":[{\"skeleton\":");
		if (activeSkel)
		{
			std::printf("{\"name\":"); jsonString(activeSkel->m_name.cString()); std::printf(",\"bones\":[");
			for (int bi = 0; bi < activeSkel->m_bones.getSize(); ++bi)
			{
				if (bi) std::putchar(',');
				std::printf("{\"name\":"); jsonString(activeSkel->m_bones[bi].m_name.cString());
				std::printf(",\"parent\":%d,\"reference\":", int(activeSkel->m_parentIndices[bi]));
				printTransform(activeSkel->m_referencePose[bi]);
				std::putchar('}');
			}
			std::printf("]}");
		}
		else std::printf("null");

		std::printf(",\"clips\":[");
		for (int ai = 0; container && ai < container->m_animations.getSize(); ++ai)
		{
			hkaAnimation* anim = const_cast<hkaAnimation*>(container->m_animations[ai].val());
			if (anim->requiresSkeleton() && activeSkel) anim->setSkeleton(activeSkel);
			if (ai) std::putchar(',');
			std::printf("{\"name\":"); jsonString(argv[1]);
			std::printf(",\"type\":%d,\"duration\":%.9g,\"numOriginalFrames\":%d,\"numTransformTracks\":%d,\"numFloatTracks\":%d,\"binding\":",
				int(anim->getType()), (double)anim->m_duration, anim->getNumOriginalFrames(), anim->m_numberOfTransformTracks, anim->m_numberOfFloatTracks);
			const hkaAnimationBinding* binding = ai < container->m_bindings.getSize() ? container->m_bindings[ai].val() : HK_NULL;
			if (binding)
			{
				std::printf("{\"originalSkeletonName\":"); jsonString(binding->m_originalSkeletonName.cString());
				std::printf(",\"trackToBoneIndices\":"); printArray(binding->m_transformTrackToBoneIndices); std::printf("}");
			}
			else std::printf("null");

			if (sampleGrid)
			{
				std::vector<hkReal> gridTimes;
				const int frameCount = anim->getNumOriginalFrames();
				const int keySteps = frameCount > 1 ? frameCount - 1 : 0;
				for (int frame = 0; frame <= keySteps; ++frame)
					gridTimes.push_back(keySteps ? anim->m_duration * hkReal(frame) / hkReal(keySteps) : 0.0f);
				std::printf(",\"source_grid\":[");
				for (size_t ti = 0; ti < gridTimes.size(); ++ti)
				{
					hkArray<hkQsTransform> tracks;
					tracks.setSize(anim->m_numberOfTransformTracks);
					std::vector<hkReal> floats(anim->m_numberOfFloatTracks);
					anim->sampleTracks(gridTimes[ti], tracks.begin(), floats.empty() ? HK_NULL : floats.data());
					if (ti) std::putchar(',');
					std::printf("{\"time\":%.9g,\"tracks\":[", (double)gridTimes[ti]);
					for (int i = 0; i < tracks.getSize(); ++i) { if (i) std::putchar(','); printTransform(tracks[i]); }
					std::printf("]}");
				}
				std::printf("]");
			}
			std::printf("}");
		}
		std::printf("]}]}\n");
	}
	hkBaseSystem::quit();
	hkMemoryInitUtil::quit();
	return 0;
}
"""


def ensure_oracle() -> Path:
    ORACLE_DIR.mkdir(parents=True, exist_ok=True)
    if ORACLE_EXE.is_file():
        return ORACLE_EXE
    ORACLE_CPP.write_text(CPP_SOURCE, encoding="utf-8")
    vswhere = Path(r"C:\Program Files (x86)\Microsoft Visual Studio\Installer\vswhere.exe")
    vs = subprocess.check_output(
        [str(vswhere), "-latest", "-products", "*", "-property", "installationPath"],
        text=True,
    ).strip()
    vsdev = Path(vs) / "Common7" / "Tools" / "VsDevCmd.bat"
    bat = ORACLE_DIR / "build_toolassets_oracle.bat"
    bat.write_text(
        f'@echo off\r\ncall "{vsdev}" -arch=x64 -host_arch=x64 >nul\r\n'
        f'cl /nologo /MD /EHsc /std:c++14 /O2 /DWIN32 /D_WINDOWS /D_CONSOLE /DHK_TARGET_NAME=X64Vs2015 /D_HAS_EXCEPTIONS=0 '
        f'/I"{SDK_ROOT / "Source"}" /I"{SDK_ROOT / "Demo"}" '
        f'/Fo"{ORACLE_DIR / "toolassets_oracle.obj"}" /Fe"{ORACLE_EXE}" "{ORACLE_CPP}" '
        f'/link /LIBPATH:"{SDK_ROOT / "Lib" / "x64_vs2015" / "dev"}" '
        f'hkBase.lib hkCompat.lib hkSceneData.lib hkInternal.lib hkVisualize.lib hkGeometryUtilities.lib hkImageUtilities.lib hkcdInternal.lib hkcdCollide.lib hkaAnimation.lib hkaInternal.lib || exit /b 1\r\n',
        encoding="utf-8",
    )
    print(f"[build] Compiling {ORACLE_EXE.name} ...")
    subprocess.check_call(["cmd.exe", "/c", str(bat)])
    return ORACLE_EXE


def conv_xform(vals: list[float], z_up: bool) -> list[float]:
    tx, ty, tz = float(vals[0]), float(vals[1]), float(vals[2])
    qx, qy, qz, qw = float(vals[3]), float(vals[4]), float(vals[5]), float(vals[6])
    sx, sy, sz = float(vals[7]), float(vals[8]), float(vals[9])
    if z_up:
        return [
            round(tx, 5), round(tz, 5), round(-ty, 5),
            round(qx, 5), round(qz, 5), round(-qy, 5), round(qw, 5),
            round(sx, 4), round(sz, 4), round(sy, 4),
        ]
    return [
        round(tx, 5), round(ty, 5), round(tz, 5),
        round(qx, 5), round(qy, 5), round(qz, 5), round(qw, 5),
        round(sx, 4), round(sy, 4), round(sz, 4),
    ]


def decimate(samples: list[dict], target_hz: float = 24.0) -> list[dict]:
    if len(samples) <= 3:
        return samples
    dur = float(samples[-1]["time"])
    if dur <= 0.05:
        return samples
    src_hz = (len(samples) - 1) / max(1e-6, dur)
    stride = max(1, int(round(src_hz / target_hz)))
    if stride <= 1:
        return samples
    out = samples[::stride]
    if out[-1]["time"] != samples[-1]["time"]:
        out.append(samples[-1])
    return out


def extract_one(args: tuple[str, Path, Path | None, bool]) -> tuple[str, dict | None, str]:
    key, hkt_path, skel_hkt, z_up = args
    cmd = [str(ORACLE_EXE), str(hkt_path), "--grid"]
    if skel_hkt is not None and skel_hkt.is_file():
        cmd.extend(["--skel", str(skel_hkt)])
    proc = subprocess.run(cmd, capture_output=True, text=True, check=False, timeout=60)
    if proc.returncode != 0 or not proc.stdout.strip():
        return key, None, f"rc={proc.returncode}"
    try:
        raw = json.loads(proc.stdout)
    except Exception as e:
        return key, None, f"json:{e}"
    conts = raw.get("containers", [])
    if not conts or not conts[0].get("clips"):
        return key, None, "no_clip"
    skel = conts[0].get("skeleton")
    skel_bones = skel.get("bones", []) if skel else []
    clip = conts[0]["clips"][0]
    samples = decimate(clip.get("source_grid", []), 24.0)
    if not samples:
        return key, None, "no_samples"

    binding = clip.get("binding") or {}
    t2b = [int(i) for i in binding.get("trackToBoneIndices", [])]
    if not t2b:
        t2b = list(range(len(samples[0]["tracks"])))

    tracks_by_name: dict[str, list[dict]] = {}
    for s in samples:
        t = round(float(s["time"]), 4)
        for ti, xf_vals in enumerate(s["tracks"]):
            bi = t2b[ti] if ti < len(t2b) else ti
            if bi < 0:
                continue
            bname = str(skel_bones[bi]["name"]) if bi < len(skel_bones) else f"__idx_{bi}"
            tracks_by_name.setdefault(bname, []).append({"t": t, "v": conv_xform(xf_vals, z_up)})

    return key, {
        "duration": round(float(clip.get("duration", 1.0)), 4),
        "bone_names": [b["name"] for b in skel_bones],
        "tracks_by_name": tracks_by_name,
    }, "ok"


def resolve_skel_for_clip(fam_id: str, clip_key: str, default_skel: Path | None) -> Path | None:
    if fam_id == "layering":
        ca = GAME_ASSETS / "Layering" / "CharacterAssets"
        if "gingerbread" in clip_key:
            return ca / "chain_mapping_partitions.hkt"
        return ca / "singer_partitions.hkt"
    if fam_id == "retargeting":
        ca = GAME_ASSETS / "Retargeting" / "CharacterAssets"
        if clip_key.startswith("boy_"):
            return ca / "boy_default.hkt"
        if clip_key.startswith("girl_"):
            return ca / "girl_default.hkt"
        if clip_key.startswith("female_dress_"):
            return ca / "female_dress.hkt"
        if clip_key.startswith("female_ponytail_"):
            return ca / "female_ponytail.hkt"
        if clip_key.startswith("male_cape_"):
            return ca / "male_cape.hkt"
        if clip_key.startswith("male_nocape_"):
            return ca / "male_nocape.hkt"
        if clip_key.startswith("ninja_"):
            return ca / "ninja_default.hkt"
    return default_skel


def main() -> int:
    ensure_oracle()
    OUT_DIR.mkdir(parents=True, exist_ok=True)

    families = [
        ("flying_imp", GAME_ASSETS / "FlyingImp" / "Animations", GAME_ASSETS / "FlyingImp" / "CharacterAssets" / "FlyingImpSkel.hkt", True),
        ("hivequeen", GAME_ASSETS / "HivequeenDischarger" / "Animations", GAME_ASSETS / "HivequeenDischarger" / "CharacterAssets" / "hivequeen_discharger.hkt", True),
        ("layering", GAME_ASSETS / "Layering" / "Animations", GAME_ASSETS / "Layering" / "CharacterAssets" / "singer_partitions.hkt", True),
        ("ninja", GAME_ASSETS / "Ninja" / "Animations", GAME_ASSETS / "Ninja" / "CharacterAssets" / "Ninja_blue.hkt", True),
        ("orcs_captain", GAME_ASSETS / "Orcs" / "Captain" / "Animations", GAME_ASSETS / "Orcs" / "Captain" / "CharacterAssets" / "CaptainRig.hkt", True),
        ("orcs_grunt", GAME_ASSETS / "Orcs" / "Grunt" / "Animations", GAME_ASSETS / "Orcs" / "Grunt" / "CharacterAssets" / "Grunt_Rig_3.hkt", True),
        ("orcs_troll", GAME_ASSETS / "Orcs" / "Troll" / "Animations", GAME_ASSETS / "Orcs" / "Troll" / "CharacterAssets" / "Troll_Rig_2.hkt", True),
        ("retargeting", GAME_ASSETS / "Retargeting" / "Animations", GAME_ASSETS / "Retargeting" / "CharacterAssets" / "boy_default.hkt", True),
        ("siege_fiend", GAME_ASSETS / "SiegeFiend" / "Animations", GAME_ASSETS / "SiegeFiend" / "CharacterAssets" / "SiegeFiendRig.hkt", True),
    ]

    total_ok = 0
    total_fail = 0
    for fam_id, anim_dir, skel_hkt, z_up in families:
        files = sorted(list(anim_dir.glob("*.hkt")) + list(anim_dir.glob("*.HKT")))
        # deduplicate case-insensitively on Windows
        seen = {}
        for f in files:
            seen[f.stem.lower()] = f
        jobs = [(k, f, resolve_skel_for_clip(fam_id, k, skel_hkt), z_up) for k, f in sorted(seen.items())]
        clips_out: dict[str, dict] = {}
        failed: list[str] = []
        with ThreadPoolExecutor(max_workers=8) as pool:
            for key, cdict, status in pool.map(extract_one, jobs):
                if cdict is not None:
                    clips_out[key] = cdict
                else:
                    failed.append(f"{key}({status})")
        total_ok += len(clips_out)
        total_fail += len(failed)
        out_file = OUT_DIR / f"{fam_id}.json"
        out_file.write_text(json.dumps({"family": fam_id, "z_up": z_up, "clips": clips_out}, separators=(",", ":")), encoding="utf-8")
        print(f"  {fam_id:15s}: {len(clips_out):3d}/{len(jobs):3d} clips ok (failed={len(failed)}) -> {out_file.name}")
        if failed:
            print(f"    FAILS: {failed[:6]}")

    print(f"EXTRACT_CLIPS_DONE total_ok={total_ok} total_fail={total_fail}")
    return 0 if total_fail == 0 else 1


if __name__ == "__main__":
    raise SystemExit(main())
