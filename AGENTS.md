# For agents: setting up the Activity Archive

You are helping someone keep their macOS activity history forever. Read this, then the header of `archive.sh`, which
holds the full design. Work in the person's terminal and explain each step in a sentence.

## Ground rules

- **Never commit data.** `data/`, `logs/`, `bin/`, `STATUS.txt`, `ALERT.txt` and `places/config.json` stay out of git
  (`.gitignore`). The archive is the person's private history: never print rows from it, paste it into chat, or send
  it anywhere.
- **Never write to Apple's files.** The sources (knowledgeC, Biome, the call history, Safari, Geofency) are read-only.
- **Never delete archived data.** When something changes, set the old archive aside; don't overwrite it.
- **Two steps are the person's, not yours:** granting Full Disk Access, and allowing the job under Login Items. Tell
  them exactly where to click, then wait. Calendar access, for the optional calendar jobs, is theirs too.

## Install

1. Put this folder at `~/Local/activity-archive` (or anywhere; the scripts use their own location).
2. Build the launcher: `clang -O2 -Wall -Wextra -o bin/activity-archive launcher.c`. Read `launcher.c` to see why a
   compiled launcher holds the permission rather than the shell.
3. In `launchd.plist`, replace `/Users/you` with the person's home folder, and keep the label
   `com.example.activity-archive` or give it their own reverse-domain prefix. Copy it to `~/Library/LaunchAgents/` and
   load it: `launchctl bootstrap gui/$(id -u) ~/Library/LaunchAgents/com.example.activity-archive.plist`.
4. Ask the person to add `bin/activity-archive` under System Settings › Privacy & Security › Full Disk Access, and to
   check it's allowed under General › Login Items & Extensions › Allow in the Background.
5. Run it once: `launchctl kickstart gui/$(id -u)/com.example.activity-archive`. Then read `STATUS.txt`: every check
   should pass. If `ALERT.txt` exists, it says what's wrong and how to fix it.

## Optional: calls and places on the calendar

- **Calls:** read `calls/README.md`. Create the calendar first (Calendar scripting can't), set `CALLS_CALENDAR` if it
  isn't called "Calls", point the plist's Python at one that has Full Disk Access, then load
  `calls/com.example.calls-to-calendar.plist`. Test with `python3 calls/calls_to_calendar.py --check`.
- **Places:** only if the person uses Geofency. Copy `places/config.example.json` to `places/config.json` and fill in
  their home and calendar name; this file never goes into git. Build the geocoder with
  `swiftc -O places/geocode.swift -o bin/geocode`, then load `places/com.example.places-to-calendar.plist`.

## Keeping it healthy

- `STATUS.txt` after every run says what was archived and whether every check passed. `ALERT.txt` appears only while
  something is broken, with a notification each run and a Desktop note after 7 days.
- **After a macOS update:** if `STATUS.txt` passes, nothing needs doing. If a database layout changed, `archive.sh`
  says which table and column; compare the source schema with what the script expects and adapt the merge, keeping
  the principle: lossless, nothing deleted. The raw copies keep history safe meanwhile.
- **To keep another Biome stream,** add its folder name to `BIOME_STREAMS` in `archive.sh`.
- Querying, repair steps and the reasons behind each design choice are in the `archive.sh` header.
