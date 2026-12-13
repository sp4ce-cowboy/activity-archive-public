# Places → Calendar

Puts your location history on a calendar (Apple Calendar, "Places" by default). It reads the visits the Geofency app
records on the iPhone, which iCloud syncs to its Mac app. The raw data is kept for good by `archive.sh`
(`data/geofency.sqlite`); this job only shows it. No AI.

| | |
|---|---|
| Source | Geofency's own database on the Mac: `~/Library/Group Containers/group.com.hhmp.geofency/Geofency.sqlite` (read-only; `ZSTAY` = visits, `ZLOCATION` = places, `ZADDRESS`, `ZLOCATIONGROUP`) |
| Daily sync | `places/sync_places.py`: adds every finished visit not yet on the calendar, whatever its date, so missed days catch up. launchd `com.example.places-to-calendar`, daily and at login |
| One-off import | `places/import_geofency.py EXPORT.csv [--days N] [--replace]`: from a Geofency CSV export |
| Geocoder | `places/geocode.swift` → `bin/geocode`: Apple's reverse geocoder, for places Geofency knows only by coordinates; cached in `data/places/geocode-cache.json` |
| Settings | `places/config.json` (not in git; copy `config.example.json`): the calendar's name, and your home and its radius |
| State, logs | `data/places-calendar/state.json`; `logs/places-calendar.log` |

**Events:** `[07:44 - 20:43] Home`. "Home" is anywhere within `home_radius_m` of the home in `config.json`. Other
places keep Geofency's name, and places known only by coordinates get the geocoder's name. The event's location is the
full street address, with coordinates when written by EventKit, so Calendar shows a map. Notes: place, address,
coordinates, arrival, departure, duration, visit id, and when it was added.

**Known limits:** scheduled runs write through Calendar scripting, so their events carry the address as text without
map coordinates; visits Geofency later changes (merged, extended) are not updated; the only nickname is Home.
`sync_places.py --rebuild --writer eventkit` redoes everything from a session with Calendar access.
