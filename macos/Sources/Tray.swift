import AppKit
import CoreGraphics
import ServiceManagement

// Menu-bar item and menu. The icon is drawn at runtime, so there are no image files.
public final class Tray: NSObject, NSMenuDelegate
{
    private let cfg: Settings
    private let overlay: Overlay
    private let alarm: AlarmClock
    private let item: NSStatusItem
    private let menu = NSMenu()

    private var miFollow: NSMenuItem!
    private var miPerch: NSMenuItem!
    private var miPerchOn: NSMenuItem!
    private let perchMenu = NSMenu()
    private var miDance: NSMenuItem!
    private var miGlitch: NSMenuItem!
    private var miClaude: NSMenuItem!
    private var miActivity: NSMenuItem!
    private var miClaudeStatus: NSMenuItem!
    private var miConnect: NSMenuItem!
    private var miDisconnect: NSMenuItem!
    private var miChatty: NSMenuItem!
    private var miThrough: NSMenuItem!
    private var miPause: NSMenuItem!
    private var miStartup: NSMenuItem!
    private var miSmall: NSMenuItem!
    private var miMedium: NSMenuItem!
    private var miLarge: NSMenuItem!
    private var miXLarge: NSMenuItem!
    private var miHuge: NSMenuItem!
    private var miTimerStatus: NSMenuItem!
    private var miTimerStop: NSMenuItem!
    private var miTimerSilent: NSMenuItem!
    private var shownCountdown = ""

    // Preset lengths in the Timer submenu: label, seconds.
    private static let Presets: [(String, Double)] =
    [
        ("1 minute", 60), ("5 minutes", 300), ("10 minutes", 600), ("15 minutes", 900),
        ("25 minutes", 1500), ("30 minutes", 1800), ("1 hour", 3600)
    ]

    public init(_ cfg: Settings, _ overlay: Overlay, _ alarm: AlarmClock)
    {
        self.cfg = cfg
        self.overlay = overlay
        self.alarm = alarm
        self.item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        super.init()

        menu.autoenablesItems = false
        menu.delegate = self

        let title = NSMenuItem(title: "Clawd", action: nil, keyEquivalent: "")
        title.isEnabled = false
        menu.addItem(title)
        menu.addItem(.separator())

        menu.addItem(Add("Come here", #selector(OnComeHere)))
        menu.addItem(Add("Say something", #selector(OnSay)))
        menu.addItem(Add("Dance!", #selector(OnDance)))

        // Timer: presets, a custom length or time of day, and a way to stop it.
        let timerItem = NSMenuItem(title: "Timer", action: nil, keyEquivalent: "")
        let timerMenu = NSMenu()
        timerMenu.autoenablesItems = false
        miTimerStatus = NSMenuItem(title: "No timer running", action: nil, keyEquivalent: "")
        miTimerStatus.isEnabled = false
        miTimerStop = Add("Cancel timer", #selector(OnTimerStop))
        timerMenu.addItem(miTimerStatus)
        timerMenu.addItem(miTimerStop)
        timerMenu.addItem(.separator())
        for (i, p) in Tray.Presets.enumerated()
        {
            let mi = Add(p.0, #selector(OnTimerPreset(_:)))
            mi.tag = i
            timerMenu.addItem(mi)
        }
        timerMenu.addItem(.separator())
        timerMenu.addItem(Add("Custom timer or alarm…", #selector(OnTimerCustom)))
        timerMenu.addItem(.separator())
        miTimerSilent = Add("Silent (no chime)", #selector(OnTimerSilent))
        timerMenu.addItem(miTimerSilent)
        timerItem.submenu = timerMenu
        menu.addItem(timerItem)
        menu.addItem(.separator())

        miFollow = Add("Follow my cursor", #selector(OnFollow))
        miPerch = Add("Perch on windows", #selector(OnPerch))
        miDance = Add("Dance to music", #selector(OnDanceToMusic))
        miGlitch = Add("Hologram glitch", #selector(OnGlitch))
        miChatty = Add("Chatty", #selector(OnChatty))
        miThrough = Add("Click through pet", #selector(OnClickThrough))
        for mi in [miFollow, miPerch, miDance, miGlitch, miChatty, miThrough] { menu.addItem(mi!) }

        // Filled in when it opens, so the list is the windows that are actually there now.
        miPerchOn = NSMenuItem(title: "Perch on", action: nil, keyEquivalent: "")
        miPerchOn.isEnabled = true
        perchMenu.autoenablesItems = false
        perchMenu.delegate = self
        perchMenu.addItem(Add("Any window (roam)", #selector(OnPerchAnywhere)))
        miPerchOn.submenu = perchMenu
        menu.insertItem(miPerchOn, at: menu.index(of: miPerch) + 1)

        // Claude Code: hook it up, and choose what he does about it.
        let claude = NSMenuItem(title: "Claude Code", action: nil, keyEquivalent: "")
        let claudeMenu = NSMenu()
        claudeMenu.autoenablesItems = false
        miClaudeStatus = NSMenuItem(title: "", action: nil, keyEquivalent: "")
        miClaudeStatus.isEnabled = false
        miConnect = Add("Connect", #selector(OnConnect))
        miDisconnect = Add("Disconnect", #selector(OnDisconnect))
        miActivity = Add("Show what Claude is doing", #selector(OnActivity))
        miClaude = Add("Alert when Claude needs you", #selector(OnClaudeAlert))
        for mi in [miClaudeStatus, miConnect, miDisconnect] { claudeMenu.addItem(mi!) }
        claudeMenu.addItem(.separator())
        claudeMenu.addItem(miActivity)
        claudeMenu.addItem(miClaude)
        claude.submenu = claudeMenu
        menu.addItem(claude)

        let size = NSMenuItem(title: "Size", action: nil, keyEquivalent: "")
        let sizes = NSMenu()
        sizes.autoenablesItems = false
        miSmall = Add("Small", #selector(OnSmall))
        miMedium = Add("Medium", #selector(OnMedium))
        miLarge = Add("Large", #selector(OnLarge))
        miXLarge = Add("Extra large", #selector(OnXLarge))
        miHuge = Add("Huge", #selector(OnHuge))
        for mi in [miSmall, miMedium, miLarge, miXLarge, miHuge] { sizes.addItem(mi!) }
        size.submenu = sizes
        menu.addItem(size)

        menu.addItem(.separator())
        miPause = Add("Pause", #selector(OnPause))
        menu.addItem(miPause)
        miStartup = Add("Open at login", #selector(OnStartup))
        menu.addItem(miStartup)
        menu.addItem(.separator())
        menu.addItem(Add("Quit", #selector(OnQuit)))

        item.button?.image = BuildIcon(18)
        item.button?.toolTip = "Clawd"
        item.menu = menu

        alarm.Changed = { [weak self] in self?.ShowCountdown() }
        ShowCountdown()
    }

    private func Add(_ text: String, _ sel: Selector) -> NSMenuItem
    {
        let mi = NSMenuItem(title: text, action: sel, keyEquivalent: "")
        mi.target = self
        return mi
    }

    // ---- commands ----

    @objc private func OnComeHere() { overlay.Pet.ComeHere() }
    @objc private func OnSay() { overlay.Pet.Speak() }
    @objc private func OnDance() { overlay.Pet.ForceDance() }

    // ---- timer ----

    @objc private func OnTimerPreset(_ sender: NSMenuItem)
    {
        let p = Tray.Presets[sender.tag]
        alarm.StartFor(p.1, "")
    }

    @objc private func OnTimerStop() { alarm.Stop() }

    @objc private func OnTimerSilent()
    {
        cfg.TimerSilent = !cfg.TimerSilent
        cfg.Save()
        miTimerSilent.state = cfg.TimerSilent ? .on : .off
    }

    // One box for both kinds: a length ("25m", "1h30m") or a time of day ("3:45pm").
    @objc private func OnTimerCustom()
    {
        let a = NSAlert()
        a.messageText = "Set a timer or alarm"
        a.informativeText = "How long, like 25m, 1h30m or 90s.\nOr a time of day, like 3:45pm or 15:45."
        a.addButton(withTitle: "Start")
        a.addButton(withTitle: "Cancel")

        let when = NSTextField(frame: NSRect(x: 0, y: 30, width: 240, height: 24))
        when.placeholderString = "25m"
        let label = NSTextField(frame: NSRect(x: 0, y: 0, width: 240, height: 24))
        label.placeholderString = "What's it for? (optional)"
        let box = NSView(frame: NSRect(x: 0, y: 0, width: 240, height: 54))
        box.addSubview(when)
        box.addSubview(label)
        a.accessoryView = box
        a.window.initialFirstResponder = when

        NSApp.activate(ignoringOtherApps: true)
        while a.runModal() == .alertFirstButtonReturn
        {
            if let end = AlarmClock.Parse(when.stringValue)
            {
                alarm.Start(end, label.stringValue)
                return
            }
            a.informativeText = "Couldn't read \"\(when.stringValue)\". Try 25m, 1h30m, 90s, 3:45pm or 15:45."
        }
    }

    // The countdown beside the crab in the menu bar, while a timer runs.
    private func ShowCountdown()
    {
        guard let button = item.button else { return }
        let text = alarm.Running ? " " + AlarmClock.Format(alarm.Remaining) : ""
        if text == shownCountdown { return }
        shownCountdown = text
        item.length = text.isEmpty ? NSStatusItem.squareLength : NSStatusItem.variableLength
        button.imagePosition = text.isEmpty ? .imageOnly : .imageLeft
        button.attributedTitle = NSAttributedString(string: text, attributes:
            [.font: NSFont.monospacedDigitSystemFont(ofSize: NSFont.systemFontSize, weight: .regular)])
        button.toolTip = alarm.Running ? "Clawd — " + TimerStatus() : "Clawd"
        RefreshTimer()
    }

    private func TimerStatus() -> String
    {
        if alarm.Ringing { return "Ringing" }
        if !alarm.Running { return "No timer running" }
        let f = DateFormatter()
        f.timeStyle = .short
        f.dateStyle = .none
        let what = alarm.Label.isEmpty ? "" : alarm.Label + " — "
        return what + AlarmClock.Format(alarm.Remaining) + " left (rings at " + f.string(from: alarm.EndsAt) + ")"
    }

    private func RefreshTimer()
    {
        miTimerStatus.title = TimerStatus()
        miTimerStop.title = alarm.Ringing ? "Stop alarm" : "Cancel timer"
        miTimerStop.isEnabled = alarm.Running || alarm.Ringing
        miTimerSilent.state = cfg.TimerSilent ? .on : .off
    }

    @objc private func OnFollow() { cfg.FollowCursor = !cfg.FollowCursor; cfg.Save() }
    @objc private func OnPerch() { cfg.Perch = !cfg.Perch; cfg.Save() }
    @objc private func OnDanceToMusic() { cfg.Dance = !cfg.Dance; cfg.Save() }
    @objc private func OnGlitch() { cfg.Glitch = !cfg.Glitch; cfg.Save() }
    @objc private func OnClaudeAlert()
    {
        cfg.ClaudeAlert = !cfg.ClaudeAlert
        cfg.Save()
        if !cfg.ClaudeAlert { overlay.Pet.AcknowledgeClaude() }
    }
    @objc private func OnActivity() { cfg.ClaudeActivity = !cfg.ClaudeActivity; cfg.Save() }

    @objc private func OnConnect()
    {
        if let err = ClaudeHooks.Connect() { ShowError(err); return }
        overlay.Pet.SayText("hooked up to claude!", 3.5)
        overlay.Pet.SetMood(.happy, 2)
        overlay.Pet.Emit(1, 4)
    }

    @objc private func OnDisconnect()
    {
        if let err = ClaudeHooks.Disconnect() { ShowError(err); return }
        overlay.Pet.SayText("unhooked from claude", 3)
    }

    private func ShowError(_ text: String)
    {
        let a = NSAlert()
        a.messageText = "Clawd couldn't change your Claude Code settings"
        a.informativeText = text
        NSApp.activate(ignoringOtherApps: true)
        a.runModal()
    }

    @objc private func OnChatty() { cfg.Chatty = !cfg.Chatty; cfg.Save() }

    @objc private func OnClickThrough()
    {
        cfg.ClickThrough = !cfg.ClickThrough
        overlay.ApplyClickThrough()
        cfg.Save()
    }

    @objc private func OnPerchAnywhere() { overlay.Pet.Unpin() }

    @objc private func OnPerchOnWindow(_ sender: NSMenuItem)
    {
        guard let w = overlay.Pet.Watcher.Find(CGWindowID(sender.tag)) else { return }
        if !cfg.Perch { cfg.Perch = true; cfg.Save() }    // picking a window implies perching
        overlay.Pet.PinTo(w)
    }

    @objc private func OnSmall() { SetScale(0.72) }
    @objc private func OnMedium() { SetScale(1.0) }
    @objc private func OnLarge() { SetScale(1.45) }
    @objc private func OnXLarge() { SetScale(2.2) }     // big enough to spot across the room
    @objc private func OnHuge() { SetScale(3.0) }

    private func SetScale(_ s: Double)
    {
        cfg.Scale = s
        overlay.ApplyScale()
        overlay.Pet.Emit(0, 8)
        cfg.Save()
    }

    @objc private func OnPause() { overlay.SetPaused(!cfg.Paused) }
    @objc private func OnStartup() { SetStartup(!IsStartupEnabled()) }
    @objc private func OnQuit() { NSApp.terminate(nil) }

    // ---- checkmarks ----

    public func menuNeedsUpdate(_ menu: NSMenu)
    {
        if menu === perchMenu { RebuildPerchMenu() } else { Refresh() }
    }

    // ---- "Perch on" window list ----

    private func RebuildPerchMenu()
    {
        // The pet's own 0.3s poll is frozen while a menu is tracking, so rescan here or the
        // list would be whatever was on screen when the menu opened.
        overlay.Pet.Watcher.Poll()

        perchMenu.removeAllItems()

        let pinned = overlay.Pet.PinnedWindow
        let any = Add("Any window (roam)", #selector(OnPerchAnywhere))
        any.state = pinned == 0 ? .on : .off
        perchMenu.addItem(any)
        perchMenu.addItem(.separator())

        let windows = overlay.Pet.Watcher.Windows
        if windows.isEmpty
        {
            let none = NSMenuItem(title: "No windows open", action: nil, keyEquivalent: "")
            none.isEnabled = false
            perchMenu.addItem(none)
            return
        }

        for w in windows
        {
            let mi = Add(Tray.Label(w, windows), #selector(OnPerchOnWindow(_:)))
            mi.tag = Int(w.Id)                      // the id, not the row: the list can move
            mi.state = w.Id == pinned ? .on : .off
            perchMenu.addItem(mi)
        }
    }

    // Without Screen Recording the window server only hands over the owner's name, so two
    // windows of one app are told apart by their place in the front-to-back order. With the
    // permission granted the real title is there and gets used instead.
    static func Label(_ w: DeskWindow, _ all: [DeskWindow]) -> String
    {
        let owner = w.Owner.trimmingCharacters(in: .whitespaces)
        let name = owner.isEmpty ? "Window" : owner
        let title = w.Title.trimmingCharacters(in: .whitespaces)
        if !title.isEmpty { return Trim(name + " — " + title, 54) }

        let same = all.filter { $0.Owner == w.Owner }
        if same.count > 1, let n = same.firstIndex(where: { $0.Id == w.Id })
        {
            return Trim(name, 44) + " (\(n + 1))"
        }
        return Trim(name, 54)
    }

    static func Trim(_ s: String, _ limit: Int) -> String
    {
        if s.count <= limit { return s }
        return String(s.prefix(limit - 1)).trimmingCharacters(in: .whitespaces) + "…"
    }

    private func Refresh()
    {
        miFollow.state = cfg.FollowCursor ? .on : .off
        miPerch.state = cfg.Perch ? .on : .off
        miDance.state = cfg.Dance ? .on : .off
        miGlitch.state = cfg.Glitch ? .on : .off
        miClaude.state = cfg.ClaudeAlert ? .on : .off
        miActivity.state = cfg.ClaudeActivity ? .on : .off
        switch ClaudeHooks.CurrentStatus()
        {
        case .connected:
            miClaudeStatus.title = "Connected"
            miConnect.title = "Reconnect"
            miDisconnect.isEnabled = true
        case .outdated:
            miClaudeStatus.title = "Connected to an old copy of Clawd"
            miConnect.title = "Repair connection"
            miDisconnect.isEnabled = true
        case .notConnected:
            miClaudeStatus.title = "Not connected"
            miConnect.title = "Connect"
            miDisconnect.isEnabled = false
        }
        miChatty.state = cfg.Chatty ? .on : .off
        miThrough.state = cfg.ClickThrough ? .on : .off
        miPause.state = cfg.Paused ? .on : .off
        miStartup.state = IsStartupEnabled() ? .on : .off
        miSmall.state = cfg.Scale < 0.85 ? .on : .off
        miMedium.state = (cfg.Scale >= 0.85 && cfg.Scale < 1.2) ? .on : .off
        miLarge.state = (cfg.Scale >= 1.2 && cfg.Scale < 1.8) ? .on : .off
        miXLarge.state = (cfg.Scale >= 1.8 && cfg.Scale < 2.6) ? .on : .off
        miHuge.state = cfg.Scale >= 2.6 ? .on : .off
        RefreshTimer()
    }

    public func ShowMenu()
    {
        Refresh()
        menu.popUp(positioning: nil, at: NSEvent.mouseLocation, in: nil)
    }

    // ---- open at login ----

    private func IsStartupEnabled() -> Bool
    {
        return SMAppService.mainApp.status == .enabled
    }

    private func SetStartup(_ on: Bool)
    {
        do
        {
            if on { try SMAppService.mainApp.register() }
            else { try SMAppService.mainApp.unregister() }
        }
        catch
        {
            // Registering only works from inside a signed .app bundle; running the bare
            // binary straight out of the build directory will land here.
            Log.Once("open at login: \(error)")
        }
    }

    // ---- runtime-drawn icon ----

    private func BuildIcon(_ size: CGFloat) -> NSImage
    {
        let img = NSImage(size: NSSize(width: size, height: size), flipped: true)
        { _ in
            guard let ctx = NSGraphicsContext.current?.cgContext else { return false }
            ctx.setShouldAntialias(false)                 // pixel art: no antialiasing

            let u = Double(size) / 12.6
            let cx = Double(size) / 2.0
            let cy = Double(size) / 2.0 - 0.5 * u         // sprite spans -4..+5 units

            // A template image is a mask, so the body is drawn solid and the eyes are
            // punched back out of it. The menu bar then tints the whole thing for us,
            // light mode or dark.
            ctx.setFillColor(NSColor.black.cgColor)
            for r in Tray.CrabRects(u)
            {
                ctx.fill(CGRect(x: Snap(cx + r.minX), y: Snap(cy + r.minY),
                                width: max(1, Snap(r.width)), height: max(1, Snap(r.height))))
            }

            ctx.setBlendMode(.clear)
            let e = max(1, Snap(u * 1.7))
            ctx.fill(CGRect(x: Snap(cx - 2.6 * u - e / 2), y: Snap(cy - 2.05 * u - e / 2), width: e, height: e))
            ctx.fill(CGRect(x: Snap(cx + 2.6 * u - e / 2), y: Snap(cy - 2.05 * u - e / 2), width: e, height: e))
            return true
        }
        img.isTemplate = true
        return img
    }

    // Clawd's silhouette on the unit grid, matching Character.BuildParts.
    static func CrabRects(_ u: Double) -> [CGRect]
    {
        var l: [CGRect] = []
        l.append(CGRect(x: -5 * u, y: -4 * u, width: 10 * u, height: 7 * u))    // body
        l.append(CGRect(x: -6 * u, y: -2 * u, width: 1 * u, height: 2 * u))     // left claw
        l.append(CGRect(x: 5 * u, y: -2 * u, width: 1 * u, height: 2 * u))      // right claw
        for x in [-5.0, -2.25, 0.5, 3.25]
        {
            l.append(CGRect(x: x * u, y: 3 * u, width: 1.75 * u, height: 2 * u))
        }
        l.append(CGRect(x: -0.5 * u, y: 3 * u, width: 1 * u, height: 1 * u))    // shallow middle notch
        return l
    }

    public func Dispose()
    {
        NSStatusBar.system.removeStatusItem(item)
    }
}

private func Snap(_ v: CGFloat) -> CGFloat { return v.rounded() }
