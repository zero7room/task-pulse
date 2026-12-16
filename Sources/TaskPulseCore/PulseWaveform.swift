import Foundation

/// A single non-overlapping heartbeat spike ready to draw on the 60-second ECG trace.
public struct PulseBeat: Equatable {
    /// Horizontal center in points, strictly increasing across the laid-out array.
    public let x: Double
    /// Left foot in points; guaranteed `>= previous.right`.
    public let left: Double
    /// Right foot in points; guaranteed `<= maxX`.
    public let right: Double
    /// Normalized amplitude in `(0, 1]`, combining recency and burst density.
    public let intensity: Double
    /// Number of raw record timestamps merged into this beat.
    public let count: Int

    public init(x: Double, left: Double, right: Double, intensity: Double, count: Int) {
        self.x = x
        self.left = left
        self.right = right
        self.intensity = intensity
        self.count = count
    }
}

/// Pure, monotonic ECG beat layout. Coalesces dense bursts so waveforms never overlap or fold backwards.
public enum PulseWaveform {
    /// Default half-width of one P-Q-R-S-T complex in points.
    public static let defaultHalfWidth: Double = 10
    /// Minimum center-to-center distance before adjacent timestamps merge into one beat.
    public static let defaultMinSpacing: Double = 23

    /// Maps raw event timestamps onto non-overlapping beats within `[0, headX]`.
    public static func layout(
        pulses: [TimeInterval],
        now: TimeInterval,
        window: TimeInterval = 60,
        width: Double,
        headInset: Double = 6,
        halfWidth: Double = defaultHalfWidth,
        minSpacing: Double = defaultMinSpacing
    ) -> [PulseBeat] {
        guard window > 0, width > halfWidth * 2 + headInset else { return [] }
        let usableWidth = max(1, width - headInset)
        let effectiveSpacing = max(minSpacing, halfWidth * 2 + 2)

        // Keep only finite timestamps inside the visible rolling window, sorted oldest-first.
        let visible = pulses
            .filter { $0.isFinite && now - $0 <= window + 2 && $0 <= now + 0.25 }
            .sorted()
        guard !visible.isEmpty else { return [] }

        func mapX(_ t: TimeInterval) -> Double {
            let clampedAge = max(0, now - t)
            return usableWidth * (1.0 - clampedAge / window)
        }

        // Cluster consecutive beats that would collide horizontally so spikes never overlap.
        struct Cluster {
            var latestTime: TimeInterval
            var xSum: Double
            var count: Int
            var lastX: Double
        }

        var clusters: [Cluster] = []
        for t in visible {
            let cx = mapX(t)
            if var prev = clusters.last, cx - prev.lastX < effectiveSpacing {
                prev.latestTime = max(prev.latestTime, t)
                prev.xSum += cx
                prev.count += 1
                prev.lastX = cx
                clusters[clusters.count - 1] = prev
            } else {
                clusters.append(Cluster(latestTime: t, xSum: cx, count: 1, lastX: cx))
            }
        }

        // Place each cluster cleanly without exceeding usableWidth or crossing its predecessor.
        let rightLimit = usableWidth - 2
        var result: [PulseBeat] = []
        var cursorRight = 0.0

        for cluster in clusters {
            // Bias slightly toward the latest timestamp in a burst while keeping motion smooth.
            let avgX = cluster.xSum / Double(cluster.count)
            var cx = avgX * 0.4 + cluster.lastX * 0.6
            if cx - halfWidth < cursorRight {
                cx = cursorRight + halfWidth
            }
            let left = cx - halfWidth
            let right = cx + halfWidth
            guard right <= rightLimit, right > left, left >= cursorRight else { continue }

            let ageRatio = min(1.0, max(0.0, (now - cluster.latestTime) / window))
            let recencyFactor = 1.0 - ageRatio * 0.42
            let densityBoost = min(0.28, Double(cluster.count - 1) * 0.09)
            let intensity = min(1.0, max(0.32, (0.76 + densityBoost) * recencyFactor))

            result.append(PulseBeat(x: cx, left: left, right: right, intensity: intensity, count: cluster.count))
            cursorRight = right + 1.5
        }

        return result
    }
}
