import SwiftUI
import AppKit

@main struct FrameTrail: App {
    @StateObject private var s = Session()
    var body: some Scene {
        Window("FrameTrail",id:"rolls") { Workspace(s:s) }
            .defaultSize(width:1260,height:800)
            .commands {
                CommandGroup(replacing:.appInfo) {
                    let version = Bundle.main.object(forInfoDictionaryKey:"CFBundleShortVersionString") as? String
                    Button(version.map { "About FrameTrail \($0)" } ?? "About FrameTrail") {
                        NSApp.orderFrontStandardAboutPanel(nil)
                    }
                }
                CommandGroup(replacing:.newItem) {
                    Button("Open Roll Folders…") { s.pickRolls() }.keyboardShortcut("o").disabled(s.busy != nil || s.showReview)
                    Button("Open Timeline JSON…") { s.pickTimeline() }.keyboardShortcut("t").disabled(s.busy != nil || s.showReview)
                }
            }
    }
}

struct Workspace: View {
    @ObservedObject var s: Session
    var body: some View {
        VStack(spacing:0) {
            if let r = s.roll {
                HStack(spacing:12) {
                    Image(systemName:"film.stack.fill").font(.title2).foregroundStyle(Color.indigo)
                    Menu {
                        ForEach(s.rolls.indices,id:\.self) { i in
                            Button((i == s.active ? "✓  " : "") + s.rolls[i].folder.lastPathComponent) { s.switchRoll(i) }
                        }
                    } label: { Text(r.folder.lastPathComponent).lineLimit(1) }.frame(maxWidth:210).help(r.folder.path)
                    Button { s.pickRolls() } label: { Image(systemName:"folder.badge.plus") }.help("Open more roll folders (⌘O)")
                    Divider().frame(height:18)
                    Button { s.pickTimeline() } label: { Label("Timeline…",systemImage:"map") }.help("Open Google Maps Timeline JSON (⌘T)")
                    Spacer()
                    let n = r.files.filter { r.current($0.lastPathComponent).point != nil }.count
                    Text("\(n) of \(r.files.count) pinned").font(.callout).monospacedDigit().foregroundStyle(.secondary)
                    ProgressView(value:Double(n),total:Double(r.files.count)).frame(width:80).tint(.green)
                    Button { s.undo() } label: { Image(systemName:"arrow.uturn.backward") }.keyboardShortcut("z").disabled(s.history.isEmpty).help("Undo last edit")
                    Button("Review & save…") { s.showReview = true }.keyboardShortcut("s").buttonStyle(.borderedProminent).disabled(r.state.edits.isEmpty)
                }.padding(.horizontal,16).frame(height:56)
                Divider()
                HSplitView {
                    VStack(spacing:0) {
                        Toggle("Reverse order",isOn:Binding(
                            get:{ r.state.reversedOrder == true },
                            set:{ _ in s.reverseOrder() }
                        )).toggleStyle(.checkbox).padding(10).disabled(r.files.count < 2)
                            .help("Reverse this roll and start at the first frame in the new order")
                        Divider()
                        Strip(s:s,r:r)
                    }.frame(minWidth:150,idealWidth:187,maxWidth:260)
                    Viewer(s:s,r:r).frame(minWidth:410,maxWidth:.infinity)
                    Inspector(s:s)
                }
            } else {
                Welcome(s:s)
            }
        }
        .frame(minWidth:990,minHeight:660)
        .disabled(s.busy != nil)
        .overlay {
            if let work = s.busy {
                ZStack {
                    Color.black.opacity(0.18)
                    HStack(spacing:14) { ProgressView().controlSize(.small); Text(work) }
                        .padding(22).background(.regularMaterial,in:RoundedRectangle(cornerRadius:14))
                }
            }
        }
        .sheet(isPresented:$s.showReview) { Review(s:s) }
        .alert("FrameTrail",isPresented:Binding(get:{s.error != nil},set:{ if !$0 { s.error = nil } })) {
            Button("OK") { s.error = nil }
        } message: { Text(s.error ?? "") }
        .tint(.indigo)
    }
}

struct Welcome: View {
    @ObservedObject var s: Session
    var body: some View {
        VStack(spacing:20) {
            Image(nsImage:NSApplication.shared.applicationIconImage).resizable().frame(width:104,height:104)
            VStack(spacing:8) {
                Text("FrameTrail").font(.system(size:36,weight:.bold,design:.rounded))
                Text("Put your film scans back on the map.").font(.title3).foregroundStyle(.secondary)
            }
            VStack(alignment:.leading,spacing:17) {
                step("folder","Open one folder per roll","Select several folders at once. JPEGs appear in filename order.")
                step("map","Load your Google Maps Timeline","Choose the trip dates and time zone for each roll.")
                step("mappin.and.ellipse","Check each pin","Adjust the route estimate or click the map. Only confirmed pins are saved.")
            }.frame(width:490,alignment:.leading).padding(24)
                .background(.background,in:RoundedRectangle(cornerRadius:16))
            Button { s.pickRolls() } label: { Label("Open roll folders…",systemImage:"folder.badge.plus").frame(width:208) }
                .buttonStyle(.borderedProminent).controlSize(.extraLarge).keyboardShortcut(.defaultAction)
            if !s.timeline.isEmpty { Text("Loaded \(s.source)").font(.caption) }
            Text("Photos and Timeline stay on your Mac. Apple Maps supplies the map.").font(.callout).foregroundStyle(.secondary)
        }.frame(maxWidth:.infinity,maxHeight:.infinity).background(Color(nsColor:.windowBackgroundColor))
    }
    func step(_ symbol:String,_ title:String,_ detail:String) -> some View {
        HStack(spacing:14) {
            Image(systemName:symbol).font(.title2).foregroundStyle(Color.indigo).frame(width:26)
            VStack(alignment:.leading,spacing:3) {
                Text(title).font(.headline)
                Text(detail).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
            }
        }
    }
}

struct Artwork: View {
    let url: URL
    let turns: Int
    let small: Bool
    let revision: Int
    @ViewState private var photo: NSImage?
    @ViewState private var failed = false
    var body: some View {
        GeometryReader { geo in
            ZStack {
                if let photo {
                    let rotated = turns%2 != 0
                    Image(nsImage:photo).resizable().scaledToFit()
                        .frame(width:rotated ? geo.size.height:geo.size.width,height:rotated ? geo.size.width:geo.size.height)
                        .rotationEffect(.degrees(Double(turns)*90))
                } else if failed {
                    if small { Image(systemName:"exclamationmark.triangle") }
                    else { Text("Unable to preview this JPEG").foregroundStyle(.white) }
                } else { ProgressView().controlSize(.small) }
            }.frame(width:geo.size.width,height:geo.size.height)
        }.task(id:url.path+"#\(revision)") {
            photo = nil
            failed = false
            let pixels = small ? 180 : 2600
            let image = await Task.detached(priority:small ? .utility : .userInitiated) { preview(url,pixels:pixels) }.value
            if !Task.isCancelled { photo = image; failed = image == nil }
        }
    }
}

struct Strip: View {
    @ObservedObject var s: Session
    let r: Roll
    var body: some View {
        ScrollViewReader { reader in
            ScrollView {
                LazyVStack(spacing:4) {
                    ForEach(r.files.indices,id:\.self) { i in
                        let f = r.files[i]
                        let edit = r.current(f.lastPathComponent)
                        Button { s.go(i) } label: {
                            HStack(spacing:8) {
                                Artwork(url:f,turns:edit.turns,small:true,revision:s.revision)
                                    .frame(width:63,height:52).background(Color.black.opacity(0.84)).clipShape(RoundedRectangle(cornerRadius:4))
                                VStack(alignment:.leading,spacing:4) {
                                    HStack {
                                        Text(String(format:"%02d",i+1)).monospacedDigit().bold()
                                        if r.state.edits[f.lastPathComponent] != nil {
                                            Image(systemName:"pencil.circle.fill").foregroundStyle(.orange).help("Modified")
                                        } else if edit.point != nil {
                                            Image(systemName:"checkmark.circle.fill").foregroundStyle(.green).help("Saved")
                                        } else {
                                            Image(systemName:"circle").foregroundStyle(.secondary).help("Untagged")
                                        }
                                        if edit.turns != 0 { Image(systemName:"rotate.right").font(.caption2) }
                                    }
                                    Text(f.deletingPathExtension().lastPathComponent).lineLimit(1).truncationMode(.middle).font(.caption).foregroundStyle(.secondary)
                                }
                                Spacer(minLength:0)
                            }.padding(7).contentShape(Rectangle()).background(i == s.index ? Color.indigo.opacity(0.16):.clear,in:RoundedRectangle(cornerRadius:8))
                        }.buttonStyle(.plain).id(i)
                    }
                }.padding(7)
            }.onChange(of:s.index,initial:true) { _,n in reader.scrollTo(n,anchor:.center) }
        }.id(r.folder)
    }
}

struct Viewer: View {
    @ObservedObject var s: Session
    let r: Roll
    var body: some View {
        VStack(spacing:0) {
            HStack {
                Text(r.files[s.index].lastPathComponent).font(.headline).lineLimit(1).truncationMode(.middle)
                Spacer()
                Text("\(s.index+1) / \(r.files.count)").monospacedDigit().foregroundStyle(.secondary)
            }.padding(16)
            HStack {
                Text(s.modified ? "Modified" : s.edit.point != nil ? "Saved" : "Untagged")
                    .foregroundStyle(s.modified ? Color.orange : s.edit.point != nil ? Color.green : Color.secondary)
                Spacer()
                if let date = r.captureLabels[s.name] {
                    Text("EXIF  "+date).monospacedDigit().help("Capture date currently stored in the JPEG")
                }
            }.font(.caption).padding(.horizontal,16)
            Artwork(url:r.files[s.index],turns:s.edit.turns,small:false,revision:s.revision).padding(.horizontal,14)
            HStack(spacing:18) {
                Button { s.go(s.index-1) } label:{ Image(systemName:"chevron.left") }.keyboardShortcut(.leftArrow,modifiers:[]).disabled(s.index==0).help("Previous frame")
                Spacer()
                Button { s.rotate(-1) } label:{ Image(systemName:"rotate.left") }.keyboardShortcut("l",modifiers:[]).help("Rotate left (L)")
                Button { s.rotate(1) } label:{ Image(systemName:"rotate.right") }.keyboardShortcut("r",modifiers:[]).help("Rotate right (R)")
                Divider().frame(height:17)
                Button { s.reset() } label:{ Image(systemName:"arrow.counterclockwise") }.help("Reset to saved JPEG").disabled(!s.modified && s.pin == s.edit.point && !s.adjusted)
                Spacer()
                Button { s.go(s.index+1) } label:{ Image(systemName:"chevron.right") }.keyboardShortcut(.rightArrow,modifiers:[]).disabled(s.index==r.files.count-1).help("Next frame without confirming")
            }.font(.title3).buttonStyle(.plain).padding(20)
            Text("←  →   Browse      L  R   Rotate      S   Repeat pin      ↩   Confirm")
                .font(.caption).foregroundStyle(.secondary).padding(.bottom,15)
        }.foregroundStyle(.white).environment(\.colorScheme,.dark).background(Color(white:0.095))
    }
}

struct Review: View {
    @ObservedObject var s: Session
    @ViewState private var writeDates = true
    @ViewState private var mode = SaveMode.copies
    var body: some View {
        if let r = s.roll {
            VStack(alignment:.leading,spacing:16) {
                Text("Save \(r.folder.lastPathComponent)").font(.title2.bold()).lineLimit(1)
                let edits = r.state.edits.values
                Text("\(edits.filter{$0.point != nil}.count) pin changes   ·   \(edits.filter{$0.turns != 0}.count) rotations   ·   \(r.files.count) frames")
                ScrollView {
                    LazyVStack(spacing:7) {
                        ForEach(r.files,id:\.self) { f in
                            if let e = r.state.edits[f.lastPathComponent] {
                                HStack {
                                    Text(f.lastPathComponent).lineLimit(1).truncationMode(.middle)
                                    Spacer()
                                    if writeDates || e.manualTime != nil, let time = e.captureTime {
                                        if e.manualTime != nil { Text("Manual").font(.caption).foregroundStyle(.secondary) }
                                        Text(JPEG.captureFields(time,zone:s.zone).date).font(.caption.monospacedDigit())
                                    }
                                    if e.turns != 0 { Text("\(e.turns*90)°").foregroundStyle(.secondary) }
                                    Text(e.point?.label ?? "GPS unchanged").font(.callout.monospaced())
                                }
                            }
                        }
                    }.padding(12)
                }.frame(height:180).background(.background,in:RoundedRectangle(cornerRadius:8))
                let dated = edits.filter { $0.manualTime == nil && $0.captureTime != nil }.count
                let manual = edits.filter { $0.manualTime != nil }.count
                Toggle("Set EXIF capture dates from Timeline (\(dated) frames)",isOn:$writeDates)
                    .disabled(dated == 0)
                if manual > 0 {
                    Text("Manual dates (\(manual)) will be saved in \(s.zone.identifier), even when Timeline dates are off.")
                        .font(.callout).fixedSize(horizontal:false,vertical:true)
                } else if writeDates && dated > 0 {
                    Text("Timeline times are estimates in \(s.zone.identifier).").foregroundStyle(.secondary)
                }
                Picker("Save options",selection:$mode) {
                    Text("Export copies").tag(SaveMode.copies)
                    Text("Update originals with backup").tag(SaveMode.withBackup)
                    Text("Update originals without backup").tag(SaveMode.withoutBackup)
                }.pickerStyle(.radioGroup)
                switch mode {
                case .copies:
                    Text("Export the entire roll to a new folder. Your originals and drafts stay intact.")
                case .withBackup:
                    Text("Changed files are backed up in a dated folder inside the roll. Saving clears pending edits.")
                case .withoutBackup:
                    Label("This permanently updates \(edits.count) files and clears pending edits. You can’t undo this in FrameTrail.",systemImage:"exclamationmark.triangle.fill")
                        .foregroundStyle(.red).fixedSize(horizontal:false,vertical:true)
                }
                HStack {
                    Button("Cancel") { s.showReview = false }.keyboardShortcut(.cancelAction)
                    Spacer()
                    let title = mode == .copies ? "Export copies…" : (mode == .withBackup ? "Back up & update originals" : "Update without backup")
                    Button(title) { s.write(mode:mode,writeDates:writeDates) }
                        .tint(mode == .withoutBackup ? Color.red : Color.indigo)
                        .buttonStyle(.borderedProminent)
                }
            }.padding(24).frame(width:620)
        }
    }
}
