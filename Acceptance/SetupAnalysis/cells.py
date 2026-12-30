"""Reads the size and the pin centers of the cells of LEF files."""
import re

TURN = {"N": lambda x, y, w, h: (x, y), "S": lambda x, y, w, h: (w - x, h - y), "FN": lambda x, y, w, h: (w - x, y), "FS": lambda x, y, w, h: (x, h - y),
        "W": lambda x, y, w, h: (h - y, x), "E": lambda x, y, w, h: (y, w - x), "FW": lambda x, y, w, h: (y, x), "FE": lambda x, y, w, h: (h - y, w - x)}

def masters(files):
    result = {}
    for file in files:
        macro = pin = None; layered = False
        for line in file.read_text().splitlines():
            t = line.replace(";", " ").split()
            if not t: continue
            if t[0] == "MACRO": macro = t[1]; result[macro] = [0, 0, {}]
            elif not macro: continue
            elif t[0] == "END" and len(t) > 1 and t[1] == macro and pin is None: macro = None
            elif t[0] == "SIZE" and pin is None: result[macro][0], result[macro][1] = round(float(t[1]) * 1000), round(float(t[3]) * 1000)
            elif t[0] == "PIN": pin = t[1]; result[macro][2][pin] = []
            elif t[0] == "END" and len(t) > 1 and t[1] == pin: pin = None
            elif t[0] == "LAYER": layered = t[1].lower() not in ("nwell", "pwell")
            elif pin and layered and t[0] in ("RECT", "POLYGON"):
                v = [round(float(x) * 1000) for x in t[1:] if re.fullmatch(r"-?[\d.]+", x)]
                result[macro][2][pin] += list(zip(v[::2], v[1::2]))
    for width, height, pins in result.values():
        for name, points in pins.items():
            xs, ys = [p[0] for p in points], [p[1] for p in points]
            pins[name] = ((min(xs) + max(xs)) / 2, (min(ys) + max(ys)) / 2) if points else None
    return result
