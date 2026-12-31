"""Decode video pixels after each history checkpoint in a 1512 x 982 capture.
Run inside the recording directory with 'python3 .../MeasureHistory.py Trail'.
A dark scene may be legitimate. Review the images before attributing black to
a missing layer. The optional rectangle is in screen coordinates, top-left.
"""
import argparse
import csv
from pathlib import Path
import re

import cv2
import numpy as np


def inspect(base, rect):
    epoch = float(re.search(r"Epoch ([\d.]+)", Path(base + ".rec").read_text())[1])
    times = np.loadtxt(base + ".csv", delimiter=",")[:, 1]
    events = [(float(t) - epoch, v) for t, v in re.findall(
        r"^([\d.]+) PASS visible layer (\w+)", Path(base + ".log").read_text(), re.M)]
    if not events:
        raise ValueError("No visible layer checkpoints")
    x, y, right, bottom = rect
    cap = cv2.VideoCapture(base + ".mov")
    matched = set()
    deviations = []
    thumbs = {}
    with open(base + "-picture.csv", "w", newline="") as file:
        writer = csv.writer(file)
        writer.writerow(["frame", "seconds", "checkpoint", "bvid", "luma_sd", "brighter_than_20"])
        for i, seconds in enumerate(times):
            if not cap.grab():
                raise ValueError(f"Video ended before frame {i}")
            group = next((n for n, (t, _) in enumerate(events) if t <= seconds <= t + .4), None)
            if group is None:
                continue
            ok, frame = cap.retrieve()
            if not ok or frame.shape[1] < right or frame.shape[0] < bottom:
                raise ValueError("Recording and rectangle are incompatible")
            area = frame[y:bottom, x:right]
            gray = cv2.cvtColor(area, cv2.COLOR_BGR2GRAY)
            deviations.append(gray.std())
            matched.add(group)
            writer.writerow([i, round(seconds, 4), group, events[group][1],
                             round(deviations[-1], 2), round(np.mean(gray > 20), 4)])
            if group not in thumbs or abs(seconds - events[group][0] - .2) < .009:
                small = cv2.resize(area, (300, round(300 * area.shape[0] / area.shape[1])), interpolation=cv2.INTER_AREA)
                small = cv2.copyMakeBorder(small, 0, 21, 0, 2, cv2.BORDER_CONSTANT)
                cv2.putText(small, f'{group + 1}  {events[group][1]}  {seconds:.3f}s', (5, len(small) - 5),
                            cv2.FONT_HERSHEY_SIMPLEX, .45, (255, 255, 255), 1, cv2.LINE_AA)
                thumbs[group] = small
    cap.release()
    if len(matched) != len(events):
        raise ValueError("Recording did not cover every checkpoint")
    tiles = [thumbs[i] for i in range(len(events))]
    while len(tiles) % 3:
        tiles.append(np.zeros_like(tiles[0]))
    cv2.imwrite(base + "-sheet.jpg", np.vstack([np.hstack(tiles[i:i + 3]) for i in range(0, len(tiles), 3)]))
    print(base, len(events), "checkpoints", len(deviations), "samples",
          "minimum luma deviation", round(min(deviations), 2), "near-flat frames", sum(d < 2 for d in deviations))


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("name")
    parser.add_argument("--rect", type=int, nargs=4, default=[218, 165, 930, 565])
    args = parser.parse_args()
    inspect(args.name, args.rect)
