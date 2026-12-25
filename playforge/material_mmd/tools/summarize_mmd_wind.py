"""Compare matching direction and recovery runs against body-collision controls."""
import csv
import sys
from pathlib import Path


def rows(path):
    with path.open(encoding="utf-8") as file:
        return list(csv.DictReader(file))


def aligned(row):
    return 0 <= float(row["axis_angle_deg"]) <= 45


def samples(path):
    records = rows(path / "alignment.csv")
    result = {(r["yaw"], r["part"], r["chain"]): r for r in records if float(r["seconds"]) == 3}
    if not result or len(records) != len(result) * 2:
        raise ValueError(f"Incomplete direction samples in {path}")
    return result


def summarize(root, slugs):
    with (root / "comparison.csv").open("w", newline="", encoding="utf-8") as report, (root / "exceptions.csv").open("w", newline="", encoding="utf-8") as details:
        out, exceptions = csv.writer(report), csv.writer(details)
        out.writerow("slug,before,after,expected,front,back,left,right,body_off,downwind,peak_2mm,peak_10mm,hair_jump_mm".split(","))
        exceptions.writerow("slug,yaw,part,chain,angle,body_off_angle,downwind_mm".split(","))
        for slug in slugs:
            baseline, live, control = (samples(root / tag / slug) for tag in ("before", "verified", "control"))
            if baseline.keys() != live.keys() or control.keys() != live.keys():
                raise ValueError(f"Chain coverage differs for {slug}")
            for key, row in live.items():
                if not aligned(row):
                    exceptions.writerow([slug, *key, row["axis_angle_deg"], control[key]["axis_angle_deg"], row["downwind_mm"]])
            recovery = rows(root / "verified" / slug / f"{slug}_recovery.csv")
            if len(recovery) != 30 * len({key[1] for key in live}):
                raise ValueError(f"Incomplete recovery samples for {slug}")
            counts = [sum(aligned(r) for r in live.values() if r["yaw"] == yaw) for yaw in ("0", "180", "-90", "90")]
            peaks = [max(float(r["max_mm"]) for r in recovery if float(r["seconds_after_release"]) == t) for t in (2, 10)]
            jump = max(float(r["release_jump_max_mm"]) for r in recovery if r["part"] == "hair")
            out.writerow([slug, sum(map(aligned, baseline.values())), sum(counts), len(live), *counts,
                          sum(map(aligned, control.values())), sum(float(r["downwind_mm"]) > 1 for r in live.values()), *peaks, jump])


if __name__ == "__main__":
    if len(sys.argv) < 3:
        sys.exit("Usage: summarize_mmd_wind.py <results_root> <slug> ...")
    summarize(Path(sys.argv[1]), sys.argv[2:])