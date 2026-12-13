#!/usr/bin/env python3
"""One-off import of a Geofency CSV export into an Apple Calendar calendar ("Places" by default). No AI.

  import_geofency.py EXPORT.csv [--days N] [--replace]
      --days N    only visits that ended in the last N days (default: all)
      --replace   empty the places calendar first (it holds only these imports)

Each visit becomes "[07:44 - 20:43] <nickname>". The event's location is the full
street address with its coordinates, so Calendar shows it on a map. Nicknames: anywhere within
home_radius_m of the home set in places/config.json is "Home" (see config.example.json; with no
config there is no Home nickname). Places Geofency names only by coordinates get a real name from
Apple's reverse geocoder (bin/geocode, results cached in data/places/geocode-cache.json).
Not scheduled. Writes through bin/add_events (EventKit; needs Calendar access).
"""
import csv, datetime, json, math, os, re, subprocess, sys, tempfile
ARCHIVE = os.path.expanduser("~/Local/activity-archive")
WRITER, GEOCODER = f"{ARCHIVE}/bin/add_events", f"{ARCHIVE}/bin/geocode"
CACHE = f"{ARCHIVE}/data/places/geocode-cache.json"
CONFIG = os.path.join(os.path.dirname(os.path.realpath(__file__)), "config.json")   # not in git
_cfg = json.load(open(CONFIG)) if os.path.exists(CONFIG) else {}
CALENDAR = _cfg.get("calendar", "Places")
HOME = tuple(_cfg["home"]) if "home" in _cfg else None     # (latitude, longitude)
HOME_ADDRESS = _cfg.get("home_address", "")
HOME_RADIUS = _cfg.get("home_radius_m", 250)                # metres

def metres(a, b):
    la1, lo1, la2, lo2 = map(math.radians, (*a, *b))
    h = math.sin((la2 - la1) / 2) ** 2 + math.cos(la1) * math.cos(la2) * math.sin((lo2 - lo1) / 2) ** 2
    return 2 * 6371000 * math.asin(math.sqrt(h))

def near_home(p):
    return HOME is not None and metres(p, HOME) <= HOME_RADIUS

def stamp(d): return d.strftime("%d-%b-%y %I:%M %p").replace("AM", "am").replace("PM", "pm")
def length(s):
    s = int(s); d, h, m = s // 86400, s % 86400 // 3600, s % 3600 // 60
    return (f"{d} d " if d else "") + (f"{h} h " if h or d else "") + f"{m} m"
def key(lat, lon): return f"{lat:.5f},{lon:.5f}"

def geocode(points):
    cache = json.load(open(CACHE)) if os.path.exists(CACHE) else {}
    todo = [p for p in points if key(*p) not in cache or "error" in cache[key(*p)]]
    if todo:
        with tempfile.NamedTemporaryFile("w", suffix=".json", delete=False) as f:
            json.dump(todo, f)
        out = f.name + ".out"
        subprocess.run([GEOCODER, f.name, out], check=True)
        cache.update(json.load(open(out))); os.unlink(f.name); os.unlink(out)
        os.makedirs(os.path.dirname(CACHE), exist_ok=True)
        json.dump(cache, open(CACHE, "w"), indent=1, sort_keys=True)
    return cache

BAD_POI = {"Singapore Island"}     # areas the geocoder offers that aren't places
def norm(x): return re.sub(r"[^a-z0-9]", "", (x or "").lower())

def address(g):
    if not g or "error" in g: return None
    first = g.get("poi") if g.get("poi") not in BAD_POI else None
    if not first and g.get("name") and norm(g["name"]) != norm(g.get("street")): first = g["name"]
    parts = [first, g.get("street"), g.get("area"), " ".join(x for x in (g.get("city"), g.get("postal")) if x), g.get("country")]
    out = []
    for p in parts:
        if p and norm(p) not in {norm(o) for o in out}: out.append(p)
    return ", ".join(out) or None

def main():
    path = sys.argv[1]
    days = int(sys.argv[sys.argv.index("--days") + 1]) if "--days" in sys.argv else None
    cutoff = datetime.datetime.now() - datetime.timedelta(days=days) if days else datetime.datetime.min
    rows = []
    for r in csv.DictReader(open(path, encoding="utf-8-sig")):
        if not r["End Date/Time"]: continue
        start = datetime.datetime.strptime(r["Start Date/Time"], "%Y-%m-%d %H:%M:%S")
        end = datetime.datetime.strptime(r["End Date/Time"], "%Y-%m-%d %H:%M:%S")
        if end >= cutoff: rows.append((r, start, end, (float(r["Latitude"]), float(r["Longitude"]))))
    geo = geocode(sorted({p for _, _, _, p in rows if not near_home(p)}))
    now, events = datetime.datetime.now(), []
    for r, start, end, p in rows:
        place = r["Place"].strip()
        if near_home(p):
            name, full, (lat, lon) = "Home", HOME_ADDRESS, HOME
        else:
            g = geo.get(key(*p)); lat, lon = p
            own = ", ".join(x for x in (r["Street"].strip(), " ".join(y for y in (r["City"].strip(), r["Postal Code"].strip()) if y)) if x)
            full = own if r["Street"].strip() else (address(g) or place)   # Geofency's own street when it has one
            name = place
            if "°" in place:    # Geofency only had coordinates: use a real name
                poi = (g or {}).get("poi")
                name = (poi if poi not in BAD_POI else None) or (g or {}).get("name") or (g or {}).get("street") or place
        notes = "\n".join([f"Place: {name}" + (f" (Geofency: {place})" if name != place else ""),
                           f"Address: {full}", f"Coordinates: {lat}, {lon}",
                           f"Arrived: {stamp(start)}", f"Left: {stamp(end)}",
                           f"Duration: {length((end - start).total_seconds())}",
                           f"Misc: Geofency type {r['Type'] or '-'}; visit {r['Number'] or '-'}; event-id {r['EventID']}.",
                           f"Added from a Geofency export ({os.path.basename(path)}) by import_geofency.py (Activity Archive, places/) on {stamp(now)}"])
        events.append({"id": r["EventID"], "title": f"[{start:%H:%M} - {end:%H:%M}] {name}", "notes": notes,
                       "start": int(start.timestamp() * 1000), "end": int(end.timestamp() * 1000),
                       "location": full, "lat": lat, "lon": lon})
    if "--replace" in sys.argv:
        r = subprocess.run([WRITER, CALENDAR, "--clear"], capture_output=True, text=True, check=True)
        print(f"removed {r.stdout.strip()} events from {CALENDAR}")
    with tempfile.NamedTemporaryFile("w", suffix=".json", delete=False) as f:
        json.dump(events, f)
    r = subprocess.run([WRITER, CALENDAR, f.name], capture_output=True, text=True); os.unlink(f.name)
    done = sum(1 for l in r.stderr.splitlines() if l.startswith("done "))
    print(f"added {done} of {len(events)} visits to {CALENDAR}" + ("" if r.returncode == 0 else f"; writer error: {r.stderr.strip()[-200:]}"))

if __name__ == "__main__":
    main()
