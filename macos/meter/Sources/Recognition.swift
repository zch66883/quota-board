import Foundation
import Vision
import ImageIO

// Vision processes only the chosen image, in memory. Never pass receipt text
// or the image to the web view. Extract Gregorian dates, not prices or IDs.
enum Recognition {
    static func candidates(_ text: String) -> [String] {
        let input = text.precomposedStringWithCompatibilityMapping as NSString
        let month = #"(Jan(?:uary)?|Feb(?:ruary)?|Mar(?:ch)?|Apr(?:il)?|May|Jun(?:e)?|Jul(?:y)?|Aug(?:ust)?|Sept?(?:ember)?|Oct(?:ober)?|Nov(?:ember)?|Dec(?:ember)?)\.?"#
        let patterns = [
            #"(?<![0-9])((?:20)[0-9]{2})\s*[年./-]\s*([01]?[0-9])\s*[月./-]\s*([0-3]?[0-9])\s*日?(?![0-9])"#,
            #"(?i)\b"# + month + #"\s+([0-3]?[0-9])(?:st|nd|rd|th)?(?:\s*,\s*|\s+)(20[0-9]{2})\b"#,
            #"(?i)\b([0-3]?[0-9])\s+"# + month + #"(?:\s*,\s*|\s+)(20[0-9]{2})\b"#,
            #"(?<![0-9])([0-3]?[0-9])[/.-]([0-3]?[0-9])[/.-](20[0-9]{2})(?![0-9])"#
        ]
        let months = ["jan","feb","mar","apr","may","jun","jul","aug","sep","oct","nov","dec"]
        var found = [String]()
        for (i,pattern) in patterns.enumerated() {
            guard let re = try? NSRegularExpression(pattern:pattern) else { continue }
            for m in re.matches(in:input as String, range:NSRange(location:0,length:input.length)) {
                let parts = (1...3).map {input.substring(with:m.range(at:$0))}
                func add(_ y:Int,_ mo:Int,_ d:Int) {
                    let date = String(format:"%04d-%02d-%02d",y,mo,d)
                    if Ledger.dayOK(date) && !found.contains(date) {found.append(date)}
                }
                if i == 0 { add(Int(parts[0])!,Int(parts[1])!,Int(parts[2])!) }
                else if i == 3 {
                    let a = Int(parts[0])!, b = Int(parts[1])!
                    // Ambiguous day/month order: never silently pick one.
                    add(Int(parts[2])!,a,b)
                    add(Int(parts[2])!,b,a)
                } else if let idx = months.firstIndex(of:String(parts[i-1].lowercased().prefix(3))) {
                    add(Int(parts[2])!,idx+1,Int(parts[2-i])!)
                }
                if found.count >= 24 { return Array(found.prefix(24)) }
            }
        }
        return found
    }
    static func scan(_ url: URL) throws -> [String] {
        guard let src = CGImageSourceCreateWithURL(url as CFURL,nil),
              let image = CGImageSourceCreateThumbnailAtIndex(src,0,[
                kCGImageSourceCreateThumbnailFromImageAlways:true,
                kCGImageSourceCreateThumbnailWithTransform:true,
                kCGImageSourceThumbnailMaxPixelSize:3600] as CFDictionary) else { throw LocalError.image }
        let req = VNRecognizeTextRequest()
        req.recognitionLevel = .accurate
        req.recognitionLanguages = ["zh-Hans","zh-Hant","en-US"]
        req.usesLanguageCorrection = false
        try VNImageRequestHandler(cgImage:image,options:[:]).perform([req])
        let lines = (req.results ?? []).compactMap { $0.topCandidates(1).first?.string }
        return candidates(lines.joined(separator:"\n"))
    }
}
