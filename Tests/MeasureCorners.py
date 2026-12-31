"""Extract both the carrier and the actual native window corner at a handoff.
Run in the recording directory, e.g. python3 MeasureCorners.py GeometryScreen.
Includes every capture in the last 80 ms and first 400 ms in the CSV.
"""
import csv
from pathlib import Path
import re
import sys

import cv2
import numpy as np


def inspect(name):
    epoch = float(re.search(r"Epoch ([\d.]+)", Path(name + ".rec").read_text())[1])
    log = Path(name + ".log").read_text()
    stamps = np.loadtxt(name + ".csv", delimiter=",")[:, 1]
    targets = []
    for line in log.splitlines():
        if " measure interactive " in line:
            start = float(line.split()[0]) - epoch
        match = re.match(r"^[\d.]+ target \(([^)]+)\)", line)
        if match:
            targets.append((start, tuple(map(float, match[1].split(",")))))
    capture = cv2.VideoCapture(name + ".mov")
    height = int(capture.get(cv2.CAP_PROP_FRAME_HEIGHT))
    samples = [[] for _ in targets]
    for i, t in enumerate(stamps):
        if not capture.grab():
            raise RuntimeError(f"missing frame {i}")
        for j, (start, (x, y, _, h)) in enumerate(targets):
            if -.080 <= t - start <= .4:
                ok, image = capture.retrieve()
                if not ok:
                    raise RuntimeError(f"cannot decode {i}")
                x0, y0 = round(x), round(height - y - h)
                samples[j].append((i, t - start, image[y0 - 4:y0 + 21, x0 - 4:x0 + 21].copy()))
    capture.release()
    sheet = []
    with open(name + "-corners.csv", "w", newline="") as f:
        out = csv.writer(f)
        out.writerow(["index", "frame", "ms", "meanRGBChange", "meanRGBDifferenceToLast"])
        for j, row in enumerate(samples):
            if not row:
                continue
            ref = row[-1][2]
            previous = row[0][2]
            for i, t, img in row:
                out.writerow([j, i, round(t*1000), round(cv2.absdiff(img,previous).mean(),3),
                              round(cv2.absdiff(img,ref).mean(),3)])
                previous = img
            pictures = []
            for delta in [-.06,-.035,-.016,0,.02,.038,.060,.120,.22,.35]:
                i, t, img = min(row, key=lambda s: abs(s[1] - delta))
                block = cv2.resize(img,(104,104), interpolation=cv2.INTER_NEAREST)
                block = cv2.copyMakeBorder(block,0,18,0,2,cv2.BORDER_CONSTANT,value=(20,20,20))
                cv2.putText(block, f"{i} {t*1000:+.0f}ms",(4,117),cv2.FONT_HERSHEY_PLAIN,.79,(242,242,242))
                pictures.append(block)
            sheet.append(np.hstack(pictures))
    if sheet:
        cv2.imwrite(name + "-corners.png",np.vstack(sheet))
        print(name,len(sheet),"handoffs",sum(len(items) for items in samples),"corner crops")


if __name__ == "__main__":
    for take in sys.argv[1:]:
        inspect(take)

