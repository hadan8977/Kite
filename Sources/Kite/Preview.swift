#if DEBUG
import SwiftUI

extension App {
    // Fixtures deliberately bypass credentials, permissions, devices and other windows.
    func snapshot(_ path: String) async {
        let folder = URL(fileURLWithPath: path)
        let s = session
        func store(_ name: String, view: NSView? = nil, window: NSWindow? = nil) async {
            window?.center()
            window?.order(.below, relativeTo: 0)
            defer { window?.orderOut(nil) }
            guard let view = view ?? window?.contentView?.superview else { return }
            try? await Task.sleep(for: .milliseconds(650))
            guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { fatalError(name) }
            view.cacheDisplay(in: view.bounds, to: rep)
            // The bar and the words are two windows. The sample shows both where they stand.
            if view === host, let words = sheet?.panel, let glass = words.contentView, let second = glass.bitmapImageRepForCachingDisplay(in: glass.bounds) {
                glass.cacheDisplay(in: glass.bounds, to: second)
                let all = self.window.frame.union(words.frame)
                guard let both = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(all.width * 2), pixelsHigh: Int(all.height * 2), bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                                  colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { fatalError(name + " both") }
                both.size = all.size
                NSGraphicsContext.saveGraphicsState(); NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: both)
                for (part, frame) in [(rep, self.window.frame), (second, words.frame)] {
                    part.draw(in: frame.offsetBy(dx: -all.minX, dy: -all.minY), from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: false, hints: nil)
                }
                NSGraphicsContext.restoreGraphicsState()
                try! both.representation(using: .png, properties: [:])!.write(to: folder.appendingPathComponent(name + ".png"))
                return
            }
            try! rep.representation(using: .png, properties: [:])!.write(to: folder.appendingPathComponent(name + ".png"))
        }
        func preview<V: View>(_ name: String, _ size: CGSize?, dark: Bool = false, _ content: V) async {
            let v = NSHostingView(rootView: content.frame(width: size?.width, height: size?.height))
            let p = Panel("Kite Preview", NSRect(origin: .zero, size: v.fittingSize), shadowless: false)
            p.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
            p.contentView = v
            await store(name, view: v, window: p)
        }
        centerBar()
        window.order(.below, relativeTo: 0)
        let review = String(localized: "This week’s review focused on three things. The biggest question was whether readers could see the conclusion at a glance. Next came the chart units, then the old links in the appendix.\n\nUpdate the cover before Wednesday. Move the conclusion below the title, keep the photo, and remove the extra date at the top right.\n\nCheck the charts on Thursday morning. Pages 2 and 6 use different units. Use tens of thousands of yuan on both and note that the figures run through the end of May.\n\nThe two old links in the appendix can wait until next week. The originals are still in the shared folder, so the links won’t affect this presentation.\n\nAsk Xiaoman Lin to review the cover and charts once more before Friday. Once the numbers are confirmed, export the final version.")
        for name in ["rest","live","connecting","input","draft","draft-long","listen","interject","look","think","act","confirm","confirm-draft","typing","keypress",
                     "reply","long","followup","speaking","working","service","access","failed","notice",
                     "listen-long","act-long","work-long","reply-live","huge","huge-dark","confirm-long","failed-long","mixed",
                     "hold","hold-dark","talk","talk-dark","confirm-said","steer","steer-dark","steer-draft","grace","grace-dark","watch","rest-dark"] {
            s.reset()
            s.meter.level = 0; s.voice.level = 0; s.prior = nil
            s.compact = !["input","draft","draft-long","interject","followup","steer","steer-dark","steer-draft"].contains(name)
            s.connecting = name == "connecting"
            s.live = ["live","listen","interject","act","confirm","notice","listen-long","act-long","reply-live","hold","hold-dark","talk","talk-dark","confirm-said"].contains(name)
            s.draft = ""
            switch name {
            case "live": s.meter.level = 0.3
            case "steer", "steer-dark", "steer-draft":
                s.phase = .acting; s.doing = String(localized: "Clicking Archive")
                if name == "steer-draft" { s.draft = String(localized: "PDFs only") }
            case "grace", "grace-dark": s.phase = .confirm; s.pending = String(localized: "Send to Xiaoman Lin"); s.grace.level = 0.62
            case "watch": s.phase = .thinking; s.doing = String(localized: "Watching")
            case "draft-long": s.draft = String(localized: "Open Finder and find the project proposal I sent Xiaoman Lin last Friday afternoon. Put all the unconfirmed times and locations in a table, then check them against the latest schedule I received around 10 this morning.")
            case "draft": s.draft = String(localized: "Summarize last week’s proposal in three points")
            case "listen", "interject":
                s.phase = .hearing; s.meter.level = 0.83; s.transcript = String(localized: "Open Finder and find yesterday’s documents")
                if name == "interject" { s.draft = String(localized: "PDFs only") }
            case "look": s.phase = .thinking; s.doing = String(localized: "Checking Finder")
            case "think": s.phase = .thinking
            case "act": s.phase = .acting; s.doing = String(localized: "Opening Finder")
            case "confirm", "confirm-draft":
                s.phase = .confirm; s.pending = String(localized: "Send to Xiaoman Lin")
                if name == "confirm-draft" { s.compact = false; s.draft = String(localized: "Change it to Friday") }
            case "typing":
                s.phase = .acting; s.doing = String(localized: "Typing “Start the next review when the user first speaks. Check that Kite finds the right window and that the user can take over at any time.”")
            case "hold", "hold-dark":
                s.prior = .acting; s.phase = .hearing; s.meter.level = 0.83
                s.doing = String(localized: "Clicking Archive"); s.transcript = String(localized: "PDFs only")
            case "talk", "talk-dark":
                s.phase = .acting; s.voice.level = 0.7
                s.doing = String(localized: "Clicking Archive"); s.caption = String(localized: "The second one is Thursday at 3 PM.")
            case "confirm-said":
                s.prior = .confirm; s.phase = .hearing; s.meter.level = 0.83
                s.pending = String(localized: "Send to Xiaoman Lin"); s.transcript = String(localized: "Change it to Friday")
            case "keypress": s.phase = .acting; s.doing = String(localized: "Pressing Return")
            case "reply": s.caption = String(localized: "The second one is Thursday at 3 PM.")
            case "long", "followup":
                s.caption = String(localized: "Three things changed last week.\n\n1. The legend on the cover no longer overlaps the title.\n2. Page 6 has new data in the original table.\n3. The presentation now takes 5 minutes.")
            case "speaking": s.phase = .reading; s.caption = String(localized: "There are two reviews in the second week of June.")
            case "working": s.phase = .acting; s.doing = String(localized: "Clicking Send"); s.caption = String(localized: "I’ll send Xiaoman Lin the review time.")
            case "service": s.phase = .failed; s.caption = String(localized: "No service configured"); s.recovery = .open(.model)
            case "access": s.phase = .failed; s.caption = String(localized: "Screen recording access denied"); s.recovery = .open(.general)
            case "failed": s.phase = .failed; s.caption = String(localized: "Connection lost"); s.draft = String(localized: "Summarize this document"); s.recovery = .retry
            case "notice": s.notice = String(localized: "You’re in control")
            case "listen-long":
                s.phase = .hearing; s.meter.level = 0.83
                s.transcript = String(localized: "Open Finder and find the project proposal I sent Xiaoman Lin last Friday afternoon. Put all the unconfirmed times and locations in a table, then check them against the latest schedule I received around 10 this morning.")
            case "act-long": s.phase = .acting; s.doing = String(localized: "Clicking Move all completed items to the archive folder")
            case "work-long":
                s.phase = .acting; s.doing = String(localized: "Clicking Archive")
                s.caption = String(localized: "I found last week’s task list.\nTwelve items are complete.\nI’ll leave the other three in place.")
            case "reply-live": s.caption = String(localized: "Thursday’s 3 PM review has moved to Conference Room 2")
            case "huge", "huge-dark":
                s.caption = [String(localized: "Spring proposal"),String(localized: "Summer proposal"),String(localized: "Fall proposal"),String(localized: "Winter proposal")].map { $0 + "\n" + review }.joined(separator: "\n\n")
            case "confirm-long":
                s.phase = .confirm
                s.pending = String(localized: "Send the revised proposal to Xiaoman Lin and everyone on the review team? I’ll attach this afternoon’s budget update, next week’s presentation schedule, and the attendee list with client contact details. I’ll include this week’s changes in the email. Recipients can download or forward the attachments. You can’t undo this.")
            case "failed-long":
                s.phase = .failed; s.recovery = .retry
                s.caption = String(localized: "I lost the connection before I could finish reading the project review. Check your Wi-Fi connection and try again.")
            case "mixed":
                s.caption = String(localized: "Project Kite v2.3 review draft updated 🪁\n\nThe delivery date on page 12 is now June 18.\nhttps://example.com/reviews/2026/06/18/project-kite-v2.3.pdf\n\n3 attachments.")
            default: break
            }
            window.appearance = NSAppearance(named: ["connecting","input","look","typing","long","access","notice","huge-dark","hold-dark","talk-dark","steer-dark","grace-dark","rest-dark"].contains(name) ? .darkAqua : .aqua)
            s.meter.trail = s.meter.trail.indices.map { s.meter.level * abs(sin(Double($0) * 1.7)) }
            s.grace.level = name.hasPrefix("grace") ? 0.62 : 0
            resize()
            try? await Task.sleep(for: .milliseconds(200))
            resize()
            sheet?.panel.appearance = window.appearance; sheet?.panel.order(.below, relativeTo: 0)
            await store(name, view: host)
        }
        window.orderOut(nil)
        s.reset(); s.history = []; s.notes = []; s.live = false; s.draft = ""; s.compact = true
        func page(_ name: String, _ page: Session.Page, dark: Bool = false, missing: [Access] = [], usage: Usage.Summary? = nil) async {
            await preview("settings-" + name, nil, dark: dark, SettingsView(s: s, page: page, missing: missing, usage: usage))
        }
        await page("history-empty", .history)
        let yesterday = Date.now.addingTimeInterval(-86400)
        s.history = [.init(request: String(localized: "Find last week’s proposal"), result: String(localized: "I found two matching proposals in Documents."), steps: [String(localized: "Finder · Click"),String(localized: "Finder · Scroll")]),
                     .init(time: yesterday, request: String(localized: "Open Finder"), result: String(localized: "App opened"), steps: [])]
        await page("history", .history)
        s.notes = [String(localized: "Reviews are always on Thursday afternoons."), String(localized: "When organizing proposals, list this week’s required changes first, group them by owner, and finish with a link to the original document.")]
        await page("history-memories", .history)
        await page("history-memories-dark", .history, dark: true)
        s.notes = []
        for dark in [false, true] {
            await page("general" + (dark ? "-dark" : ""), .general, dark: dark)
            await page("general-access" + (dark ? "-dark" : ""), .general, dark: dark, missing: Access.allCases)
        }
        let morning = Calendar.current.startOfDay(for: .now)
        var usage = Usage.Summary(count: Count(input: 1190000, cached: 820000, output: 90000))
        for (i,n) in [18,42,95,174,86,24,68,130,212,145,84,127,75].enumerated() {
            usage.hours[morning.addingTimeInterval(Double(i + 7) * 3600)] = n * 1000
        }
        usage.models = ["gpt-5.4": 946000, "gemini-3-flash-preview": 334000]
        usage.sessions = [.init(id: "", title: "", time: morning, tokens: 334000),
                          .init(id: "1", title: s.history[0].request, time: morning.addingTimeInterval(68400), tokens: 904000),
                          .init(id: "2", title: s.history[1].request, time: morning.addingTimeInterval(28800), tokens: 42000)]
        await page("usage", .usage, usage: usage)
        await page("usage-dark", .usage, dark: true, usage: usage)
        await page("usage-empty", .usage, usage: .init())

        // A service without a key, being checked, working, refused, and one of the user's own.
        let p = s.settings, kept = (p.conversation, p.readAloud, p.guideOnly)
        func answer(_ i: Int, _ words: String?) { p.verdicts[p.routes[i].trimmed] = words }
        func refused(_ i: Int) { answer(i, Gateway.refusal(p.routes[i].lead, 401).errorDescription) }
        p.conversation = false; p.readAloud = false; p.guideOnly = false
        await page("model", .model)
        p.setKey(1, "fixture-secret")
        await page("model-checking", .model)
        answer(1, "")
        await page("model-works", .model)
        refused(1)
        await page("model-refused", .model)
        await page("model-refused-dark", .model, dark: true)
        p.choose(1, .ali)
        await page("model-ali", .model)
        p.routes[1] = Route(.decide, .custom)
        await page("model-custom-empty", .model)
        p.routes[1].wire = .messages
        p.move(1, to: "https://api.anthropic.com/v1"); p.setKey(1, "fixture-secret"); p.routes[1].model = "claude-opus-5-6"
        answer(1, "")
        await page("model-custom", .model)
        p.judging = true
        await page("model-judge", .model)
        p.setKey(4, "fixture-secret"); answer(4, "")
        await page("model-judge-dark", .model, dark: true)
        p.judging = false
        await page("voice", .voice)
        await page("voice-dark", .voice, dark: true)
        p.readAloud = true
        await page("voice-speech", .voice)
        p.choose(0, .ai); p.setKey(0, "fixture-secret"); answer(0, "")
        p.choose(2, .eleven); p.setKey(2, "fixture-secret"); refused(2)
        await page("voice-services", .voice)
        await page("voice-services-dark", .voice, dark: true)
        p.choose(0, .custom); p.choose(2, .custom)
        await page("voice-custom", .voice)
        p.conversation = true
        await page("voice-live", .voice)
        p.setKey(3, "fixture-secret"); answer(3, "")
        await page("voice-live-works", .voice)
        (p.conversation, p.readAloud, p.guideOnly) = kept
        let frame = settingsWindow(.general)
        frame.isReleasedWhenClosed = false
        await store("settings-window", window: frame)
        let fresh = Preferences()
        let pages: [(String, Int, Provider?, Bool)] = [
            ("welcome-1", 0, nil, false), ("welcome-2", 1, .ai, false), ("welcome-2-claude", 1, .claude, false), ("welcome-2-custom", 1, .custom, false),
            ("welcome-2-doubao", 1, .volc, true), ("welcome-3", 2, nil, false), ("welcome-1-dark", 0, nil, true)]
        for (name, step, provider, dark) in pages {
            let tour = Tour()
            tour.step = step
            if let provider { fresh.adopt(provider) }
            if provider == .claude { fresh.setKey(1, "fixture-secret"); fresh.verdicts[fresh.brain.trimmed] = "" }
            await preview(name, Welcome.size, dark: dark, Welcome(tour: tour, p: fresh, s: s) {})
        }
        if let screen = NSScreen.main, let drawing = Drawing(screen) {
            await preview("ink", CGSize(width: 320, height: 80), Ink(drawing: drawing, toolsAtTop: true) {})
        }
        await preview("guide", CGSize(width: 338, height: 150),
                      Hint(guides: [Guide(CGPoint(x: 103, y: 19), CGPoint(x: 213, y: 58), .ring, String(localized: "Select Legend first"))]))
        await preview("pointer", CGSize(width: 250, height: 140), Hint(guides: [Guide(CGPoint(x: 110, y: 32), .zero, .point, String(localized: "Open Location"))]))
        await preview("logo", CGSize(width: 160, height: 160), KiteMark().fill(KiteMark.blue))
        NSApp.terminate(nil)
    }
}
#endif
