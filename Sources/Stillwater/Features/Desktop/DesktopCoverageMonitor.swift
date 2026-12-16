import AppKit

/// How much of a screen other app windows cover, measured from the window server's list of on-screen windows.
enum ScreenCoverage {
    private static let columns = 64
    private static let rows = 36

    /// Frames of normal app windows (layer 0) in window-server coordinates, which start at the top left.
    static func appWindowFrames() -> [CGRect] {
        let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
        return (list as? [[String: Any]] ?? []).compactMap { info in
            guard (info[kCGWindowLayer as String] as? Int) == 0,
                  (info[kCGWindowAlpha as String] as? Double ?? 1) > 0.01,
                  let bounds = info[kCGWindowBounds as String] as? NSDictionary,
                  let frame = CGRect(dictionaryRepresentation: bounds as CFDictionary),
                  frame.width > 1, frame.height > 1
            else { return nil }
            return frame
        }
    }

    /// Share (0...1) of `screenFrame`, given in AppKit coordinates, that the windows cover.
    static func coveredFraction(of screenFrame: CGRect, windows: [CGRect], primaryScreenHeight: CGFloat) -> Double {
        let top = primaryScreenHeight - screenFrame.maxY
        var covered = 0
        for row in 0 ..< rows {
            for column in 0 ..< columns {
                let point = CGPoint(
                    x: screenFrame.minX + (Double(column) + 0.5) / Double(columns) * screenFrame.width,
                    y: top + (Double(row) + 0.5) / Double(rows) * screenFrame.height
                )
                if windows.contains(where: { $0.contains(point) }) { covered += 1 }
            }
        }
        return Double(covered) / Double(columns * rows)
    }
}

extension DesktopWallpaperManager {
    func isWallpaperMostlyCovered() -> Bool {
        guard !windows.isEmpty else { return false }
        let frames = ScreenCoverage.appWindowFrames()
        let primaryHeight = NSScreen.screens.first?.frame.height ?? 0
        return windows.allSatisfy { screen, window in
            if !window.occlusionState.contains(.visible) { return true }
            // Use the current work area so the menu bar and Dock do not count as exposed wallpaper.
            let currentScreen = window.screen ?? screen
            return ScreenCoverage.coveredFraction(
                of: currentScreen.visibleFrame, windows: frames, primaryScreenHeight: primaryHeight
            ) >= 0.9
        }
    }

    private static let coverageInterval: TimeInterval = 2

    /// Starts or stops the periodic check to match the settings, and restores the normal rate when it stops.
    func updateCoverageSettings() {
        guard SpineRenderingSettings.coverageLimitEnabled else {
            coverageTimer?.invalidate()
            coverageTimer = nil
            applyCoverageLimit(covered: nil)
            return
        }
        if coverageTimer == nil {
            let timer = Timer(timeInterval: Self.coverageInterval, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.checkCoverage() }
            }
            timer.tolerance = 0.5
            RunLoop.main.add(timer, forMode: .common)
            coverageTimer = timer
        }
        checkCoverage()
    }

    private func checkCoverage() {
        guard windows.values.contains(where: { $0 is DesktopSpineWindow }) else { return }
        applyCoverageLimit(covered: ScreenCoverage.appWindowFrames())
    }

    /// Limits each screen's frame rate by how much of it the given windows cover; nil removes the limits.
    private func applyCoverageLimit(covered frames: [CGRect]?) {
        let primaryHeight = NSScreen.screens.first?.frame.height ?? 0
        let threshold = Double(SpineRenderingSettings.coverageThreshold) / 100
        for (screen, window) in windows {
            guard let host = window.contentView as? SpineInteractionHostView else { continue }
            guard let frames else {
                host.setFrameRateLimit(nil)
                continue
            }
            let fraction = ScreenCoverage.coveredFraction(
                of: screen.frame, windows: frames, primaryScreenHeight: primaryHeight
            )
            host.setFrameRateLimit(fraction >= threshold ? SpineRenderingSettings.coverageFrameRate : nil)
        }
    }
}
