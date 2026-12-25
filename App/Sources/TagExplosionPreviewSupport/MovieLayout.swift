import Foundation

/// Persistierte Fensterposition und optionale manuelle Wunschgröße der Videovorschau.
/// Beide Werte beschreiben das Basisfenster ohne temporäre Seitenleisten-Verbreiterung.
public struct MovieWindowGeometry: Equatable, Sendable, Codable {
    public static let defaultsKey = "movieWindowGeometry"

    public var topLeft: CGPoint?
    public var customContentSize: CGSize?

    public init(topLeft: CGPoint? = nil, customContentSize: CGSize? = nil) {
        self.topLeft = topLeft
        self.customContentSize = customContentSize
    }

    public var validated: MovieWindowGeometry {
        let validTopLeft: CGPoint? = if let point = topLeft, point.x.isFinite, point.y.isFinite {
            point
        } else {
            nil
        }
        let validSize: CGSize? = if let size = customContentSize,
                                    size.width.isFinite, size.height.isFinite,
                                    size.width > 0, size.height > 0 {
            CGSize(width: max(MovieLayout.minimumWidth, size.width.rounded()),
                   height: max(MovieLayout.minimumHeight, size.height.rounded()))
        } else {
            nil
        }
        return MovieWindowGeometry(topLeft: validTopLeft, customContentSize: validSize)
    }

    public static func load(from defaults: UserDefaults, key: String = defaultsKey) -> MovieWindowGeometry {
        guard let data = defaults.data(forKey: key),
              let decoded = try? JSONDecoder().decode(MovieWindowGeometry.self, from: data) else {
            return MovieWindowGeometry()
        }
        return decoded.validated
    }

    public func save(to defaults: UserDefaults, key: String = defaultsKey) {
        let clean = validated
        if clean.topLeft == nil && clean.customContentSize == nil {
            defaults.removeObject(forKey: key)
            return
        }
        if let data = try? JSONEncoder().encode(clean) {
            defaults.set(data, forKey: key)
        }
    }
}

public enum MovieLayout {
    public static let strip: CGFloat = 39
    public static let sidebar: CGFloat = 244
    public static let minimumHeight: CGFloat = 200 + strip
    public static let minimumWidth: CGFloat = 280

    public struct ResolvedWindowFrame: Equatable, Sendable {
        public let frame: CGRect
        public let baseFrame: CGRect
        public let extraWidth: CGFloat
        public let shift: CGFloat

        public init(frame: CGRect, baseFrame: CGRect, extraWidth: CGFloat, shift: CGFloat) {
            self.frame = frame
            self.baseFrame = baseFrame
            self.extraWidth = extraWidth
            self.shift = shift
        }
    }

    public static func availableContentSize(in visibleFrame: CGRect) -> CGSize {
        CGSize(width: max(minimumWidth, visibleFrame.width - 30),
               height: max(minimumHeight, visibleFrame.height - 70))
    }

    public static func contentSize(for image: CGSize, available: CGSize) -> CGSize {
        let ratio = image.width / image.height
        let aspect = ratio.isFinite && ratio > 0 ? ratio : 16.0 / 9
        let height = min(available.height - strip, aspect < 1 ? 620 : 760, 1100 / aspect,
                         available.width / aspect)
        return CGSize(width: max(minimumWidth, (height * aspect).rounded()),
                      height: max(minimumHeight, height.rounded() + strip))
    }

    /// Nur die tatsächlich hinzugefügte Breite zurücknehmen. Eine manuelle
    /// Änderung der Fenstergröße bei geöffneter Spalte bleibt damit erhalten.
    public static func expandedFrame(_ frame: CGRect, within screen: CGRect) -> CGRect {
        var result = frame
        result.size.width = min(screen.width, frame.width + sidebar)
        result.origin.x = max(screen.minX, min(frame.minX, screen.maxX - result.width))
        return result
    }

    /// Wählt den sichtbaren Bildschirm mit der größten Schnittfläche zum Rahmen.
    /// Liegt der Rahmen vollständig außerhalb aller Bildschirme, greift der Ersatzbildschirm.
    public static func targetScreen(for frame: CGRect, screens: [CGRect], fallback: CGRect) -> (screen: CGRect, overlapped: Bool) {
        let validScreens = screens.filter { $0.width > 0 && $0.height > 0 && $0.origin.x.isFinite && $0.origin.y.isFinite }
        var bestScreen: CGRect?
        var bestArea: CGFloat = 0
        for candidate in validScreens {
            let intersection = frame.intersection(candidate)
            guard !intersection.isNull, intersection.width > 0, intersection.height > 0 else { continue }
            let area = intersection.width * intersection.height
            if area > bestArea {
                bestArea = area
                bestScreen = candidate
            }
        }
        if let bestScreen {
            return (bestScreen, true)
        }
        if fallback.width > 0 && fallback.height > 0 {
            return (fallback, false)
        }
        if let first = validScreens.first {
            return (first, false)
        }
        return (CGRect(x: 0, y: 0, width: 1130, height: 750), false)
    }

    /// Klemmt den gesamten Fensterrahmen vollständig in den sichtbaren Bereich
    /// eines vorhandenen Bildschirms (horizontal und vertikal), sodass die
    /// Titelleiste immer unter der Menüleiste und das Fenster stets verschiebbar bleibt.
    public static func clampedFrame(
        _ frame: CGRect,
        screens: [CGRect],
        fallback: CGRect,
        minimumSize: CGSize
    ) -> CGRect {
        let (screen, overlapped) = targetScreen(for: frame, screens: screens, fallback: fallback)
        return clamp(frame, within: screen, centered: !overlapped, minimumSize: minimumSize)
    }

    /// Berechnet Ziel- und Basisrahmen der Videovorschau aus gespeicherter Position,
    /// optionaler Wunschgröße, aktueller Videogröße, Bildschirmen und Seitenleistenzustand.
    public static func resolvedFrame(
        geometry: MovieWindowGeometry,
        videoSize: CGSize,
        frameDelta: CGSize,
        screens: [CGRect],
        fallback: CGRect,
        expanded: Bool
    ) -> ResolvedWindowFrame {
        let clean = geometry.validated
        let safeDelta = CGSize(width: max(0, frameDelta.width), height: max(0, frameDelta.height))
        let minWindowSize = CGSize(width: minimumWidth + safeDelta.width,
                                   height: minimumHeight + safeDelta.height)

        let screen: CGRect
        let placeAtTopLeft: Bool
        if let topLeft = clean.topLeft {
            // Liegt der gespeicherte Ankerpunkt selbst auf einem sichtbaren
            // Bildschirm, bleibt das Fenster dort — auch wenn ein breiteres
            // Folgevideo sonst stärker in den Nachbarmonitor hineinragen würde.
            if let anchoredScreen = screenContaining(topLeft: topLeft, in: screens) {
                screen = anchoredScreen
                placeAtTopLeft = true
            } else {
                let probeContent = clean.customContentSize
                    ?? contentSize(for: videoSize, available: availableContentSize(in: fallback))
                let probeWidth = max(minWindowSize.width, probeContent.width + safeDelta.width)
                let probeHeight = max(minWindowSize.height, probeContent.height + safeDelta.height)
                let probe = CGRect(x: topLeft.x, y: topLeft.y - probeHeight, width: probeWidth, height: probeHeight)
                let chosen = targetScreen(for: probe, screens: screens, fallback: fallback)
                screen = chosen.screen
                placeAtTopLeft = chosen.overlapped
            }
        } else {
            let chosen = targetScreen(for: .null, screens: screens, fallback: fallback)
            screen = chosen.screen
            placeAtTopLeft = false
        }

        let content = clean.customContentSize
            ?? contentSize(for: videoSize, available: availableContentSize(in: screen))
        let desiredWidth = content.width + safeDelta.width
        let desiredHeight = content.height + safeDelta.height
        let desiredRect: CGRect
        if placeAtTopLeft, let topLeft = clean.topLeft {
            desiredRect = CGRect(x: topLeft.x, y: topLeft.y - desiredHeight,
                                 width: desiredWidth, height: desiredHeight)
        } else {
            desiredRect = CGRect(x: screen.minX + ((screen.width - desiredWidth) / 2).rounded(),
                                 y: screen.minY + ((screen.height - desiredHeight) / 2).rounded(),
                                 width: desiredWidth, height: desiredHeight)
        }

        let baseFrame = clamp(desiredRect, within: screen, centered: !placeAtTopLeft, minimumSize: minWindowSize)
        guard expanded else {
            return ResolvedWindowFrame(frame: baseFrame, baseFrame: baseFrame, extraWidth: 0, shift: 0)
        }

        let expandedMinWidth = min(screen.width, minimumWidth + sidebar + safeDelta.width)
        let shouldWiden = videoSize.height > videoSize.width || baseFrame.width < expandedMinWidth
        let finalFrame: CGRect
        if shouldWiden {
            let widened = expandedFrame(baseFrame, within: screen)
            finalFrame = clamp(widened, within: screen, centered: false,
                               minimumSize: CGSize(width: expandedMinWidth, height: minWindowSize.height))
        } else {
            finalFrame = baseFrame
        }
        return ResolvedWindowFrame(
            frame: finalFrame,
            baseFrame: baseFrame,
            extraWidth: max(0, finalFrame.width - baseFrame.width),
            shift: baseFrame.minX - finalFrame.minX
        )
    }

    /// Leitet die zu speichernde Basisgeometrie aus dem aktuellen Fensterrahmen ab.
    public static func baseGeometry(
        from frame: CGRect,
        frameDelta: CGSize,
        extraWidth: CGFloat,
        shift: CGFloat,
        recordCustomSize: Bool,
        existing: MovieWindowGeometry
    ) -> MovieWindowGeometry {
        let safeDelta = CGSize(width: max(0, frameDelta.width), height: max(0, frameDelta.height))
        let topLeft = CGPoint(x: (frame.minX + shift).rounded(), y: frame.maxY.rounded())
        var customSize = existing.customContentSize
        if recordCustomSize {
            let contentWidth = max(minimumWidth, (frame.width - safeDelta.width - max(0, extraWidth)).rounded())
            let contentHeight = max(minimumHeight, (frame.height - safeDelta.height).rounded())
            customSize = CGSize(width: contentWidth, height: contentHeight)
        }
        return MovieWindowGeometry(topLeft: topLeft, customContentSize: customSize).validated
    }

    private static func screenContaining(topLeft: CGPoint, in screens: [CGRect]) -> CGRect? {
        guard topLeft.x.isFinite, topLeft.y.isFinite else { return nil }
        // In AppKit-Koordinaten liegt maxY exakt auf dem oberen Rand von visibleFrame.
        // Deshalb x in [minX, maxX) und y in (minY, maxY] prüfen.
        return screens.first { screen in
            screen.width > 0 && screen.height > 0
                && topLeft.x >= screen.minX && topLeft.x < screen.maxX
                && topLeft.y > screen.minY && topLeft.y <= screen.maxY
        }
    }

    private static func clamp(
        _ frame: CGRect,
        within screen: CGRect,
        centered: Bool,
        minimumSize: CGSize
    ) -> CGRect {
        let maxWidth = max(1, screen.width)
        let maxHeight = max(1, screen.height)
        let minWidth = min(max(1, minimumSize.width), maxWidth)
        let minHeight = min(max(1, minimumSize.height), maxHeight)

        let width = min(maxWidth, max(minWidth, frame.width.isFinite ? frame.width.rounded() : minWidth))
        let height = min(maxHeight, max(minHeight, frame.height.isFinite ? frame.height.rounded() : minHeight))

        let rawX: CGFloat
        let rawY: CGFloat
        if centered || !frame.origin.x.isFinite || !frame.origin.y.isFinite {
            rawX = screen.minX + ((screen.width - width) / 2).rounded()
            rawY = screen.minY + ((screen.height - height) / 2).rounded()
        } else {
            // Obere Kante verankert halten, wenn die Höhe wegen eines kleineren
            // Bildschirms gekürzt werden muss — so bleibt die Titelleiste stabil.
            rawX = frame.minX.rounded()
            rawY = (frame.maxY - height).rounded()
        }

        let x = min(max(rawX, screen.minX), screen.maxX - width)
        let y = min(max(rawY, screen.minY), screen.maxY - height)
        return CGRect(x: x, y: y, width: width, height: height)
    }
}
