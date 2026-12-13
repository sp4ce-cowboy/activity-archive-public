// Reverse-geocode coordinates for import_geofency.py (Apple's geocoder; needs the network).
// Build: swiftc -O places/geocode.swift -o bin/geocode   (from ~/Local/activity-archive)
// Run:   geocode IN.json OUT.json   IN = [[lat, lon], ...]; OUT = {"lat,lon": {name, poi, street, area, postal, city, country}}
// One request a little over a second apart, as Apple's geocoder rate-limits.
import CoreLocation
import Foundation
let args = CommandLine.arguments
let points = try JSONDecoder().decode([[Double]].self, from: Data(contentsOf: URL(fileURLWithPath: args[1])))
var out: [String: [String: String]] = [:]
let geocoder = CLGeocoder()
for p in points {
    let key = String(format: "%.5f,%.5f", p[0], p[1])
    var finished = false
    geocoder.reverseGeocodeLocation(CLLocation(latitude: p[0], longitude: p[1])) { places, error in
        if let pl = places?.first {
            let d: [String: String?] = ["name": pl.name, "poi": pl.areasOfInterest?.first,
                "street": [pl.subThoroughfare, pl.thoroughfare].compactMap { $0 }.joined(separator: " "),
                "area": pl.subLocality, "postal": pl.postalCode, "city": pl.locality, "country": pl.country]
            out[key] = d.compactMapValues { $0 }.filter { !$0.value.isEmpty }
        } else {
            out[key] = ["error": error?.localizedDescription ?? "no result"]
        }
        finished = true
    }
    while !finished { RunLoop.current.run(until: Date().addingTimeInterval(0.05)) }
    Thread.sleep(forTimeInterval: 1.2)
}
try JSONSerialization.data(withJSONObject: out, options: [.prettyPrinted, .sortedKeys]).write(to: URL(fileURLWithPath: args[2]))
