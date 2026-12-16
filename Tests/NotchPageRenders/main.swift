// SPDX-License-Identifier: GPL-3.0-or-later
//
// Entry point of the page renders (render.sh). Each page check draws its page
// with sample data, expects a picture, and writes it as <page>.png when
// OPENBAR_NOTCH_PAGES_RENDER_DIR names a folder. Exits 1 if any check fails.

import AppKit
import SwiftUI

_ = NSApplication.shared
NSApp.setActivationPolicy(.prohibited)
// Preferences live in memory: registered, never written.
UserDefaults.standard.register(defaults: Defaults.registeredDefaults.merging(PageRender.forcedDefaults) { $1 })

MainActor.assumeIsolated {
    NotchPageRenders.run()
    SectionGalleryRender.run()
    SelectorVariantsRender.run()
    AppIconChecks.run()
    AgentsTextChecks.run()
    HitAreaChecks.run()
    DiarioRender.run()
}
print("notch-page-renders: \(PageRender.checks) checks, \(PageRender.failures) failed")
exit(PageRender.failures == 0 ? 0 : 1)
