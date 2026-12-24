import Foundation
import ImageIO
import CryptoKit

struct Edit: Codable, Equatable {
    var point: Point?
    var anchor: Date?
    var turns = 0
    var estimated = false
    var manualTime: Date?
    var captureTime: Date? { manualTime ?? (point == nil ? nil : anchor) }
    var changed: Bool { point != nil || turns != 0 || manualTime != nil }
}

enum JPEG {
    static func properties(_ data: Data) throws -> (Int, Point?) {
        guard let source = CGImageSourceCreateWithData(data as CFData,nil),
              CGImageSourceGetType(source) as String? == "public.jpeg",
              let props = CGImageSourceCopyPropertiesAtIndex(source,0,nil) as? [String:Any] else {
            throw Problem("Cannot read this JPEG.")
        }
        let orientation = props["Orientation"] as? Int ?? 1
        return (orientation,position(props))
    }

    static func metadata(_ file:URL) -> (point:Point?,date:String?) {
        guard let source = CGImageSourceCreateWithURL(file as CFURL,nil),
              let props = CGImageSourceCopyPropertiesAtIndex(source,0,nil) as? [String:Any] else { return (nil,nil) }
        let exif = props["{Exif}"] as? [String:Any]
        let date = exif?["DateTimeOriginal"] as? String
        let offset = exif?["OffsetTimeOriginal"] as? String ?? ""
        return (position(props),date.map { $0 + (offset.isEmpty ? "" : " "+offset) })
    }

    private static func position(_ props:[String:Any]) -> Point? {
        guard let gps = props["{GPS}"] as? [String:Any], let x = gps["Latitude"] as? Double, let y = gps["Longitude"] as? Double else { return nil }
        let point = Point(lat:gps["LatitudeRef"] as? String == "S" ? -x : x,lon:gps["LongitudeRef"] as? String == "W" ? -y : y)
        return point.valid ? point : nil
    }

    static func captureDate(_ label:String,zone:TimeZone) -> Date? {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier:"en_US_POSIX")
        formatter.timeZone = zone
        formatter.dateFormat = label.count == 19 ? "yyyy:MM:dd HH:mm:ss" : "yyyy:MM:dd HH:mm:ss xxx"
        return formatter.date(from:label)
    }

    static func captureFields(_ time: Date, zone: TimeZone) -> (date:String,offset:String) {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier:"en_US_POSIX")
        formatter.timeZone = zone
        formatter.dateFormat = "yyyy:MM:dd HH:mm:ss"
        let date = formatter.string(from:time)
        formatter.dateFormat = "xxx"
        return (date,formatter.string(from:time))
    }

    // Replace only the EXIF APP1 segment. Preserve compressed image data and all
    // other markers byte for byte. Existing TIFF data stays at its original offsets.
    static func edited(_ data: Data, _ edit: Edit, captureZone: TimeZone? = nil) throws -> Data {
        guard edit.changed else { return data }
        let original = try properties(data)
        let bad = Problem("Unsupported JPEG or malformed EXIF. The original was left untouched.")
        guard data.starts(with:[255,216]), (1...8).contains(original.0) else { throw bad }
        let magic: [UInt8] = [69,120,105,102,0,0]
        var cursor = 2, insert = 2, old: Range<Int>?
        var b: [UInt8] = [73,73,42,0,8,0,0,0,0,0,0,0,0,0]
        while cursor + 4 <= data.count {
            guard data[cursor] == 255 else { throw bad }
            if data[cursor+1] == 255 { cursor += 1; continue }
            let code = data[cursor+1]
            if code == 218 || code == 217 { break }
            let len = Int(data[cursor+2])*256 + Int(data[cursor+3])
            let next = cursor + len + 2
            guard len >= 2, next <= data.count else { throw bad }
            if code == 224 && cursor == 2 { insert = next }
            if code == 225 && data[cursor+4..<next].starts(with:magic) {
                guard old == nil else { throw bad }
                old = cursor..<next
                b = Array(data[cursor+10..<next])
            }
            cursor = next
        }
        let le = b.starts(with:[73,73,42,0])
        guard b.count >= 8, le || b.starts(with:[77,77,0,42]) else { throw bad }
        func read(_ p:Int,_ n:Int,from source:[UInt8]? = nil) -> Int {
            let buffer = source ?? b
            var v = 0
            for i in 0..<n { v = (v << 8) | Int(buffer[p+(le ? n-i-1 : i)]) }
            return v
        }
        func bytes(_ num:Int,_ n:Int = 4) -> [UInt8] {
            (0..<n).map { UInt8(truncatingIfNeeded: num >> (8*(le ? $0 : n-1-$0))) }
        }
        func entry(_ tag:Int,_ type:Int,_ count:Int,_ value:[UInt8]) -> [UInt8] {
            bytes(tag,2) + bytes(type,2) + bytes(count) + value
        }
        func directory(_ start:Int) throws -> (entries:[Int:[UInt8]],next:Int) {
            guard start >= 8, start+2 <= b.count else { throw bad }
            let count = read(start,2), end = start+2+count*12
            guard end+4 <= b.count else { throw bad }
            var entries = [Int:[UInt8]]()
            for i in 0..<count {
                let at = start+2+i*12
                entries[read(at,2)] = Array(b[at..<at+12])
            }
            return (entries,read(end,4))
        }
        func appendDirectory(_ entries:[Int:[UInt8]],next:Int) {
            b += bytes(entries.count,2)
            for tag in entries.keys.sorted() { b += entries[tag]! }
            b += bytes(next)
        }
        let rootOffset = read(4,4)
        let root = try directory(rootOffset)
        // Reuse only slots written by FrameTrail. An external TIFF modification
        // invalidates the footer, so unknown metadata always stays in place.
        let marker = Array("FT01".utf8)
        let footer = b.count - 44
        var gpsSlot = 0, dateSlot = 0
        if footer == rootOffset + 6 + 12*root.entries.count,
           b[footer...].starts(with:marker),
           b.suffix(32).elementsEqual(SHA256.hash(data:Data(b.dropLast(32)))) {
            gpsSlot = read(footer+4,4)
            dateSlot = read(footer+8,4)
            guard (gpsSlot == 0 || (gpsSlot >= 8 && gpsSlot+114 <= rootOffset)),
                  (dateSlot == 0 || (dateSlot >= 8 && dateSlot+28 <= rootOffset)) else { throw bad }
            b.removeSubrange(rootOffset...)
        }
        var entries = root.entries
        var orient = original.0
        for _ in 0..<((edit.turns%4+4)%4) { orient = [0,6,7,8,5,2,3,4,1][orient] }
        entries[274] = entry(274,3,1,bytes(orient,2)+[0,0])
        if b.count%2 != 0 { b.append(0) }
        if let p = edit.point {
            guard p.valid else { throw bad }
            let offset = gpsSlot == 0 ? b.count : gpsSlot
            let start = b.count
            entries[34853] = entry(34853,4,1,bytes(offset))
            let rationals = offset+2+5*12+4
            b += bytes(5,2)
            b += entry(0,1,4,[2,3,0,0])
            b += entry(1,2,2,[p.lat < 0 ? 83:78,0,0,0])
            b += entry(2,5,3,bytes(rationals))
            b += entry(3,2,2,[p.lon < 0 ? 87:69,0,0,0])
            b += entry(4,5,3,bytes(rationals+24))
            b += bytes(0)
            for x in [p.lat,p.lon] {
                let v = Int((abs(x)*36000000).rounded())
                b += bytes(v/36000000) + bytes(1)
                b += bytes(v/600000%60) + bytes(1)
                b += bytes(v%600000) + bytes(10000)
            }
            if gpsSlot != 0 {
                let block = Array(b[start...])
                b.removeSubrange(start...)
                b.replaceSubrange(gpsSlot..<gpsSlot+block.count,with:block)
            }
            gpsSlot = offset
        }
        var expected: (date:String,offset:String)?
        if let zone = captureZone, let time = edit.captureTime {
            let fields = captureFields(time,zone:zone)
            expected = fields
            let dateBytes = Array(fields.date.utf8)+[0]
            let offsetBytes = Array(fields.offset.utf8)+[0,0]
            guard dateBytes.count == 20, offsetBytes.count == 8 else { throw bad }
            if dateSlot != 0 {
                b.replaceSubrange(dateSlot..<dateSlot+28,with:dateBytes+offsetBytes)
            } else {
                var exif = [Int:[UInt8]]()
                if let pointer = entries[0x8769] {
                    guard Array(pointer[2..<8]) == bytes(4,2)+bytes(1) else { throw bad }
                    exif = try directory(read(8,4,from:pointer)).entries
                }
                dateSlot = b.count
                exif[0x9291] = nil // Discard stale SubSecTimeOriginal.
                exif[0x9003] = entry(0x9003,2,20,bytes(dateSlot))
                exif[0x9011] = entry(0x9011,2,7,bytes(dateSlot+20))
                b += dateBytes + offsetBytes
                entries[0x8769] = entry(0x8769,4,1,bytes(b.count))
                appendDirectory(exif,next:0)
            }
        }
        b.replaceSubrange(4..<8,with:bytes(b.count))
        appendDirectory(entries,next:edit.turns == 0 ? root.next : 0)
        b += marker + bytes(gpsSlot) + bytes(dateSlot)
        b += SHA256.hash(data:Data(b))
        let length = b.count+8
        guard length <= 65535 else { throw Problem("The JPEG's EXIF block is too large to extend safely.") }
        var out = data
        let header: [UInt8] = [255,225,UInt8(length/256),UInt8(length%256)]
        out.replaceSubrange(old ?? insert..<insert,with:header+magic+b)
        let check = try properties(out)
        guard check.0 == orient else { throw bad }
        if let p = edit.point ?? original.1 {
            guard let actual = check.1, actual.distance(p) < 1 else { throw bad }
        }
        if let expected {
            guard let src = CGImageSourceCreateWithData(out as CFData,nil),
                  let props = CGImageSourceCopyPropertiesAtIndex(src,0,nil) as? [String:Any],
                  let exif = props["{Exif}"] as? [String:Any],
                  exif["DateTimeOriginal"] as? String == expected.date,
                  exif["OffsetTimeOriginal"] as? String == expected.offset else { throw bad }
        }
        return out
    }
}
