// Fast writer for calls_to_calendar.py: the same JSON as add_events.js, through EventKit.
// Build: swiftc -O calls/add_events.swift -o bin/add_events   (from ~/Local/activity-archive)
// Run:   add_events CALENDAR FILE.json   (prints "done <id>" on stderr as each batch commits)
// Needs Calendar access for the process that runs it (granted to Claude Code's sessions on
// 2026-11-12); under launchd the JXA writer is used instead.
import CoreLocation
import EventKit
import Foundation

let args = CommandLine.arguments
guard args.count == 3 else { FileHandle.standardError.write("usage: add_events CALENDAR FILE.json\n".data(using: .utf8)!); exit(2) }
let store = EKEventStore()
guard let cal = store.calendars(for: .event).first(where: { $0.title == args[1] }) else {
    FileHandle.standardError.write("no calendar named \(args[1])\n".data(using: .utf8)!); exit(1)
}
if args[2] == "--clear" {  // remove every event in this calendar (only the calls calendar uses this)
    let from = Date(timeIntervalSince1970: 946684800), to = Date(timeIntervalSince1970: 4102444800)  // 2000 → 2100
    var removed = 0, cursor = from
    while cursor < to {  // EventKit searches at most four years at a time
        let next = min(cursor.addingTimeInterval(3 * 365 * 86400), to)
        for e in store.events(matching: store.predicateForEvents(withStart: cursor, end: next, calendars: [cal])) {
            try store.remove(e, span: .thisEvent, commit: false); removed += 1
        }
        cursor = next
    }
    try store.commit()
    print(removed)
    exit(0)
}
struct Item: Decodable { let id: String; let title: String; let start: Double; let end: Double; let notes: String
    let location: String?; let lat: Double?; let lon: Double? }  // optional: the event's location, shown on a map
let items = try JSONDecoder().decode([Item].self, from: Data(contentsOf: URL(fileURLWithPath: args[2])))
var pending: [String] = []
func commit() throws {
    try store.commit()
    for id in pending { FileHandle.standardError.write("done \(id)\n".data(using: .utf8)!) }
    pending.removeAll()
}
for it in items {
    let e = EKEvent(eventStore: store)
    e.calendar = cal
    e.title = it.title
    e.startDate = Date(timeIntervalSince1970: it.start / 1000)
    e.endDate = Date(timeIntervalSince1970: it.end / 1000)
    e.notes = it.notes
    if let loc = it.location {
        e.location = loc
        if let la = it.lat, let lo = it.lon {
            let place = EKStructuredLocation(title: loc)
            place.geoLocation = CLLocation(latitude: la, longitude: lo)
            e.structuredLocation = place
        }
    }
    try store.save(e, span: .thisEvent, commit: false)
    pending.append(it.id)
    if pending.count >= 50 { try commit() }
}
try commit()
print(items.count)
