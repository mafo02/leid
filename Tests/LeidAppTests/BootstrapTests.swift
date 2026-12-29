import AppKit
import Testing
@testable import LeidApp

@Test func mainWindowUsesRequiredInitialAndMinimumSizes() {
    #expect(MainWindowConfiguration.size == NSSize(width: 960, height: 640))
    #expect(MainWindowConfiguration.minimumSize == NSSize(width: 480, height: 320))
}

@Test func applicationDisplayNamePreservesProductSpelling() {
    #expect(AppIdentity.displayName == "Leið")
}
