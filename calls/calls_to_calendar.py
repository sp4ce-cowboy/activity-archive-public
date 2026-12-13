#!/usr/bin/env python3
"""Copy the Mac's call history into an Apple Calendar calendar ("Calls" by default). No AI.

Reads the Mac's call history (the iPhone's calls arrive here through iCloud) and
Contacts, and adds one event per call that isn't in the calendar yet. Safe to run at any
time: it only adds calls it has never added (state in data/calls-calendar/state.json). Each run
checks every call in the database, not just recent ones, because calls reach the Mac out of
order (iCloud delivers the iPhone's calls late, and not by date), so a call that arrives
weeks late is still added. Reading the whole table takes milliseconds.

  calls_to_calendar.py              add new calls
  calls_to_calendar.py --dry-run    show what would be added, change nothing
  calls_to_calendar.py --limit N    add at most N calls this run
  calls_to_calendar.py --check      test that this process can reach the calendar; adds nothing
  calls_to_calendar.py --rebuild --writer eventkit
                                    empty the calendar and add every call again (after a format change)
  calls_to_calendar.py --writer eventkit
                                    write through EventKit (bin/add_events, built from
                                    add_events.swift): fast, for big backfills from a session that
                                    has Calendar access. The default, Calendar scripting
                                    (add_events.js), takes ~2 s per event but works under launchd.

Needs Full Disk Access for the Python that runs it (call history and Contacts are protected)
and Calendar scripting (osascript). The calendar must already exist: Calendar scripting can't
create one, so make it first with EventKit (bin/add_events) or in Calendar. Set its name with
CALLS_CALENDAR. Scheduled by ~/Library/LaunchAgents/com.example.calls-to-calendar.plist
(source: calls/ here). The raw call history itself is kept for good by
archive.sh (data/callhistory.sqlite); this job only puts it on the calendar.
"""
import datetime, fcntl, glob, json, os, re, sqlite3, subprocess, sys, tempfile

CALENDAR = os.environ.get("CALLS_CALENDAR", "Calls")
HOME = os.path.expanduser("~")
CALLDB = f"{HOME}/Library/Application Support/CallHistoryDB/CallHistory.storedata"
CONTACT_DBS = glob.glob(f"{HOME}/Library/Application Support/AddressBook/Sources/*/AddressBook-v22.abcddb") + [
    f"{HOME}/Library/Application Support/AddressBook/AddressBook-v22.abcddb"]
ARCHIVE = f"{HOME}/Local/activity-archive"   # this tool lives in the Activity Archive folder (calls/)
STATE_DIR = f"{ARCHIVE}/data/calls-calendar"
STATE, LOG, LOCK = f"{STATE_DIR}/state.json", f"{ARCHIVE}/logs/calls-calendar.log", f"{STATE_DIR}/.lock"
WRITER = os.path.join(os.path.dirname(os.path.realpath(__file__)), "add_events.js")
EVENTKIT_WRITER = f"{ARCHIVE}/bin/add_events"   # compiled from add_events.swift
COCOA = 978307200          # 2001-01-01 00:00 UTC, the call history's epoch, in Unix time
BATCH = 100                # events per osascript run

# (service, call type) → how the call is named in titles
KIND = {("com.apple.Telephony", 1): "Call", ("com.apple.FaceTime", 8): "FaceTime call",
        ("com.apple.FaceTime", 16): "FaceTime audio call"}


def log(msg):
    line = f"{datetime.datetime.now().astimezone():%Y-%m-%d %H:%M:%S %z} {msg}"
    print(line)
    with open(LOG, "a") as f:
        f.write(line + "\n")


def ro(path):
    return sqlite3.connect(f"file:{path}?mode=ro", uri=True)


def key(address):
    """Phone numbers match on their last 8 digits (Singapore numbers are 8 long); emails as written."""
    if not address:
        return None
    if "@" in address:
        return address.strip().lower()
    d = re.sub(r"\D", "", address)
    return d[-8:] if len(d) >= 8 else (d or None)


def contact_names():
    names = {}
    for db in CONTACT_DBS:
        if not os.path.exists(db):
            continue
        try:
            con = ro(db)
            people = {pk: " ".join(x for x in (first, last) if x) or nick or org
                      for pk, first, last, nick, org in con.execute(
                          "select Z_PK, ZFIRSTNAME, ZLASTNAME, ZNICKNAME, ZORGANIZATION from ZABCDRECORD")}
            for table, col in (("ZABCDPHONENUMBER", "ZFULLNUMBER"), ("ZABCDEMAILADDRESS", "ZADDRESS")):
                for owner, value in con.execute(f"select ZOWNER, {col} from {table}"):
                    k = key(value)
                    if k and people.get(owner):
                        names.setdefault(k, people[owner])
        except sqlite3.Error as e:
            log(f"contacts: {db}: {e}")
    return names


def calls(since):
    con = ro(CALLDB)
    return con.execute(
        "select ZUNIQUE_ID, ZDATE, ZDURATION, ZADDRESS, ZNAME, ZORIGINATED, ZCALLTYPE, ZSERVICE_PROVIDER, ZLOCATION, Z_PK "
        "from ZCALLRECORD where ZDATE >= ? order by ZDATE", (since - COCOA,)).fetchall()


def participants():
    """Call record number → the addresses of everyone else on the call (group FaceTime has several)."""
    out = {}
    for call, value in ro(CALLDB).execute(
            "select p.Z_2REMOTEPARTICIPANTCALLS, h.ZVALUE from Z_2REMOTEPARTICIPANTHANDLES p "
            "join ZHANDLE h on h.Z_PK = p.Z_4REMOTEPARTICIPANTHANDLES"):
        out.setdefault(call, []).append(value)
    return out


def hm(t):
    return datetime.datetime.fromtimestamp(t).strftime("%H:%M")


def length(s):
    s = int(round(s))
    h, m, sec = s // 3600, s % 3600 // 60, s % 60
    return f"{h} h {m} m" if h else (f"{m} m {sec} s" if m else f"{sec} s")


# service → platform named in the notes; other apps' calls (CallKit) show their bundle id until named here
PLATFORM = {("com.apple.Telephony", 1): "Cellular", ("com.apple.FaceTime", 8): "FaceTime (video)",
            ("com.apple.FaceTime", 16): "FaceTime (audio)"}
APPS = {"ph.telegra.Telegraph": "Telegram", "net.whatsapp.WhatsApp": "WhatsApp", "com.facebook.Messenger": "Messenger",
        "com.hammerandchisel.discord": "Discord", "com.microsoft.teams": "Teams", "us.zoom.videomeetings": "Zoom"}


def stamp(t):
    """dd-mmm-yy hh:mm am/pm (12-Nov-26 02:31 am)."""
    return datetime.datetime.fromtimestamp(t).strftime("%d-%b-%y %I:%M %p").replace("AM", "am").replace("PM", "pm")


def event(row, names, parts, added_at):
    uid, zdate, seconds, address, zname, outgoing, ctype, service, location, pk = row
    start, seconds = zdate + COCOA, seconds or 0
    name = (zname or "").strip() or names.get(key(address))
    if name and re.sub(r"\D", "", name) == re.sub(r"\D", "", address or ""):
        name = names.get(key(address))  # the call record sometimes stores the number as the name
    who = name or address or "unknown"
    kind = KIND.get((service, ctype), "Call")
    platform = PLATFORM.get((service, ctype)) or APPS.get(service) or service or "unknown"
    if seconds >= 1:
        title = f"[{hm(start)} - {hm(start + seconds)}] {kind} with {who}"
        end, call = start + max(seconds, 60), ("Outgoing to " if outgoing else "Incoming from ") + who
    else:  # not connected: missed, declined, or no answer; shown as one minute
        title = f"[{hm(start)}] " + (f"{kind} to {who}, no answer" if outgoing else f"Missed {kind[0].lower() + kind[1:] if kind == 'Call' else kind} from {who}")
        end, call = start + 60, ("Attempted to " if outgoing else "Missed from ") + who
    misc = [f"number from {location}"] if location and not location.startswith("<<") else []
    misc.append(f"call-id {uid}")
    lines = [f"Call: {call}", f"Platform: {platform}", f"Contact: {name or 'not in Contacts'}, {address or 'no number'}"]
    group = parts.get(pk, [])
    if len(group) > 1:  # a group call: everyone on it, by name where Contacts has one
        lines.append("Participants: " + "; ".join(f"{names.get(key(a)) or 'not in Contacts'}, {a}" for a in group))
    lines += [f"Call Start: {stamp(start)}", f"Call End: {stamp(start + seconds)}",
              f"Duration: {length(seconds) if seconds >= 1 else 'not connected'}", f"Misc: {'; '.join(misc)}.",
              f"Added by calls_to_calendar.py (Activity Archive, calls/) on {stamp(added_at)}"]
    notes = "\n".join(lines)
    return {"id": uid, "title": title, "start": int(start * 1000), "end": int(end * 1000), "notes": notes}


def write(batch, eventkit=False):
    """Add a batch with a writer; returns the ids it confirmed (it reports each one as it goes)."""
    with tempfile.NamedTemporaryFile("w", suffix=".json", delete=False) as f:
        json.dump(batch, f)
    cmd = [EVENTKIT_WRITER, CALENDAR, f.name] if eventkit else ["/usr/bin/osascript", "-l", "JavaScript", WRITER, CALENDAR, f.name]
    try:
        r = subprocess.run(cmd, capture_output=True, text=True, timeout=900)
    except subprocess.TimeoutExpired as e:
        r = subprocess.CompletedProcess(e.cmd, 1, "", (e.stderr or b"").decode() if isinstance(e.stderr, bytes) else (e.stderr or ""))
    finally:
        os.unlink(f.name)
    done = {l[5:].strip() for l in r.stderr.splitlines() if l.startswith("done ")}
    if r.returncode != 0:
        log(f"writer failed after {len(done)} of {len(batch)}: {r.stderr.strip().splitlines()[-1:] }")
    return done


def main():
    dry = "--dry-run" in sys.argv
    limit = int(sys.argv[sys.argv.index("--limit") + 1]) if "--limit" in sys.argv else None
    eventkit = "--writer" in sys.argv and sys.argv[sys.argv.index("--writer") + 1] == "eventkit"
    os.makedirs(STATE_DIR, exist_ok=True)
    if "--check" in sys.argv:  # can this process reach the calendar? adds nothing
        cmd = [EVENTKIT_WRITER] if eventkit else ["/usr/bin/osascript", "-l", "JavaScript", WRITER]
        with tempfile.NamedTemporaryFile("w", suffix=".json", delete=False) as f:
            f.write("[]")
        r = subprocess.run(cmd + [CALENDAR, f.name], capture_output=True, text=True, timeout=300)
        os.unlink(f.name)
        log(f"check: {'ok' if r.returncode == 0 else 'FAILED: ' + r.stderr.strip()[-300:]}")
        return
    lock = open(LOCK, "w")
    try:
        fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
    except BlockingIOError:
        return  # another run is still going
    if "--rebuild" in sys.argv:  # empty the calendar and add every call again (e.g. after a format change)
        if not eventkit:
            sys.exit("--rebuild needs --writer eventkit (removing thousands of events by scripting is too slow)")
        r = subprocess.run([EVENTKIT_WRITER, CALENDAR, "--clear"], capture_output=True, text=True, timeout=600)
        if r.returncode != 0:
            sys.exit(f"clear failed: {r.stderr.strip()[-300:]}")
        log(f"rebuild: removed {r.stdout.strip()} events from {CALENDAR}")
        if os.path.exists(STATE):
            old = json.load(open(STATE))
            os.replace(STATE, STATE + ".before-rebuild")
            with open(STATE, "w") as f:  # forget what was added, but keep when each call was first added
                json.dump({"synced": [], "newest": 0, "added": old.get("added", {})}, f)
    state = json.load(open(STATE)) if os.path.exists(STATE) else {"synced": [], "newest": 0}
    state.setdefault("added", {})  # call id → Unix time it was first added to the calendar
    synced = set(state["synced"])
    names, parts, now = contact_names(), participants(), datetime.datetime.now().timestamp()
    todo = [event(r, names, parts, state["added"].get(r[0], now)) for r in calls(0) if r[0] not in synced]  # all calls: see the docstring
    if limit:
        todo = todo[:limit]
    if dry:
        print(f"{len(todo)} to add; {len(synced)} already added; {len(names)} contact keys")
        for e in todo[-5:]:
            print(" ", datetime.datetime.fromtimestamp(e["start"] / 1000).strftime("%Y-%m-%d"), e["title"])
        return
    added = 0
    size = 1000 if eventkit else BATCH
    for i in range(0, len(todo), size):
        batch = todo[i:i + size]
        done = write(batch, eventkit)
        synced |= done
        added += len(done)
        for e in batch:
            if e["id"] in done:
                state["added"].setdefault(e["id"], now)
        if done:
            state["newest"] = max([state["newest"]] + [e["start"] / 1000 for e in batch if e["id"] in done])
        state["synced"] = sorted(synced)
        tmp = STATE + ".tmp"
        with open(tmp, "w") as f:
            json.dump(state, f)
        os.replace(tmp, STATE)
        if len(done) < len(batch):
            break
    if todo or added:
        log(f"added {added} of {len(todo)} new calls to {CALENDAR}")


if __name__ == "__main__":
    main()
