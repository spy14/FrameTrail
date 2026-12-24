import Foundation
import CoreLocation

struct Point: Codable, Equatable {
    let lat: Double
    let lon: Double
    var coordinate: CLLocationCoordinate2D { .init(latitude: lat, longitude: lon) }
    var valid: Bool { CLLocationCoordinate2DIsValid(coordinate) }
    var label: String { String(format: "%.5f, %.5f", lat, lon) }
    func distance(_ p: Point) -> Double {
        CLLocation(latitude: lat, longitude: lon).distance(from: CLLocation(latitude:p.lat,longitude:p.lon))
    }
}

struct Sample: Codable, Equatable {
    let time: Date
    let point: Point
    var stop = false
}

struct Problem: LocalizedError {
    var errorDescription: String?
    init(_ text: String) { errorDescription = text }
}

enum Timeline {
    typealias Object = [String:Any]
    static func parse(_ data: Data) throws -> [Sample] {
        let root = try JSONSerialization.jsonObject(with: data)
        let object = root as? Object
        let rows = root as? [Object] ?? object?["semanticSegments"] as? [Object] ?? object?["locations"] as? [Object] ?? []
        let normal = ISO8601DateFormatter()
        let fraction = ISO8601DateFormatter()
        fraction.formatOptions = [.withInternetDateTime,.withFractionalSeconds]
        func number(_ a: Any?) -> Double? {
            if let n = a as? NSNumber { return n.doubleValue }
            if let s = a as? String { return Double(s.trimmingCharacters(in:.whitespaces)) }
            return nil
        }
        func date(_ a: Any?) -> Date? {
            guard let s = a as? String else { return nil }
            return s.contains(".") ? fraction.date(from:s) : normal.date(from:s)
        }
        func coordinate(_ a: Any?) -> Point? {
            if let dict = a as? Object {
                if let x = number(dict["latitudeE7"]), let y = number(dict["longitudeE7"]) {
                    return Point(lat:x/1e7,lon:y/1e7)
                }
                return coordinate(dict["latLng"] ?? dict["point"])
            }
            guard let s = a as? String else { return nil }
            let parts = s.replacingOccurrences(of:"geo:",with:"").replacingOccurrences(of:"°",with:"").split(separator:",")
            guard parts.count >= 2, let x = number(String(parts[0])), let y = number(String(parts[1])) else { return nil }
            return Point(lat:x,lon:y)
        }
        var values = [Sample]()
        func add(_ t: Date?, _ value: Any?, _ stop: Bool = false) {
            if let t, t.timeIntervalSince1970.isFinite, abs(t.timeIntervalSince1970) < 1e11, let p = coordinate(value), p.valid {
                values.append(Sample(time:t,point:p,stop:stop))
            }
        }
        for row in rows {
            let start = date(row["startTime"]), end = date(row["endTime"])
            if let path = row["timelinePath"] as? [Object] {
                for item in path {
                    var t = date(item["time"])
                    if t == nil, let offset = number(item["durationMinutesOffsetFromStartTime"]) {
                        t = start?.addingTimeInterval(offset*60)
                    }
                    add(t,item["point"])
                }
            }
            if let visit = row["visit"] as? Object, let candidate = visit["topCandidate"] as? Object {
                let p = candidate["placeLocation"]
                add(start,p,true)
                add(end,p,true)
            }
            if let a = row["activity"] as? Object {
                add(start,a["start"])
                add(end,a["end"])
            }
            if row["latitudeE7"] != nil {
                let t = date(row["timestamp"]) ?? number(row["timestampMs"]).map { Date(timeIntervalSince1970:$0/1000) }
                add(t,row)
            }
        }
        guard !values.isEmpty else { throw Problem("No dated route points found. Choose the JSON file from Google Maps → Settings → Location & Privacy → Export Timeline data.") }
        values.sort { $0.time < $1.time }
        var out = [Sample]()
        for v in values {
            if let last = out.last, last.time == v.time, last.point == v.point {
                if v.stop { out[out.count-1] = v }
            } else { out.append(v) }
        }
        return out
    }

    // Only confirmed, time-linked frames bound a guess. Never invent a coordinate
    // between measured positions or use file dates as capture times.
    static func estimate(index: Int, count: Int, track: [Sample], anchors: [Int:Date]) -> Int? {
        guard !track.isEmpty, count > 0 else { return nil }
        var left = (0,0), right = (count-1,track.count-1)
        for (frame,time) in anchors {
            guard let n = track.firstIndex(where: { $0.time == time }) else { continue }
            if frame < index && frame >= left.0 { left = (frame,n) }
            if frame > index && frame <= right.0 { right = (frame,n) }
        }
        guard right.1 >= left.1 else { return nil }
        let fraction = Double(index-left.0)/Double(max(1,right.0-left.0))
        return left.1 + Int((Double(right.1-left.1)*fraction).rounded())
    }
}
