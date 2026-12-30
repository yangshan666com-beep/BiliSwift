"""Check three 48 pt glass buttons in a 1:1 application-only 'home' recording.

Run python3 MeasureHover.py Hover beside Hover.{mov,csv,log,rec}.
Uses a radial contrast peak, not the SwiftUI scale value, for the edge.
"""
import csv
import re
from pathlib import Path
import sys

import cv2
import numpy as np


def verify(name):
    log = Path(name + '.log').read_text()
    epoch = float(re.search(r'Epoch ([\d.]+)', Path(name + '.rec').read_text())[1])
    times = [float(re.search(r'(?m)^([\d.]+) hover ' + re.escape(symbol) + r'$', log)[1]) - epoch
             for symbol in ['magnifyingglass', 'arrow.clockwise', 'arrow.up.to.line']]
    frames = np.loadtxt(name + '.csv', delimiter=',')[:, 1]
    movie = cv2.VideoCapture(name + '.mov')
    height = int(movie.get(cv2.CAP_PROP_FRAME_HEIGHT))
    x, y, width, _ = map(float, re.search(r'main \(([\d.]+), ([\d.]+), ([\d.]+), ([\d.]+)\)', log).groups())
    cx, cy = round(x + width - 46), round(height - y - 46)
    # Each ray gets one vote, so a high-contrast caption behind the glass
    # cannot dominate a whole annulus. Sample at quarter-pixel intervals.
    angle, radius = np.mgrid[0:2*np.pi:200j, 20:29:.25]
    xs = (28.5 + radius * np.cos(angle)).astype('float32')
    ys = (28.5 + radius * np.sin(angle)).astype('float32')
    samples = []
    for index, t in enumerate(frames):
        if t > times[-1] + .745:
            break
        if not movie.grab():
            raise ValueError('truncated recording')
        if t < times[0] - .18:
            continue
        ok, picture = movie.retrieve()
        if not ok:
            raise ValueError('undecodable frame')
        radii = []
        for center in [cy, cy - 58, cy - 116]:
            tile = picture[center - 29:center + 29, cx - 29:cx + 29]
            polar = cv2.remap(cv2.cvtColor(tile, cv2.COLOR_BGR2GRAY), xs, ys, cv2.INTER_LINEAR)
            contrast = cv2.absdiff(polar[:, 4:], polar[:, :-4])
            radii.append(float(np.median(contrast.argmax(axis=1) * .25 + 20.5)))
        samples.append([index, round(t, 6)] + radii)
    with open(name + '-hover.csv', 'w', newline='') as fp:
        csv.writer(fp).writerows([['frame', 'seconds', 'searchRadius', 'refreshRadius', 'topRadius']] + samples)
    data = np.array(samples)
    print(len(samples), 'samples, estimated radii in pixels')
    for i, time in enumerate(times):
        for label, start, end in [('before', -.14, -.015), ('over', .23, .4), ('after', .64, .73)]:
            region = data[(data[:, 1] >= time + start) & (data[:, 1] < time + end), 2:]
            if len(region) == 0:
                raise ValueError('missing frames for ' + label)
            sizes = np.median(region, axis=0)
            print(i, label, *sizes)
            if label == 'before':
                baseline = sizes
            expected = np.zeros(3)
            if label == 'over':
                expected[i] = 2.52  # 24 pt radius * 10.5%
            if np.any(np.abs(sizes - baseline - expected) > .6) or np.any(np.abs(baseline - 24) > 1.25):
                raise ValueError('check edges in the recording')


if __name__ == '__main__':
    verify(sys.argv[1])
