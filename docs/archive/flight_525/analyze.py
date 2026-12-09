"""Read-only flight 525 diagnosis. Uses only the Python standard library."""
import argparse
import base64
import csv
import hashlib
import json
import math
from pathlib import Path

parser = argparse.ArgumentParser()
parser.add_argument("log_dir", type=Path)
args = parser.parse_args()
out = Path(__file__).resolve().parent
rows = list(csv.DictReader((args.log_dir / "flight.csv").open()))
events = list(csv.DictReader((args.log_dir / "events.csv").open()))
def detail(event):
    return dict(item.split("=", 1) for item in event["detail"].split("|") if "=" in item)
target = detail(next(e for e in events if e["event"] == "entry_target"))
target_lat, target_lon = float(target["latitude"]), float(target["longitude"])
handoff = float(next(e for e in events if e["event"] == "team_handoff")["ut"])
bounds = [(260,290,600,1100),(210,260,450,800),(170,210,150,600),(140,170,50,300),(100,140,0,180)]
mode_events = [(float(e["ut"]), detail(e)["value"]) for e in events if e["event"] == "entry_display_mode"]

def energy(row):
    return (float(row["altitude"]) + float(row["airspeed"])**2 / 19.62) / 1000

def distance(row):
    a, b = math.radians(float(row["latitude"])), math.radians(target_lat)
    dl = math.radians(float(row["longitude"]) - target_lon)
    h = math.sin((b-a)/2)**2 + math.cos(a)*math.cos(b)*math.sin(dl/2)**2
    return 1200 * math.asin(min(1, math.sqrt(max(0,h))))

entry, coverage = [], []
for idx, (start, mode) in enumerate(mode_events[:-1]):
    if not mode.startswith("TRAJ") or start >= handoff:
        continue
    end = mode_events[idx+1][0]
    page = int(mode[5])
    lo, hi, bottom, top = bounds[page-1]
    samples = [r for r in rows if start <= float(r["ut"]) < end]
    off = high = low = 0
    for i, row in enumerate(samples):
        x, y = energy(row), distance(row)
        visible = lo <= x <= hi and bottom <= y <= top
        dt = min(end, float(samples[i+1]["ut"]) if i+1 < len(samples) else end) - float(row["ut"])
        off += dt * (not visible)
        high += dt * (x > hi)
        low += dt * (y < bottom)
        entry.append((x,y,visible,page))
    coverage.append(dict(page=page,seconds=end-start,off_seconds=off,high_energy_seconds=high,low_range_seconds=low))

summary = dict(session="flight_525", source=str(args.log_dir.resolve()),
    sha256={name:hashlib.sha256((args.log_dir/name).read_bytes()).hexdigest() for name in ["flight.csv","events.csv"]},
    rows=len(rows), handoff_ut=handoff, coverage=coverage,
    off_seconds=sum(c["off_seconds"] for c in coverage),
    display_seconds=sum(c["seconds"] for c in coverage),
    method="Duration weighted CSV samples matched to logged display-mode intervals; range reconstructed by haversine to rounded entry_target coordinates, Kerbin radius 600000 m. UI/sample timing differs by a control tick; coverage is approximate.")
(out / "summary.json").write_text(json.dumps(summary,indent=2)+"\n")

# Simple SVG plots: actual points, fixed page rectangles, and recovery spans.
def text(x,y,value,anchor="start",color="var(--muted-foreground)"):
    return f'<text x="{x}" y="{y}" text-anchor="{anchor}" fill="{color}">{value}</text>'
def path(points,color,width=2):
    return '<polyline fill="none" stroke="'+color+'" stroke-width="'+str(width)+'" points="'+' '.join(f'{x:.2f},{y:.2f}' for x,y in points)+'"/>'
def svg_start(label):
    return f'<svg viewBox="0 0 680 310" role="img" aria-label="{label}" style="width:100%;height:310px"><title>{label}</title>'

s=[svg_start("Entry trajectory and the five fixed display windows")]
X=lambda x:60+(x-100)/230*590
Y=lambda y:258-y/1100*220
for x in [100,140,170,210,260,290,330]:
    s.append(f'<line x1="{X(x)}" x2="{X(x)}" y1="38" y2="258" stroke="var(--border)"/>')
    s.append(text(X(x),279,str(x),"middle"))
for y in [0,200,400,600,800,1000]:
    s.append(f'<line x1="60" x2="650" y1="{Y(y)}" y2="{Y(y)}" stroke="var(--border)"/>')
    s.append(text(50,Y(y)+4,str(y),"end"))
for n,(lo,hi,b,t) in enumerate(bounds,1):
    s.append(f'<rect x="{X(lo)}" y="{Y(t)}" width="{X(hi)-X(lo)}" height="{Y(b)-Y(t)}" fill="var(--chart-3)" fill-opacity=".06" stroke="var(--muted-foreground)" stroke-dasharray="4 3"/>')
    s.append(text(X(lo)+5,Y(t)+15,f'P{n}',color="var(--foreground)"))
run = [entry[0]]
for a,b in zip(entry,entry[1:]):
    run.append(b)
    if a[2] != b[2]:
        s.append(path([(X(p[0]),Y(p[1])) for p in run],"var(--chart-1)" if a[2] else "var(--destructive)",2.5))
        run = [b]
if len(run) > 1:
    s.append(path([(X(p[0]),Y(p[1])) for p in run],"var(--chart-1)" if run[0][2] else "var(--destructive)",2.5))
s += [text(60,18,"Range to TAEM interface (km)"),text(350,302,"Energy height (km)","middle"),text(628,53,"Entry start", "end", "var(--foreground)"), '</svg>']
entry_svg=''.join(s)

selected=[r for r in rows if handoff-3 <= float(r["ut"]) <= handoff+85]
s=[svg_start("Pitch command jumps at TAEM handoff and after three recoveries")]
X=lambda t:60+(t+3)/88*590
Y=lambda p:250-(p+65)/110*210
for t in [0,20,40,60,80]:
    s.append(f'<line x1="{X(t)}" x2="{X(t)}" y1="40" y2="250" stroke="var(--border)"/>')
    s.append(text(X(t),274,str(t),"middle"))
for p in [-60,-30,0,30]:
    s.append(f'<line x1="60" x2="650" y1="{Y(p)}" y2="{Y(p)}" stroke="var(--border)"/>')
    s.append(text(50,Y(p)+4,str(p),"end"))
spans=[]; active=None
for row in selected:
    t=float(row["ut"])-handoff
    recovery=row["envelope_state"].startswith("upset")
    if recovery and active is None: active=t
    if not recovery and active is not None: spans.append((active,t));active=None
for n,(a,b) in enumerate(spans,1):
    s.append(f'<rect x="{X(a)}" y="40" width="{X(b)-X(a)}" height="210" fill="var(--warning)" fill-opacity=".12"/>')
    s.append(text((X(a)+X(b))/2,34,f'Recovery {n}',"middle"))
for field,color,width in [("aoa_pitch_command","var(--chart-1)",2),("pitch","var(--chart-2)",2)]:
    s.append(path([(X(float(r['ut'])-handoff),Y(float(r[field]))) for r in selected],color,width))
s.extend([text(60,18,"Pitch (degrees)"),text(350,302,"Seconds after TAEM handoff","middle"),'</svg>'])
pitch_svg=''.join(s)
style='''<style>:root{font-family:var(--font-sans);color:var(--foreground)}body{margin:0}svg text{font:12px var(--font-sans)}.legend{display:flex;gap:18px;flex-wrap:wrap;font-size:13px;margin:4px 0 14px}.legend span:before{content:"";display:inline-block;width:18px;height:3px;background:var(--c);vertical-align:middle;margin-right:6px}h3{font-size:15px;font-weight:500;margin:10px 0 2px}svg{display:block}</style>'''
html='<!doctype html><html><head><meta charset="utf-8">'+style+'</head><body><h3>Flight 525 · display coverage</h3><div class="legend"><span style="--c:var(--chart-1)">Visible on active page</span><span style="--c:var(--destructive)">Outside active page</span>Dashed boxes: fixed pages 1–5</div>'+entry_svg+'<h3>TAEM handoff and recovery</h3><div class="legend"><span style="--c:var(--chart-1)">Commanded pitch</span><span style="--c:var(--chart-2)">Aircraft pitch</span>Shading: upset recovery owns steering</div>'+pitch_svg+'</body></html>'
(out/'flight-525.html').write_text(html,encoding='utf-8')

# Each real GUI graph, with its original plot area placed in an expanded
# coordinate system so that the off-scale parts remain visible and truthful.
panels = []
for n, (lo,hi,bottom,top) in enumerate(bounds,1):
    points = [p for p in entry if p[3] == n]
    xmin = min(lo, min(p[0] for p in points))
    xmax = max(hi, max(p[0] for p in points))
    ymin = min(bottom, min(p[1] for p in points))
    ymax = max(top, max(p[1] for p in points))
    # Keep familiar original axes where possible; only extend clipped axes.
    xmax = math.ceil(xmax / 10) * 10
    ymin = math.floor(ymin / 50) * 50
    X = lambda x: 64 + (x-xmin)/(xmax-xmin)*566
    Y = lambda y: 260 - (y-ymin)/(ymax-ymin)*220
    image_file = Path(__file__).resolve().parents[2] / f'Script/Libraries/gui_images/return_entry_{n}.png'
    data = base64.b64encode(image_file.read_bytes()).decode('ascii')
    c = [svg_start(f'Entry graph {n}, actual flown path including off-scale portions')]
    c.append(f'<rect x="64" y="40" width="566" height="220" fill="var(--secondary)" fill-opacity=".35"/>')
    c.append(f'<svg x="{X(lo)}" y="{Y(top)}" width="{X(hi)-X(lo)}" height="{Y(bottom)-Y(top)}" viewBox="52 24 568 208" preserveAspectRatio="none"><image href="data:image/png;base64,{data}" x="0" y="0" width="640" height="280"/></svg>')
    for j in range(5):
        x = xmin+(xmax-xmin)*j/4
        y = ymin+(ymax-ymin)*j/4
        c.append(text(round(X(x),2),280,f'{x:.1f}', 'middle'))
        c.append(text(54,round(Y(y)+4,2),f'{y:.0f}', 'end'))
    c.append(f'<rect x="{X(lo)}" y="{Y(top)}" width="{X(hi)-X(lo)}" height="{Y(bottom)-Y(top)}" fill="none" stroke="var(--foreground)" stroke-dasharray="5 3"/>')
    run=[points[0]]
    for a,b in zip(points,points[1:]):
        run.append(b)
        if a[2] != b[2]:
            c.append(path([(X(p[0]),Y(p[1])) for p in run], 'var(--chart-1)' if a[2] else 'var(--destructive)',3))
            run=[b]
    if len(run)>1:
        c.append(path([(X(p[0]),Y(p[1])) for p in run], 'var(--chart-1)' if run[0][2] else 'var(--destructive)',3))
    # Start is a hollow circle; end is a filled square. Numbered endpoints
    # remain legible even on the very short page-five flight segment.
    start,end=points[0],points[-1]
    c.append(f'<circle cx="{X(start[0])}" cy="{Y(start[1])}" r="4" fill="none" stroke="var(--foreground)" stroke-width="2"/>')
    c.append(f'<rect x="{X(end[0])-3}" y="{Y(end[1])-3}" width="6" height="6" fill="var(--foreground)"/>')
    c += [text(64,19,'Range to TAEM interface (km)'),text(350,304,'Energy height (km)','middle'),'</svg>']
    cov=coverage[n-1]
    panels.append(f'<section><h3>Entry {n} <small>{cov["seconds"]:.0f} s displayed / {cov["off_seconds"]:.0f} s off-scale</small></h3>'+''.join(c)+'</section>')
five='<!doctype html><html><head><meta charset="utf-8">'+style+'''<style>section{margin-bottom:10px}h3 small{font-size:12px;font-weight:400;margin-left:12px;color:var(--muted-foreground)}.key{font-size:13px;margin:8px 0 4px}</style></head><body><div class="legend"><span style="--c:var(--chart-1)">Flown path inside original graph</span><span style="--c:var(--destructive)">Flown path off-scale</span></div><div class="key">Dashed outline: original graph limits. Axes extended where needed. Circle: start / square: end.</div>'''+''.join(panels)+'</body></html>'
(out/'five-entry-graphs.html').write_text(five,encoding='utf-8')
print(json.dumps(summary,indent=2))
