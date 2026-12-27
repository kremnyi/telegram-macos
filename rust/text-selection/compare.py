import os
import subprocess as sp
import sys
import tempfile
from pathlib import Path

here = Path(__file__).resolve().parent
os.chdir(here)
packages = here.parents[1] / "packages"
message = packages / "InputTextView/Sources/MessageSelection"
field = packages / "InputView/Sources/InputView"
platform = packages / "PlatformServices/Sources/PlatformServices"
loom = packages / "Loom"
tokens = (field / "InputTextTokens.swift").read_text()
swift = (platform / "PlatformTextLine.swift").read_text().split("public struct TextLineRun")[0]
swift += (message / "LaidOutLines.swift").read_text().replace("import LoomUI", "").replace("import PlatformServices", "")
swift += (message / "SelectionUnits.swift").read_text()
swift += tokens.split("enum InputTextTokenRanges")[0].replace("import LoomCore", "")
swift += r"""
struct TestLine: PlatformTextLine {
    let stringRange: NSRange, rtl: Bool
    var metrics: TextLineMetrics { .init(width:width+1,ascent:8,descent:2.5,leading:0.25) }
    var width: CGFloat { CGFloat(stringRange.length)*10 }
    var trailingWhitespace: CGFloat { 0 }
    func offset(at i: Int) -> CGFloat {
        let x = CGFloat(min(max(0,i-stringRange.location),stringRange.length))*10
        return rtl ? width-x : x
    }
    func index(at p: CGPoint) -> Int {
        let k = min(max(0,Int((p.x/10).rounded())),stringRange.length)
        return rtl ? NSMaxRange(stringRange)-k : stringRange.location+k
    }
    func spans(of range: NSRange) -> [(minX: CGFloat,maxX: CGFloat)] { [] }
}
func pair(_ r: NSRange) -> String { r.location == NSNotFound ? "-" : "\(r.location):\(NSMaxRange(r))" }
func rect(_ r: CGRect) -> String {
    [r.origin.x,r.origin.y,r.size.width,r.size.height].map { String(Double($0).bitPattern) }.joined(separator:",")
}
func inside(_ r: NSRange) -> (Int) -> NSRange? { { NSLocationInRange($0,r) ? r : nil } }
func units(_ text:String, _ link:NSRange, _ quote:NSRange) -> SelectionUnits {
    SelectionUnits(text,link:inside(link),quote:inside(quote),doubleClick:{ NSRange(location:$0,length:1) })
}
var seed: UInt64 = 92117
func pick(_ n:Int) -> Int { seed = seed &* 6364136223846793005 &+ 1; return Int(seed >> 32) % n }
func range(_ n:Int) -> NSRange { let a = pick(n+1); return NSRange(location:a,length:pick(n-a+1)) }
let empty = NSRange(location:0,length:0)
@inline(never) func select(_ s:String,_ at:Int) -> Int {
    let u = units(s,empty,empty)
    return u.wordRange(at:at).length + u.paragraphRange(at:at).length
}
if CommandLine.arguments.count > 1 {
    for size in [4,512] {
        let s = String(repeating:"message_",count:size), count = size == 4 ? 1000 : 10
        var times = [Double](), total = 0
        for _ in 0..<9 {
            let start = DispatchTime.now().uptimeNanoseconds
            for i in 0..<count { total &+= select(s,size*4+i%4) }
            times.append(Double(DispatchTime.now().uptimeNanoseconds-start)/Double(count))
        }
        print("Swift",size*8,times.sorted()[4],"ns",total)
    }
} else {
    let samples = ["a","\n","\r\n","a\r\nb","one\ntwo words\nthree","!a","x\ny\n","a_b!","a\u{301}word","👩‍💻🚀","עברית العربية","a\u{fffd}b","abc שלום def","🇵🇱","\u{200d}_#","中文 你好","\nabc\n","\u{0}ab"]
    let owner = InputTextTokens(pattern:try! NSRegularExpression(pattern:#"\[Pasted #[0-9]+\]"#),title:{ $0 == "[Pasted #2]" ? nil : "known" },accessibilityLabel:{_ in nil},expanded:{ $0 == "[Pasted #1]" ? "hello" : nil })
    for i in 0..<210000 {
        let s = samples[pick(samples.count)], n = s.utf16.count
        switch i % 3 {
        case 0:
            let at = pick(n), link = range(n), quote = range(n), r = range(n), anchor = pick(n+2), clicks = pick(5)
            let u = units(s,link,quote), by = ChatTextSelectionGranularity(clickCount:clicks)
            let codes = s.utf16.map { c in String(Int(c)+(Unicode.Scalar(c).map { CharacterSet.alphanumerics.contains($0) } == true ? 65536 : 0)) }.joined(separator:",")
            print("u",codes,at,pair(link),pair(quote),pair(r),anchor,clicks,"|",pair(u.wordRange(at:at)),pair(u.paragraphRange(at:at)),pair(u.unit(by,at:at)),pair(u.extended(r,by:by){anchor}))
        case 1:
            let count = pick(6)+1, width = pick(20)+1, rtl = pick(2), h = pick(18)+4
            let lines = (0..<count).map { TestLine(stringRange:NSRange(location:$0*width,length:width),rtl:$0%2==rtl) }
            let origins = (0..<count).map { CGPoint(x:5+$0,y:h+$0*(h+4)) }
            let layout = LaidOutLines(lines,origins:origins,lineHeight:CGFloat(h),length:width*count)
            let a = CGPoint(x:pick(250)-10,y:pick(180)-15), b = CGPoint(x:pick(250)-10,y:pick(180)-15)
            let r = range(count*width), line = layout.lineIndex(a), pens = i%2==0 ? nil : origins.map { CGPoint(x:$0.x+3,y:$0.y) }
            let hit = layout.hit(at:a)?.index ?? -1, ch = layout.characterIndex(at:a,inLine:line)
            let selected = layout.selectedRange(from:a,to:b,origins:pens)
            let highlights = layout.selectionRects(of:r).map(rect).joined(separator:"/")
            print("l",count,width,rtl,h,Int(a.x),Int(a.y),Int(b.x),Int(b.y),pair(r),i%2,"|",line,hit,ch,pair(selected),layout.frame(of:r).map(rect) ?? "-",rect(layout.rect(r,line:line)),highlights.isEmpty ? "-" : highlights)
        default:
            let prefix = String(repeating:s,count:pick(5)), k = pick(3)+1
            let t = prefix+"[Pasted #\(k)]\u{301}"+s+"[Pasted #1]"
            let rs = owner.ranges(in:t).map(pair).joined(separator:",")
            let result = owner.expandedText(NSAttributedString(string:t)).string
            print("t",prefix.utf16.count,n,k,"|",rs,result.utf16.count)
        }
    }
    for y in [CGFloat.nan,-0.0,CGFloat.infinity,-CGFloat.infinity,CGFloat.greatestFiniteMagnitude] {
        let lines = [TestLine(stringRange:NSRange(location:0,length:1),rtl:false),TestLine(stringRange:NSRange(location:1,length:1),rtl:true)]
        print("y",Double(y).bitPattern,"|",LaidOutLines(lines,origins:[.zero,CGPoint(x:1,y:15)],lineHeight:12,length:2).lineIndex(CGPoint(x:0,y:y)))
    }
}
"""


handlers = r'''
import LoomCompiler
enum EditableInputToken {
    static let document: Document? = try! LoomCompiler.compile(#"""
PAGE
Text("token")
"""#)
}
for _ in 0..<12000 {
    let list = (0..<pick(7)).map { _ in range(90) }
    let old = range(90), proposal = range(90)
    let r = pick(2)==0 ? NSRange(location:proposal.location,length:0) : proposal
    let edit = InputTextTokenRanges.edit(r,tokens:list)
    let selected = InputTextTokenRanges.selection(r,from:old,tokens:list)
    let delegate = pick(2)==1, accepted = pick(2)==1
    var copy = "", cut = ""
    InputTextTokenRanges.copy(r,tokens:list,hasDelegate:delegate,
        offerAttributed:{ copy += "a"; return accepted },
        offerExpanded:{ copy += "e"; return (NSAttributedString(string:"x"),accepted) },
        publishPlain:{ _ in copy += "p" },native:{ copy += "n" })
    InputTextTokenRanges.cut(r,tokens:list,copy:{ cut += "c" },delete:{ cut += "d" },native:{ cut += "n" })
    print("c",pair(r),old.location,delegate,accepted,list.isEmpty ? "-" : list.map(pair).joined(separator:","),"|",pair(edit),pair(selected),copy,cut)
 }
'''


def with_handlers():
    sp.run(["swift", "build", "--target", "LoomCompiler", "-j", "4"], cwd=loom, check=True)
    sp.run(["cargo", "build", "-j", "4", "-p", "loom-bridge"], cwd=loom / "rust", check=True)
    build = loom / ".build/debug"
    modules = build / "Modules" if (build / "Modules").is_dir() else build
    objects = [p for d in (build, *build.glob("*.build")) for p in d.glob("*.o")
               if p.name.startswith(("Loom", "CLoom")) or d.name.startswith(("Loom", "CLoom"))]
    return ["-I", modules, "-I", build / "CLoomBridge.build", "-I", loom / "rust/bridge/include", *objects,
            "-L", loom / "rust/target/debug", "-lloom_bridge"]


def compare(binary, record):
    answers = sp.check_output([binary])
    if record:
        lines = answers.splitlines(True)
        Path("tests/swift.txt").write_bytes(b"".join(lines[:350] + lines[-50:]))
    sp.run(["cargo", "run", "--release", "--example", "compare"], input=answers, check=True)


with tempfile.TemporaryDirectory() as folder:
    main = Path(folder) / "main.swift"
    binary = Path(folder) / "swift"
    flags = []
    if "--handlers" in sys.argv or "--record" in sys.argv:
        page = (field / "Loom/input.editable.token.loom").read_text().split("on configureTheme")[0]
        swift += "\nimport LoomCore\n" + tokens[tokens.index("enum InputTextTokenRanges"):] + handlers.replace("PAGE", page)
        flags = with_handlers()
    main.write_text(swift)
    sp.run(["swiftc", "-O", main, *flags, "-o", binary], check=True)
    if "--bench" in sys.argv:
        sp.run([binary, "bench"], check=True)
        sp.run(["cargo", "run", "--release", "--example", "compare", "--", "bench"], check=True)
    else:
        compare(binary, "--record" in sys.argv)
