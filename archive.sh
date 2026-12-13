#!/bin/zsh -f
# =============================================================================
#  ACTIVITY ARCHIVE · archive.sh
#  Keeps a permanent copy of the activity history macOS records about this Mac
#  and its owner's other Apple devices, because macOS deletes it after ~4 weeks.
# =============================================================================
#
# READ THIS FIRST. Written for whoever finds this later: the owner, or an AI
# agent that has no memory of how it got here. It is meant to run unnoticed
# for years, so everything needed to understand, check and repair it is in
# this header.
#
# WHY THIS EXISTS
#   macOS keeps detailed activity history for Screen Time and Siri
#   suggestions: every app brought to the front, time on each website, media
#   played, notifications, Bluetooth and Wi-Fi connections, plus events synced
#   in from the owner's iPhone, iPad and Apple Watch. It is detailed enough
#   to reconstruct a past day almost minute by minute. But macOS keeps only
#   about 28 days and then deletes it, there is no setting to change that, and
#   a Time Machine backup is not an archive. This script keeps the history
#   forever, for every device, and starts, runs and updates by itself, so it
#   is never thought about again.
#
#   "Every device": an iPhone, iPad or Watch cannot run a job like this, but
#   they sync their activity to this Mac (knowledgeC sync and Biome remote/),
#   so archiving the Mac captures them too. The synced devices are listed in
#   knowledgeC's ZSYNCPEER table.
#
# WHAT IT DOES (once a day, in the background, in well under a minute)
#   1. knowledgeC -> data/knowledge.sqlite
#      Apple's knowledgeC.db (a Core Data store) is copied into a database with
#      the same tables and columns, except that nothing is ever deleted. Rows
#      are matched by Core Data primary key (Z_PK). A row that Apple modified
#      (its Z_OPT counter changed) is replaced with the newer version. Because
#      the layout is Apple's own, any knowledgeC query or forensic tool works
#      on the archive. The view `timeline` adds readable local times (QUERYING).
#   2. Biome -> data/biome/<Stream>/...<file>.gz
#      Biome is Apple's newer store. It holds the iPhone/iPad/Watch app history
#      (App.InFocus/remote/<device-id>/) that knowledgeC lacks. Its files are
#      in an undocumented binary format, so they are copied byte for byte,
#      gzip-compressed, and never deleted. Each copy's modification time is
#      set to the source's, which is how the next run tells what changed.
#      Only activity streams are copied; see BIOME_STREAMS below for the list
#      and for what is left out on purpose.
#   3. Call history -> data/callhistory.sqlite
#      Every call macOS has (iPhone calls arrive through iCloud; phone,
#      FaceTime, other apps' calls), from CallHistory.storedata. macOS prunes
#      old calls too, so
#      it is archived exactly like knowledgeC: Apple's tables, rows matched by
#      Z_PK, newer versions replace older, nothing deleted. The view `calls`
#      adds readable times.
#   3b. Geofency -> data/geofency.sqlite
#      The owner's location history (visits to places, from the Geofency app,
#      synced from the iPhone by iCloud into its Mac database). Archived like
#      the call history. The view `stays` adds readable times and place names.
#      A separate job (places/) puts visits on a calendar.
#   4. Off-site copy -> iCloud Drive/Activity Archive/
#      Every run (daily): a rolling copy of the grown archives (knowledge.sqlite
#      and callhistory.sqlite, compressed) in latest/, replacing the previous
#      one, so at most about a day is lost if the Mac is. Every 14 days: compressed
#      snapshots of knowledgeC.db and the call
#      history, and a .tar of the Biome copies that changed. Every 28 days:
#      Safari's History.db (Safari keeps history forever by itself, but had no
#      backup either).
#   5. Health check -> STATUS.txt every run; ALERT.txt only while broken
#      See HEALTH below.
#
# WHERE THINGS ARE
#   ~/Local/activity-archive/            this folder (chmod 700)
#     archive.sh                         this script: all the logic
#     launcher.c, bin/activity-archive   tiny program launchd starts; it holds
#                                        Full Disk Access (see launcher.c)
#     launchd.plist                      source of the installed launchd job
#     calls/                             a separate job, Calls -> Calendar (Python,
#                                        every 30 min, its own launchd job): see
#                                        calls/README.md. Not part of this script.
#     STATUS.txt / ALERT.txt             result of the last run
#     logs/archive.log, logs/runs.tsv    detail, and one line per run
#     data/knowledge.sqlite              the knowledgeC archive (~1 GB/year)
#     data/callhistory.sqlite            the call history archive (a few MB/year)
#     data/geofency.sqlite               the Geofency (places) archive (small)
#     data/biome/                        Biome copies, gzipped (~0.3 GB/year)
#     data/biome-versions/<date>/        old copies of Biome files that macOS
#                                        rewrote long after writing them
#     data/state/                        small text files the script remembers
#                                        between runs (dates, macOS versions)
#   Git: this folder can be a repo.
#   Only code and docs are tracked; .gitignore keeps data/, logs/, bin/ out.
#   ~/Library/LaunchAgents/com.example.activity-archive.plist   installed job
#   ~/Library/Mobile Documents/com~apple~CloudDocs/Activity Archive/   off-site
#   Sources (read-only, never modified):
#     ~/Library/Application Support/Knowledge/knowledgeC.db
#     ~/Library/Biome/streams/restricted/
#     ~/Library/Safari/History.db
#     ~/Library/Application Support/CallHistoryDB/CallHistory.storedata
#     ~/Library/Group Containers/group.com.hhmp.geofency/Geofency.sqlite
#
# HOW IT RUNS
#   launchd starts bin/activity-archive at login (RunAtLoad) and every day at
#   13:00 (StartCalendarInterval). If the Mac is asleep at 13:00, launchd runs
#   it on wake. Every run copies everything currently in the sources, so days
#   it did not run are caught up automatically. Nothing is lost as long as it
#   runs at least once every ~3 weeks. Running it twice is harmless.
#   Run it by hand:      ~/Local/activity-archive/bin/activity-archive
#   Ask launchd to run:  launchctl kickstart gui/$(id -u)/com.example.activity-archive
#   Is launchd loaded:   launchctl print gui/$(id -u)/com.example.activity-archive
#
# PERMISSIONS
#   Needs Full Disk Access for bin/activity-archive (System Settings > Privacy
#   & Security > Full Disk Access). Without it every run fails with a clear
#   "No Full Disk Access" alert. It must also stay allowed under System
#   Settings > General > Login Items & Extensions > "Allow in the Background";
#   switching it off there stops the job without any error.
#
# HEALTH
#   Each run checks: Full Disk Access; that knowledgeC still has the columns
#   this script relies on; that the Biome streams still exist; and that both
#   sources are still receiving events (a cross-check: if one is 3+ days
#   behind the other, Apple has probably moved it). If anything is wrong:
#   ALERT.txt explains it, a macOS notification appears on every run, and
#   after 7 days still broken a note is also put on the Desktop. That leaves
#   about 3 weeks to fix it before unarchived history starts expiring.
#   When the next run is healthy, ALERT.txt and the Desktop note are removed.
#
# WHEN MACOS UPDATES
#   Apple changes these private databases without notice; that is the main
#   way this could break. The script is built to survive the common cases
#   and to say so loudly when it cannot:
#   - New columns or tables in knowledgeC are added to the archive
#     automatically. Columns Apple drops stay in the archive with their data.
#   - If macOS rebuilds knowledgeC from scratch (row IDs start again), the
#     old archive is set aside as data/knowledge-until-<date>.sqlite and a new
#     one is started. Query both for the full history.
#   - If a column the script relies on disappears, a source stops updating,
#     or access is lost, it raises an alert (HEALTH).
#   - The raw copies (knowledgeC snapshots in iCloud, Biome files) do not
#     depend on the layout, so history keeps being preserved even while the
#     merge is broken, and can be merged once the script is fixed.
#   Every macOS version the script runs on is logged in
#   data/state/macos_history.tsv and compared with VERIFIED_MACOS_* below. If
#   STATUS.txt says all checks passed on a new version, nothing needs doing.
#   To mark a new version verified: spot-check a recent day in `timeline`
#   against what actually happened, then update the three VERIFIED_* lines.
#
# IF IT BREAKS (most likely causes, in order)
#   1. Full Disk Access was switched off or reset (can happen after macOS
#      updates), or bin/activity-archive was rebuilt: re-add it (PERMISSIONS).
#   2. Background item switched off in Login Items: switch it back on.
#   3. Apple changed a database: read ALERT.txt and logs/archive.log, compare
#      the source schema with what this script expects, and adapt it. Keep the
#      principle: never delete archived data, never write to Apple's files.
#   4. iCloud Drive signed out: only the off-site copy stops (a warning, not
#      an alert); the local archive continues.
#   If the launchd job itself is gone, reinstall it (REINSTALL).
#
# QUERYING
#   sqlite3 ~/Local/activity-archive/data/knowledge.sqlite
#   - `timeline`: one row per event: start_local/end_local (local time where
#     the event happened), seconds, stream, value, web_domain, source_app,
#     device ("this Mac" or the device model).
#       select start_local, seconds, value from timeline
#        where stream = '/app/usage' and start_local like '2026-11-20 1%'
#        order by start_unix;
#   - Useful streams: /app/usage (foreground app on this Mac), /app/webUsage
#     (+ web_domain), /app/mediaUsage, /display/isBacklit (screen on/off),
#     /notification/usage, /app/intents (actions synced from the iPhone/iPad:
#     messages sent, music played, timers...), /bluetooth/isConnected.
#   - Raw tables use Apple's names: ZOBJECT (events), ZSOURCE, ZSTRUCTUREDMETADATA,
#     ZCUSTOMMETADATA, ZSYNCPEER (devices). Times are seconds since 2001-01-01
#     UTC: add 978307200 for Unix time. archive_entity_map and
#     archive_model_metadata record Apple's Core Data model per macOS build.
#   - Calls: sqlite3 ~/Local/activity-archive/data/callhistory.sqlite
#       select start_local, seconds, direction, service, address from calls
#        where start_local like '2026-11-1%' order by start_unix;
#     Raw tables are Apple's: ZCALLRECORD (one row per call), ZHANDLE and
#     Z_2REMOTEPARTICIPANTHANDLES (who was on group calls).
#   - Places: sqlite3 ~/Local/activity-archive/data/geofency.sqlite
#       select entry_local, exit_local, place from stays order by entry_unix desc limit 20;
#   - Biome copies are gzipped: gunzip -c data/biome/App.InFocus/local/<n>.gz.
#     The files start with the magic "SEGB"; records are protobuf without a
#     published schema. Bundle IDs appear as plain strings and times as
#     Apple-epoch doubles. No decoder is included; open-source SEGB parsers
#     exist (e.g. CCL Group's ccl-segb on GitHub), and a simple
#     heuristic decoder recovered app names and times for iPhone events.
#
# STOP / UNINSTALL (archived data is kept unless you delete data/)
#   launchctl bootout gui/$(id -u)/com.example.activity-archive
#   rm ~/Library/LaunchAgents/com.example.activity-archive.plist
#
# REINSTALL (new Mac, or the launchd job was removed)
#   1. Copy this folder to ~/Local/activity-archive (keep data/).
#   2. On a new Mac: clang -O2 -Wall -Wextra -o bin/activity-archive launcher.c
#   3. cp launchd.plist ~/Library/LaunchAgents/com.example.activity-archive.plist
#      (set the /Users/you paths inside to your home folder), then
#      launchctl bootstrap gui/$(id -u) ~/Library/LaunchAgents/com.example.activity-archive.plist
#   4. Give bin/activity-archive Full Disk Access, then kickstart and read
#      STATUS.txt.
#
# DESIGN DECISIONS (and what was considered and rejected)
#   - Apple's own table layout for the archive, not a custom table: lossless,
#     and every existing knowledgeC query works on it.
#   - Biome copied raw, not decoded: the format is undocumented; a decoder can
#     be written later from the raw files, never the other way round.
#   - gzip, not APFS compression: `ditto --hfsCompression` silently left files
#     uncompressed on macOS 27.0 (tested 2026-11-03).
#   - Activity streams only (BIOME_STREAMS), plus Siri's call and message
#     history. The other content streams duplicate
#     mail, notes and web pages for Siri, were nearly empty, and are not
#     activity. Messages itself keeps all messages (chat.db).
#   - Off-site copies in iCloud Drive, not the live database there: iCloud's
#     "Optimize Mac Storage" (often on) evicts local files, and SQLite
#     files do not survive sync well. Off-site files are written once.
#   - A compiled launcher holds Full Disk Access rather than /bin/zsh
#     (launcher.c explains).
#   - No Python: only tools that ship with macOS (zsh, sqlite3, tar, gzip),
#     so nothing breaks when Xcode or Homebrew changes.
#
# HISTORY
#   v1  knowledgeC and Biome, verified on macOS 27.0 (26A428).
#   v2  Siri.Remembers.CallHistory and .MessageHistory; code under git (data/
#       and logs/ ignored).
#   v3  The call history (step 3), with off-site snapshots every 14 days.
#       merge_table_sql takes the archive and the snapshot as arguments, so
#       both Core Data sources share it.
#   v4  An off-site rolling copy of the grown archives (latest/), replaced
#       daily, rather than full copies (~3.6 GB a year).
#   v5  Geofency's database (step 3b), with off-site snapshots and in the
#       rolling copy.
#   Built and maintained with Claude Code.
# =============================================================================

emulate -R zsh
setopt pipe_fail no_unset extended_glob
zmodload zsh/datetime
umask 077
export LC_ALL=C
PATH=/usr/bin:/bin:/usr/sbin:/sbin

# --- The macOS version this script was last checked against ------------------
# Compared with the running system on every run (see WHEN MACOS UPDATES).
VERIFIED_MACOS_VERSION="27.0"
VERIFIED_MACOS_BUILD="26A428"
VERIFIED_DATE="2026-11-03"
SCRIPT_VERSION="5"

# --- Settings ------------------------------------------------------------------
SNAPSHOT_EVERY_DAYS=14          # off-site knowledgeC snapshot and Biome backup
LATEST_EVERY_DAYS=1             # off-site rolling copy of the grown archives (replaced each time)
SAFARI_SNAPSHOT_EVERY_DAYS=28   # off-site Safari history snapshot
DESKTOP_ALERT_AFTER_DAYS=7      # broken this long -> note on the Desktop
FRESHNESS_LIMIT_DAYS=3          # one source this far behind the other -> alert
REWRITE_LIMIT_DAYS=7            # Biome file rewritten this long after its last
                                # write -> keep our old copy in biome-versions/

# Biome streams to copy (folder names under ~/Library/Biome/streams/restricted).
# Chosen as the ones that record activity, plus the two Siri.Remembers
# streams (who and when, for calls and messages). Left out on purpose:
# - Content copies kept for Siri and Apple Intelligence: MailContent,
#   NotesContent, SafariPageView, ThirdPartyAppContent (nearly empty when
#   checked), ProactiveHarvesting.*, TextUnderstanding.*, and the
#   other Siri.Remembers.* streams (assistant suggestions, audio, interactions).
# - Apple's own telemetry and ML bookkeeping: Lighthouse.*, IntelligenceFlow.*,
#   Siri.Analytics*, GenerativeModels.*, PrivateCloudCompute.*, and similar.
# README.md has a table of what is kept and what is not. To keep another
# stream, add its folder name here; the next run starts copying it.
BIOME_STREAMS=(
  App.InFocus                # foreground app; this Mac in local/, other devices in remote/<id>/
  App.WebUsage               # time per website
  App.WebApp.InFocus         # web apps
  App.MediaUsage             # media playing inside apps
  App.DocumentInteraction    # documents opened
  App.Intent                 # actions apps report (message sent, timer started, ...)
  Media.NowPlaying           # songs, videos and podcasts played, incl. other devices
  Notification.Usage         # notifications received and opened
  ScreenTime.AppUsage        # Screen Time's own app-usage records
  Safari.Navigations         # Safari page loads
  UserFocus.ComputedMode     # Focus mode changes
  UserFocus.InferredMode
  Device.Wireless.Bluetooth  # Bluetooth devices connected
  Device.Wireless.WiFi       # Wi-Fi networks joined (a rough location trail)
  Screenshots.Screenshot     # when screenshots were taken
  Siri.Remembers.CallHistory     # calls (who, when), incl. other devices
  Siri.Remembers.MessageHistory  # messages (who, when; mostly text, so probably
                                 # message bodies too), incl. other devices
)

# --- Paths -----------------------------------------------------------------------
[[ -n ${HOME-} ]] || HOME=$(dscl . -read "/Users/$(id -un)" NFSHomeDirectory | awk '{print $2}')
ARCHIVE_DIR=${0:A:h}            # the folder this script is in
DATA_DIR=$ARCHIVE_DIR/data
STATE_DIR=$DATA_DIR/state
LOG_DIR=$ARCHIVE_DIR/logs
LOG_FILE=$LOG_DIR/archive.log
RUNS_FILE=$LOG_DIR/runs.tsv
STATUS_FILE=$ARCHIVE_DIR/STATUS.txt
ALERT_FILE=$ARCHIVE_DIR/ALERT.txt
KNOWLEDGE_DB=$DATA_DIR/knowledge.sqlite
CALLS_DB=$DATA_DIR/callhistory.sqlite
GEOFENCY_DB=$DATA_DIR/geofency.sqlite
BIOME_MIRROR=$DATA_DIR/biome
BIOME_VERSIONS=$DATA_DIR/biome-versions
DESKTOP_ALERT="$HOME/Desktop/Activity Archive needs attention.txt"
SQLITE=/usr/bin/sqlite3
# Readable only with Full Disk Access, so it tells "no permission" apart from
# "Apple moved the file".
FDA_PROBE="/Library/Application Support/com.apple.TCC/TCC.db"

# The ACTIVITY_ARCHIVE_* overrides exist only for testing against copies;
# launchd never sets them. An empty ACTIVITY_ARCHIVE_OFFSITE_DIR turns off the
# off-site copy, and ACTIVITY_ARCHIVE_NOTIFY=0 turns off notifications.
SRC_KNOWLEDGEC=${ACTIVITY_ARCHIVE_SRC_KNOWLEDGEC:-$HOME/Library/Application Support/Knowledge/knowledgeC.db}
SRC_BIOME=${ACTIVITY_ARCHIVE_SRC_BIOME:-$HOME/Library/Biome/streams/restricted}
SRC_SAFARI=${ACTIVITY_ARCHIVE_SRC_SAFARI:-$HOME/Library/Safari/History.db}
SRC_CALLHISTORY=${ACTIVITY_ARCHIVE_SRC_CALLHISTORY:-$HOME/Library/Application Support/CallHistoryDB/CallHistory.storedata}
SRC_GEOFENCY=${ACTIVITY_ARCHIVE_SRC_GEOFENCY:-$HOME/Library/Group Containers/group.com.hhmp.geofency/Geofency.sqlite}
OFFSITE_DIR=${ACTIVITY_ARCHIVE_OFFSITE_DIR-$HOME/Library/Mobile Documents/com~apple~CloudDocs/Activity Archive}
NOTIFY=${ACTIVITY_ARCHIVE_NOTIFY:-1}

# --- Run state (filled in as the run goes) ------------------------------------
typeset -a PROBLEMS WARNINGS NOTES OFFSITE_DONE
MACOS_VERSION="" MACOS_BUILD="" TMP_DIR="" LOCK_DIR="" KC_SNAPSHOT="" KC_LAYOUT_OK=0
KC_NEW=0 KC_CHANGED=0 BIOME_NEW=0 BIOME_CHANGED=0 BIOME_KEPT=0
CH_SNAPSHOT="" CH_NEW=0 CH_CHANGED=0
GF_SNAPSHOT="" GF_NEW=0 GF_CHANGED=0
RUN_STARTED=$EPOCHSECONDS

# --- Helpers ----------------------------------------------------------------------
logline() { print -r -- "$(strftime '%Y-%m-%d %H:%M:%S %z' $EPOCHSECONDS)  $*" >> $LOG_FILE }
note()    { NOTES+=("$*");    logline "note: $*" }
warn()    { WARNINGS+=("$*"); logline "WARNING: $*" }
problem() { PROBLEMS+=("$*"); logline "PROBLEM: $*" }
today()   { strftime '%Y-%m-%d' $EPOCHSECONDS }

# One value per file in data/state/, so it can be read with cat.
state_get() { if [[ -r $STATE_DIR/$1 ]]; then print -r -- "$(<$STATE_DIR/$1)"; else print -r -- "${2-}"; fi }
state_set() { print -r -- "$2" > $STATE_DIR/$1.tmp && mv $STATE_DIR/$1.tmp $STATE_DIR/$1 }
# True when the state value $1 (a Unix time) is at least $2 days old, or unset.
due()       { (( EPOCHSECONDS - $(state_get $1 0) >= $2 * 86400 )) }

notify() {
  (( NOTIFY )) || return 0
  osascript - "$1" >/dev/null 2>&1 <<'APPLESCRIPT'
on run argv
  display notification (item 1 of argv) with title "Activity Archive" subtitle "Needs attention"
end run
APPLESCRIPT
}

acquire_lock() {
  LOCK_DIR=$ARCHIVE_DIR/.lock
  if ! mkdir $LOCK_DIR 2>/dev/null; then
    local other=$(cat $LOCK_DIR/pid 2>/dev/null)
    if [[ -n $other ]] && kill -0 $other 2>/dev/null; then
      logline "another run (pid $other) is in progress; exiting"
      LOCK_DIR=""
      exit 0
    fi
    rm -rf $LOCK_DIR && mkdir $LOCK_DIR || exit 1   # left over from a crashed run
  fi
  print $$ > $LOCK_DIR/pid
}

cleanup() {
  [[ -n $TMP_DIR ]] && rm -rf $TMP_DIR
  [[ -n $LOCK_DIR ]] && rm -rf $LOCK_DIR
}

# --- Step 0: which macOS is this? -------------------------------------------------
check_macos() {
  MACOS_VERSION=$(sw_vers -productVersion)
  MACOS_BUILD=$(sw_vers -buildVersion)
  local last=$(state_get last_macos_build "")
  if [[ $MACOS_BUILD != $last ]]; then
    print -r -- "$(today)	$MACOS_VERSION	$MACOS_BUILD" >> $STATE_DIR/macos_history.tsv
    if [[ -n $last ]]; then
      note "macOS changed from build $last to $MACOS_VERSION ($MACOS_BUILD) since the last run"
      state_set macos_changed_at $EPOCHSECONDS
    fi
    state_set last_macos_build $MACOS_BUILD
  fi
}

# --- Step 1: can we read the sources at all? --------------------------------------
check_access() {
  if [[ $(head -c 15 $FDA_PROBE 2>/dev/null) != "SQLite format 3" ]]; then
    problem "No Full Disk Access, so macOS is blocking this job from reading the activity databases. Fix: System Settings > Privacy & Security > Full Disk Access > switch on 'activity-archive' (or press + and add $ARCHIVE_DIR/bin/activity-archive). If it is already on, remove it and add it again; that is needed after the launcher is rebuilt."
    return 1
  fi
}

# --- Step 2: knowledgeC -> data/knowledge.sqlite ----------------------------------
archive_knowledgec() {
  if [[ ! -e $SRC_KNOWLEDGEC ]]; then
    problem "knowledgeC.db not found at $SRC_KNOWLEDGEC; macOS $MACOS_VERSION may have moved or replaced it"
    return 1
  fi

  # A consistent copy taken through SQLite's backup API, including the part
  # still in the -wal file. Apple's file is opened read-only and never written.
  local snap=$TMP_DIR/knowledgeC.db
  if ! $SQLITE "file:${SRC_KNOWLEDGEC// /%20}?mode=ro" ".backup '$snap'" 2>>$LOG_FILE; then
    problem "could not read knowledgeC.db (see logs/archive.log)"
    return 1
  fi
  KC_SNAPSHOT=$snap

  # Columns this script relies on. If one is gone, Apple changed the layout:
  # stop rather than merge something half-understood.
  local -a required=(Z_PK Z_OPT ZUUID ZSTREAMNAME ZSTARTDATE ZENDDATE ZCREATIONDATE ZSOURCE ZSTRUCTUREDMETADATA)
  local -a have=(${(f)"$($SQLITE $snap "select name from pragma_table_info('ZOBJECT')")"})
  local -a missing=(${required:|have})
  if (( ${#missing} )); then
    problem "knowledgeC layout changed on macOS $MACOS_VERSION: table ZOBJECT no longer has ${missing}. Nothing was merged today; the off-site raw snapshots still preserve the data until this script is adapted."
    return 1
  fi
  KC_LAYOUT_OK=1

  # If macOS rebuilt knowledgeC from scratch, row IDs start again and would
  # overwrite unrelated archived rows. Detect that (same Z_PK, different
  # event UUID), set the old archive aside, and start a new one.
  if [[ -e $KNOWLEDGE_DB ]]; then
    local clashes=$($SQLITE $KNOWLEDGE_DB "attach '$snap' as s; select count(*) from s.ZOBJECT n join main.ZOBJECT a on a.Z_PK = n.Z_PK where a.ZUUID is not n.ZUUID;" 2>>$LOG_FILE)
    if [[ $clashes != <-> ]]; then
      problem "could not compare knowledgeC with the archive (see logs/archive.log)"
      return 1
    elif (( clashes > 0 )); then
      local old=$DATA_DIR/knowledge-until-$(strftime '%Y-%m-%d-%H%M%S' $EPOCHSECONDS).sqlite
      mv $KNOWLEDGE_DB $old
      note "macOS rebuilt knowledgeC.db (row IDs started again; $clashes clashes). Earlier history is kept in data/${old:t}; a new data/knowledge.sqlite was started. Query both for the full history."
    fi
  fi

  # Build one transaction that, for every table in the snapshot, creates the
  # table or adds new columns as needed, then copies new and modified rows.
  # Apple's indexes are not copied: their UNIQUE constraints could make
  # INSERT OR REPLACE delete archived rows.
  local sql=$TMP_DIR/merge.sql t
  {
    print -r -- "ATTACH '$snap' AS s;"
    print -r -- "BEGIN;"
    for t in ${(f)"$($SQLITE $snap "select name from sqlite_master where type = 'table' and name not like 'sqlite_%' and name not in ('Z_PRIMARYKEY', 'Z_METADATA', 'Z_MODELCACHE') order by name")"}; do
      merge_table_sql $t
    done
    print -r -- "COMMIT;"
  } > $sql

  local out
  if ! out=$($SQLITE -bail $KNOWLEDGE_DB < $sql 2>>$LOG_FILE); then
    problem "merging knowledgeC into the archive failed and was rolled back (see logs/archive.log); the archive is unchanged"
    return 1
  fi

  # Each table printed "name|new|changed" before its insert.
  local line name new changed
  for line in ${(f)out}; do
    IFS='|' read -r name new changed <<< "$line"
    if [[ $new == skipped* ]]; then
      warn "knowledgeC table $name was not archived: it has no primary key"
      continue
    fi
    (( new + changed > 0 )) && logline "knowledgeC $name: $new new, $changed changed"
    if [[ $name == ZOBJECT ]]; then KC_NEW=$new; KC_CHANGED=$changed; fi
  done

  update_archive_extras $snap
}

# Prints the SQL that merges one snapshot table $1 into an archive: $2 the
# archive database (default knowledgeC's), $3 the snapshot (default knowledgeC's).
merge_table_sql() {
  local t=$1 db=${2:-$KNOWLEDGE_DB} snap=${3:-$KC_SNAPSHOT} col ctype pk exists=0
  local -a cols pkcols archive_cols
  [[ -e $db ]] && exists=$($SQLITE $db "select count(*) from sqlite_master where type = 'table' and name = '$t'")
  if [[ $exists == 0 ]]; then
    print -r -- "$($SQLITE $snap "select sql from sqlite_master where type = 'table' and name = '$t'");"
  else
    archive_cols=(${(f)"$($SQLITE $db "select name from pragma_table_info('$t')")"})
  fi
  while IFS='|' read -r col ctype pk; do
    cols+=($col)
    (( pk > 0 )) && pkcols+=($col)
    if [[ $exists != 0 ]] && (( ! ${archive_cols[(Ie)$col]} )); then
      print -r -- "ALTER TABLE main.\"$t\" ADD COLUMN \"$col\" $ctype;"
    fi
  done < <($SQLITE $snap "select name, type, pk from pragma_table_info('$t')")
  local list="\"${(j:", ":)cols}\""

  if [[ $pkcols == Z_PK ]] && (( ${cols[(Ie)Z_OPT]} )); then
    # Core Data entity table: Z_OPT goes up whenever Apple modifies a row.
    print -r -- "SELECT '$t', (SELECT count(*) FROM s.\"$t\" n WHERE NOT EXISTS (SELECT 1 FROM main.\"$t\" a WHERE a.Z_PK = n.Z_PK)), (SELECT count(*) FROM s.\"$t\" n JOIN main.\"$t\" a ON a.Z_PK = n.Z_PK WHERE a.Z_OPT IS NOT n.Z_OPT);"
    print -r -- "INSERT OR REPLACE INTO main.\"$t\" ($list) SELECT $list FROM s.\"$t\" n WHERE NOT EXISTS (SELECT 1 FROM main.\"$t\" a WHERE a.Z_PK = n.Z_PK AND a.Z_OPT IS n.Z_OPT);"
  elif (( ${#pkcols} )); then
    # Join table (e.g. Z_4EVENT): a row is either there or not.
    local pklist="\"${(j:", ":)pkcols}\""
    print -r -- "SELECT '$t', (SELECT count(*) FROM (SELECT $pklist FROM s.\"$t\" EXCEPT SELECT $pklist FROM main.\"$t\")), 0;"
    print -r -- "INSERT OR IGNORE INTO main.\"$t\" ($list) SELECT $list FROM s.\"$t\";"
  else
    print -r -- "SELECT '$t', 'skipped', 0;"
  fi
}

# Helper tables and the `timeline` view. Not part of the merge transaction, so
# a failure here (e.g. after a layout change) never blocks archiving.
update_archive_extras() {
  local snap=$1
  $SQLITE $KNOWLEDGE_DB >/dev/null 2>>$LOG_FILE <<SQL || warn "could not update the archive's helper tables or timeline view (the merge itself succeeded)"
ATTACH '$snap' AS s;
CREATE INDEX IF NOT EXISTS archive_object_by_stream_time ON ZOBJECT (ZSTREAMNAME, ZSTARTDATE);
-- Core Data entity numbers (Z_ENT) per macOS build, needed to read old rows
-- correctly if a future macOS renumbers entities.
CREATE TABLE IF NOT EXISTS archive_entity_map (macos_build TEXT, Z_ENT INTEGER, Z_NAME TEXT, Z_SUPER INTEGER, PRIMARY KEY (macos_build, Z_ENT));
INSERT OR IGNORE INTO archive_entity_map SELECT '$MACOS_BUILD', Z_ENT, Z_NAME, Z_SUPER FROM s.Z_PRIMARYKEY;
CREATE TABLE IF NOT EXISTS archive_model_metadata (macos_build TEXT PRIMARY KEY, Z_VERSION INTEGER, Z_UUID TEXT, Z_PLIST BLOB);
INSERT OR IGNORE INTO archive_model_metadata SELECT '$MACOS_BUILD', Z_VERSION, Z_UUID, Z_PLIST FROM s.Z_METADATA;
-- Readable events. Local time uses the offset recorded with each event, so
-- events abroad show the local time there. Events without a source device id
-- are taken to be from this Mac (true of /app/usage, checked 2026-11-03).
CREATE VIEW IF NOT EXISTS timeline AS
SELECT
  datetime(o.ZSTARTDATE + 978307200 + coalesce(o.ZSECONDSFROMGMT, 0), 'unixepoch') AS start_local,
  datetime(o.ZENDDATE + 978307200 + coalesce(o.ZSECONDSFROMGMT, 0), 'unixepoch') AS end_local,
  CAST(round(o.ZENDDATE - o.ZSTARTDATE) AS INTEGER) AS seconds,
  o.ZSTREAMNAME AS stream,
  coalesce(o.ZVALUESTRING, o.ZVALUEINTEGER, o.ZVALUEDOUBLE) AS value,
  m.Z_DKDIGITALHEALTHMETADATAKEY__WEBDOMAIN AS web_domain,
  src.ZBUNDLEID AS source_app,
  CASE WHEN src.ZDEVICEID IS NULL THEN 'this Mac'
       ELSE coalesce((SELECT p.ZMODEL FROM ZSYNCPEER p WHERE p.ZDEVICEID = src.ZDEVICEID AND p.ZMODEL IS NOT NULL LIMIT 1), src.ZDEVICEID)
  END AS device,
  o.ZSTARTDATE + 978307200 AS start_unix,
  o.Z_PK AS z_pk
FROM ZOBJECT o
LEFT JOIN ZSOURCE src ON src.Z_PK = o.ZSOURCE
LEFT JOIN ZSTRUCTUREDMETADATA m ON m.Z_PK = o.ZSTRUCTUREDMETADATA;
SQL
}

# --- Step 2b: call history -> data/callhistory.sqlite ----------------------------------
# The same method as knowledgeC (see step 2 in the header): Apple's tables, rows
# matched by Z_PK, a row Apple modified (Z_OPT changed) replaced, nothing deleted.
archive_callhistory() {
  if [[ ! -e $SRC_CALLHISTORY ]]; then
    warn "call history not found at $SRC_CALLHISTORY; no calls were archived this run"
    return 0
  fi
  local snap=$TMP_DIR/CallHistory.db
  if ! $SQLITE "file:${SRC_CALLHISTORY// /%20}?mode=ro" ".backup '$snap'" 2>>$LOG_FILE; then
    problem "could not read the call history (see logs/archive.log)"
    return 1
  fi
  CH_SNAPSHOT=$snap

  local -a required=(Z_PK Z_OPT ZUNIQUE_ID ZDATE ZDURATION ZADDRESS)
  local -a have=(${(f)"$($SQLITE $snap "select name from pragma_table_info('ZCALLRECORD')")"})
  local -a missing=(${required:|have})
  if (( ${#missing} )); then
    problem "call history layout changed on macOS $MACOS_VERSION: table ZCALLRECORD no longer has ${missing}. No calls were merged today; the off-site snapshots still keep them until this script is adapted."
    return 1
  fi

  # macOS rebuilt the call history (row IDs started again): set the old archive aside.
  if [[ -e $CALLS_DB ]]; then
    local clashes=$($SQLITE $CALLS_DB "attach '$snap' as s; select count(*) from s.ZCALLRECORD n join main.ZCALLRECORD a on a.Z_PK = n.Z_PK where a.ZUNIQUE_ID is not n.ZUNIQUE_ID;" 2>>$LOG_FILE)
    if [[ $clashes != <-> ]]; then
      problem "could not compare the call history with its archive (see logs/archive.log)"
      return 1
    elif (( clashes > 0 )); then
      local old=$DATA_DIR/callhistory-until-$(strftime '%Y-%m-%d-%H%M%S' $EPOCHSECONDS).sqlite
      mv $CALLS_DB $old
      note "macOS rebuilt its call history (row IDs started again; $clashes clashes). Earlier calls are kept in data/${old:t}; a new data/callhistory.sqlite was started. Query both."
    fi
  fi

  local sql=$TMP_DIR/merge-calls.sql t
  {
    print -r -- "ATTACH '$snap' AS s;"
    print -r -- "BEGIN;"
    for t in ${(f)"$($SQLITE $snap "select name from sqlite_master where type = 'table' and name not like 'sqlite_%' and name not in ('Z_PRIMARYKEY', 'Z_METADATA', 'Z_MODELCACHE') order by name")"}; do
      merge_table_sql $t $CALLS_DB $snap
    done
    print -r -- "COMMIT;"
  } > $sql

  local out
  if ! out=$($SQLITE -bail $CALLS_DB < $sql 2>>$LOG_FILE); then
    problem "merging the call history into its archive failed and was rolled back (see logs/archive.log); the archive is unchanged"
    return 1
  fi
  local line name new changed
  for line in ${(f)out}; do
    IFS='|' read -r name new changed <<< "$line"
    if [[ $new == skipped* ]]; then
      warn "call history table $name was not archived: it has no primary key"
      continue
    fi
    (( new + changed > 0 )) && logline "calls $name: $new new, $changed changed"
    if [[ $name == ZCALLRECORD ]]; then CH_NEW=$new; CH_CHANGED=$changed; fi
  done

  $SQLITE $CALLS_DB >/dev/null 2>>$LOG_FILE <<SQL || warn "could not update the call archive's index or calls view (the merge itself succeeded)"
CREATE INDEX IF NOT EXISTS archive_calls_by_date ON ZCALLRECORD (ZDATE);
CREATE VIEW IF NOT EXISTS calls AS
SELECT
  datetime(ZDATE + 978307200, 'unixepoch', 'localtime') AS start_local,
  CAST(round(ZDURATION) AS INTEGER) AS seconds,
  CASE WHEN ZORIGINATED = 1 THEN 'outgoing' ELSE 'incoming' END AS direction,
  ZANSWERED AS answered,
  ZSERVICE_PROVIDER AS service,
  ZCALLTYPE AS call_type,
  ZADDRESS AS address,
  ZNAME AS name,
  ZLOCATION AS number_location,
  ZUNIQUE_ID AS call_id,
  ZDATE + 978307200 AS start_unix,
  Z_PK AS z_pk
FROM ZCALLRECORD;
SQL
}

# --- Step 3b: Geofency -> data/geofency.sqlite -----------------------------------------
# The same method as the call history: Apple's Core Data layout (Geofency uses it too).
archive_geofency() {
  if [[ ! -e $SRC_GEOFENCY ]]; then
    warn "Geofency's database not found at $SRC_GEOFENCY; no places were archived this run"
    return 0
  fi
  local snap=$TMP_DIR/Geofency.db
  if ! $SQLITE "file:${SRC_GEOFENCY// /%20}?mode=ro" ".backup '$snap'" 2>>$LOG_FILE; then
    problem "could not read Geofency's database (see logs/archive.log)"
    return 1
  fi
  GF_SNAPSHOT=$snap
  local -a required=(Z_PK Z_OPT ZIDENTIFIER ZTIMESTAMPENTRY ZTIMESTAMPEXIT ZLOCATION)
  local -a have=(${(f)"$($SQLITE $snap "select name from pragma_table_info('ZSTAY')")"})
  local -a missing=(${required:|have})
  if (( ${#missing} )); then
    problem "Geofency's layout changed: table ZSTAY no longer has ${missing}. No places were merged today; the off-site snapshots still keep them."
    return 1
  fi
  if [[ -e $GEOFENCY_DB ]]; then
    local clashes=$($SQLITE $GEOFENCY_DB "attach '$snap' as s; select count(*) from s.ZSTAY n join main.ZSTAY a on a.Z_PK = n.Z_PK where a.ZIDENTIFIER is not n.ZIDENTIFIER;" 2>>$LOG_FILE)
    if [[ $clashes != <-> ]]; then
      problem "could not compare Geofency's database with its archive (see logs/archive.log)"
      return 1
    elif (( clashes > 0 )); then
      local old=$DATA_DIR/geofency-until-$(strftime '%Y-%m-%d-%H%M%S' $EPOCHSECONDS).sqlite
      mv $GEOFENCY_DB $old
      note "Geofency rebuilt its database (row IDs started again; $clashes clashes). Earlier places are kept in data/${old:t}; a new data/geofency.sqlite was started."
    fi
  fi
  local sql=$TMP_DIR/merge-geofency.sql t
  {
    print -r -- "ATTACH '$snap' AS s;"
    print -r -- "BEGIN;"
    for t in ${(f)"$($SQLITE $snap "select name from sqlite_master where type = 'table' and name not like 'sqlite_%' and name not in ('Z_PRIMARYKEY', 'Z_METADATA', 'Z_MODELCACHE') order by name")"}; do
      merge_table_sql $t $GEOFENCY_DB $snap
    done
    print -r -- "COMMIT;"
  } > $sql
  local out
  if ! out=$($SQLITE -bail $GEOFENCY_DB < $sql 2>>$LOG_FILE); then
    problem "merging Geofency's database into its archive failed and was rolled back (see logs/archive.log); the archive is unchanged"
    return 1
  fi
  local line name new changed
  for line in ${(f)out}; do
    IFS='|' read -r name new changed <<< "$line"
    [[ $new == skipped* ]] && { warn "Geofency table $name was not archived: it has no primary key"; continue }
    (( new + changed > 0 )) && logline "places $name: $new new, $changed changed"
    if [[ $name == ZSTAY ]]; then GF_NEW=$new; GF_CHANGED=$changed; fi
  done
  $SQLITE $GEOFENCY_DB >/dev/null 2>>$LOG_FILE <<SQL || warn "could not update the places archive's view (the merge itself succeeded)"
CREATE VIEW IF NOT EXISTS stays AS
SELECT
  datetime(s.ZTIMESTAMPENTRY + 978307200, 'unixepoch', 'localtime') AS entry_local,
  CASE WHEN s.ZTIMESTAMPEXIT < 3e10 THEN datetime(s.ZTIMESTAMPEXIT + 978307200, 'unixepoch', 'localtime') END AS exit_local,
  CASE WHEN s.ZTIMESTAMPEXIT < 3e10 THEN CAST(s.ZTIMESTAMPEXIT - s.ZTIMESTAMPENTRY AS INTEGER) END AS seconds,
  coalesce(l.ZDISPLAYNAME, l.ZNAME) AS place,
  l.ZLATITUDE AS latitude, l.ZLONGITUDE AS longitude,
  s.ZIDENTIFIER AS stay_id,
  s.ZTIMESTAMPENTRY + 978307200 AS entry_unix
FROM ZSTAY s LEFT JOIN ZLOCATION l ON l.Z_PK = s.ZLOCATION;
SQL
}

# --- Step 3: Biome -> data/biome/ ----------------------------------------------------
archive_biome() {
  local stream src f rel dst smtime dmtime kept
  local -a files
  for stream in $BIOME_STREAMS; do
    src=$SRC_BIOME/$stream
    if [[ ! -d $src ]]; then
      if [[ $stream == App.InFocus ]]; then
        problem "Biome stream App.InFocus is gone from $SRC_BIOME; macOS $MACOS_VERSION may have renamed or moved it. It holds the iPhone/iPad app history."
      else
        warn "Biome stream $stream not found (renamed or removed by macOS?)"
      fi
      continue
    fi
    files=(${(f)"$(find $src -type f ! -name lock 2>/dev/null)"})
    for f in $files; do
      rel=${f#$SRC_BIOME/}
      dst=$BIOME_MIRROR/$rel.gz
      # Segment files have a fixed size, so the modification time is the only
      # sign of change. It is read before copying: if macOS writes during the
      # copy, the source ends up newer than the copy and the next run recopies.
      smtime=$(stat -f %m $f)
      if [[ -e $dst ]]; then
        dmtime=$(stat -f %m $dst)
        [[ $smtime == $dmtime ]] && continue
        # Segments are appended to for a while, then left alone. A rewrite
        # long after that (e.g. macOS deleting events) could remove history,
        # so keep the copy we had.
        if (( smtime - dmtime > REWRITE_LIMIT_DAYS * 86400 )); then
          kept=$BIOME_VERSIONS/$(today)/$rel.gz
          mkdir -p ${kept:h} && mv $dst $kept && (( BIOME_KEPT++ ))
        fi
        (( BIOME_CHANGED++ ))
      else
        (( BIOME_NEW++ ))
      fi
      mkdir -p ${dst:h}
      if gzip -6 -c $f > $dst.partial 2>>$LOG_FILE &&
         touch -t $(strftime '%Y%m%d%H%M.%S' $smtime) $dst.partial && mv $dst.partial $dst; then
        :
      else
        rm -f $dst.partial
        warn "could not copy Biome file $rel"
      fi
    done
  done
  logline "Biome: $BIOME_NEW new, $BIOME_CHANGED updated, $BIOME_KEPT old copies kept"
}

# --- Step 4: are both sources still being written? -------------------------------------
# Both record each app switch on this Mac, so they should never drift apart by
# days. If both stop together the Mac was simply not used.
check_freshness() {
  (( KC_LAYOUT_OK )) || return 0
  local kc=$($SQLITE $KC_SNAPSHOT "select cast(max(ZCREATIONDATE) + 978307200 as integer) from ZOBJECT where ZSTREAMNAME = '/app/usage'" 2>>$LOG_FILE)
  local -a newest=($SRC_BIOME/App.InFocus/local/*(N.om[1]))
  if [[ $kc != <-> ]] || (( ! ${#newest} )); then
    warn "freshness cross-check skipped: no recent /app/usage or App.InFocus data"
    return 0
  fi
  local bio=$(stat -f %m $newest[1])
  local gap=$(( kc > bio ? kc - bio : bio - kc ))
  if (( gap > FRESHNESS_LIMIT_DAYS * 86400 )); then
    local stale="Biome App.InFocus"
    (( kc < bio )) && stale="knowledgeC /app/usage"
    problem "$stale has stopped receiving new events: its newest is $(( gap / 86400 )) days older than the other source's. macOS may have moved or replaced it."
  fi
}

# --- Step 5: off-site copy in iCloud Drive ------------------------------------------------
offsite_backup() {
  if [[ -z $OFFSITE_DIR ]]; then
    logline "off-site copy disabled"
    return 0
  fi
  if [[ ! -d ${OFFSITE_DIR:h} ]]; then
    warn "iCloud Drive not found at ${OFFSITE_DIR:h}, so no off-site copy was made. Is iCloud Drive on?"
    return 0
  fi
  mkdir -p $OFFSITE_DIR/{knowledgeC,biome,safari,callhistory,geofency,latest}
  [[ -e $OFFSITE_DIR/README.txt ]] && grep -q 'geofency/' $OFFSITE_DIR/README.txt || write_offsite_readme

  # Rolling copy of everything archived so far; each one replaces the last.
  if [[ -e $KNOWLEDGE_DB ]] && due offsite_latest $LATEST_EVERY_DAYS; then
    if snapshot_sqlite $KNOWLEDGE_DB $OFFSITE_DIR/latest/knowledge-latest.sqlite.gz &&
       { [[ ! -e $CALLS_DB ]] || snapshot_sqlite $CALLS_DB $OFFSITE_DIR/latest/callhistory-latest.sqlite.gz } &&
       { [[ ! -e $GEOFENCY_DB ]] || snapshot_sqlite $GEOFENCY_DB $OFFSITE_DIR/latest/geofency-latest.sqlite.gz }; then
      state_set offsite_latest $EPOCHSECONDS; OFFSITE_DONE+=("latest copy")
    else
      warn "off-site rolling copy of the archive failed"
    fi
  fi

  if [[ -n $GF_SNAPSHOT ]] && due offsite_geofency $SNAPSHOT_EVERY_DAYS; then
    if snapshot_sqlite $GF_SNAPSHOT $OFFSITE_DIR/geofency/Geofency-$(today).db.gz; then
      state_set offsite_geofency $EPOCHSECONDS; OFFSITE_DONE+=(places)
    else
      warn "off-site Geofency snapshot failed"
    fi
  fi

  if [[ -n $CH_SNAPSHOT ]] && due offsite_callhistory $SNAPSHOT_EVERY_DAYS; then
    if snapshot_sqlite $CH_SNAPSHOT $OFFSITE_DIR/callhistory/CallHistory-$(today).db.gz; then
      state_set offsite_callhistory $EPOCHSECONDS; OFFSITE_DONE+=(calls)
    else
      warn "off-site call history snapshot failed"
    fi
  fi

  if [[ -n $KC_SNAPSHOT ]] && due offsite_knowledgec $SNAPSHOT_EVERY_DAYS; then
    if snapshot_sqlite $KC_SNAPSHOT $OFFSITE_DIR/knowledgeC/knowledgeC-$(today).db.gz; then
      state_set offsite_knowledgec $EPOCHSECONDS; OFFSITE_DONE+=(knowledgeC)
    else
      warn "off-site knowledgeC snapshot failed"
    fi
  fi

  # Biome copies written locally since the last backup, found by change time
  # (ctime), which is set when this script writes a file. They are already
  # gzipped, so the tar is not compressed again.
  if due offsite_biome $SNAPSHOT_EVERY_DAYS; then
    local marker=$STATE_DIR/offsite_biome.marker out=$OFFSITE_DIR/biome/biome-$(today).tar
    local -a newer=()
    [[ -e $marker ]] && newer=(-cnewer state/offsite_biome.marker)
    touch $marker.next
    local -a files=(${(f)"$(cd $DATA_DIR && find biome biome-versions -type f -name '*.gz' $newer 2>/dev/null)"})
    if (( ! ${#files} )) || { print -rl -- $files | tar -C $DATA_DIR --no-mac-metadata -cf $out.partial -T - 2>>$LOG_FILE && mv $out.partial $out }; then
      mv $marker.next $marker; state_set offsite_biome $EPOCHSECONDS; OFFSITE_DONE+=("Biome (${#files} files)")
    else
      rm -f $out.partial $marker.next
      warn "off-site Biome backup failed"
    fi
  fi

  if [[ -r $SRC_SAFARI ]] && due offsite_safari $SAFARI_SNAPSHOT_EVERY_DAYS; then
    local safari=$TMP_DIR/History.db
    if $SQLITE "file:${SRC_SAFARI// /%20}?mode=ro" ".backup '$safari'" 2>>$LOG_FILE &&
       snapshot_sqlite $safari $OFFSITE_DIR/safari/History-$(today).db.gz; then
      state_set offsite_safari $EPOCHSECONDS; OFFSITE_DONE+=(Safari)
    else
      warn "off-site Safari history snapshot failed"
    fi
  fi
}

# $1 = a consistent SQLite copy, $2 = destination .db.gz (written atomically).
snapshot_sqlite() {
  local compact=$TMP_DIR/compact.db
  rm -f $compact
  $SQLITE $1 "VACUUM INTO '$compact'" 2>>$LOG_FILE &&
    gzip -6 -c $compact > $2.partial && mv $2.partial $2 && rm -f $compact
}

write_offsite_readme() {
  cat > $OFFSITE_DIR/README.txt <<EOF
Activity Archive: off-site copies

Written by $ARCHIVE_DIR/archive.sh (read its header for the full story).
The main archive lives on the Mac; this folder keeps a copy off it.

knowledgeC/  knowledgeC.db snapshots, every 14 days. Each covers the ~28 days
             macOS kept at that moment, so together they cover everything.
             gunzip, then open with sqlite3.
biome/       .tar of the (gzipped) Biome copies that changed since the
             previous backup. To rebuild data/biome/, extract all of them in
             date order: tar -xf biome-YYYY-MM-DD.tar -C <activity-archive>/data
safari/      Safari History.db snapshots, every 28 days.
latest/      the grown archives themselves (knowledge-latest.sqlite.gz,
             callhistory-latest.sqlite.gz, geofency-latest.sqlite.gz), replaced every day: the
             quickest restore. gunzip into <activity-archive>/data/.
callhistory/ CallHistory.storedata snapshots (every call macOS still had),
             every 14 days. gunzip, then open with sqlite3 (table ZCALLRECORD).
geofency/    Geofency.sqlite snapshots (places visited), every 14 days (table ZSTAY).

To rebuild data/knowledge.sqlite from these snapshots, point
ACTIVITY_ARCHIVE_SRC_KNOWLEDGEC at each unzipped snapshot in date order and
run archive.sh with ACTIVITY_ARCHIVE_OFFSITE_DIR= (empty).
EOF
}

# --- Step 6: report ------------------------------------------------------------------
finish() {
  local run_state=OK line
  (( ${#WARNINGS} )) && run_state="OK with warnings"
  (( ${#PROBLEMS} )) && run_state=BROKEN

  local verified="the version this script was verified on"
  [[ $MACOS_BUILD != $VERIFIED_MACOS_BUILD ]] && verified="script verified on $VERIFIED_MACOS_VERSION ($VERIFIED_MACOS_BUILD) on $VERIFIED_DATE"

  if (( ${#PROBLEMS} )); then
    local since=$(state_get broken_since "")
    [[ -z $since ]] && { since=$EPOCHSECONDS; state_set broken_since $since }
    local changed_at=$(state_get macos_changed_at 0)
    {
      print -r -- "ACTIVITY ARCHIVE IS NOT WORKING (first seen $(strftime '%Y-%m-%d %H:%M' $since), last checked $(strftime '%Y-%m-%d %H:%M' $EPOCHSECONDS))"
      print
      for line in $PROBLEMS; do print -r -- "- $line"; done
      if (( EPOCHSECONDS - changed_at < 14 * 86400 )); then
        print
        print -r -- "macOS was updated to $MACOS_VERSION ($MACOS_BUILD) on $(strftime '%Y-%m-%d' $changed_at), shortly before this. An Apple change is the likely cause."
      fi
      print
      print -r -- "macOS deletes activity history after about 28 days, so anything not archived"
      print -r -- "within 28 days of happening is lost. Fix this within about 3 weeks."
      print
      print -r -- "To fix: open an AI coding agent (e.g. Claude Code) in $ARCHIVE_DIR and say:"
      print -r -- "\"The activity archive is broken. Read archive.sh, ALERT.txt and logs/archive.log and fix it.\""
    } > $ALERT_FILE
    notify "${PROBLEMS[1]}"
    if (( NOTIFY && EPOCHSECONDS - since >= DESKTOP_ALERT_AFTER_DAYS * 86400 )) && [[ -d ${DESKTOP_ALERT:h} ]]; then
      cp $ALERT_FILE $DESKTOP_ALERT
    fi
  else
    rm -f $ALERT_FILE $STATE_DIR/broken_since
    [[ -e $DESKTOP_ALERT ]] && rm -f $DESKTOP_ALERT
    state_set last_success $EPOCHSECONDS
    state_set last_good_build $MACOS_BUILD
  fi

  local kc_summary="not read this run" first last total
  if [[ -e $KNOWLEDGE_DB ]]; then
    IFS='|' read -r total first last <<< "$($SQLITE $KNOWLEDGE_DB "select count(*), date(min(case when ZSTARTDATE > 0 then ZSTARTDATE end) + 978307200, 'unixepoch'), date(max(ZSTARTDATE) + 978307200, 'unixepoch') from ZOBJECT" 2>/dev/null)"
    kc_summary="$KC_NEW new, $KC_CHANGED changed this run; $total events, $first to $last, $(du -h $KNOWLEDGE_DB | awk '{print $1}')"
  fi
  local ch_summary="not read this run"
  if [[ -e $CALLS_DB ]]; then
    IFS='|' read -r total first last <<< "$($SQLITE $CALLS_DB "select count(*), date(min(ZDATE) + 978307200, 'unixepoch'), date(max(ZDATE) + 978307200, 'unixepoch') from ZCALLRECORD" 2>/dev/null)"
    ch_summary="$CH_NEW new, $CH_CHANGED changed this run; $total calls, $first to $last, $(du -h $CALLS_DB | awk '{print $1}')"
  fi
  local gf_summary="not read this run"
  if [[ -e $GEOFENCY_DB ]]; then
    IFS='|' read -r total first last <<< "$($SQLITE $GEOFENCY_DB "select count(*), date(min(ZTIMESTAMPENTRY) + 978307200, 'unixepoch'), date(max(ZTIMESTAMPENTRY) + 978307200, 'unixepoch') from ZSTAY" 2>/dev/null)"
    gf_summary="$GF_NEW new, $GF_CHANGED changed this run; $total visits, $first to $last, $(du -h $GEOFENCY_DB | awk '{print $1}')"
  fi
  local biome_size=$(du -sh $BIOME_MIRROR 2>/dev/null | awk '{print $1}')
  local last_success=$(state_get last_success "")
  [[ -n $last_success ]] && last_success=$(strftime '%Y-%m-%d %H:%M' $last_success) || last_success=never
  {
    print -r -- "Activity Archive status (rewritten at the end of every run; see archive.sh)"
    print
    print -r -- "Last run:      $(strftime '%Y-%m-%d %H:%M:%S %z' $EPOCHSECONDS)  $run_state"
    print -r -- "Last success:  $last_success"
    print -r -- "macOS:         $MACOS_VERSION ($MACOS_BUILD); $verified"
    print -r -- "knowledgeC:    $kc_summary"
    print -r -- "Calls:         $ch_summary"
    print -r -- "Places:        $gf_summary"
    print -r -- "Biome:         $BIOME_NEW new files, $BIOME_CHANGED updated, $BIOME_KEPT old copies kept; ${biome_size:-0B} on disk"
    print -r -- "Off-site:      ${${(j:, :)OFFSITE_DONE}:-nothing due this run}; latest copy $(state_date offsite_latest); last knowledgeC $(state_date offsite_knowledgec), calls $(state_date offsite_callhistory), places $(state_date offsite_geofency), Biome $(state_date offsite_biome), Safari $(state_date offsite_safari)"
    local -a older=($DATA_DIR/knowledge-until-*.sqlite(N:t) $DATA_DIR/callhistory-until-*.sqlite(N:t) $DATA_DIR/geofency-until-*.sqlite(N:t))
    (( ${#older} )) && print -r -- "Older archives: ${(j:, :)older} in data/ (macOS rebuilt knowledgeC; query these too)"
    for line in $PROBLEMS; do print -r -- "PROBLEM:       $line"; done
    for line in $WARNINGS; do print -r -- "Warning:       $line"; done
    for line in $NOTES;    do print -r -- "Note:          $line"; done
  } > $STATUS_FILE

  [[ -e $RUNS_FILE ]] || print -r -- "date	macos_build	result	kc_new	kc_changed	biome_new	biome_changed	biome_kept	seconds	calls_new	calls_changed" > $RUNS_FILE
  # v3 added the two calls columns at the end; older lines simply lack them.
  [[ $(head -1 $RUNS_FILE) == *calls_new* ]] || sed -i '' '1s/$/	calls_new	calls_changed/' $RUNS_FILE
  print -r -- "$(strftime '%Y-%m-%d %H:%M' $RUN_STARTED)	$MACOS_BUILD	$run_state	$KC_NEW	$KC_CHANGED	$BIOME_NEW	$BIOME_CHANGED	$BIOME_KEPT	$(( EPOCHSECONDS - RUN_STARTED ))	$CH_NEW	$CH_CHANGED" >> $RUNS_FILE
  logline "=== run finished: $run_state"

  # Keep the detailed log from growing without bound.
  if (( $(stat -f %z $LOG_FILE) > 2000000 )); then
    tail -n 5000 $LOG_FILE > $LOG_FILE.tmp && mv $LOG_FILE.tmp $LOG_FILE
  fi
}

state_date() { local v=$(state_get $1 ""); if [[ -n $v ]]; then strftime '%Y-%m-%d' $v; else print -r -- never; fi }

# --- Main ---------------------------------------------------------------------------
main() {
  mkdir -p $DATA_DIR $STATE_DIR $LOG_DIR $BIOME_MIRROR
  acquire_lock
  TMP_DIR=$(mktemp -d "${TMPDIR:-/tmp}/activity-archive.XXXXXX")
  logline "=== run started (script v$SCRIPT_VERSION, pid $$)"
  check_macos
  if check_access; then
    archive_knowledgec
    archive_callhistory
    archive_geofency
    archive_biome
    check_freshness
    offsite_backup
  fi
  finish
  (( ${#PROBLEMS} == 0 ))
}

# Set here, not inside main: a zsh EXIT trap set in a function fires when that
# function returns.
trap cleanup EXIT
trap 'exit 130' INT TERM
main "$@"
