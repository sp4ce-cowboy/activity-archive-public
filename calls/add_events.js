// Add events to a calendar from a JSON file (used by calls_to_calendar.py).
//   osascript -l JavaScript add_events.js CALENDAR FILE.json
// FILE holds [{id, title, start, end, notes}] with start/end in Unix milliseconds.
// Reports "done <id>" on stderr after each event, so the caller knows what was added
// even if a later one fails.
ObjC.import("Foundation");
function run(argv) {
  const [calName, path] = argv;
  const C = Application("Calendar");
  const cal = C.calendars.whose({ name: calName })();
  if (!cal.length) throw new Error("no calendar named " + calName);
  const text = $.NSString.stringWithContentsOfFileEncodingError(path, $.NSUTF8StringEncoding, null).js;
  const items = JSON.parse(text);
  for (const e of items) {
    const props = { summary: e.title, startDate: new Date(e.start), endDate: new Date(e.end), description: e.notes };
    if (e.location) props.location = e.location;  // text only: scripting can't set map coordinates
    cal[0].events.push(C.Event(props));
    console.log("done " + e.id);
  }
  return String(items.length);
}
