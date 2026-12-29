#if canImport(CoreGraphics)
import CoreGraphics
#endif
import Foundation
import TaandCore

// Plain checks instead of XCTest, so they run with Apple's Command Line Tools
// alone, without the full Xcode.
var passed = 0, failed = 0
func check(_ what: String, _ ok: Bool) {
    if ok { passed += 1 } else { failed += 1; print("FAIL  \(what)") }
}
let t0 = Date(timeIntervalSince1970: 1_800_000_000)
func mins(_ m: Double) -> Date { t0.addingTimeInterval(m * 60) }

// Geometry, with a 14-inch MacBook Pro's numbers
let mac = NotchLayout(screen: CGRect(x: 0, y: 0, width: 1512, height: 982), leftArea: 663, rightArea: 664, topInset: 32, menuBarHeight: 33)
check("real notch is found", mac.hasRealNotch && mac.notch == CGSize(width: 185, height: 32))
check("window touches the top edge", mac.windowRect.maxY == 982 && mac.windowRect.midX == 756)
check("window holds the open panel", mac.windowRect.width >= NotchLayout.openSize.width)
check("pointer on the top edge counts", mac.hotRect(open: false).contains(CGPoint(x: 756, y: 982)))
check("pointer beside the notch doesn't", !mac.hotRect(open: false).contains(CGPoint(x: 600, y: 975)))
check("open area is larger", mac.hotRect(open: true).contains(CGPoint(x: 600, y: 850)))
let ext = NotchLayout(screen: CGRect(x: 1512, y: -200, width: 2560, height: 1440), leftArea: nil, rightArea: nil, topInset: 0, menuBarHeight: 24)
check("plain screen gets a drawn notch", !ext.hasRealNotch && ext.notch.height == 24)
check("second screen's offset is kept", ext.windowRect.midX == 2792 && ext.windowRect.maxY == 1240)

// Hover
var gate = HoverGate()
check("hover waits first", gate.update(inside: true, now: 0) != nil && !gate.isOpen)
check("passing over does nothing", gate.update(inside: false, now: 0.05) == nil && !gate.isOpen)
_ = gate.update(inside: true, now: 1)
check("a rest opens it", gate.update(inside: true, now: 1.12) == nil && gate.isOpen)
_ = gate.update(inside: false, now: 2)
check("a brief slip keeps it open", gate.update(inside: true, now: 2.2) == nil && gate.isOpen)
_ = gate.update(inside: false, now: 3)
check("leaving closes it", gate.update(inside: false, now: 3.4) == nil && !gate.isOpen)
gate.openNow()
check("a file drag opens at once", gate.isOpen)
gate.closeNow(); gate.hold()
check("a held panel stays without the pointer", gate.update(inside: false, now: 10) == nil && gate.update(inside: false, now: 20) == nil && gate.isOpen)
_ = gate.update(inside: true, now: 21); _ = gate.update(inside: false, now: 22); _ = gate.update(inside: false, now: 23)
check("a visit ends the hold", !gate.isOpen)
gate.hold(); gate.release(); _ = gate.update(inside: false, now: 30); _ = gate.update(inside: false, now: 31)
check("release lets it close", !gate.isOpen)

// Clipboard
var clips = ClipboardHistory()
check("text is kept", clips.add("one", types: ["public.utf8-plain-text"], now: t0))
check("passwords are skipped", !clips.add("hunter2", types: ["org.nspasteboard.ConcealedType"], now: t0))
check("blank copies are skipped", !clips.add(" \n\t", types: [], now: t0))
clips.add("two", types: [], now: mins(1)); clips.add("one", types: [], now: mins(2))
check("copying again moves it up", clips.clips.map(\.text) == ["one", "two"])
clips.add("three", types: [], now: mins(24 * 60 + 1.5))
check("day-old copies expire", clips.clips.map(\.text) == ["three", "one"])
for i in 0..<50 { clips.add("n\(i)", types: [], now: mins(24 * 60 + 2)) }
check("history is capped", clips.clips.count == 30 && clips.clips.first?.text == "n49")
clips.add("\n\n   func main() {\n}", types: [], now: mins(24 * 60 + 3))
check("preview is the first real line", clips.clips[0].preview == "func main() {")
clips.add(String(repeating: "x", count: 200), types: [], now: mins(24 * 60 + 3))
check("preview is cut", clips.clips[0].preview.count == 90)
check("huge copies are skipped", !clips.add(String(repeating: "y", count: 100_001), types: [], now: t0))
var pins = ClipboardHistory()
pins.add("keep", types: [], now: t0); pins.add("drop", types: [], now: t0)
pins.togglePin(pins.clips[1].id, now: t0)
check("pinned clips come first", pins.clips.map(\.text) == ["keep", "drop"])
pins.add("keep", types: [], now: mins(1))
check("copying a pinned clip keeps the pin", pins.clips.count == 2 && pins.clips[0].isPinned)
pins.expire(now: mins(3 * 24 * 60))
check("pinned clips don't expire", pins.clips.map(\.text) == ["keep"])
for i in 0..<15 { pins.add(image: Data([UInt8(i)]), named: "Image", types: [], now: mins(3 * 24 * 60)) }
check("images are kept, newest ten", pins.clips.count == 11 && pins.clips[1].image == Data([14]))
check("private images are skipped", !pins.add(image: Data([99]), named: "Image", types: ["org.nspasteboard.ConcealedType"], now: t0))

// Shelf
var shelf = Shelf()
let a = URL(fileURLWithPath: "/tmp/a.txt"), b = URL(fileURLWithPath: "/tmp/b.txt")
check("files are added once", shelf.add([a, b, URL(fileURLWithPath: "/tmp/x/../a.txt")]) == 2)
check("web links aren't files", shelf.add([URL(string: "https://example.com")!]) == 0)
shelf.prune { $0 == b }
check("missing files drop off", shelf.files == [b])
shelf.add((0..<20).map { URL(fileURLWithPath: "/tmp/\($0)") })
check("shelf is capped", shelf.files.count == 12)

// Meetings
let allDay = Meeting(title: "Holiday", start: mins(-60), end: mins(900), isAllDay: true)
let no = Meeting(title: "Declined", start: mins(1), end: mins(30), declined: true)
let late = Meeting(title: "Started", start: mins(-5), end: mins(25))
let old = Meeting(title: "Long one", start: mins(-40), end: mins(20))
let soon = Meeting(title: "Soon", start: mins(12), end: mins(40))
check("skips all-day and declined", Meeting.next(in: [allDay, no, soon], now: t0) == soon)
check("one you're late for comes first", Meeting.next(in: [soon, late], now: t0) == late)
check("one long under way gives way", Meeting.next(in: [old, soon], now: t0) == soon)
check("empty calendar is fine", Meeting.next(in: [], now: t0) == nil)
check("countdowns read right", soon.countdown(now: t0) == "12m" && late.countdown(now: t0) == "now"
    && Meeting(title: "", start: mins(125), end: mins(130)).countdown(now: t0) == "2h 5m"
    && Meeting(title: "", start: mins(60), end: mins(90)).countdown(now: t0) == "1h")

// Join links
func link(_ s: String) -> String? { JoinLink.find(in: [nil, s])?.absoluteString }
check("Meet", link("Join: https://meet.google.com/abc-defg-hij.") == "https://meet.google.com/abc-defg-hij")
check("Zoom subdomain", link("<https://us02web.zoom.us/j/123?pwd=x>") == "https://us02web.zoom.us/j/123?pwd=x")
check("skips other links first", link("https://example.com/doc then https://teams.microsoft.com/l/meetup-join/1")?.contains("teams") == true)
check("look-alike hosts fail", link("https://zoom.us.example.com/j/1") == nil && link("https://notzoom.us/j/1") == nil)
check("hidden host fails", link("https://zoom.us@example.com/j/1") == nil && link("https://a@zoom.us/j/1") == nil)
check("plain http fails", link("http://zoom.us/j/1") == nil)

// Music
func track(_ s: String) -> Track? { Track.read(Data(s.utf8)) }
check("playing track", track(#"{"title":"Song","artist":"Band","app":"Brave","isPlaying":true}"#)?.artist == "Band")
check("artist may be missing", track(#"{"title":"Song","isPlaying":false}"#)?.isPlaying == false)
let timed = track(#"{"title":"Song","isPlaying":true,"duration":200,"elapsed":10,"measuredAt":1800000000,"rate":1}"#)
check("position counts on, up to the end", timed?.position(now: mins(1)) == 70 && timed?.position(now: mins(9)) == 200)
let wanted = track(#"{"title":"Song (Album Version)","artist":"Bänd","isPlaying":true}"#)!
func cover(_ song: String, _ artist: String, _ art: String = "https://a.mzstatic.com/x/100x100bb.jpg") -> String? {
    AlbumArt.covers(in: Data(#"{"results":[{"trackName":"\#(song)","artistName":"\#(artist)","artworkUrl100":"\#(art)"}]}"#.utf8), for: wanted).first?.absoluteString
}
check("cover is found, larger", cover("Song", "Band") == "https://a.mzstatic.com/x/300x300bb.jpg")
check("wrong song or artist has no cover", cover("Other", "Band") == nil && cover("Song", "Someone") == nil)
check("covers come only from Apple", cover("Song", "Band", "https://example.com/100x100.jpg") == nil)
check("no artist, no search", AlbumArt.searches(for: track(#"{"title":"Video","isPlaying":true}"#)!, region: "IN").isEmpty)
let searches = AlbumArt.searches(for: wanted, region: "IN")
check("searches leave out the brackets", !searches.contains { $0.absoluteString.contains("Album") })
check("Apple's stores come first", searches.map { $0.host } == ["itunes.apple.com", "itunes.apple.com", "musicbrainz.org"] && searches[0].absoluteString.contains("country=IN"))
check("the US store is searched once", AlbumArt.searches(for: wanted, region: "US").count == 2)
func albums(_ artist: String) -> [URL] {
    let album = #"{"release-group":{"id":"76DF3287-6CDA-33EB-8E9A-044B5E15FFDD"}}"#
    return AlbumArt.covers(in: Data(#"{"recordings":[{"title":"Song","artist-credit":[{"name":"\#(artist)"}],"releases":[\#(album),\#(album)]}]}"#.utf8), for: wanted)
}
check("MusicBrainz albums are tried once each", albums("Band").map(\.absoluteString) == ["https://coverartarchive.org/release-group/76df3287-6cda-33eb-8e9a-044b5e15ffdd/front-250"])
check("MusicBrainz must match too", albums("Someone").isEmpty)
check("nothing on is fine", track("") == nil && track("null") == nil && track(#"{"title":"","isPlaying":true}"#) == nil)

// Batteries
let power = """
Now drawing from 'AC Power'
 -InternalBattery-0 (id=23396451)\t80%; AC attached; not charging present: true
 -Buds (Pro) (id=26678172)\t15%; discharging present: true
"""
let paired = Data(#"{"SPBluetoothDataType":[{"device_connected":[{"Buds (Pro)":{"device_minorType":"Headset"}},{"Keys":{"device_minorType":"Keyboard"}}],"device_not_connected":[{"Old mouse":{}}]}]}"#.utf8)
let devices = Device.read(power: power, bluetooth: paired)
check("this Mac, then connected devices", devices.map(\.name) == ["This Mac", "Buds (Pro)", "Keys"])
check("levels are read, or left empty", devices.map(\.percent) == [80, 15, nil])
check("kind and state are read", devices[1].kind == "Headset" && devices[1].isLow && devices[0].isCharging)
check("no output is fine", Device.read(power: "", bluetooth: Data()).isEmpty)
var alerts = LowBatteryAlerts()
func buds(_ percent: Int) -> [Device] { Device.read(power: " -Buds (id=1)\t\(percent)%; discharging present: true", bluetooth: Data()) }
check("low battery warns once", alerts.check(buds(30)).isEmpty && alerts.check(buds(20)).count == 1 && alerts.check(buds(19)).isEmpty)
check("and again after a charge", alerts.check(buds(90)).isEmpty && alerts.check(buds(10)).count == 1)

// Speed test
var line = SpeedLine()
check("an empty test has no speed", line.now == nil && line.overall == nil && line.total == 0)
for i in 0...9 { line.add(i < 3 ? 0 : (i - 3) * 1_000_000, at: Double(i)) }   // a slow start, then 8 megabits a second
check("the slow start is left out", line.overall == 8)
check("a speed for each step", line.speeds.count == 9 && line.speeds.first == 0 && line.now == 8)
check("speeds read right", SpeedLine.text(93.4) == "93" && SpeedLine.text(2.63) == "2.6")

let apple = SpeedRun.read(Data(#"{"dl_throughput":93416688,"ul_throughput":2634098,"base_rtt":173.76,"dl_bytes_transferred":172894420,"ul_bytes_transferred":30605309,"test_endpoint":"hkhkg1-edge-fx-006.aaplimg.com"}"#.utf8))
check("Apple's result is read", apple?.down.overall == 93.416688 && apple?.up.overall == 2.634098 && apple?.delay == 174 && apple?.megabytes == 203 && apple?.server == "Apple, HKG")
check("a failed test has no result", SpeedRun.read(Data(#"{"error_code":-1009}"#.utf8)) == nil && SpeedRun.read(Data()) == nil)

var ookla = SpeedRun()
ookla.add(ookla: #"{"type":"testStart","isp":"Airtel","server":{"id":1,"name":"Connect Broadband","location":"Mohali"}}"#)
ookla.add(ookla: #"{"type":"ping","ping":{"jitter":0.0,"latency":17.129,"progress":0.2}}"#)
check("Ookla names its server first", ookla.phase == .delay && ookla.server == "Connect Broadband, Mohali" && ookla.delay == 17)
for i in 0...5 { ookla.add(ookla: #"{"type":"download","download":{"bandwidth":1,"bytes":\#(i * 1_000_000),"elapsed":\#(i * 1000),"progress":0.1}}"#) }
check("Ookla's progress is drawn", ookla.phase == .down && ookla.down.now == 8)
ookla.add(ookla: "not json")
ookla.add(ookla: #"{"type":"result","ping":{"latency":9.952},"download":{"bandwidth":5079265,"bytes":59730747,"elapsed":12211},"upload":{"bandwidth":1330485,"bytes":5235248,"elapsed":3916}}"#)
check("Ookla's own result is shown", ookla.phase == .done && SpeedLine.text(ookla.down.overall ?? 0) == "41" && SpeedLine.text(ookla.up.overall ?? 0) == "11" && ookla.delay == 10 && ookla.megabytes == 65)

print("\(passed) passed, \(failed) failed")
exit(failed == 0 ? 0 : 1)
