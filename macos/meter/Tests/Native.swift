import Cocoa
@main struct Checks {
  static func main() throws {
    umask(0o077)
    let fs=FileManager.default
    let folder=URL(fileURLWithPath:CommandLine.arguments[1])
    let store=Store(root:folder.appendingPathComponent("db"), monitor:folder.appendingPathComponent("absent"))
    let initial=try store.read()
    precondition(initial.entries.isEmpty && store.overview().snapshot == nil)
    let written=try store.save(initial)
    let reloaded=try store.read()
    precondition(written.revision==1 && written==reloaded)
    let attrs=try fs.attributesOfItem(atPath:store.path.path)
    precondition(attrs[.posixPermissions] as? Int == 0o600)
    do{_=try store.save(initial);fatalError("stale version saved")}catch LocalError.conflict{}
    var broken=written
    broken.next="2027-02-29"
    do{_=try store.save(broken);fatalError("invalid date accepted")}catch LocalError.invalid{}
    let sample=Data("test bad JSON".utf8)
    try sample.write(to:store.path)
    do{_=try store.save(written);fatalError("damaged file overwritten")}catch LocalError.damaged{}
    let bytes=try Data(contentsOf:store.path)
    precondition(bytes==sample)
    print("Data integrity, mode, concurrency and corruption tests passed")
    let testCases=[
        ("ChatGPT Sample, Renews February 19, 2031, $24.00",["2031-02-19"]),
        ("February 19,2031",["2031-02-19"]),
        ("2028年2月29日 星期二",["2028-02-29"]),
        ("2026/12/4\n2027.4.31",["2026-12-04"]),
        ("02/03/2026",["2026-02-03","2026-03-02"]),
        ("12/31/2026",["2026-12-31"]),
        ("31 Dec 2026",["2026-12-31"]),
        ("12345678901234",[]),
        ("２０３１年２月１９日",["2031-02-19"])
    ]
    for (s,expected) in testCases {
       let result=Recognition.candidates(s)
       precondition(result==expected,"date parse failed for \(s): \(result)")
    }
    print("Date parser tests passed")
    let image=NSImage(size:NSSize(width:1250,height:300))
    image.lockFocus()
    NSColor.white.setFill()
    NSRect(x:0,y:0,width:1250,height:300).fill()
    let attrsText:[NSAttributedString.Key:Any]=[.font:NSFont.systemFont(ofSize:46),.foregroundColor:NSColor.black]
    ("ChatGPT Pro • Renews February 19, 2031" as NSString).draw(at:NSPoint(x:40,y:175),withAttributes:attrsText)
    ("礼品卡到账日期  2026年12月18日" as NSString).draw(at:NSPoint(x:40,y:50),withAttributes:attrsText)
    image.unlockFocus()
    let url=folder.appendingPathComponent("receipt-test.png")
    try NSBitmapImageRep(data:image.tiffRepresentation!)!.representation(using:.png,properties:[:])!.write(to:url)
    let detected=try Recognition.scan(url)
    print("Vision result for two synthetic dates:",detected)
    if !detected.contains("2031-02-19") || !detected.contains("2026-12-18"){exit(1)}
  }
}
