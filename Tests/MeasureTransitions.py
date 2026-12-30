"""Analyse a silent, application-only ScreenCaptureKit recording.

Usage from the folder containing the .mov, .csv, .rec and .log files:
python3 MeasureTransitions.py Zoom
Requires OpenCV and NumPy. This does not modify any recording.
"""
import csv
import re
import sys
from pathlib import Path

import cv2
import numpy as np


def measurements(name):
    log = Path(name + '.log').read_text()
    epoch = float(re.search(r'Epoch ([\d.]+)', Path(name + '.rec').read_text())[1])
    stamps = np.loadtxt(name + '.csv', delimiter=',')[:, 1]
    clip = cv2.VideoCapture(name + '.mov')
    height = int(clip.get(cv2.CAP_PROP_FRAME_HEIGHT))
    trials, records = [], []
    before_style_demo = None
    for line in log.splitlines():
        values = line.split()
        if not re.match(r'^\d+\.\d+$', values[0] if values else ''):
            continue
        time = float(values[0]) - epoch
        if len(values) < 3:
            continue
        if values[1:3] == ['neutral', 'TV']:
            # The appearance scene leaves the same card zoomed for several
            # seconds. Use its idle interval before the first hover instead.
            before_style_demo = time - .70
        elif values[1] == 'open' and values[2].isdigit():
            trials.append(dict(start=time, id=values[3],
                               reference=before_style_demo if before_style_demo is not None else time-.65))
            before_style_demo = None
        elif trials:
            case = trials[-1]
            if values[1] == 'measure':
                if values[2] == 'click' and 'click' in case:
                    break
                case[values[2]] = float(values[3])
            elif values[1:3] in (['rect', 'out'], ['rect', 'back']):
                x, y, w, h = map(float, re.findall(r'[-\d.]+', line.split(values[2] + ' ')[1]))
                key = 'rect' if values[2] == 'out' else 'returnRect'
                case[key] = (round(x), round(height-y-h), round(w), round(h))
            elif values[1] == 'target':
                target = re.findall(r'[-\d.]+', line.split('target ')[1].split(' content')[0])
                case['standardStage'] = tuple(map(float, target)) == (173,132,1166,764)
            elif values[1] == 'close':
                case['close'] = time
            elif values[1:3] == ['PASS','close']:
                case['end'] = time

    i = 0
    last = None
    while True:
        ok, frame = clip.read()
        if not ok:
            break
        t = stamps[i]
        gray = cv2.cvtColor(frame, cv2.COLOR_BGR2GRAY)
        delta = cv2.absdiff(last, gray) if last is not None else gray*0
        last = gray
        mean_change = float(delta.mean())
        for case in trials:
            if 'rect' not in case or not case['reference'] - .20 <= t <= case.get('end', t) + .45:
                continue
            x,y,w,h = case['rect']
            # Match the interior of the same poster before hover and after
            # return, omitting the rank, duration, caption and clip corners.
            if t <= case['reference']:
                case['template'] = gray[y+22:y+h-38, x+15:x+w-15].copy()
            if t <= case['start']:
                case['before'] = gray[y:y+h, x:x+w].copy()
            elif 'before' in case and 'feedback' not in case:
                dist = cv2.absdiff(gray[y:y+h, x:x+w],case['before'])
                if np.mean(dist > 10) > .15 or np.mean(dist > 4) > .30:
                    case['feedback'] = round((t - case['start'])*1000,1)
                    case['feedbackFrame'] = i
            elapsed = (t-case['start'])*1000
            # First substantial whole-scene movement after submitting the
            # spring. Cross-check with the poster track or filmstrip, as this
            # threshold is not specific to an individual layer.
            if ('zoomStart' in case and 'motion' not in case and mean_change > 2
                    and case['zoomStart'] <= elapsed <= case.get('interactive', 1000)):
                case['motion'] = round(elapsed, 2)
                case['motionFrame'] = i
            if (height == 982 and gray.shape[1] == 1512 and case.get('standardStage', True)
                    and 'interactive' in case and 'firstVideoFrame' in case):
                stage = gray[157:549,210:933]
                if case['interactive']-20 <= elapsed < case['firstVideoFrame'] and 'shown' not in case:
                    case['poster'] = stage.copy()
                if 'poster' in case and elapsed >= case['firstVideoFrame'] and 'shown' not in case:
                    if np.mean(cv2.absdiff(stage,case['poster'])>12) > .15:
                        case['shown'] = round(elapsed,1)
            if t >= case.get('end', t) + .27 and 'template' in case and 'match' not in case:
                # The main window can scroll or move between open and close.
                # Locate the returning card at its newly measured destination.
                x,y,w,h = case.get('returnRect', case['rect'])
                search = gray[max(0,y+10):y+h-26,max(0,x+3):x+w-3]
                if any(a < b or b <= 0 for a,b in zip(search.shape, case['template'].shape)):
                    continue
                similarity = cv2.matchTemplate(search,case['template'],cv2.TM_CCOEFF_NORMED)
                _,peak,_,(mx,my) = cv2.minMaxLoc(similarity)
                case['match'] = (round(peak,5),mx-12,my-12)
        # Window and stage ROIs here match the QA scene on the 1512×982 display.
        roi = gray[157:549,210:933]
        side = frame[115:129,127:141]
        records.append([i,round(t,6),round(mean_change,3),round(gray.mean(),3),round(roi.mean(),3),
                        round(roi.std(),3),round(float(side[:,:,2].mean()-side[:,:,1].mean()),2),
                        round(gray[120:838,122:165].mean(),3)])
        i += 1
    if len(records) != len(stamps):
        raise ValueError("Frame count and capture timestamps disagree")
    with open(name+'-frames.csv','w',newline='') as output:
        writer = csv.writer(output)
        writer.writerow(['frame','seconds','meanAbsDiff','meanLuma','stageLuma','stageSD','sidebarRedMinusGreen','leftEdgeLuma'])
        writer.writerows(records)
    print(name, len(records), 'frames decoded')
    with open(name+'-events.csv','w',newline='') as output:
        writer = csv.writer(output)
        writer.writerow(['bvid','rect','clickSeconds','firstChangeFrame','firstChangeMs','submitMs','motionFrame','motionMs','interactiveMs','videoReadyMs','stageChangedMs','closeSeconds','idleSeconds','NCC','dx','dy','returnRect'])
        for case in trials:
            row = [case.get('id'),case.get('rect'),round(case['start'],5),case.get('feedbackFrame'),case.get('feedback'),
                   case.get('zoomStart'),case.get('motionFrame'),case.get('motion'),case.get('interactive'),case.get('firstVideoFrame'),case.get('shown'),round(case.get('close',0),5),
                   round(case.get('end',0),5),*case.get('match',(None,None,None)),case.get('returnRect')]
            writer.writerow(row)
            print(*row)


if __name__ == '__main__':
    for item in sys.argv[1:]:
        measurements(item)

