#!/usr/bin/env python3
"""Daily sync of Geofency's visits into an Apple Calendar calendar ("Places" by default). No AI.

Reads Geofency's own database on this Mac (synced from the iPhone by iCloud), read-only:
~/Library/Group Containers/group.com.hhmp.geofency/Geofency.sqlite. Every finished visit (ZSTAY
with an exit time) not yet on the calendar is added, whatever its date, so missed days catch up.
Names and addresses as in import_geofency.py: "Home" by distance; Apple's geocoder names places
Geofency only knows by coordinates. Rudimentary: visits Geofency changes later (merged,
extended) are not updated.

  sync_places.py                                add new visits (Calendar scripting; works under launchd)
  sync_places.py --no-refresh                   the same, without opening Geofency first
  sync_places.py --dry-run                      show what would be added

Before reading, refresh() opens the Geofency Mac app hidden in the background so it can pull new visits
from iCloud, waits until its database settles, and quits it again if it wasn't running (without this, the
Mac's copy can stall while only the widget runs). That is one launch per run, so
once a day. If the schedule ever runs more often, reconsider this first: an app opening often in
the background is intrusive.
  sync_places.py --rebuild --writer eventkit    empty the places calendar and add every visit again, with
                                                map locations (needs a session with Calendar access)
State: data/places-calendar/state.json. Log: logs/places-calendar.log.
Scheduled by launchd com.example.places-to-calendar (daily 13:30 and at login; plist in places/).
The raw Geofency data is kept for good by archive.sh (data/geofency.sqlite).
"""
import datetime, fcntl, json, os, sqlite3, subprocess, sys, tempfile, time
sys.path.insert(0, os.path.dirname(os.path.realpath(__file__)))
import import_geofency as ig

SRC = os.path.expanduser("~/Library/Group Containers/group.com.hhmp.geofency/Geofency.sqlite")
STATE_DIR = f"{ig.ARCHIVE}/data/places-calendar"
STATE, LOCK, LOG = f"{STATE_DIR}/state.json", f"{STATE_DIR}/.lock", f"{ig.ARCHIVE}/logs/places-calendar.log"
JXA = f"{ig.ARCHIVE}/calls/add_events.js"
COCOA, OPEN = 978307200, 3e10   # Geofency gives a visit in progress the exit year 4001

def log(m):
    line = f"{datetime.datetime.now().astimezone():%Y-%m-%d %H:%M:%S %z} {m}"
    print(line); open(LOG, "a").write(line + "\n")

def refresh(least=60, most=180):
    """Open Geofency hidden so it syncs from iCloud; return once its database has been quiet for a minute."""
    was_running = subprocess.run(["/usr/bin/pgrep", "-x", "Geofency"], capture_output=True).returncode == 0
    if not was_running:
        subprocess.run(["/usr/bin/open", "-g", "-j", "-a", "Geofency"], capture_output=True)
    mtime = lambda: max((os.path.getmtime(f) for f in (SRC, SRC + "-wal") if os.path.exists(f)), default=0)
    before = last = mtime(); start = quiet_since = time.time()
    while time.time() - start < most:
        time.sleep(10)
        if mtime() != last: last, quiet_since = mtime(), time.time()
        elif time.time() - start >= least and time.time() - quiet_since >= 60: break
    if not was_running:
        subprocess.run(["/usr/bin/osascript", "-e", 'tell application id "com.hhmp.geofency" to quit'], capture_output=True)
    log(f"Geofency refresh: {'database updated' if last != before else 'no change'} in {time.time() - start:.0f} s"
        + (", app quit again" if not was_running else ", app left running as found"))

def stays():
    con = sqlite3.connect(f"file:{SRC}?mode=ro", uri=True)
    sub = lambda col: (f"coalesce((select a.{col} from ZADDRESS a where a.Z_PK = l.ZADDRESS),"
                       f" (select a.{col} from ZADDRESS a where a.ZLOCATION = l.Z_PK limit 1))")
    return con.execute(f"""select s.ZIDENTIFIER, s.ZTIMESTAMPENTRY, s.ZTIMESTAMPEXIT, coalesce(l.ZDISPLAYNAME, l.ZNAME),
        l.ZLATITUDE, l.ZLONGITUDE, {sub('ZSTREET')}, {sub('ZPOSTALCODE')}, {sub('ZCITY')}
        from ZSTAY s left join ZLOCATION l on l.Z_PK = s.ZLOCATION
        where s.ZTIMESTAMPEXIT is not null and s.ZTIMESTAMPEXIT < ? and l.ZLATITUDE is not null
        order by s.ZTIMESTAMPENTRY""", (OPEN,)).fetchall()

def build(rows, added, now):
    away = lambda r: not ig.near_home((r[4], r[5]))
    need = sorted({(round(r[4], 5), round(r[5], 5)) for r in rows if away(r) and ("°" in (r[3] or "") or not r[6])})
    geo = ig.geocode(need) if need else {}
    out = []
    for uid, t0, t1, place, lat, lon, street, postal, city in rows:
        start, end = datetime.datetime.fromtimestamp(t0 + COCOA), datetime.datetime.fromtimestamp(t1 + COCOA)
        place = (place or "").strip() or f"{lat:.5f}° N, {lon:.5f}° E"
        if not away((0, 0, 0, 0, lat, lon)):
            name, full, (la, lo) = "Home", ig.HOME_ADDRESS, ig.HOME
        else:
            g = geo.get(ig.key(round(lat, 5), round(lon, 5))) or {}
            la, lo, name = lat, lon, place
            own = ", ".join(x for x in ((street or "").strip(), " ".join(y for y in ((city or "").strip(), (postal or "").strip()) if y)) if x)
            full = own if (street or "").strip() else (ig.address(g) or place)
            if "°" in place:
                poi = g.get("poi")
                name = (poi if poi not in ig.BAD_POI else None) or g.get("name") or g.get("street") or place
        when = datetime.datetime.fromtimestamp(added.get(uid, now))
        notes = "\n".join([f"Place: {name}" + (f" (Geofency: {place})" if name != place else ""), f"Address: {full}",
                           f"Coordinates: {la}, {lo}", f"Arrived: {ig.stamp(start)}", f"Left: {ig.stamp(end)}",
                           f"Duration: {ig.length((end - start).total_seconds())}", f"Misc: Geofency visit id {uid}.",
                           f"Added by sync_places.py (Activity Archive, places/) on {ig.stamp(when)}"])
        out.append({"id": uid, "title": f"[{start:%H:%M} - {end:%H:%M}] {name}", "notes": notes, "location": full,
                    "lat": la, "lon": lo, "start": int(start.timestamp() * 1000), "end": int(end.timestamp() * 1000)})
    return out

def write(batch, eventkit):
    with tempfile.NamedTemporaryFile("w", suffix=".json", delete=False) as f:
        json.dump(batch, f)
    cmd = [ig.WRITER, ig.CALENDAR, f.name] if eventkit else ["/usr/bin/osascript", "-l", "JavaScript", JXA, ig.CALENDAR, f.name]
    r = subprocess.run(cmd, capture_output=True, text=True, timeout=1800); os.unlink(f.name)
    if r.returncode != 0: log(f"writer failed: {r.stderr.strip()[-200:]}")
    return {l[5:].strip() for l in r.stderr.splitlines() if l.startswith("done ")}

def main():
    os.makedirs(STATE_DIR, exist_ok=True)
    lock = open(LOCK, "w")
    try: fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
    except BlockingIOError: return
    eventkit = "--writer" in sys.argv and sys.argv[sys.argv.index("--writer") + 1] == "eventkit"
    state = json.load(open(STATE)) if os.path.exists(STATE) else {"synced": [], "added": {}}
    if "--rebuild" in sys.argv:
        if not eventkit: sys.exit("--rebuild needs --writer eventkit")
        r = subprocess.run([ig.WRITER, ig.CALENDAR, "--clear"], capture_output=True, text=True, check=True)
        log(f"rebuild: removed {r.stdout.strip()} events from {ig.CALENDAR}"); state["synced"] = []
    if not ({"--no-refresh", "--dry-run", "--rebuild"} & set(sys.argv)):
        refresh()
    synced, now = set(state["synced"]), datetime.datetime.now().timestamp()
    rows = [r for r in stays() if r[0] not in synced]
    todo = build(rows, state["added"], now)
    if "--dry-run" in sys.argv:
        print(f"{len(todo)} to add; {len(synced)} already added")
        for e in todo[-5:]: print(" ", e["title"], "|", e["location"])
        return
    added, size = 0, (2000 if eventkit else 100)
    for i in range(0, len(todo), size):
        batch = todo[i:i + size]; done = write(batch, eventkit)
        synced |= done; added += len(done)
        for e in batch:
            if e["id"] in done: state["added"].setdefault(e["id"], now)
        state["synced"] = sorted(synced)
        json.dump(state, open(STATE + ".tmp", "w")); os.replace(STATE + ".tmp", STATE)
        if len(done) < len(batch): break
    if todo: log(f"added {added} of {len(todo)} new visits to {ig.CALENDAR}")

if __name__ == "__main__":
    main()
