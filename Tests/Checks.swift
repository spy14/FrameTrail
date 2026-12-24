import AppKit
import ImageIO

func fixtureJPEG(_ frame:Int) throws -> Data {
    let width = 520, height = 340
    let ctx = CGContext(data:nil,width:width,height:height,bitsPerComponent:8,bytesPerRow:0,space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGImageAlphaInfo.noneSkipLast.rawValue)!
    ctx.setFillColor(red:0.18,green:0.28,blue:0.42,alpha:1)
    ctx.fill(CGRect(x:0,y:0,width:width,height:height))
    ctx.setFillColor(red:0.9,green:0.6,blue:0.2,alpha:1)
    ctx.fillEllipse(in:CGRect(x:frame*23,y:170,width:110,height:110))
    let out = NSMutableData()
    let destination = CGImageDestinationCreateWithData(out,"public.jpeg" as CFString,1,nil)!
    let metadata: [String:Any] = frame == 1 ? [:] : ["{TIFF}":["Make":"FrameTrail test"],"{Exif}":["DateTimeOriginal":"2026:12:20 10:45:00"]]
    CGImageDestinationAddImage(destination,ctx.makeImage()!,metadata as CFDictionary)
    guard CGImageDestinationFinalize(destination) else { throw Problem("Fixture failure") }
    return out as Data
}

@main struct Checks {
    @MainActor static func main() throws {
        let json = """
        [{"startTime":"2026-10-25T02:00:00.000Z","timelinePath":[{"point":"geo:35.0,135.0","durationMinutesOffsetFromStartTime":"3"},{"point":"geo:35.01,135.02","durationMinutesOffsetFromStartTime":"8"}]},
        {"startTime":"2026-10-25T12:00:00+09:00","endTime":"2026-10-25T12:45:00+09:00","visit":{"topCandidate":{"placeLocation":"geo:35.01,135.025"}}}]
        """
        let route = try Timeline.parse(Data(json.utf8))
        precondition(route.count==4 && route[1].time.timeIntervalSince(route[0].time)==300 && route[2].stop)
        let android = """
        {"semanticSegments":[{"timelinePath":[{"point":"35.0°, 135.0°","time":"2026-10-25T12:00:00+09:00"}]}]}
        """
        let alt = try Timeline.parse(Data(android.utf8))
        precondition(alt[0].point == route[0].point)
        precondition(Timeline.estimate(index:2,count:5,track:route,anchors:[1:route[0].time,3:route[2].time]) == 1)
        precondition(Timeline.estimate(index:2,count:5,track:route,anchors:[1:route[2].time,3:route[0].time]) == nil)
        print("Timeline and ordering checks passed")
        let root = URL(fileURLWithPath:FileManager.default.currentDirectoryPath).appendingPathComponent("trial-"+UUID().uuidString)
        try FileManager.default.createDirectory(at:root,withIntermediateDirectories:true)
        defer { try? FileManager.default.removeItem(at:root) }
        let points = [Point(lat:35.681236,lon:139.767125),Point(lat:-33.85678,lon:-70.654321),Point(lat:0,lon:0)]
        for n in [10,1,2,11,3,4,5,6,7,8,9] {
            let input = try fixtureJPEG(n)
            try input.write(to:root.appendingPathComponent("Scan \(n).JPG"))
            for k in 0..<4 {
                let edit = Edit(point:points[n%3],turns:k)
                let result = try JPEG.edited(input,edit)
                let info = try JPEG.properties(result)
                precondition(info.0 == [1,6,3,8][k] && info.1!.distance(edit.point!) < 0.1)
                let sos = Data([255,218])
                precondition(input.suffix(from:input.range(of:sos)!.lowerBound) == result.suffix(from:result.range(of:sos)!.lowerBound))
                let again = try JPEG.edited(result,Edit(turns:1))
                let after = try JPEG.properties(again)
                precondition(after.0 == [6,3,8,1][k] && after.1!.distance(edit.point!) < 0.1)
                if n != 1 {
                    let src = CGImageSourceCreateWithData(again as CFData,nil)!
                    let dict = CGImageSourceCopyPropertiesAtIndex(src,0,nil)! as NSDictionary
                    precondition((dict["{Exif}"] as? NSDictionary)?["DateTimeOriginal"] as? String == "2026:12:20 10:45:00")
                }
            }
        }
        print("44 JPEG write and re-edit checks passed, including original scan date and unchanged JPEG payload")
        let tokyo = TimeZone(identifier:"Asia/Tokyo")!
        let timed = Edit(point:points[0],anchor:route[0].time)
        func exifFields(_ data:Data) -> NSDictionary {
            let source = CGImageSourceCreateWithData(data as CFData,nil)!
            let props = CGImageSourceCopyPropertiesAtIndex(source,0,nil)! as NSDictionary
            return props["{Exif}"] as? NSDictionary ?? [:]
        }
        for n in [1,2] {
            let scan = try fixtureJPEG(n)
            let dated = try JPEG.edited(scan,timed,captureZone:tokyo)
            let fields = exifFields(dated)
            precondition(fields["DateTimeOriginal"] as? String == "2026:10:25 11:03:00")
            precondition(fields["OffsetTimeOriginal"] as? String == "+09:00")
            let unchanged = try JPEG.edited(dated,Edit(point:points[1]),captureZone:tokyo)
            precondition(exifFields(unchanged).isEqual(fields))
            let optedOut = try JPEG.edited(scan,timed)
            precondition(exifFields(optedOut).isEqual(exifFields(scan)))
        }
        print("EXIF capture dates, offsets, unlinked pins and opt-out passed")
        var roll = try Roll.open(root)
        precondition(roll.files[1].lastPathComponent == "Scan 2.JPG")
        let file = roll.files[1], original = try Data(contentsOf:file)
        roll.state.zone = tokyo.identifier
        roll.state.edits[file.lastPathComponent] = Edit(point:points[0],anchor:timed.anchor,turns:1)
        let output = try roll.export(parent:root,mode:.copies) { _ in }
        let readBack = try Data(contentsOf:file)
        let tagged = try Data(contentsOf:output.appendingPathComponent(file.lastPathComponent))
        precondition(exifFields(tagged)["DateTimeOriginal"] as? String == "2026:10:25 11:03:00")
        precondition(readBack == original && tagged != original)
        let backup = try roll.export(parent:root,mode:.withBackup) { _ in }
        let restored = try Data(contentsOf:backup.appendingPathComponent(file.lastPathComponent))
        let inPlace = try Data(contentsOf:file)
        precondition(restored == original && inPlace == tagged)
        try restored.write(to:file,options:.atomic)
        print("Folder ordering, export, backup and restore checks passed")
        var pending = try Roll.open(root)
        pending.state = roll.state
        let contents = try FileManager.default.contentsOfDirectory(atPath:root.path).sorted()
        let untouched = try Data(contentsOf:pending.files[0])
        let target = try pending.export(parent:root,mode:.withoutBackup) { _ in }
        let after = try FileManager.default.contentsOfDirectory(atPath:root.path).sorted()
        let updated = try Data(contentsOf:file)
        let other = try Data(contentsOf:pending.files[0])
        precondition(target == root && contents == after && updated == tagged && other == untouched)
        try original.write(to:file,options:.atomic)
        pending = try Roll.open(root)
        pending.state = roll.state
        var conflict = false
        do {
            _ = try pending.export(parent:root,mode:.withoutBackup) { i in
                if i == 2 { try! untouched.write(to:file,options:.atomic) }
            }
        } catch { conflict = error.localizedDescription.contains("changed outside FrameTrail") }
        let external = try Data(contentsOf:file)
        let remaining = try FileManager.default.contentsOfDirectory(atPath:root.path).sorted()
        precondition(conflict && external == untouched && remaining == contents)
        try original.write(to:file,options:.atomic)
        print("Direct update without backup, conflict detection and cleanup passed")
        let session = Session()
        session.load([root])
        session.timeline = route
        session.setZone("Asia/Tokyo")
        session.updateRange(route[0].time,route[0].time)
        precondition(session.track.count == 4)
        session.scrub(0)
        session.confirm()
        session.rotate(-1)
        precondition(session.index == 1 && session.edit.turns == 3)
        session.undo()
        precondition(session.edit.turns == 0)
        session.go(10)
        session.scrub(3)
        session.confirm()
        session.go(5)
        precondition(session.cursor == 2)
        session.place(route[1].point)
        session.confirm()
        session.repeatLast()
        precondition(session.index == 7)
        session.go(6)
        precondition(session.edit.point == route[1].point)
        session.setZone("Europe/Budapest")
        precondition(session.track.count == 4)
        session.reverseOrder()
        precondition(session.index == 0 && session.file == roll.files.last && session.cursor == 3)
        session.go(4)
        precondition(session.edit.point == route[1].point)
        let reopened = try Roll.open(root)
        precondition(reopened.files == Array(roll.files.reversed()) && reopened.state.index == 4)
        session.undo()
        precondition(session.file == roll.files[6] && session.edit.point == nil)
        session.reverseOrder()
        precondition(session.roll?.files == roll.files && session.file == roll.files.first)
        print("Reverse order, draft restoration and undo passed")
        UserDefaults.standard.removeObject(forKey:roll.key)
        print("Roll navigation, route estimates, time zones, manual pins, repeat and undo passed")
        try checkProjects(root,route,tokyo)
        try checkManualTime(root,route,tokyo)
    }

    @MainActor static func checkManualTime(_ root:URL,_ route:[Sample],_ zone:TimeZone) throws {
        let folder = root.appendingPathComponent("Manual",isDirectory:true)
        try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:false)
        let a = folder.appendingPathComponent("1.jpg")
        let b = folder.appendingPathComponent("2.jpg")
        try fixtureJPEG(1).write(to:a)
        try JPEG.edited(fixtureJPEG(2),Edit(point:route[0].point)).write(to:b)
        let s = Session()
        s.load([folder])
        s.setZone(zone.identifier)
        let date = JPEG.captureDate("2025:03:04 01:02:03",zone:zone)!
        s.setManualTime(date)
        precondition(s.modified && s.edit.point == nil && s.edit.anchor == nil)
        s.setManualTime(nil)
        precondition(!s.modified)
        s.undo()
        s.go(1)
        let gps = s.edit.point
        s.setManualTime(date)
        precondition(s.edit.point == gps && gps != nil && s.roll!.state.edits["2.jpg"]!.point == nil)
        s.load([folder])
        precondition(s.edit.manualTime == date && s.edit.point == gps)
        var r = s.roll!
        _ = try r.export(parent:folder,mode:.withoutBackup,writeDates:false) { _ in }
        try r.finishUpdate()
        try r.save()
        let expected = "2025:03:04 01:02:03 +09:00"
        precondition(JPEG.metadata(a).date == expected && JPEG.metadata(a).point == nil)
        precondition(JPEG.metadata(b).date == expected && JPEG.metadata(b).point == gps)
        s.load([folder])
        precondition(s.initialCaptureTime == date && !s.modified)
        s.timeline = route
        s.updateRange(route[0].time,route[0].time)
        s.go(0)
        s.scrub(1)
        s.setManualTime(date)
        s.confirm()
        s.go(0)
        precondition(s.edit.anchor == route[1].time && s.edit.captureTime == date)
        let output = try s.roll!.export(parent:folder,mode:.copies) { _ in }
        let copy = JPEG.metadata(output.appendingPathComponent("1.jpg"))
        precondition(copy.date == expected && copy.point!.distance(route[1].point) < 0.1)
        s.setManualTime(nil)
        precondition(s.edit.captureTime == route[1].time)
        s.reset()
        precondition(!s.modified && s.edit.point == nil && s.initialCaptureTime == date)
        print("Manual dates, saved GPS, draft restoration, undo, route overrides and EXIF offsets passed")
    }

    @MainActor static func checkProjects(_ root:URL,_ route:[Sample],_ zone:TimeZone) throws {
        let fm = FileManager.default
        let folder = root.appendingPathComponent("Project",isDirectory:true)
        try fm.createDirectory(at:folder,withIntermediateDirectories:false)
        let a = folder.appendingPathComponent("1.jpg")
        let b = folder.appendingPathComponent("2.jpg")
        let original = try fixtureJPEG(1)
        try original.write(to:a)
        try fixtureJPEG(2).write(to:b)
        var legacy = try Roll.open(folder)
        legacy.state.edits["2.jpg"] = Edit(turns:1)
        legacy.state.savedStamps = legacy.stamps
        legacy.state.index = 1
        UserDefaults.standard.set(try JSONEncoder().encode(legacy.state),forKey:legacy.key)
        let s = Session()
        s.load([folder])
        precondition(s.error == nil && s.index == 1 && s.edit.turns == 1)
        precondition(fm.fileExists(atPath:legacy.project.path) && UserDefaults.standard.data(forKey:legacy.key) == nil)
        s.reset()
        s.timeline = route
        s.setZone(zone.identifier)
        s.updateRange(route[0].time,route[0].time)
        s.go(0)
        s.scrub(0)
        s.confirm()
        let bStamp = try FileStamp(b)
        var saved = try Roll.open(folder)
        _ = try saved.export(parent:folder,mode:.withoutBackup) { _ in }
        try saved.finishUpdate()
        try saved.save()
        let untouched = try FileStamp(b)
        precondition(untouched == bStamp && saved.state.edits.isEmpty)
        s.load([folder])
        s.go(0)
        precondition(s.confirmed && !s.modified && s.cursor == 0 && s.roll?.captureLabels["1.jpg"] != nil)
        s.confirm()
        precondition(s.roll!.state.edits.isEmpty)
        s.go(0)
        s.rotate(1)
        precondition(s.modified && s.roll!.state.edits["1.jpg"]?.point == nil)
        s.scrub(1)
        s.confirm()
        s.go(0)
        s.reset()
        precondition(!s.modified && s.cursor == 0 && s.edit.turns == 0)
        s.undo()
        precondition(s.modified && s.cursor == 1 && s.edit.turns == 1)
        let moved = root.appendingPathComponent("Moved",isDirectory:true)
        try fm.moveItem(at:folder,to:moved)
        try original.write(to:moved.appendingPathComponent("0.jpg"))
        let reopened = try Roll.open(moved)
        precondition(reopened.state.index == 1 && reopened.current("1.jpg").anchor == route[1].time)
        precondition(reopened.saved["1.jpg"]?.anchor == route[0].time)
        let target = moved.appendingPathComponent("1.jpg")
        var data = try Data(contentsOf:target)
        let size = data.count
        for i in 0..<50 {
            let sample = route[i%route.count]
            let edit = i%3 == 0 ? Edit(turns:1) : Edit(point:sample.point,anchor:sample.time)
            data = try JPEG.edited(data,edit,captureZone:zone)
            precondition(data.count == size)
        }
        try data.write(to:target,options:.atomic)
        let external = try Roll.open(moved)
        precondition(external.warning != nil && external.state.edits.isEmpty && external.saved["1.jpg"]?.anchor == nil)
        precondition(external.saved["1.jpg"]?.point != nil)
        var stale = reopened
        try Data("invalid".utf8).write(to:stale.project)
        do {
            stale.state.index = 0
            try stale.save()
            preconditionFailure("Overwrote an external project change")
        } catch { precondition(error.localizedDescription.contains("project changed")) }
        do {
            _ = try Roll.open(moved)
            preconditionFailure("Accepted a damaged project")
        } catch { precondition(error.localizedDescription.contains("Cannot read")) }
        print("Migration, saved metadata, reset, undo, moving rolls, repeated edits and external changes passed")
    }
}
