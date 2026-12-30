#!/usr/bin/env python3
"""Measure the foreground release app's actual presentation times on an AVD.

Start on a populated XLMusic page in portrait. The optional transitions use
the documented five-tab, 1080 x 2340 test setup. We only send input to an
explicitly named emulator, checking its focused window before every action.
The output contains timing values only. No logcat, account state or screenshots.
"""
import argparse
import json
import math
import re
import shlex
import statistics
import subprocess
import time


PACKAGE = "com.xinglanzhenke.xl_music"


def check(ok, message):
    if not ok:
        raise SystemExit(message)


def samples(reply):
    lines = reply.strip().splitlines()
    check(lines and lines[0].isdigit(), "SurfaceFlinger did not supply a display period")
    refresh_ns = int(lines[0])
    check(refresh_ns > 0, "Invalid display period")
    presented = []
    for row in lines[1:]:
        fields = row.split()
        if len(fields) == 3 and fields[1].isdigit():
            actual = int(fields[1])
            if 0 < actual < 2**63 - 1 and (not presented or actual > presented[-1]):
                presented.append(actual)
    return refresh_ns, [b - a for a, b in zip(presented, presented[1:])]


def summary(times, interval_ns):
    ordered = sorted(times)
    check(ordered, "No presentation intervals recorded")
    return {
        "intervals": len(times),
        "fps": round(1e9 / statistics.mean(times), 2),
        **{
            f"p{p}_ms": round(ordered[math.ceil(len(times) * p / 100) - 1] / 1e6, 3)
            for p in (50, 95, 99, 100)
        },
        "over_1_5_periods": sum(t * 2 > interval_ns * 3 for t in times),
    }


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("serial", help="AVD serial, such as emulator-5554")
    parser.add_argument("--pairs", "--rounds", type=int, default=3,
                        choices=range(1, 31), metavar="1-30")
    parser.add_argument("--scenario", choices=("scroll", "views", "tabs"), default="scroll")
    args = parser.parse_args()
    check(re.fullmatch("emulator-[0-9]+", args.serial), "Specify a dedicated Android emulator")

    def shell(command):
        return subprocess.check_output(
            ["adb", "-s", args.serial, "shell", command], text=True, timeout=15
        ).strip()

    check(shell("getprop ro.kernel.qemu") == "1", "Not an emulator")
    dims = re.search(r"\bcur=(\d+)x(\d+)", shell("dumpsys window displays"))
    check(dims, "Could not determine current display size")
    width, height = map(int, dims.groups())
    check(height > width, "Choose portrait orientation first")
    surfaces = [
        re.sub(r"^RequestedLayerState\{(.+?#\d+).*", r"\1", line)
        for line in shell("dumpsys SurfaceFlinger --list").splitlines()
        if f"SurfaceView[{PACKAGE}/" in line and "BLAST" in line
    ]
    check(len(surfaces) == 1, "Expected one foreground Flutter SurfaceView")
    layer = shlex.quote(surfaces[0])
    latency = f"dumpsys SurfaceFlinger --latency {layer}"
    period, _ = samples(shell(latency))
    # Leave room for the gesture's final frames in the 128-entry display ring.
    duration = min(2060, round(period * 123 / 1e6))
    x = round(width * 0.435)
    bottom, top = round(height * 0.739), round(height * 0.379)
    def measure(command, settle):
        focus = shell("dumpsys window | grep mCurrentFocus || true")
        check(f" {PACKAGE}/" in focus, "XLMusic is no longer in the foreground")
        shell(f"dumpsys SurfaceFlinger --latency-clear {layer}")
        shell("input " + command)
        time.sleep(settle)
        current, gaps = samples(shell(latency))
        check(current == period, "Refresh rate changed during the run")
        return gaps

    runs = []
    if args.scenario == "scroll":
        extra = {"swipe_ms": duration}
        for i in range(args.pairs * 2):
            up = i % 2 == 0
            start, end = (bottom, top) if up else (top, bottom)
            gaps = measure(f"swipe {x} {start} {x} {end} {duration}", 0.25)
            check(len(gaps) >= 10, "Use a populated page with vertical scrolling")
            runs.append({
                "direction": "up" if up else "down",
                **summary(gaps, period),
                "intervals_ns": gaps,
            })
    else:
        check((width, height) == (1080, 2340) and shell("wm density").endswith(": 440"),
              "Transitions require the 1080 x 2340, 440 dpi acceptance AVD")
        actions = {
            "views": [("player", "tap 331 1974"), ("player-back", "keyevent BACK"),
                      ("queue", "tap 951 1974"), ("queue-back", "keyevent BACK")],
            "tabs": [("library", "tap 348 2166"), ("sense", "tap 540 2166"),
                     ("search", "tap 729 2166"), ("more", "tap 924 2166"),
                     ("home", "tap 156 2166")],
        }[args.scenario]
        for i in range(args.pairs):
            for name, command in actions:
                gaps = measure(command, 0.54)
                check(len(gaps) >= 3, f"Too few frames for {name}. Check the test layout")
                runs.append({"run": i + 1, "action": name, "intervals_ns": gaps,
                             **summary(gaps, period)})
                time.sleep(0.24)
        extra = {
            "sample_seconds_after_input": 0.54,
            "by_action": {
                name: summary([t for r in runs if r["action"] == name
                               for t in r["intervals_ns"]], period) for name, _ in actions
            },
        }
    # Gaps between separate gestures do not represent dropped animation frames.
    all_gaps = [gap for run in runs for gap in run["intervals_ns"]]
    print(json.dumps({
        "resolution": [width, height],
        "period_ns": period,
        **extra,
        "overall": summary(all_gaps, period),
        "runs": runs,
    }, indent=2))


if __name__ == "__main__":
    main()
