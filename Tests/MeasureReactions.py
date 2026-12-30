"""Read a 1:1 point application recording and check the three reaction discs.
Usage in the recording directory: python3 MeasureReactions.py PinkMotion
Requires NumPy and OpenCV. No video or account information is uploaded.
"""
import csv
from pathlib import Path
import re
import sys

import cv2
import numpy as np


def check(name):
    stamps = np.loadtxt(name + '.csv', delimiter=',')[:, 1]
    epoch = float(re.search(r'Epoch ([\d.]+)', Path(name + '.rec').read_text())[1])
    video = cv2.VideoCapture(name + '.mov')
    height = int(video.get(cv2.CAP_PROP_FRAME_HEIGHT))
    events = {}
    for line in Path(name + '.log').read_text().splitlines():
        match = re.match(r'^([\d.]+) reaction (.+)', line)
        if not match:
            continue
        event = match[2]
        if event.startswith('origin '):
            x, cartesian_y = map(float, re.findall(r'[\d.]+', event))
            y = height - cartesian_y
        else:
            events[event] = float(match[1]) - epoch
    # Approximate pink in the compressed video. Exclude the count labels.
    dy, dx = np.mgrid[-28:28, -28:28]
    radius = np.hypot(dx + .5, dy + .5)
    inner = radius < 19
    outside = (radius > 22) & (radius <= 28) & (dy < 22)
    rows = []
    for i, t in enumerate(stamps):
        if t > events['light all'] + .44:
            break
        if not video.grab():
            raise ValueError('short recording')
        if t < events['single'] - .14:
            continue
        ok, image = video.retrieve()
        if not ok:
            raise ValueError('frame unavailable')
        area, halo, tint, radii, center, rim = [], [], [], [], [], []
        for j in range(3):
            cx, cy = round(x + 60 * j), round(y)
            b, g, r = cv2.split(image[cy-28:cy+28, cx-28:cx+28].astype(np.int16))
            pink = (r > 172) & (r - g > 62) & (b - g > 12) & (r > b + 36)
            area.append(int((pink & inner).sum()))
            halo.append(int((pink & outside).sum()))
            center.append(round(float(pink[radius < 9].mean()), 4))
            rim.append(round(float(pink[(radius > 16) & (radius < 19)].mean()), 4))
            # Relative pink intensity and equivalent radius. Exclude the icon.
            chroma = r - g
            intensity = float(np.median(chroma[(radius > 12) & (radius < 16)]))
            tint.append(round(intensity, 1))
            # Half-height edge of the fill inside a 22 pt analysis disc.
            area_at_half = ((chroma >= intensity * .5) & (radius < 22)) | (radius < 11)
            radii.append(round(np.sqrt(area_at_half.sum() / np.pi), 2) if intensity > 32 else 0)
        rows.append([i, round(t, 6), *area, *halo, *tint, *radii, *center, *rim])
    with open(name + '-reactions.csv', 'w', newline='') as file:
        writer = csv.writer(file)
        writer.writerow(['frame', 'seconds', 'liked', 'coin', 'saved', 'likeOuter', 'coinOuter', 'savedOuter',
                         'likeTint', 'coinTint', 'savedTint', 'likeRadius', 'coinRadius', 'savedRadius',
                         'likeCore','coinCore','savedCore','likeRim','coinRim','savedRim'])
        writer.writerows(rows)
    data = np.array(rows)
    for event, delay, expected in [
            ('single', -.1, '000'), ('single', .22, '100'), ('coin', .22, '110'),
            ('favorite', .22, '111'), ('remove favorite', .22, '110'), ('reset', .22, '000'),
            ('hold', .95, '000'), ('hold', 1.51, '111'), ('unlike', .2, '011'),
            ('rejected', .25, '011'), ('light', .35, '000'), ('light all', .31, '111')]:
        p = data[np.argmin(np.abs(data[:, 1] - events[event] - delay))]
        state = ''.join(str(int(v > 600)) for v in p[2:5])
        print(int(p[0]), event, state, expected)
        if state != expected:
            raise ValueError('incorrect state')
    for j, event in enumerate(['single', 'coin', 'favorite']):
        hit = events[event]
        seq = data[(data[:, 1] >= hit) & (data[:, 1] < hit + .33)]
        shades = np.unique(seq[:, 8+j][(seq[:, 8+j] > 16) & (seq[:, 8+j] < 119)])
        sizes = seq[:, 11+j][seq[:, 8+j] > 55]
        print(event, 'intermediate chroma levels', len(shades),
              'estimated fill radius', sizes.min(), 'to', sizes.max())
        if len(shades) < 3 or ('--rim-first' not in sys.argv and sizes.max() - sizes.min() < 0.8):
            raise ValueError('review fade or scale')
        if '--rim-first' in sys.argv:
            rim = seq[seq[:,17+j] > .4]
            core = seq[seq[:,14+j] > .12]
            if not len(core) or not len(rim) or core[0,1] <= rim[0,1]:
                raise ValueError('rim was not pink before the center')
            print(event, 'rim before core (ms)', round((core[0,1]-rim[0,1])*1000,1),
                  'final rim fraction', seq[-1,17+j], 'final core fraction', seq[-1,14+j])
            if seq[-1,17+j] < .92 or seq[-1,14+j] < .12:
                raise ValueError('selection did not reach the center')
        if '--radial' in sys.argv:
            # The icon occludes a portion of the central 9 pt measurement disc.
            core = seq[seq[:,14+j] > .12]
            rim = seq[seq[:,17+j] > .4]
            if not len(core) or not len(rim) or rim[0,1] <= core[0,1]:
                raise ValueError('pink did not spread outward from center')
            print(event, 'core before rim (ms)', round((rim[0,1]-core[0,1])*1000,1),
                  'final rim fraction', seq[-1,17+j])
            if seq[-1,17+j] < .92:
                raise ValueError('selection did not reach the rim')
    peak = data[:, 5:8].max()
    print(len(rows), 'samples, maximum number of pink pixels outside a disc', int(peak))
    if peak > 5:
        raise ValueError('review outer edge')


if __name__ == '__main__':
    check(sys.argv[1])
