import SwiftUI
import MapKit

struct RouteMap: NSViewRepresentable {
    @ObservedObject var session: Session
    func makeCoordinator() -> Coordinator { Coordinator(session) }
    func makeNSView(context: Context) -> MKMapView {
        let map = MKMapView()
        map.delegate = context.coordinator
        map.showsZoomControls = true
        map.isRotateEnabled = false
        map.isPitchEnabled = false
        map.showsScale = true
        map.showsCompass = true
        let tap = NSClickGestureRecognizer(target:context.coordinator,action:#selector(Coordinator.tapped(_:)))
        map.addGestureRecognizer(tap)
        return map
    }
    func updateNSView(_ map: MKMapView, context: Context) {
        let c = context.coordinator
        let refit = c.fit != session.fit
        let newSelection = c.frame != session.index || c.focus != session.focus
        c.focus = session.focus
        c.frame = session.index
        if refit {
            c.fit = session.fit
            map.removeOverlays(map.overlays)
            var rect = MKMapRect.null
            var segment = [CLLocationCoordinate2D]()
            var previous: Sample?
            func flush() {
                if segment.count > 1 { map.addOverlay(MKPolyline(coordinates:segment,count:segment.count)) }
                else if let one = segment.first { map.addOverlay(MKCircle(center:one,radius:12)) }
                segment.removeAll(keepingCapacity:true)
            }
            for s in session.track {
                if let p = previous, s.time.timeIntervalSince(p.time) > 3600 || s.point.distance(p.point) > 30000 { flush() }
                let coord = s.point.coordinate
                segment.append(coord)
                rect = rect.union(MKMapRect(origin:MKMapPoint(coord),size:MKMapSize(width:1,height:1)))
                previous = s
            }
            flush()
            if !rect.isNull {
                let minSide = MKMapPointsPerMeterAtLatitude(rect.origin.coordinate.latitude)*350
                let pad = max(minSide, max(rect.width,rect.height)*0.12)
                map.setVisibleMapRect(rect.insetBy(dx:-pad,dy:-pad),animated:false)
            }
        }
        let color: NSColor = session.confirmed ? (session.modified ? .systemOrange : .systemGreen) : session.pin == nil ? .systemOrange : .systemIndigo
        if refit || c.point != session.selected || c.tint != color {
            c.point = session.selected
            c.tint = color
            map.removeAnnotations(map.annotations)
            if let p = session.selected {
                let pin = MKPointAnnotation()
                pin.coordinate = p.coordinate
                map.addAnnotation(pin)
            }
        }
        if let p = session.selected, newSelection || refit {
            let at = p.coordinate
            if (refit && session.track.isEmpty) || (!refit && !map.visibleMapRect.contains(MKMapPoint(at))) {
                if session.track.isEmpty && map.region.span.latitudeDelta > 0.3 {
                    map.setRegion(MKCoordinateRegion(center:at,latitudinalMeters:2000,longitudinalMeters:2000),animated:false)
                } else { map.setCenter(at,animated:false) }
            }
        }
    }

    class Coordinator: NSObject, MKMapViewDelegate {
        let session: Session
        var fit = -1, focus = -1, frame = -1
        var point: Point?
        var tint: NSColor = .systemOrange
        init(_ session:Session) { self.session = session }
        @MainActor @objc func tapped(_ gesture:NSClickGestureRecognizer) {
            guard let map = gesture.view as? MKMapView else { return }
            let at = map.convert(gesture.location(in:map),toCoordinateFrom:map)
            let p = Point(lat:at.latitude,lon:at.longitude)
            if p.valid { session.place(p) }
        }
        func mapView(_ mapView:MKMapView, rendererFor overlay:MKOverlay) -> MKOverlayRenderer {
            if let line = overlay as? MKPolyline {
                let r = MKPolylineRenderer(polyline:line)
                r.strokeColor = NSColor.systemIndigo.withAlphaComponent(0.82)
                r.lineWidth = 3.5
                return r
            }
            let r = MKCircleRenderer(overlay:overlay)
            r.fillColor = .systemIndigo
            return r
        }
        func mapView(_ mapView:MKMapView, viewFor annotation:MKAnnotation) -> MKAnnotationView? {
            let v = MKAnnotationView(annotation:annotation,reuseIdentifier:nil)
            let color = tint
            v.image = NSImage(size:NSSize(width:36,height:42),flipped:false) { _ in
                let p = NSBezierPath()
                p.move(to:NSPoint(x:18,y:0))
                p.line(to:NSPoint(x:5,y:17))
                p.appendArc(withCenter:NSPoint(x:18,y:25),radius:15.3,startAngle:212,endAngle:-32,clockwise:true)
                p.close()
                color.setFill()
                p.fill()
                NSColor.white.setStroke()
                p.lineWidth = 2
                p.stroke()
                NSColor.white.setFill()
                NSBezierPath(ovalIn:NSRect(x:12,y:19,width:12,height:12)).fill()
                return true
            }
            v.centerOffset = NSPoint(x:0,y:-21)
            v.displayPriority = .required
            return v
        }
    }
}

// AppKit's field supports seconds on macOS, matching EXIF precision.
private struct CapturePicker: NSViewRepresentable {
    @Binding var date: Date
    let zone: TimeZone

    class Coordinator: NSObject {
        let selection: Binding<Date>
        init(_ selection: Binding<Date>) { self.selection = selection }
        @objc func changed(_ picker:NSDatePicker) { selection.wrappedValue = picker.dateValue }
    }
    func makeCoordinator() -> Coordinator { Coordinator($date) }
    func makeNSView(context:Context) -> NSDatePicker {
        let picker = NSDatePicker()
        picker.datePickerStyle = .textFieldAndStepper
        picker.datePickerElements = [.yearMonthDay,.hourMinuteSecond]
        picker.target = context.coordinator
        picker.action = #selector(Coordinator.changed(_:))
        picker.isContinuous = true
        picker.setAccessibilityLabel("Capture date and time")
        return picker
    }
    func updateNSView(_ picker:NSDatePicker,context:Context) {
        if picker.timeZone != zone { picker.timeZone = zone }
        if picker.dateValue != date { picker.dateValue = date }
    }
}

struct Inspector: View {
    @ObservedObject var s: Session
    @ViewState private var showTime = false
    @ViewState private var captureTime = Date()
    private var zoneMenu: some View {
        Menu {
            ForEach(Array(Set([TimeZone.current.identifier,"Asia/Tokyo","Europe/Budapest","GMT"])).sorted(),id:\.self) { id in
                Button(id) { s.setZone(id) }
            }
            Divider()
            ForEach(["Africa","America","Asia","Atlantic","Australia","Europe","Indian","Pacific"],id:\.self) { region in
                Menu(region) {
                    ForEach(TimeZone.knownTimeZoneIdentifiers.filter { $0.hasPrefix(region+"/") },id:\.self) { id in
                        Button(id) { s.setZone(id) }
                    }
                }
            }
        } label: { Text(s.zone.identifier) }.fixedSize()
    }
    @ViewState private var showCoordinates = false
    @ViewState private var coordinates = ""
    var body: some View {
        VStack(spacing:0) {
            if s.timeline.isEmpty {
                HStack {
                    VStack(alignment:.leading,spacing:4) {
                        Text("Google Maps Timeline").font(.headline)
                        Text("Load a JSON export or place pins by hand.").font(.callout).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("Load JSON…") { s.pickTimeline() }
                }.padding(14)
                HStack {
                    Text("Roll time zone").font(.callout)
                    Spacer()
                    zoneMenu
                }.padding(.horizontal,14).padding(.bottom,10)
            } else {
                VStack(spacing:10) {
                    HStack {
                        Text("Roll dates").font(.headline)
                        Spacer()
                        zoneMenu
                    }
                    HStack {
                        DatePicker("Start",selection:Binding(get:{ s.first },set:{ s.updateRange($0,s.last) }),displayedComponents:.date).labelsHidden().datePickerStyle(.compact)
                        Image(systemName:"arrow.right").foregroundStyle(.secondary)
                        DatePicker("End",selection:Binding(get:{ s.last },set:{ s.updateRange(min(s.first,$0),$0) }),displayedComponents:.date).labelsHidden().datePickerStyle(.compact)
                        Spacer(minLength:0)
                        Button { s.fit += 1 } label: { Image(systemName:"scope") }.help("Fit full route")
                    }.environment(\.timeZone,s.zone)
                    HStack {
                        Text(s.track.isEmpty ? "No route for these dates" : "\(s.track.count) route points")
                            .foregroundStyle(s.track.isEmpty ? Color.orange : Color.secondary)
                        Spacer()
                        Text(s.source).lineLimit(1).truncationMode(.middle).foregroundStyle(.secondary)
                    }.font(.caption)
                }.padding(14)
            }
            Divider()
            RouteMap(session:s)
                .frame(minHeight:175)
            Divider()
            VStack(alignment:.leading,spacing:10) {
                if !s.track.isEmpty {
                    HStack {
                        Text("ROUTE").font(.caption.bold()).tracking(1).foregroundStyle(.secondary)
                        Spacer()
                        if let sample = s.suggestion {
                            Text((sample.stop ? "Stop  ·  " : "")+s.timeLabel(sample.time)).monospacedDigit()
                        } else { Text("Free pin").foregroundStyle(.secondary) }
                    }
                    HStack(spacing:8) {
                        Button { s.scrub((s.cursor ?? 1)-1) } label: { Image(systemName:"chevron.left") }.disabled(s.cursor == 0)
                        Slider(value:Binding(get:{ Double(s.cursor ?? 0) },set:{ s.scrub(Int($0.rounded())) }),in:0...Double(max(1,s.track.count-1)),step:1).disabled(s.track.count<2)
                        Button { s.scrub((s.cursor ?? -1)+1) } label: { Image(systemName:"chevron.right") }.disabled(s.cursor == s.track.count-1)
                    }
                    Divider()
                }
                HStack {
                    Circle().fill(s.confirmed ? (s.modified ? Color.orange : Color.green) : s.pin != nil ? Color.indigo : s.selected == nil ? Color.gray : Color.orange).frame(width:9,height:9)
                    Text(s.confirmed ? (s.modified ? "Modified" : "Saved") : s.pin != nil ? "Pin to confirm" : s.selected == nil ? "Click the map to place a pin" : s.adjusted ? "Route point to confirm" : "Estimate from frame order").font(.headline)
                    Spacer()
                    Button { coordinates = s.selected?.label ?? ""; showCoordinates = true } label: { Image(systemName:"keyboard") }.help("Enter coordinates")
                        .popover(isPresented:$showCoordinates) {
                            VStack(alignment:.leading) {
                                Text("Latitude, longitude").bold()
                                TextField("35.6812, 139.7671",text:$coordinates).frame(width:230)
                                Button("Place pin") {
                                    let parts = coordinates.components(separatedBy:",").map { $0.trimmingCharacters(in:.whitespaces) }
                                    if parts.count == 2, let x = Double(parts[0]), let y = Double(parts[1]), Point(lat:x,lon:y).valid {
                                        s.place(Point(lat:x,lon:y)); s.focus += 1
                                    } else { s.error = "Use decimal degrees separated by a comma." }
                                    showCoordinates = false
                                }.keyboardShortcut(.defaultAction)
                            }.padding()
                        }
                }
                Text(s.selected?.label ?? "Or type coordinates using the keyboard button.").font(.callout.monospacedDigit()).foregroundStyle(.secondary)
                HStack {
                    Text("Capture time").font(.callout)
                    Spacer()
                    Button {
                        captureTime = Date(timeIntervalSince1970:floor(s.initialCaptureTime.timeIntervalSince1970))
                        showTime = true
                    } label: {
                        if let manual = s.edit.manualTime {
                            Label(JPEG.captureFields(manual,zone:s.zone).date,systemImage:"pencil")
                                .monospacedDigit()
                        } else {
                            Label("Set date & time…",systemImage:"calendar")
                        }
                    }
                    .popover(isPresented:$showTime) {
                        VStack(alignment:.leading,spacing:12) {
                            Text("Capture date & time").font(.headline)
                            Text(s.zone.identifier).foregroundStyle(.secondary)
                            CapturePicker(date:$captureTime,zone:s.zone).fixedSize()
                            HStack {
                                if s.edit.manualTime != nil {
                                    Button("Clear manual time") {
                                        s.setManualTime(nil)
                                        showTime = false
                                    }
                                }
                                Spacer()
                                Button("Cancel") { showTime = false }.keyboardShortcut(.cancelAction)
                                Button("Apply") {
                                    s.setManualTime(captureTime)
                                    showTime = false
                                }.keyboardShortcut(.defaultAction)
                            }
                        }.padding().frame(minWidth:340)
                    }
                }
                HStack {
                    Button("Repeat last") { s.repeatLast() }.disabled(s.index==0).keyboardShortcut("s",modifiers:[]).help("Reuse the previous confirmed pin and advance (S)")
                    Spacer()
                    Button(s.index+1 == s.roll?.files.count ? "Confirm pin" : "Confirm & next") { s.confirm() }
                        .buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction).disabled(s.selected == nil)
                }.controlSize(.large)
            }.padding(14)
        }.frame(minWidth:350,idealWidth:388,maxWidth:530)
    }
}
typealias ViewState<T> = SwiftUI.State<T>
