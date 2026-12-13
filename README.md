<div align="center">

# Activity Archive

**Keeps the activity history macOS deletes after 28 days. Forever, and by itself.**<br>
macOS quietly records what you do on your devices: the apps you use, the websites you read, the media you play,
your calls, your notifications, your Wi-Fi and Bluetooth, and what your iPhone, iPad and Watch sync to the Mac.
Then it throws it all away after about four weeks. This keeps it: a daily background job that copies everything
into lossless archives you own, survives macOS updates, and tells you when something breaks.

[![macOS 27](https://img.shields.io/badge/macOS-27-000000?logo=apple&logoColor=white)](archive.sh)
[![zsh](https://img.shields.io/badge/zsh-5-4EAA25?logo=gnubash&logoColor=white)](archive.sh)
[![SQLite 3](https://img.shields.io/badge/SQLite-3-003B57?logo=sqlite&logoColor=white)](archive.sh)
[![C](https://img.shields.io/badge/C-launcher-A8B9CC?logo=c&logoColor=white)](launcher.c)
[![Python 3](https://img.shields.io/badge/Python-3-3776AB?logo=python&logoColor=white)](calls/calls_to_calendar.py)
[![Swift](https://img.shields.io/badge/Swift-EventKit-F05138?logo=swift&logoColor=white)](calls/add_events.swift)

</div>

## At a glance

| | |
|---|---|
| **What** | A background job that keeps, forever, the activity history macOS deletes after about 28 days (apps, websites, media, calls, places and more), for the Mac and the iPhone, iPad and Watch that sync to it |
| **Built with** | zsh, SQLite and launchd, with a small C launcher that holds Full Disk Access; Python and Swift (EventKit, CoreLocation) for the calendar jobs |
| **My role** | Designer and owner, built with Claude Code |
| **Status** | Running daily since November 2026 |

## Why

- **Own your data.** Your devices already keep a detailed record of your days, and delete it a month later. Keep it
  yourself, locally, in plain files that outlast any app.
- **File over app.** Apple's own table layout in SQLite, raw files copied byte for byte. Nothing locks the history
  into one tool, and any knowledgeC query or forensic tool works on the archive.
- **Mechanical first.** The system's own data, read by scripts. No AI anywhere in it.
- **Memory and chronology.** Breakthroughs feel ordinary a few days later unless they're recorded. With the archive you
  can look back and see where your time and attention went, almost minute by minute.
- **Built with agents, for agents.** It was built with Claude Code, and every file explains itself so that the next
  agent, or person, can repair it without context. Start with the header of [`archive.sh`](archive.sh).

## What it keeps

| Content | From | Archived as |
|---|---|---|
| Apps in use, websites and time spent, media, notifications, screen on and off, Bluetooth, app actions (messages sent, timers, music), synced devices | knowledgeC ([research](https://www.mac4n6.com/blog/2018/8/5/knowledge-is-power-using-the-knowledgecdb-database-on-macos-and-ios-to-determine-precise-user-and-application-usage)) | `data/knowledge.sqlite`, view `timeline` |
| Apps on the iPhone, iPad and Watch, page loads, songs and videos, documents opened, focus modes, Wi-Fi, screenshots, Siri's call and message history | Biome streams ([SEGB parser](https://github.com/cclgroupltd/ccl-segb)) | `data/biome/<stream>/`, gzipped, never deleted |
| Every phone, FaceTime and app call | CallHistory ([calls on the Mac](https://support.apple.com/guide/mac-help/receive-calls-text-messages-mac-mchl1b152152/mac)) | `data/callhistory.sqlite`, view `calls` |
| Places visited (the Geofency app, synced from the iPhone) | [Geofency](https://www.geofency.com/) | `data/geofency.sqlite`, view `stays` |
| Safari history | Safari's History.db ([Safari history](https://support.apple.com/guide/safari/clear-your-browsing-history-sfri47acf5d6/mac)) | snapshots off-site every 28 days |

Apple doesn't document knowledgeC, Biome or the call history database; the links are the best public research and
Apple's pages on the features behind them. What it leaves out on purpose: copies of message, mail and note text made for Siri, text Apple extracts for
suggestions, and Apple's own telemetry. The full list, and why, is in [`archive.sh`](archive.sh) (`BIOME_STREAMS`).

## How it works

```mermaid
flowchart LR
    L[launchd<br/>daily and at login] --> B[launcher<br/>holds Full Disk Access]
    B --> A[archive.sh]
    K[(knowledgeC)] --> A
    S[(Biome streams)] --> A
    C[(Call history)] --> A
    G[(Geofency)] --> A
    A --> D[(data/<br/>lossless archives)]
    A --> O[Off-site copy<br/>iCloud Drive]
    A --> H[STATUS.txt<br/>ALERT.txt]
    D --> CJ[calls/<br/>Calls on the calendar]
    D --> PJ[places/<br/>Places on the calendar]
```

1. **knowledgeC** is merged into an archive with Apple's own tables, rows matched by [Core Data](https://developer.apple.com/documentation/coredata) key. A row Apple
   changed is replaced with its newer version; nothing is ever deleted.
2. **Biome** files are in an undocumented binary format, so they are copied byte for byte, gzipped, and kept. A file
   macOS rewrites long after writing it keeps its old version too.
3. **The call history** and **Geofency** are archived the same way as knowledgeC.
4. **Off-site:** a rolling copy of the grown archives every day, and snapshots every 14 and 28 days, in iCloud Drive.
5. **Health:** every run checks permissions, the database layouts, and that the sources are still receiving events.
   Anything wrong raises a notification and an `ALERT.txt`, and after 7 days a note on the Desktop, which leaves about
   three weeks to fix it before unarchived history expires.

## Built to survive macOS updates

Apple changes these private databases without notice, so the script is built to survive the common cases and to say
so loudly when it can't. New columns and tables are added automatically, and columns Apple drops keep their data. If
macOS rebuilds a database from scratch, the old archive is set aside and a new one starts. The raw copies don't depend
on the layout, so history is still preserved while the merge is broken. Every macOS version it runs on is logged and
compared with the one it was verified on.

## Design decisions

- **Apple's table layout, not a custom schema:** lossless, and existing queries and tools keep working.
- **Biome raw, not decoded:** a decoder can be written later from raw files, never the other way round.
- **gzip, not APFS compression,** which silently left files uncompressed in testing.
- **Off-site copies written once, not a live database in iCloud:** "Optimize Mac Storage" evicts files, and SQLite
  doesn't survive sync well.
- **A compiled launcher holds Full Disk Access,** not the shell, which would give every script that permission
  ([`launcher.c`](launcher.c) explains).
- **No Python in the archiver:** only what ships with macOS (zsh, sqlite3, tar, gzip), so nothing breaks when Xcode
  or Homebrew changes. Python and Swift appear only in the optional calendar jobs.

## Point your agent here

Setting it up takes a few terminal steps and two permissions only you can grant. A coding agent (Claude Code, Codex,
Cursor) can do the rest: tell it **"Read AGENTS.md and set up the Activity Archive on this Mac."**
[AGENTS.md](AGENTS.md) walks it through the install, the checks, what to leave to you, and how to repair the archive
after a macOS update.

## Set it up

```sh
git clone https://github.com/sp4ce-cowboy/activity-archive-public ~/Local/activity-archive
cd ~/Local/activity-archive
clang -O2 -Wall -Wextra -o bin/activity-archive launcher.c
cp launchd.plist ~/Library/LaunchAgents/com.example.activity-archive.plist   # set the /Users/you paths first
launchctl bootstrap gui/$(id -u) ~/Library/LaunchAgents/com.example.activity-archive.plist
```

Jobs like this are [launchd agents](https://developer.apple.com/library/archive/documentation/MacOSX/Conceptual/BPSystemStartup/Chapters/CreatingLaunchdJobs.html).
Then give `bin/activity-archive` Full Disk Access (System Settings › Privacy & Security), run
`launchctl kickstart gui/$(id -u)/com.example.activity-archive`, and read `STATUS.txt`.

## Query it

```sh
sqlite3 data/knowledge.sqlite \
  "select start_local, seconds, value from timeline where stream = '/app/usage' order by start_unix desc limit 20;"
sqlite3 data/callhistory.sqlite "select start_local, seconds, direction, service from calls order by start_unix desc limit 20;"
sqlite3 data/geofency.sqlite "select entry_local, exit_local, place from stays order by entry_unix desc limit 20;"
```

## On the calendar

Two small jobs put the archive in front of you: [`calls/`](calls/README.md) adds every call to a calendar every 30
minutes, and [`places/`](places/README.md) adds every place visited, daily, named with Apple's
[reverse geocoder](https://developer.apple.com/documentation/corelocation/clgeocoder). Both write through
[EventKit](https://developer.apple.com/documentation/eventkit) or Calendar scripting. Each runs on its own launchd schedule.

## On my resume

**Skills:** zsh and shell scripting · SQLite and SQL · launchd · macOS internals (knowledgeC, Biome, Core Data stores) · C · Python · Swift (EventKit, CoreLocation) · data integration · monitoring and alerting · technical writing

- Built a background archiver for macOS's private activity stores (knowledgeC, Biome streams, call history and Geofency) that merges each day into lossless SQLite archives in Apple's own Core Data schema, so none of the history macOS deletes after 28 days is lost
- Made it survive OS updates without supervision, adding new columns automatically, setting rebuilt databases aside, logging every macOS build and raising alerts with three weeks of margin before unarchived history expires
- Kept privileges to a minimum with a compiled C launcher that alone holds Full Disk Access, and kept a daily rolling off-site copy with 14- and 28-day snapshots in iCloud Drive

## Privacy

The archive is personal data. `.gitignore` keeps `data/`, `logs/`, `bin/`, the status files and your
`places/config.json` out of git; the history stays on your Mac, with copies in your own iCloud Drive.
