# Calls → Calendar

Puts the Mac's call history on a calendar (Apple Calendar, "Calls" by default; set `CALLS_CALENDAR` to change it).
With an iCloud calendar, the calls show on your iPhone too. A small job of its own: the raw call history is kept for
good by `archive.sh` (`data/callhistory.sqlite`), and this job only shows it. No AI.

| | |
|---|---|
| Code | `calls/calls_to_calendar.py`, run by a Python 3 that has Full Disk Access (the call history and Contacts are protected) |
| Writers | `calls/add_events.js` (Calendar scripting: about 2 s an event, works under launchd); `calls/add_events.swift`, built to `bin/add_events` (EventKit: about 100 events a second, from a session with Calendar access, for rebuilds) |
| Schedule | launchd `com.example.calls-to-calendar`, every 30 minutes and at login; source `calls/com.example.calls-to-calendar.plist` |
| State | `data/calls-calendar/state.json`: the calls already added, and when |
| Logs | `logs/calls-calendar.log`, `logs/calls-calendar-launchd.log` |

## What each event looks like

Titles: `[16:39 - 17:27] FaceTime call with Alex`, `[19:08] Missed call from Sam`, `[10:00] Call to …, no answer`.

```
Call: Incoming from Alex                        Incoming / Missed / Outgoing / Attempted
Platform: FaceTime (video)                      Cellular, FaceTime (video/audio), or the app
Contact: Alex, +65…
Participants: Alex, +65…; Sam, +65…             group calls only
Call Start: 15-Jul-25 11:10 pm
Call End: 15-Jul-25 11:12 pm
Duration: 2 m 19 s                              or "not connected"
Misc: number from Singapore; call-id …
Added by calls_to_calendar.py (Activity Archive, calls/) on 12-Nov-26 05:59 am
```

Names come from the call record or Contacts (phone numbers match on their last 8 digits), else the number.

## How it catches up

Each run checks every call in the database (milliseconds) and adds those not added yet, because iCloud delivers the
iPhone's calls late and out of order. After the Mac has been off for a week it catches up at the next login.

## Use (from the archive folder)

```
python3 calls/calls_to_calendar.py              add new calls
python3 calls/calls_to_calendar.py --dry-run    show what would be added
python3 calls/calls_to_calendar.py --check      can this process reach the calendar?
python3 calls/calls_to_calendar.py --rebuild --writer eventkit   empty the calendar, add all again
swiftc -O calls/add_events.swift -o bin/add_events               build the fast writer
```

## Notes

- Calendar scripting can't create calendars (it reports success and creates nothing), so create the calendar first.
- Under launchd, EventKit sees no calendars, so scheduled runs use Calendar scripting.
- Also in the call database, not used yet (Apple doesn't document the codes): audio or video, verified caller, calls
  silenced by filtering, hidden numbers, who started a FaceTime, screen sharing, disconnect causes.
