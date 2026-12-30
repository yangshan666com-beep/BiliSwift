"""Measure toolbar handoff and sidebar visibility in the 1512 × 982 test scene.

Run with take names from a capture directory. The card grid, sidebar rows and
window positions are calibrated to the bundled recordings at 100% type scale.
Use MeasureTransitions.py for other window geometries.
"""
import csv
import re
import sys
from pathlib import Path

import cv2
import numpy as np


def measure(name, icons, handoffs):
    times = np.loadtxt(name + '.csv', delimiter=',')[:, 1]
    epoch = float(re.search(r'Epoch ([0-9.]+)', Path(name + '.rec').read_text())[1])
    log = Path(name + '.log').read_text().splitlines()
    # Disabled animations have no carrier to hand off. A new click also
    # supersedes any unfinished flight, even when cancelled before layout.
    indices = []
    animated = False
    for line in log:
        if ' measure click ' in line:
            animated = False
        elif ' measure zoomStart ' in line:
            animated = True
        elif ' measure interactive ' in line and animated:
            indices.append(int(np.searchsorted(times, float(line.split()[0]) - epoch)))
            animated = False
    needed = {i + offset for i in indices for offset in [-3, 7]}
    frames, contrasts = {}, []
    video = cv2.VideoCapture(name + '.mov')
    for i, _ in enumerate(times):
        ok, frame = video.read()
        if not ok or frame.shape[:2] != (982, 1512):
            raise ValueError(f'{name} frame {i} missing or outside calibrated geometry')
        gray = cv2.cvtColor(frame, cv2.COLOR_BGR2GRAY)
        if i in needed:
            frames[i] = gray
        # Nine unselected symbol cells. A flat background has no symbol contrast.
        cells = [gray[y-10:y+10,135:155] for y in range(158,424,32)]
        values = np.percentile(cells, [5,97], axis=(1,2)).astype(int)
        contrasts.append(round(float(np.mean(values[1] - values[0])), 1))
    video.release()
    contrasts = np.asarray(contrasts)
    for line in log:
        if re.match(r'^[0-9.]+ (close [0-9]|open [0-9])', line):
            t = float(line.split()[0]) - epoch
            idx = np.flatnonzero((times >= t - .05) & (times < t + .58))
            if not len(idx):
                raise ValueError('No samples for ' + line)
            icons.writerow([name, *line.split()[1:3], idx[0], idx[-1], contrasts[idx].min(),
                            np.count_nonzero(contrasts[idx] < 8)])
    for k, i in enumerate(indices):
        # Poster interior before the carrier is removed versus the native window.
        template = frames[i-3][210:475,275:760]
        search = frames[i+7][170:515,235:800]
        result = cv2.matchTemplate(search, template, cv2.TM_CCOEFF_NORMED)
        _, score, _, (x,y) = cv2.minMaxLoc(result)
        handoffs.writerow([name, k, i-3, i+7, x-40, y-40, round(score,5)])


if __name__ == '__main__':
    if not sys.argv[1:]:
        sys.exit("Supply one or more recording stems")
    with open('IconContrast.csv','w',newline='') as icons, open('Handoff.csv','w',newline='') as handoffs:
        iw, hw = csv.writer(icons), csv.writer(handoffs)
        iw.writerow(['take','phase','index','startFrame','endFrame','minimumContrast','below8'])
        hw.writerow(['take','index','beforeFrame','afterFrame','dxPx','dyPx','NCC'])
        for name in sys.argv[1:]:
            measure(name, iw, hw)
