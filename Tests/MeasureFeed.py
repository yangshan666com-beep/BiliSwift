"""Measure app-only capture timing, not physical panel refresh rate.
Run python3 MeasureFeed.py Browse next to Browse.log, Browse.csv and Browse.rec.
"""
import csv
import math
from pathlib import Path
import re
from statistics import median
import sys


def measure(name):
    def read_events():
        for line in Path(name + ".log").read_text().splitlines():
            match = re.match(r"^([0-9]+\.[0-9]+) (.+)", line)
            if match:
                yield float(match[1]), match[2]

    events = list(read_events())
    epoch = float(re.search(r"Epoch ([\d.]+)", Path(name + ".rec").read_text())[1])
    with open(name + ".csv", newline="") as handle:
        times = [float(row[1]) for row in csv.reader(handle)]

    def after(key, minimum=0):
        return next(stamp for stamp, label in events if stamp >= minimum and label.startswith(key))

    def sample(begin, end, name):
        visible = [v for v in times if begin - epoch <= v <= end - epoch]
        intervals = sorted(1000 * (y - x) for x, y in zip(visible, visible[1:]))
        if not intervals:
            raise RuntimeError(f"No intervals for {name}")
        print(f"{name}: {len(intervals)} recorded intervals, {visible[-1] - visible[0]:.3f}s, "
              f"{len(intervals) / (visible[-1] - visible[0]):.1f} updates/s, "
              f"median {median(intervals):.2f}ms, p95 {intervals[math.ceil(.95*len(intervals))-1]:.2f}ms, "
              f"max {max(intervals):.2f}ms")

    widths = [line.split()[-1] for _, line in events if line.startswith("wheel start")]
    if widths:
        for width in widths:
            start = after("wheel start " + width)
            sample(start, after("wheel end " + width, start), f"{width}pt AppKit wheel")
        return

    for _, line in events:
        if line.startswith("grid width"):
            print(line)
    sample(after("scroll begin"), after("scroll end"), "900pt down and back")
    for key in ("expand light", "expand dark", "collapse light", "collapse dark"):
        start = after(key)
        sample(start, start + (0.46 if key.startswith("expand") else 0.38), key)
    refresh = after("refresh now")
    visible = after("placeholder visible", refresh)
    text = after("feed text", visible)
    picture = after("cover loaded", text)
    for label, time in zip(["skeleton requested", "skeleton onAppear", "text state", "first cover decoded"],
                           [after("feed placeholder requested", refresh), visible, text, picture]):
        print(f"refresh to {label}: {1000 * (time - refresh):.2f}ms")


if __name__ == "__main__":
    for name in sys.argv[1:]:
        measure(name)
