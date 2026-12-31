#!/usr/bin/env python3
"""Draws every picture in the demo library. Needs rsvg-convert and magick."""
import math
import random
import subprocess
import sys
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

OUT = Path(__file__).parent / "images"


def svg(width, height, body, defs=""):
    return f'<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 {width} {height}" width="{width}" height="{height}"><defs>{defs}</defs>{body}</svg>'


def rect(x, y, w, h, fill, **extra):
    return f'<rect x="{x:.1f}" y="{y:.1f}" width="{w:.1f}" height="{h:.1f}" fill="{fill}"{attributes(extra)}/>'


def circle(x, y, r, fill, **extra):
    return f'<circle cx="{x:.1f}" cy="{y:.1f}" r="{r:.1f}" fill="{fill}"{attributes(extra)}/>'


def path(d, fill="none", **extra):
    return f'<path d="{d}" fill="{fill}"{attributes(extra)}/>'


def attributes(extra):
    return "".join(f' {key.replace("_", "-")}="{value}"' for key, value in extra.items())


def gradient(name, *stops, vertical=True):
    direction = 'x1="0" y1="0" x2="0" y2="1"' if vertical else 'x1="0" y1="0" x2="1" y2="1"'
    colors = "".join(f'<stop offset="{offset}" stop-color="{color}"/>' for offset, color in stops)
    return f'<linearGradient id="{name}" {direction}>{colors}</linearGradient>'


def ridge(rng, width, base, height, roughness, step=8):
    phases = [(rng.uniform(0, 6.3), rng.uniform(0.6, 1.4) * 2 ** octave) for octave in range(roughness)]
    points = []
    for x in range(0, width + step, step):
        t = x / width * 6.3
        y = sum(math.sin(t * frequency + phase) / (octave + 1) ** 1.4 for octave, (phase, frequency) in enumerate(phases))
        points.append((x, base - y * height))
    return points


def filled(points, floor):
    line = " L".join(f"{x:.1f} {y:.1f}" for x, y in points)
    return f"M{line} L{points[-1][0]:.1f} {floor} L{points[0][0]:.1f} {floor}Z"


def tide():
    w, h = 1200, 1600
    body = rect(0, 0, w, h, "#f3e9d8") + circle(600, 600, 330, "#e8623d")
    for row in range(15):
        y = 700 + row * 62
        amplitude, wavelength = 14 + row * 3.2, 150 + row * 16
        points = [(x, y + math.sin(x / wavelength * 6.3 + row * 1.9) * amplitude) for x in range(0, w + 10, 10)]
        body += path(filled(points, h), "#173a5e" if row % 2 == 0 else "#f3e9d8")
    body += rect(0, 0, w, h, "none", stroke="#f3e9d8", stroke_width=110)
    return svg(w, h, body)


def contours():
    w, h, cell = 1600, 1200, 10
    peaks = [(0.32, 0.42, 1.0, 0.20), (0.68, 0.60, 0.85, 0.17), (0.52, 0.18, 0.5, 0.13), (0.14, 0.82, 0.45, 0.16), (0.90, 0.22, 0.6, 0.15)]

    def height(x, y):
        u, v = x / w, y / h
        hills = sum(a * math.exp(-((u - px) ** 2 + ((v - py) * 0.75) ** 2) / (2 * s * s)) for px, py, a, s in peaks)
        return hills + 0.05 * math.sin(u * 17 + v * 5) + 0.04 * math.cos(v * 21 - u * 8)

    grid = [[height(x * cell, y * cell) for x in range(w // cell + 1)] for y in range(h // cell + 1)]
    body = rect(0, 0, w, h, "#14352f")
    for index in range(26):
        level = 0.06 + index * 0.045
        segments = []
        for y in range(h // cell):
            for x in range(w // cell):
                corners = [(x, y), (x + 1, y), (x + 1, y + 1), (x, y + 1)]
                values = [grid[b][a] for a, b in corners]
                hits = []
                for i in range(4):
                    a, b = values[i], values[(i + 1) % 4]
                    if (a < level) != (b < level):
                        t = (level - a) / (b - a)
                        (x1, y1), (x2, y2) = corners[i], corners[(i + 1) % 4]
                        hits.append(((x1 + (x2 - x1) * t) * cell, (y1 + (y2 - y1) * t) * cell))
                for a, b in zip(hits[::2], hits[1::2]):
                    segments.append(f"M{a[0]:.1f} {a[1]:.1f}L{b[0]:.1f} {b[1]:.1f}")
        tone = index / 25
        color = f"rgb({int(70 + 175 * tone)},{int(140 + 70 * tone)},{int(115 + 10 * tone)})"
        body += path("".join(segments), stroke=color, stroke_width=4 if index % 5 == 0 else 1.8, stroke_linecap="round")
    trail = "M150 1130 C340 980 300 830 470 760 S640 640 600 520 S820 380 960 560 S1090 740 1220 690 S1400 480 1450 300"
    body += path(trail, stroke="#ff7a4d", stroke_width=9, stroke_dasharray="4 20", stroke_linecap="round")
    body += circle(150, 1130, 17, "#ff7a4d") + circle(1450, 300, 17, "#14352f", stroke="#ff7a4d", stroke_width=9)
    return svg(w, h, body)


def synth():
    w, h = 1600, 1000
    rng = random.Random(4)
    body = rect(0, 0, w, h, "#d9563b") + rect(90, 90, 1420, 820, "#231f24", rx=34) + rect(110, 110, 1380, 780, "url(#panel)", rx=24)
    for column in range(6):
        x = 230 + column * 170
        body += circle(x, 260, 62, "#17151a") + circle(x, 254, 54, "#3b363f") + circle(x, 252, 40, "#48424d")
        angle = math.radians(rng.uniform(-220, 40))
        body += path(f"M{x + 14 * math.cos(angle):.1f} {252 + 14 * math.sin(angle):.1f}L{x + 46 * math.cos(angle):.1f} {252 + 46 * math.sin(angle):.1f}",
                     stroke="#f4ead6", stroke_width=8, stroke_linecap="round")
        for tick in range(11):
            a = math.radians(-220 + tick * 26)
            body += circle(x + 80 * math.cos(a), 254 + 80 * math.sin(a), 3.2, "#8a8090")
    body += rect(1230, 172, 200, 170, "#0f1a17", rx=12)
    wave = " L".join(f"{1246 + i * 2.4:.1f} {257 + math.sin(i / 7) * 42 * math.exp(-((i - 35) / 34) ** 2):.1f}" for i in range(70))
    body += path("M" + wave, stroke="#6df2b0", stroke_width=5, stroke_linejoin="round")
    for row in range(2):
        for step in range(8):
            x, y = 165 + step * 160, 440 + row * 170
            lit = (row, step) in {(0, 0), (0, 3), (0, 6), (1, 2), (1, 4), (1, 7)}
            current = (row, step) == (0, 3)
            color = "#ffd25e" if current else "#f07a50" if lit else "#4a4450"
            body += rect(x, y, 128, 128, "#17151a", rx=18) + rect(x + 7, y + 5, 114, 112, color, rx=14)
            if lit:
                body += rect(x + 22, y + 18, 84, 10, "#fff", rx=5, opacity=0.45)
    for index, color in enumerate(["#6df2b0", "#ffd25e", "#62b6ff"]):
        x = 260 + index * 130
        body += circle(x, 830, 24, "#0e0d10", stroke="#9c93a3", stroke_width=7)
        end = 980 + index * 150
        body += path(f"M{x} 830 C{x + 60} {1010 + index * 26} {end - 60} {1010 + index * 26} {end} 830", stroke=color, stroke_width=15, stroke_linecap="round")
        body += circle(end, 830, 24, "#0e0d10", stroke="#9c93a3", stroke_width=7) + circle(end, 830, 13, color) + circle(x, 830, 13, color)
    return svg(w, h, body, gradient("panel", (0, "#37313b"), (1, "#28232b")))


def cabin():
    w, h = 1600, 1200
    rng = random.Random(11)
    body = rect(0, 0, w, h, "url(#night)")
    for _ in range(150):
        body += circle(rng.uniform(0, w), rng.uniform(0, 620), rng.uniform(0.8, 2.8), "#fff", opacity=f"{rng.uniform(0.3, 0.95):.2f}")
    body += circle(1240, 250, 74, "#fdf0cf") + circle(1212, 232, 70, "#1b2a52", opacity=0.94)
    for depth, (color, base, size) in enumerate([("#24406a", 790, 150), ("#1a3157", 850, 220), ("#112343", 930, 310)]):
        for i in range(26 - depth * 5):
            x = i * w / (25 - depth * 5) + rng.uniform(-26, 26)
            if depth == 2 and 480 < x < 1130:
                continue
            height = size * rng.uniform(0.75, 1.25)
            for tier in range(4):
                top, spread = base - height + tier * height * 0.2, height * (0.12 + tier * 0.055)
                body += path(f"M{x:.0f} {top:.0f}L{x + spread:.0f} {top + height * 0.34:.0f}L{x - spread:.0f} {top + height * 0.34:.0f}Z", color)
    body += path(filled(ridge(rng, w, 930, 14, 3), h), "#dfe8f5") + path(filled(ridge(rng, w, 1040, 16, 3), h), "#c5d4ea")
    body += path("M800 410L1090 960L510 960Z", "#3a2430") + path("M800 470L1040 945L560 945Z", "#8c4a35")
    for plank in range(8):
        y = 560 + plank * 50
        half = (y - 470) * 240 / 475
        body += path(f"M{800 - half:.0f} {y}H{800 + half:.0f}", stroke="#733a2a", stroke_width=5)
    body += path("M800 545L905 750H695Z", "url(#glow)") + rect(688, 790, 94, 100, "url(#glow)", rx=5) + rect(832, 780, 88, 165, "#4a2a25", rx=5) + circle(902, 866, 6, "#ffd27a")
    body += path("M800 545V750M735 790V890M688 840H782M748 648H852", stroke="#5b2f25", stroke_width=8)
    body += path("M800 392L1112 972L1076 972L800 462L524 972L488 972Z", "#eef4fc")
    body += path("M735 890L660 1060H800Z", "#ffd27a", opacity=0.28)
    for i in range(7):
        body += circle(944 + i * 9 + math.sin(i) * 12, 420 - i * 46, 15 + i * 6, "#dfe8f5", opacity=f"{0.42 - i * 0.05:.2f}")
    return svg(w, h, body, gradient("night", (0, "#101a3a"), (0.6, "#2d4577"), (1, "#5c74a8")) + gradient("glow", (0, "#ffe9a8"), (1, "#ffb654")))


def field():
    w, h, tile = 1600, 900, 46
    rng = random.Random(8)
    body = rect(0, 0, w, h, "#bfe3e0")
    for row in range(17):
        for column in range(17):
            distance = math.hypot(row - 8, column - 8)
            if distance > 9.4:
                continue
            river = abs(column - 8 - 2.6 * math.sin(row / 2.6)) < 1
            level = 0 if river else 12 + 24 * math.exp(-((row - 4) ** 2 + (column - 12) ** 2) / 14) * 3 + rng.uniform(0, 9)
            x, y = 800 + (column - row) * tile, 95 + (column + row) * tile / 2 - level
            depth = 46 + level
            top = "#59b8d6" if river else ["#8fcf5f", "#82c456", "#9bd86c"][rng.randrange(3)]
            left, right = ("#3f93b3", "#347e9b") if river else ("#8a5a3c", "#6f452d")
            body += path(f"M{x - tile} {y + tile / 2}L{x} {y + tile}V{y + tile + depth}L{x - tile} {y + tile / 2 + depth}Z", left)
            body += path(f"M{x + tile} {y + tile / 2}L{x} {y + tile}V{y + tile + depth}L{x + tile} {y + tile / 2 + depth}Z", right)
            body += path(f"M{x} {y}L{x + tile} {y + tile / 2}L{x} {y + tile}L{x - tile} {y + tile / 2}Z", top)
            if river:
                continue
            lean = 13 * math.exp(-((row - 10) ** 2 + (column - 5) ** 2) / 9)
            for _ in range(5):
                gx, gy = x + rng.uniform(-22, 22), y + tile / 2 + rng.uniform(-8, 8)
                body += path(f"M{gx:.0f} {gy:.0f}q{lean / 2:.1f} {-10} {lean + 2:.1f} {-19 + lean:.1f}", stroke="#4f9a3a", stroke_width=4, stroke_linecap="round")
            if rng.random() < 0.12:
                body += rect(x - 5, y - 6, 10, 26, "#6f452d") + circle(x, y - 26, 27, "#3f8a45") + circle(x - 8, y - 34, 15, "#57a457")
    px, py = 800 + (5 - 10) * tile, 95 + 15 * tile / 2 - 14
    body += f'<ellipse cx="{px}" cy="{py + 25}" rx="23" ry="10" fill="#000" opacity="0.22"/>' + rect(px - 16, py - 32, 32, 54, "#f0523d", rx=15) + circle(px, py - 38, 18, "#ffdcb8")
    return svg(w, h, body)


def leaves():
    size, count = 1400, 5
    rng = random.Random(21)
    colors = ["#2f6b3c", "#5f8f3a", "#a9a83a", "#e0a93b", "#d9772f", "#b8442f", "#7e2f35"]
    body = rect(0, 0, size, size, "#f6f1e6")
    pitch = (size - 160) / count
    for row in range(count):
        for column in range(count):
            position = (row * count + column) / (count * count - 1)
            color = colors[min(int(position * len(colors)), len(colors) - 1)]
            length, width, teeth = pitch * rng.uniform(0.36, 0.43), pitch * rng.uniform(0.17, 0.33), rng.choice([0, 0, 5, 7, 9])
            outline = []
            for side in (1, -1):
                samples = range(41) if side == 1 else range(40, -1, -1)
                for i in samples:
                    t = i / 40
                    reach = width * math.sin(math.pi * t ** 0.8) * (1 + (0.24 * abs(math.sin(math.pi * teeth * t)) if teeth else 0))
                    outline.append((side * reach, -length + 2 * length * t))
            shape = "M" + "L".join(f"{x:.1f} {y:.1f}" for x, y in outline) + "Z"
            veins = f"M0 {-length:.1f}V{length * 1.22:.1f}" + "".join(
                f"M0 {-length + 2 * length * t:.1f}L{side * width * 0.78 * math.sin(math.pi * t ** 0.8):.1f} {-length + 2 * length * t - width * 0.42:.1f}"
                for t in (0.3, 0.44, 0.58, 0.72, 0.85) for side in (1, -1))
            x, y = 80 + pitch * (column + 0.5), 80 + pitch * (row + 0.46)
            body += f'<g transform="translate({x:.1f} {y:.1f}) rotate({rng.uniform(-16, 16):.1f})">{path(shape, color)}{path(veins, stroke="#f6f1e6", stroke_width=3.4, stroke_linecap="round", opacity=0.75)}</g>'
    return svg(size, size, body)


def tiles():
    w, h, cell = 1200, 1500, 150
    rng = random.Random(30)
    palette = ["#1d1d2b", "#f2b632", "#e5532d", "#2b6cb0", "#f4efe3"]
    body = rect(0, 0, w, h, palette[4])
    for row in range(h // cell):
        for column in range(w // cell):
            x, y = column * cell, row * cell
            back, front, accent = rng.sample(palette, 3)
            body += rect(x, y, cell + 0.5, cell + 0.5, back)
            kind, turn = rng.randrange(5), rng.randrange(4) * 90
            shapes = {
                0: path(f"M0 0H{cell}A{cell} {cell} 0 0 1 0 {cell}Z", front),
                1: path(f"M0 0H{cell / 2}A{cell / 2} {cell / 2} 0 0 1 {cell / 2} {cell}H0Z", front),
                2: circle(cell / 2, cell / 2, cell * 0.36, front) + circle(cell / 2, cell / 2, cell * 0.15, accent),
                3: path(f"M0 0L{cell} {cell}H0Z", front),
                4: path(f"M0 0H{cell}A{cell} {cell} 0 0 1 0 {cell}Z", front) + path(f"M0 0H{cell / 2}A{cell / 2} {cell / 2} 0 0 1 0 {cell / 2}Z", accent),
            }
            body += f'<g transform="translate({x} {y}) rotate({turn} {cell / 2} {cell / 2})">{shapes[kind]}</g>'
    return svg(w, h, body)


def deploys():
    w, h = 1600, 900
    rng = random.Random(12)
    font = 'font-family="Helvetica Neue, Helvetica, Arial"'
    body = rect(0, 0, w, h, "#fbfaf7") + f'<text x="100" y="142" {font} font-size="50" font-weight="700" fill="#22242c">Rollbacks per 100 deploys</text>'
    body += f'<text x="100" y="196" {font} font-size="29" fill="#7c808c">One year, by day of the week</text>'
    for index, (day, value) in enumerate([("Mon", 7.4), ("Tue", 3.1), ("Wed", 2.6), ("Thu", 2.9), ("Fri", 2.4)]):
        x, height = 120 + index * 285, value * 66
        body += rect(x, 780 - height, 200, height, "#e8553a" if index == 0 else "#c9d3e3", rx=10)
        body += f'<text x="{x + 100}" y="{756 - height:.0f}" {font} font-size="38" font-weight="600" text-anchor="middle" fill="#22242c">{value}</text>'
        body += f'<text x="{x + 100}" y="836" {font} font-size="32" text-anchor="middle" fill="#7c808c">{day}</text>'
    return svg(w, h, body + path("M100 781H1500", stroke="#d8d9dd", stroke_width=3))


def dunes():
    w, h = 1600, 1066
    rng = random.Random(3)
    body = rect(0, 0, w, h, "url(#dawn)") + circle(1080, 420, 92, "#fff3d6") + circle(1080, 420, 190, "#fff3d6", opacity=0.2)
    defs = gradient("dawn", (0, "#51609a"), (0.32, "#c98aa4"), (0.52, "#f7b78c"))
    for index, (light, dark, base) in enumerate([("#dd9a86", "#c37f7c", 540), ("#d2805f", "#a75d59", 640), ("#bd6240", "#84403f", 770), ("#94412d", "#54262e", 920)]):
        defs += gradient(f"sand{index}", (0, light), (1, dark))
        body += path(filled(ridge(rng, w, base, 46 + index * 12, 2), h), f"url(#sand{index})")
    return svg(w, h, body, defs)


def currents():
    size = 1400
    rng = random.Random(17)
    colors = ["#ffcf56", "#ff7f51", "#ff4f79", "#a06cd5", "#5bc0eb"]
    body = rect(0, 0, size, size, "#12101f")
    for _ in range(620):
        x, y = rng.uniform(-60, size + 60), rng.uniform(-60, size + 60)
        color = colors[min(4, max(0, int((x + y) / (2 * size) * 5 + rng.uniform(-0.8, 0.8))))]
        points = []
        for _ in range(70):
            points.append(f"{x:.1f} {y:.1f}")
            angle = 1.7 * math.sin(x / 310 + 0.4) + 1.5 * math.cos(y / 270) + 0.5 * math.sin((x + y) / 190)
            x, y = x + 6 * math.cos(angle), y + 6 * math.sin(angle)
        body += path("M" + "L".join(points), stroke=color, stroke_width=f"{rng.uniform(1.2, 4.6):.1f}", stroke_linecap="round", opacity=f"{rng.uniform(0.45, 0.95):.2f}")
    return svg(size, size, body)


def waiting():
    w, h = 1200, 628
    body = rect(0, 0, w, h, "#e9ddc9") + rect(0, 470, w, 158, "#c89f78")
    body += rect(130, 70, 330, 310, "#fff8e8", rx=6) + rect(146, 86, 298, 278, "#8fc1d4") + circle(350, 160, 36, "#fff3cf")
    body += path("M146 364V290Q220 230 300 290T444 270V364Z", "#5f9b72") + path("M295 86V364M146 225H444", stroke="#fff8e8", stroke_width=13)
    body += path("M130 628L330 470H650L640 628Z", "#fff3cf", opacity=0.4)
    body += rect(760, 250, 26, 300, "#7a3f2b", rx=8) + rect(752, 210, 42, 180, "#c4512f", rx=16) + rect(760, 392, 232, 38, "#c4512f", rx=16) + rect(958, 425, 24, 125, "#7a3f2b", rx=8)
    body += path("M850 392L842 338H926L918 392Z", "#33414f") + rect(832, 326, 104, 16, "#46596b", rx=6)
    return svg(w, h, body)


def globe():
    w, h, r = 1200, 628, 236
    body = rect(0, 0, w, h, "#1f2f5c") + circle(600, 314, r, "#2f4a8f")
    for degrees in range(-75, 90, 15):
        latitude = math.radians(degrees)
        y, half = 314 + r * math.sin(latitude), r * math.cos(latitude)
        body += f'<ellipse cx="600" cy="{y:.1f}" rx="{half:.1f}" ry="{half * 0.2:.1f}" fill="none" stroke="#9db8f5" stroke-width="2.4"/>'
    for degrees in range(0, 90, 15):
        body += f'<ellipse cx="600" cy="314" rx="{r * math.cos(math.radians(degrees)):.1f}" ry="{r}" fill="none" stroke="#ffce6b" stroke-width="2.4"/>'
    for side in (-1, 1):
        for i in range(6):
            x = 600 + side * (300 + i * 46)
            body += path(f"M{x} {314 - r + i * 14}V{314 + r - i * 14}", stroke="#ffce6b", stroke_width=2.4, opacity=f"{1 - i * 0.15:.2f}")
        for i in range(9):
            y = 314 + (i - 4) * 48
            body += path(f"M{600 + side * 300} {y}H{600 + side * 530}", stroke="#9db8f5", stroke_width=2.4, opacity=0.55)
    return svg(w, h, body)


def noodles():
    size = 1200
    rng = random.Random(5)
    body = rect(0, 0, size, size, "#2f5d62") + circle(612, 626, 500, "#234649") + circle(600, 600, 500, "#f5efe2") + circle(600, 600, 450, "#d8cbb2") + circle(600, 600, 432, "#b5652d")
    for _ in range(80):
        a, distance = rng.uniform(0, 6.3), rng.uniform(0, 270)
        x, y, radius = 600 + distance * math.cos(a), 620 + distance * math.sin(a), rng.uniform(60, 145)
        start, sweep = rng.uniform(0, 6.3), rng.uniform(1.3, 2.8)
        x1, y1, x2, y2 = (x + radius * math.cos(start), y + radius * math.sin(start), x + radius * math.cos(start + sweep), y + radius * math.sin(start + sweep))
        arc = f"M{x1:.0f} {y1:.0f}A{radius:.0f} {radius:.0f} 0 0 1 {x2:.0f} {y2:.0f}"
        body += path(arc, stroke="#c98f3c", stroke_width=25, stroke_linecap="round") + path(arc, stroke="#f3cf7d", stroke_width=17, stroke_linecap="round")
    for x, y, turn in ((420, 420, -20), (560, 350, 12)):
        body += f'<g transform="translate({x} {y}) rotate({turn})"><ellipse rx="104" ry="80" fill="#fffaf0"/><circle cx="6" cy="2" r="46" fill="#f59b23"/><circle cx="-6" cy="-10" r="15" fill="#ffc768"/></g>'
    for i in range(6):
        body += f'<g transform="translate({770 + i * 27} {400 + i * 42}) rotate({38 + i * 5})">{rect(-74, -19, 148, 38, "#7e3a2c", rx=17)}{rect(-64, -12, 128, 9, "#d98c6b", rx=4)}</g>'
    for _ in range(34):
        x, y = rng.gauss(590, 135), rng.gauss(700, 95)
        body += circle(x, y, 17, "none", stroke=rng.choice(["#4f9a3a", "#76b84a"]), stroke_width=9)
    return svg(size, size, body)


def shelf():
    w, h = 1600, 1066
    rng = random.Random(9)
    colors = ["#c8553d", "#f28f3b", "#588b8b", "#2d3047", "#93b7be", "#e0a458", "#7d4f50", "#3d5a6c", "#f1e3d3", "#8a9b68"]
    body = rect(0, 0, w, h, "#3b2a24")
    for row in range(3):
        floor = 330 + row * 345
        body += rect(40, floor - 290, w - 80, 290, "#2a1d19")
        x = 56.0
        while x < w - 110:
            width, height = rng.uniform(26, 66), rng.uniform(190, 268)
            if rng.random() < 0.07:
                x += rng.uniform(50, 110)
                continue
            color = rng.choice(colors)
            body += rect(x, floor - height, width, height, color, rx=3) + rect(x, floor - height + 26, width, 8, "#fff", opacity=0.35)
            body += rect(x + width * 0.34, floor - height * 0.62, width * 0.32, height * 0.3, "#000", opacity=0.18)
            x += width + 2
        body += rect(24, floor, w - 48, 26, "#7a5543")
    return svg(w, h, body)


AVATARS = {
    "mira": ("#f3e9d8", "#e8623d", "#173a5e"), "june": ("#2b6cb0", "#f2b632", "#f4efe3"), "sol": ("#14352f", "#ff7a4d", "#bfe3e0"),
    "tobias": ("#37313b", "#6df2b0", "#ffd25e"), "pia": ("#5c74a8", "#eef4fc", "#8c4a35"), "dex": ("#8fcf5f", "#f0523d", "#ffdcb8"),
    "ines": ("#2f5d62", "#f3cf7d", "#f59b23"), "fern": ("#f6f1e6", "#5f8f3a", "#d9772f"), "quiet": ("#e9ddc9", "#33414f", "#c4512f"),
    "kit": ("#a06cd5", "#ffcf56", "#12101f"), "otto": ("#51609a", "#f7b78c", "#94412d"),
}


def avatar(name):
    back, middle, front = AVATARS[name]
    shapes = [
        circle(100, 84, 40, middle) + path("M22 200a78 78 0 0 1 156 0Z", front),
        path("M100 28L178 172H22Z", middle) + circle(100, 122, 30, front),
        circle(82, 100, 58, middle) + circle(126, 100, 40, front),
        path("M0 100H200V200H0Z", middle) + circle(100, 100, 46, front),
    ]
    return svg(200, 200, rect(0, 0, 200, 200, back) + shapes[list(AVATARS).index(name) % len(shapes)])


def render(job):
    name, content, width, quality = job
    png = subprocess.run(["rsvg-convert", "-w", str(width)], input=content.encode(), stdout=subprocess.PIPE, check=True).stdout
    grain = ["-attenuate", "0.05", "+noise", "Gaussian"] if width > 200 else []
    subprocess.run(["magick", "png:-", *grain, "-strip", "-quality", str(quality), str(OUT / f"{name}.jpg")], input=png, check=True)


if __name__ == "__main__":
    pictures = [tide, contours, synth, cabin, field, leaves, tiles, deploys, dunes, currents, waiting, globe, noodles, shelf]
    wanted = sys.argv[1:]
    jobs = [(picture.__name__, picture(), 1200, 82) for picture in pictures] + [(f"avatar-{name}", avatar(name), 200, 90) for name in AVATARS]
    OUT.mkdir(exist_ok=True)
    with ThreadPoolExecutor(6) as pool:
        list(pool.map(render, [job for job in jobs if not wanted or job[0] in wanted]))
