"""Turns react-native-body-highlighter's SVG paths (MIT, (c) 2022 ELABBASSI Hicham) into LiftLog/BodyMap.json:
absolute M/L/Q/C/Z only, so the app's parser stays tiny. Usage: python3 convert.py body.json out.json"""
import json, math, re, sys

def tokens(d):
    for m in re.finditer(r'[A-Za-z]|-?(?:\d+\.?\d*|\.\d+)(?:e-?\d+)?', d):
        yield m.group()

def arc(x1, y1, rx, ry, phi, fa, fs, x2, y2):
    """Endpoint arc -> list of cubic (c1, c2, end) tuples."""
    if rx == 0 or ry == 0: return [((x1, y1), (x2, y2), (x2, y2))]
    p = math.radians(phi); cp, sp = math.cos(p), math.sin(p)
    dx, dy = (x1 - x2) / 2, (y1 - y2) / 2
    x1p, y1p = cp*dx + sp*dy, -sp*dx + cp*dy
    rx, ry = abs(rx), abs(ry)
    lam = x1p**2/rx**2 + y1p**2/ry**2
    if lam > 1: rx *= math.sqrt(lam); ry *= math.sqrt(lam)
    num = rx*rx*ry*ry - rx*rx*y1p*y1p - ry*ry*x1p*x1p
    den = rx*rx*y1p*y1p + ry*ry*x1p*x1p
    co = math.sqrt(max(0, num/den)) * (-1 if fa == fs else 1)
    cxp, cyp = co*rx*y1p/ry, -co*ry*x1p/rx
    cx, cy = cp*cxp - sp*cyp + (x1+x2)/2, sp*cxp + cp*cyp + (y1+y2)/2
    def ang(ux, uy, vx, vy):
        a = math.atan2(ux*vy - uy*vx, ux*vx + uy*vy); return a
    t1 = ang(1, 0, (x1p-cxp)/rx, (y1p-cyp)/ry)
    dt = ang((x1p-cxp)/rx, (y1p-cyp)/ry, (-x1p-cxp)/rx, (-y1p-cyp)/ry)
    if not fs and dt > 0: dt -= 2*math.pi
    if fs and dt < 0: dt += 2*math.pi
    n = max(1, math.ceil(abs(dt) / (math.pi/2))); d = dt / n
    k = 4/3 * math.tan(d/4); out = []
    def pt(t): x, y = rx*math.cos(t), ry*math.sin(t); return (cp*x - sp*y + cx, sp*x + cp*y + cy)
    def dv(t): x, y = -rx*math.sin(t), ry*math.cos(t); return (cp*x - sp*y, sp*x + cp*y)
    for i in range(n):
        a, b = t1 + i*d, t1 + (i+1)*d
        p0, p3 = pt(a), pt(b); d0, d3 = dv(a), dv(b)
        out.append(((p0[0]+k*d0[0], p0[1]+k*d0[1]), (p3[0]-k*d3[0], p3[1]-k*d3[1]), p3))
    return out

def normalize(d):
    t = list(tokens(d)); i = 0; out = []; cmd = None
    x = y = sx = sy = 0.0; lc = lq = None
    def num():
        nonlocal i; v = float(t[i]); i += 1; return v
    def flag():  # arc flags may be glued: "a1 1 0 011 1"
        nonlocal i
        tok = t[i]
        if len(tok) > 1 and tok[0] in '01':  # a flag is always one digit
            t[i] = tok[1:]; return int(tok[0])
        i += 1; return int(float(tok))
    while i < len(t):
        if re.match('[A-Za-z]', t[i]): cmd = t[i]; i += 1
        elif cmd in 'Mm': cmd = 'L' if cmd == 'M' else 'l'
        c, rel = cmd.upper(), cmd.islower()
        ox, oy = (x, y) if rel else (0, 0)
        if c == 'Z': out.append('Z'); x, y = sx, sy; lc = lq = None; continue
        if c == 'M': x, y = num()+ox, num()+oy; sx, sy = x, y; out.append(('M', x, y)); lc = lq = None
        elif c == 'L': x, y = num()+ox, num()+oy; out.append(('L', x, y)); lc = lq = None
        elif c == 'H': x = num() + (x if rel else 0); out.append(('L', x, y)); lc = lq = None
        elif c == 'V': y = num() + (y if rel else 0); out.append(('L', x, y)); lc = lq = None
        elif c in 'CS':
            if c == 'C': c1 = (num()+ox, num()+oy)
            else: c1 = (2*x - lc[0], 2*y - lc[1]) if lc else (x, y)
            c2 = (num()+ox, num()+oy); x, y = num()+ox, num()+oy
            out.append(('C', *c1, *c2, x, y)); lc = c2; lq = None
        elif c in 'QT':
            if c == 'Q': q = (num()+ox, num()+oy)
            else: q = (2*x - lq[0], 2*y - lq[1]) if lq else (x, y)
            x, y = num()+ox, num()+oy; out.append(('Q', *q, x, y)); lq = q; lc = None
        elif c == 'A':
            rx, ry, phi = num(), num(), num(); fa, fs = flag(), flag()
            nx, ny = num()+ox, num()+oy
            for c1, c2, e in arc(x, y, rx, ry, phi, fa, fs, nx, ny): out.append(('C', *c1, *c2, *e))
            x, y = nx, ny; lc = lq = None
    return ' '.join(o if isinstance(o, str) else o[0] + ' ' + ' '.join(f'{v:.1f}'.rstrip('0').rstrip('.') for v in o[1:]) for o in out)

src = json.load(open(sys.argv[1]))
res = {side: {p['slug']: [normalize(d) for d in p['paths']] for p in parts} for side, parts in src.items()}
json.dump(res, open(sys.argv[2], 'w'), separators=(',', ':'))
if len(sys.argv) > 3:  # preview SVG for checking
    for side, vb in [('front', '0 0 724 1448'), ('back', '724 0 724 1448')]:
        s = f'<svg xmlns="http://www.w3.org/2000/svg" viewBox="{vb}" width="362" height="724"><rect x="-2000" y="-2000" width="5000" height="5000" fill="#fff"/>'
        for slug, ps in res[side].items():
            for d in ps: s += f'<path d="{d}" fill="{"#F2665B" if slug in ("chest","hamstring","biceps","gluteal") else "#999"}"/>'
        open(f'{sys.argv[3]}-{side}.svg', 'w').write(s + '</svg>')
