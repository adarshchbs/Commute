import SwiftUI
import AppKit
@main struct Screenshots {
    @MainActor static func main() throws {
        let app = NSApplication.shared
        app.setActivationPolicy(.prohibited)
        for dark in [false, true] {
            app.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
            let m = Model()
            m.connection.enabled = !dark
            m.connection.background = !dark
            m.connection.retry = true
            m.connection.sample = LinkSample(v4: PathCheck(primary: .ok), v6: PathCheck(primary: .ok), server: true, edges: 4)
            m.limits = Limits(enabled: !dark, minutes: dark ? 45 : 120, reserve: dark ? 35 : 50, temperature: 35)
            let cooling = dark ? Cooling(state: "active", startHeat: 31.2, seconds: 289, rpm: 5100) : Cooling(state: "ready", maxSeconds: 360)
            m.snapshot = Snapshot(cooling: cooling, battery: 82, heat: 29.5, thermal: 0, low: false, automaticLowPower: true, maxMinutes: 240, maxTemperature: 40,
                                  reason: dark ? "paused" : "ready", valid: true, enabled: !dark,
                                  minutes: m.limits.minutes, reserve: m.limits.reserve, temperature: 35)
            m.session = Session(end: Date().addingTimeInterval(-600), duration: 1830, reason: "Lid open")
            let view = Panel(updates: UpdateModel(), model: m)
                .background(Color(nsColor: .windowBackgroundColor))
                .environment(\.colorScheme, dark ? .dark : .light)
            let hosting = NSHostingView(rootView: view)
            hosting.frame = NSRect(origin: .zero, size: hosting.fittingSize)
            let window = NSWindow(contentRect: hosting.bounds, styleMask: [.borderless], backing: .buffered, defer: false)
            window.appearance = app.appearance
            window.contentView = hosting
            hosting.layoutSubtreeIfNeeded()
            window.display()
            guard let bitmap = hosting.bitmapImageRepForCachingDisplay(in: hosting.bounds) else { exit(1) }
            hosting.cacheDisplay(in: hosting.bounds, to: bitmap)
            guard let png = bitmap.representation(using: .png, properties: [:]) else { exit(1) }
            try png.write(to: URL(fileURLWithPath: dark ? "docs/paused.png" : "docs/ready.png"))
        }
    }
}
