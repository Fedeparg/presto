import AppKit
import SwiftUI
import Testing
@testable import PrestoUI

/// Taking something out of the title bar lays the window out at once. While SwiftUI takes a page apart, the system closes the app.
@MainActor @Suite(.alone) struct TitlebarLeaveTests {
    @Test func whatIsInTheTitleBarWaitsForThePageToBeTakenApart() async throws {
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 400, height: 300), styleMask: [.titled, .closable], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let holder = TitlebarHolder()
        holder.show([(AnyView(Text(verbatim: "A")), .leading), (AnyView(Text(verbatim: "B")), .trailing)])
        window.contentView?.addSubview(holder)
        let room = PanelTitlebarRoom.Accessory()
        window.addTitlebarAccessoryViewController(room)
        let accessories = window.titlebarAccessoryViewControllers
        try #require(accessories.count == 3)

        holder.remove()
        room.leave()

        #expect(window.titlebarAccessoryViewControllers.count == 3, "still there: SwiftUI has not finished")
        #expect(accessories.allSatisfy { $0.view.isHidden }, "but out of sight")
        for _ in 0..<1000 where !window.titlebarAccessoryViewControllers.isEmpty { await Task.yield() }
        #expect(window.titlebarAccessoryViewControllers.isEmpty)
    }
}
