import AppKit
import SwiftUI
import UniformTypeIdentifiers
import MapKit
import CryptoKit

enum SaveMode {
    case copies, withBackup, withoutBackup
}

struct RouteLink: Codable {
    let time: Date
    let estimated: Bool
}

struct RollState: Codable {
    var selectedName: String?
    var links: [String:RouteLink]?
    var edits = [String:Edit]()
    var savedStamps = [String:FileStamp]()
    var index = 0
    var reversedOrder: Bool? // Older drafts omit this flag.
    var first: Date?
    var last: Date?
    var zone = TimeZone.current.identifier
}
struct FileStamp: Codable, Equatable {
    let size: Int?
    let modified: Date?
    init(_ url: URL) throws {
        let v = try url.resourceValues(forKeys:[.fileSizeKey,.contentModificationDateKey])
        size = v.fileSize
        modified = v.contentModificationDate
    }
}
struct Roll {
    let folder: URL
    var files: [URL]
    var state: RollState
    var stamps: [String:FileStamp]
    var saved = [String:Edit]()
    var captureLabels = [String:String]()
    var warning: String?
    private var projectData: Data?
    var key: String { "roll:" + folder.path }
    var project: URL { folder.appendingPathComponent(".frametrail.json") }

    // Draft rotations are relative to the JPEG. A nil draft point leaves EXIF GPS alone.
    func current(_ name:String) -> Edit {
        let value = state.edits[name] ?? Edit()
        if value.point == nil, var base = saved[name] {
            base.turns = value.turns
            base.manualTime = value.manualTime
            return base
        }
        return value
    }

    static func open(_ folder: URL) throws -> Roll {
        let fm = FileManager.default
        let files = try fm.contentsOfDirectory(at:folder,includingPropertiesForKeys:[.isRegularFileKey],options:.skipsHiddenFiles)
            .filter { ["jpg","jpeg"].contains($0.pathExtension.lowercased()) && (try? $0.resourceValues(forKeys:[.isRegularFileKey]).isRegularFile) == true }
            .sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
        guard !files.isEmpty else { throw Problem("No JPEGs directly inside \(folder.lastPathComponent). Choose a roll folder containing .jpg or .jpeg files.") }
        let stamps = try Dictionary(uniqueKeysWithValues: files.map { ($0.lastPathComponent,try FileStamp($0)) })
        var roll = Roll(folder:folder,files:files,state:RollState(),stamps:stamps)
        if fm.fileExists(atPath:roll.project.path) {
            let data = try Data(contentsOf:roll.project)
            guard let state = try? JSONDecoder().decode(RollState.self,from:data) else {
                throw Problem("Cannot read \(roll.project.path). Move the project file aside to open just the JPEGs.")
            }
            roll.state = state
            roll.projectData = data
        } else if let data = UserDefaults.standard.data(forKey:roll.key),
                  let legacy = try? JSONDecoder().decode(RollState.self,from:data) {
            roll.state = legacy
        }
        if roll.state.reversedOrder == true { roll.files.reverse() }
        let selected = roll.files.firstIndex { $0.lastPathComponent == roll.state.selectedName }
        roll.state.index = selected ?? min(max(roll.state.index,0),files.count-1)
        let stale = roll.state.savedStamps.filter { stamps[$0.key] != $0.value }
        roll.state.edits = roll.state.edits.filter {
            stamps[$0.key] != nil && roll.state.savedStamps[$0.key] == stamps[$0.key]
                && (0...3).contains($0.value.turns) && $0.value.point?.valid != false
        }
        roll.state.links = roll.state.links?.filter { stamps[$0.key] != nil && roll.state.savedStamps[$0.key] == stamps[$0.key] }
        if !stale.isEmpty {
            roll.warning = "Changed or missing files were skipped when restoring drafts and route links: " + stale.keys.sorted().joined(separator:", ")
        }
        for file in files { roll.readMetadata(file) }
        return roll
    }

    mutating func readMetadata(_ file:URL) {
        let name = file.lastPathComponent
        let metadata = JPEG.metadata(file)
        captureLabels[name] = metadata.date
        let link = state.links?[name]
        saved[name] = metadata.point.map { Edit(point:$0,anchor:link?.time,estimated:link?.estimated ?? false) }
    }

    func checkProject() throws {
        let disk = FileManager.default.fileExists(atPath:project.path) ? try Data(contentsOf:project) : nil
        guard disk == projectData else { throw Problem("The project changed outside FrameTrail. Reopen this folder before editing.") }
    }

    mutating func save() throws {
        state.selectedName = files[state.index].lastPathComponent
        state.savedStamps = stamps.filter { state.edits[$0.key] != nil || state.links?[$0.key] != nil }
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        let data = try encoder.encode(state)
        guard data != projectData else { return }
        try checkProject()
        try data.write(to:project,options:.atomic)
        projectData = data
        UserDefaults.standard.removeObject(forKey:key)
    }

    mutating func finishUpdate() throws {
        var links = state.links ?? [:]
        for file in files {
            let name = file.lastPathComponent
            guard let edit = state.edits[name] else { continue }
            if edit.point != nil {
                links[name] = edit.anchor.map { RouteLink(time:$0,estimated:edit.estimated) }
            }
            stamps[name] = try FileStamp(URL(fileURLWithPath:file.path))
        }
        state.links = links
        for file in files where state.edits[file.lastPathComponent] != nil { readMetadata(file) }
        state.edits.removeAll()
    }

    // A fresh directory prevents collisions. Prepare all files before replacing originals.
    func export(parent: URL, mode: SaveMode, writeDates: Bool = true, progress: (Int)->Void) throws -> URL {
        try checkProject()
        let zone = TimeZone(identifier:state.zone) ?? .current
        let fm = FileManager.default
        let dest: URL
        if mode == .withoutBackup {
            dest = folder
        } else {
            let date = DateFormatter()
            date.dateFormat = "yyyy-MM-dd HH.mm.ss"
            let label = mode == .withBackup ? "FrameTrail Originals" : folder.lastPathComponent + " • Tagged"
            dest = parent.appendingPathComponent(label+" "+date.string(from:Date()),isDirectory:true)
            try fm.createDirectory(at:dest,withIntermediateDirectories:false)
        }
        let staging = dest.appendingPathComponent(".prepared-\(UUID().uuidString)",isDirectory:true)
        if mode != .copies { try fm.createDirectory(at:staging,withIntermediateDirectories:false) }
        defer {
            if mode != .copies { try? fm.removeItem(at:staging) }
        }
        var changed = [(URL,SHA256.Digest)]()
        for (i,file) in files.enumerated() {
            do {
                try autoreleasepool {
                    let name = file.lastPathComponent
                    let edit = state.edits[name] ?? Edit()
                    if edit.changed {
                        guard try FileStamp(URL(fileURLWithPath:file.path)) == stamps[name] else { throw Problem("The file changed on disk. Reopen this roll before saving.") }
                        let data = try Data(contentsOf:file)
                        let out = try JPEG.edited(data,edit,captureZone:writeDates || edit.manualTime != nil ? zone : nil)
                        if mode != .copies && out == data { return }
                        if mode == .withBackup { try fm.copyItem(at:file,to:dest.appendingPathComponent(name)) }
                        try out.write(to:(mode == .copies ? dest : staging).appendingPathComponent(name),options:.withoutOverwriting)
                        if mode != .copies { changed.append((file,SHA256.hash(data:data))) }
                    } else if mode == .copies { try fm.copyItem(at:file,to:dest.appendingPathComponent(name)) }
                }
            } catch {
                let detail = mode == .withoutBackup ? "" : " Partial output is in \(dest.path)."
                throw Problem("\(file.lastPathComponent) • \(error.localizedDescription)\nSource files unchanged.\(detail)")
            }
            progress(i+1)
        }
        if !changed.isEmpty { try checkProject() }
        for (file,digest) in changed {
            let name = file.lastPathComponent
            do {
                let data = try Data(contentsOf:staging.appendingPathComponent(name))
                if mode == .withBackup {
                    guard try SHA256.hash(data:Data(contentsOf:dest.appendingPathComponent(name))) == digest else {
                        throw Problem("Backup does not match the original.")
                    }
                }
                guard try SHA256.hash(data:Data(contentsOf:file)) == digest else {
                    throw Problem("File was changed outside FrameTrail.")
                }
                try data.write(to:file,options:.atomic)
            } catch {
                let recovery = mode == .withBackup ? "Restore from \(dest.path) before retrying." : "No backup was made. Check the roll before retrying."
                throw Problem("Stopped at \(name). Some files may already be updated. \(recovery) \(error.localizedDescription)")
            }
        }
        return dest
    }
}

func preview(_ url: URL, pixels:Int) -> NSImage? {
    guard let src = CGImageSourceCreateWithURL(url as CFURL,nil) else { return nil }
    let opts = [kCGImageSourceCreateThumbnailFromImageAlways:true,
                kCGImageSourceCreateThumbnailWithTransform:true,
                kCGImageSourceThumbnailMaxPixelSize:pixels,
                kCGImageSourceShouldCacheImmediately:true] as CFDictionary
    guard let cg = CGImageSourceCreateThumbnailAtIndex(src,0,opts) else { return nil }
    return NSImage(cgImage:cg,size:NSSize(width:cg.width,height:cg.height))
}

@MainActor final class Session: ObservableObject {
    @Published var rolls = [Roll]()
    @Published var active = 0
    @Published var timeline = [Sample]()
    @Published var source = ""
    @Published var track = [Sample]()
    @Published var cursor: Int?
    @Published var pin: Point?
    @Published var adjusted = false
    @Published var busy: String?
    @Published var error: String?
    @Published var revision = 0
    @Published var fit = 0
    @Published var focus = 0
    @Published var history = [(Int,Edit)]()
    @Published var showReview = false
    var roll: Roll? { rolls.indices.contains(active) ? rolls[active] : nil }
    var index: Int { roll?.state.index ?? 0 }
    var file: URL? { roll?.files[index] }
    var name: String { file?.lastPathComponent ?? "" }
    var edit: Edit { roll?.current(name) ?? Edit() }
    var modified: Bool { roll?.state.edits[name] != nil }
    func persist() {
        do { try rolls[active].save() }
        catch { self.error = "Could not save .frametrail.json. " + error.localizedDescription }
    }
    var suggestion: Sample? { cursor.flatMap { track.indices.contains($0) ? track[$0] : nil } }
    var selected: Point? { pin ?? suggestion?.point }
    var confirmed: Bool { selected != nil && selected == edit.point }
    var zone: TimeZone { TimeZone(identifier:roll?.state.zone ?? "") ?? .current }
    var cal: Calendar { var c = Calendar(identifier:.gregorian); c.timeZone = zone; return c }
    var first: Date { roll?.state.first ?? timeline.last?.time ?? Date() }
    var last: Date { roll?.state.last ?? first }
    func timeLabel(_ date: Date) -> String {
        let d = DateFormatter()
        d.timeZone = zone
        d.dateFormat = "MMM d  ·  HH:mm"
        return d.string(from:date)
    }
    func pickRolls() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = true
        panel.prompt = "Open rolls"
        if panel.runModal() == .OK { load(panel.urls) }
    }
    func load(_ urls:[URL]) {
        var next: Int?
        for url in urls {
            do {
                let new = try Roll.open(url)
                if let warning = new.warning { error = warning }
                if let i = rolls.firstIndex(where: { $0.folder == url }) {
                    rolls[i] = new
                    revision += 1
                    next = next ?? i
                    continue
                }
                next = next ?? rolls.count
                rolls.append(new)
            } catch { self.error = error.localizedDescription }
        }
        if let next { switchRoll(next) }
    }
    func switchRoll(_ n:Int) {
        active = n
        history.removeAll()
        filter()
    }
    func reverseOrder() {
        guard var r = roll, r.files.count > 1 else { return }
        r.files.reverse()
        r.state.reversedOrder = r.state.reversedOrder != true
        history = history.map { (r.files.count-1-$0.0,$0.1) }
        rolls[active] = r
        go(0)
    }
    func pickTimeline() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        panel.prompt = "Load Timeline"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        busy = "Reading Timeline…"
        Task {
            do {
                timeline = try await Task.detached(priority:.userInitiated) { try Timeline.parse(Data(contentsOf:url)) }.value
                source = url.lastPathComponent
                filter()
            } catch { self.error = error.localizedDescription }
            busy = nil
        }
    }
    func updateRange(_ a:Date, _ b:Date) {
        guard roll != nil else { return }
        rolls[active].state.first = a
        rolls[active].state.last = max(a,b)
        filter()
    }
    func setZone(_ id:String) {
        let old = cal, a = first, b = last
        rolls[active].state.zone = id
        if timeline.isEmpty && roll?.state.first == nil { persist(); return }
        func sameDay(_ d: Date) -> Date { cal.date(from:old.dateComponents([.year,.month,.day],from:d)) ?? d }
        updateRange(sameDay(a),sameDay(b))
    }
    func filter() {
        if let r = roll, !timeline.isEmpty, r.state.first == nil {
            rolls[active].state.first = first
            rolls[active].state.last = first
        }
        let lo = cal.startOfDay(for:first), hi = cal.date(byAdding:.day,value:1,to:cal.startOfDay(for:last)) ?? last
        track = timeline.filter { $0.time >= lo && $0.time < hi }
        fit += 1
        go(index)
    }
    func go(_ n:Int) {
        guard let r = roll, r.files.indices.contains(n) else { return }
        rolls[active].state.index = n
        persist()
        pin = edit.point
        adjusted = !edit.estimated && edit.point != nil
        cursor = nil
        if let t = edit.anchor, let k = track.firstIndex(where: { $0.time == t }) { cursor = k }
        if pin == nil {
            var anchors = [Int:Date]()
            for (i,f) in r.files.enumerated() {
                let e = r.current(f.lastPathComponent)
                if !e.estimated { anchors[i] = e.anchor }
            }
            cursor = Timeline.estimate(index:n,count:r.files.count,track:track,anchors:anchors)
        }
    }
    func scrub(_ n:Int) {
        guard track.indices.contains(n) else { return }
        pin = nil
        adjusted = true
        cursor = n
        focus += 1
    }
    func place(_ p:Point) {
        pin = p
        adjusted = true
        // A click near the route links to that sample. For repeat visits use
        // the scrubber first so the closest occurrence wins a spatial tie.
        let preferred = cursor ?? 0
        var best = Double.infinity
        cursor = nil
        let location = CLLocation(latitude:p.lat,longitude:p.lon)
        for (i,s) in track.enumerated() {
            let distance = CLLocation(latitude:s.point.lat,longitude:s.point.lon).distance(from:location)
            let score = distance + min(30,Double(abs(preferred-i))*0.1)
            if distance <= 300 && score < best { best = score; cursor = i }
        }
    }
    func change(_ value:Edit,record:Bool = true) {
        guard let f = file else { return }
        if record && value != edit { history.append((index,edit)) }
        let base = rolls[active].saved[f.lastPathComponent] ?? Edit()
        var location = value
        location.turns = 0
        location.manualTime = nil
        if let point = location.point, let saved = base.point, point.distance(saved) < 0.01 {
            location.point = saved
        }
        let delta = location == base ? Edit(turns:value.turns,manualTime:value.manualTime) : value
        rolls[active].state.edits[f.lastPathComponent] = delta.changed ? delta : nil
        persist()
    }
    var initialCaptureTime: Date {
        if let manual = edit.manualTime { return manual }
        if let label = roll?.captureLabels[name], let saved = JPEG.captureDate(label,zone:zone),
           roll?.state.edits[name]?.point == nil { return saved }
        return edit.anchor ?? suggestion?.time ?? first
    }
    func setManualTime(_ date:Date?) {
        var value = edit
        value.manualTime = date.map { Date(timeIntervalSince1970:floor($0.timeIntervalSince1970)) }
        change(value)
    }
    func confirm() {
        guard let point = selected, file != nil else { return }
        var e = edit
        // GPS rationals are rounded when written to EXIF.
        let samePoint = e.point.map { $0.distance(point) < 0.01 } ?? false
        if !samePoint || (suggestion != nil && suggestion?.time != e.anchor) {
            e.point = point
            e.anchor = suggestion?.time
            e.estimated = !adjusted
            change(e)
        }
        if index+1 < (roll?.files.count ?? 0) { go(index+1) }
        else { go(index) }
    }
    func repeatLast() {
        guard let r = roll, index > 0 else { return }
        for f in r.files.prefix(index).reversed() {
            let e = r.current(f.lastPathComponent)
            if let p = e.point {
                pin = p
                adjusted = true
                cursor = track.firstIndex { $0.time == e.anchor }
                confirm()
                return
            }
        }
        error = "Confirm an earlier frame first."
    }
    func rotate(_ delta:Int) { var e = edit; e.turns = (e.turns+delta+4)%4; change(e) }
    func reset() { change(roll?.saved[name] ?? Edit()); go(index) }
    func undo() {
        if let (n,old) = history.popLast() { go(n); change(old,record:false); go(n) }
    }
    func write(mode: SaveMode, writeDates: Bool) {
        guard let r = roll else { return }
        var destination = r.folder
        if mode == .copies {
            let panel = NSOpenPanel()
            panel.canChooseDirectories = true
            panel.canChooseFiles = false
            panel.canCreateDirectories = true
            panel.prompt = "Export here"
            panel.message = "A new folder will contain the complete roll, including any unedited frames."
            if panel.runModal() != .OK { return }
            guard let url = panel.url else { return }
            destination = url
        }
        showReview = false
        busy = "Preparing JPEGs…"
        let target = destination
        Task {
            do {
                let dest = try await Task.detached(priority:.userInitiated) {
                    try r.export(parent:target,mode:mode,writeDates:writeDates) { i in
                        DispatchQueue.main.async { self.busy = "Saving \(i) of \(r.files.count)…" }
                    }
                }.value
                if mode != .copies {
                    try rolls[active].finishUpdate()
                    history.removeAll()
                    revision += 1
                    go(index)
                }
                NSWorkspace.shared.open(dest)
            } catch { self.error = error.localizedDescription }
            busy = nil
        }
    }
}
