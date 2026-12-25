# textcustom.py, runs in the checkout of telegram-macos; ghlib.sh puts it in front of times.py for all builds of telegram-macos.
# loom uses RichText.textCustom since 472fbe5695, the public engine (Telegram-iOS, branch loom-macos-pin) does not have it.
# It reads the engine source: when that has the case, nothing changes. Test builds only, never in a request. Arguments: more engine folders.
def _textcustom():
    import os, re, sys
    roots = [os.environ.get("TELEGRAM_ENGINE", "engine"), os.environ.get("RUNNER_TEMP", ".") + "/engine", "D:/e", "C:/e", "submodules/telegram-ios/submodules/TelegramCore"]
    if os.path.basename(sys.argv[0]) == "textcustom.py": roots = sys.argv[1:] + roots
    engine = [f for r in roots for f in (r + "/Sources/TelegramCore/SyncCore/SyncCore_RichText.swift", r + "/Sources/SyncCore/SyncCore_RichText.swift") if os.path.isfile(f)]
    files = ["packages/ChatExportUI/Sources/ChatExport/ChatExportHtmlWriter.swift", "packages/ChatModeTypes/Sources/MessageTypes/InstantPagePreview.swift",
             "packages/ChatModeTypes/Sources/MessageTypes/RichTextMeaning.swift", "packages/InstantPageRendering/Sources/InstantPageCore/Article/InstantPageSuspiciousSender.swift"]
    texts = {f: open(f, "rb").read() for f in files if os.path.isfile(f)}
    texts = {f: t for f, t in texts.items() if b".textCustom(" in t}
    if texts and engine and b"case textCustom(" not in open(engine[0], "rb").read():
        for f, t in texts.items():
            t = re.sub(rb", let \.textCustom\(\w+, _\)", b"", t)
            t = re.sub(rb"(?m)^ *case let \.textCustom\(\w+, _\): return \.transparent\(\w+\)\r?\n", b"", t)
            if b".textCustom(" in t: print("SUM textCustom: another use is left in " + f)
            with open(f, "wb") as out: out.write(t)
        print("SUM textCustom removed for the public engine")
    if not engine: return
    def engine_has(pattern):
        for top, _, names in os.walk(engine[0].split("/Sources/")[0] + "/Sources"):
            for n in names:
                if n.endswith(".swift") and re.search(pattern, open(os.path.join(top, n), "rb").read()): return True
    # the same loom commit uses AuthorizationCodeRequestError.simRefused in one line
    f = "packages/AuthUI/Sources/AuthUI/SignInRequests.swift"
    t = open(f, "rb").read() if os.path.isfile(f) else b""
    if b".simRefused" in t and not engine_has(rb"case simRefused\b"):
        t = re.sub(rb'(?m)^ *case \.simRefused: return "generic"\r?\n', b"", t)
        with open(f, "wb") as out: out.write(t)
        print("SUM simRefused " + ("is left: repair not possible" if b".simRefused" in t else "removed for the public engine"))
    # it also uses Message.voiceOrRoundVideoCaption in one condition
    f = "packages/ChatCore/Sources/ChatCore/ChatMediaVoiceLayoutParameters.swift"
    t = open(f, "rb").read() if os.path.isfile(f) else b""
    if b" message.voiceOrRoundVideoCaption == nil," in t and not engine_has(rb"var voiceOrRoundVideoCaption\b"):
        with open(f, "wb") as out: out.write(t.replace(b" message.voiceOrRoundVideoCaption == nil,", b""))
        print("SUM voiceOrRoundVideoCaption removed for the public engine")
    # and it took Message.audioTranscription out, because the new engine has it
    f = "packages/ChatHistoryModel/Sources/ChatTranslation/MessageTranslation.swift"
    t = open(f, "rb").read() if os.path.isfile(f) else b"var audioTranscription:"
    if b"var audioTranscription:" in t or engine_has(rb"var audioTranscription: *AudioTranscriptionMessageAttribute\? *\{"): return
    line = b"    var audioTranscription: AudioTranscriptionMessageAttribute? { attributes.lazy.compactMap { $0 as? AudioTranscriptionMessageAttribute }.first }"
    t, n = re.subn(rb"(?m)^public extension Message \{(\r?\n)", lambda m: m.group(0) + line + m.group(1), t, count=1)
    if not n and re.search(rb"(?m)^import TelegramCore\r?$", t): # since #7144 this file has no extension of Message
        t, n = t.rstrip() + b"\n\nimport Postbox\npublic extension Message {\n" + line + b"\n}\n", 1
    if n:
        with open(f, "wb") as out: out.write(t)
    print("SUM Message.audioTranscription " + ("put back for the public engine" if n else "is missing: repair not possible"))
_textcustom()
# times.py <git checkout> ...: gives every file a time that is made from its content. Then a build folder from another machine stays valid,
# and only the files that really changed compile again (swift build compares size and time).
import os, subprocess, sys
n = 0
for root in sys.argv[1:]:
    rows = [row.split(b"\t", 1) for row in subprocess.run(["git", "-C", root, "ls-files", "-s", "-z"], stdout=subprocess.PIPE).stdout.split(b"\0") if row]
    crates = tuple(name[:-10] for _, name in rows if name.endswith(b"/Cargo.toml"))  # cargo looks for files that are newer than its output, so its files keep their time
    for about, name in rows:
        mode, sha, _ = about.split()
        if mode == b"160000" or name.startswith(crates): continue
        when = 1500000000 + int(sha[:7], 16)
        try: os.utime(os.path.join(os.fsencode(root), name), (when, when), **({} if os.name == "nt" else {"follow_symlinks": False})); n += 1
        except OSError: pass
print(f"times of {n} files set")
