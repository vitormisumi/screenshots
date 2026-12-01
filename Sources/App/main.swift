import AppKit

// No storyboard or nib: build the app object graph in code and hand control to
// AppKit's run loop. Top-level code is not main-actor isolated in Swift 5
// language mode, so bridge explicitly; AppKit itself runs this on the main thread.
MainActor.assumeIsolated {
    let application = NSApplication.shared
    let appDelegate = AppDelegate()
    application.delegate = appDelegate
    application.setActivationPolicy(.accessory)
    application.run()
}
