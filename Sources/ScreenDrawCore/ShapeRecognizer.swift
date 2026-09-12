import CoreGraphics
import Foundation

/// A clean geometric shape inferred from a freehand stroke.
public enum RecognizedShape: Equatable {
    case line(from: CGPoint, to: CGPoint)
    case arrow(from: CGPoint, to: CGPoint)
    case rectangle(CGRect)
    /// Ellipse with semi-axes `radii` and rotation in radians about `center`.
    case ellipse(center: CGPoint, radii: CGSize, rotation: CGFloat)
    /// A closed polygon such as a triangle, described by its corners.
    case polygon([CGPoint])
    /// An open run of straight segments, such as an "L" or a "[" bracket.
    case polyline([CGPoint])
}

/// Wing tips for an arrow whose shaft runs from `from` to `to`.
public func arrowheadPoints(from: CGPoint, to: CGPoint, width: CGFloat) -> (CGPoint, CGPoint) {
    let dx = to.x - from.x
    let dy = to.y - from.y
    let length = hypot(dx, dy)
    guard length > 1 else { return (to, to) }

    let ux = dx / length
    let uy = dy / length
    let head = max(16, width * 4.5)
    let wing = head * 0.55
    let base = CGPoint(x: to.x - ux * head, y: to.y - uy * head)
    let px = -uy
    let py = ux
    return (
        CGPoint(x: base.x + px * wing, y: base.y + py * wing),
        CGPoint(x: base.x - px * wing, y: base.y - py * wing)
    )
}

/// Infers clean shapes from freehand input, in the spirit of GoodNotes' hold-to-snap gesture.
///
/// Lines use a total-least-squares (PCA) fit rather than the endpoint chord, so a sloppy start or
/// a hook when lifting no longer skews the result. Circles use an algebraic fit refined by
/// Gauss-Newton, and are accepted on angular coverage so a nearly-closed loop still snaps.
/// Closed-shape scores are mean deviations in points divided by the bounding-box diagonal, which
/// makes them directly comparable so the genuinely best fit wins at any drawing size.
public struct ShapeRecognizer {
    public var minimumPointCount = 6
    public var minimumSize: CGFloat = 16

    /// Line fit limits, relative to the length of the fitted line.
    public var lineRMSTolerance: CGFloat = 0.035
    public var lineMaximumTolerance: CGFloat = 0.13
    /// How far a line may lean to one side of its chord before it counts as a bend instead.
    public var lineBendTolerance: CGFloat = 0.02

    /// Largest endpoint gap that still counts as a closed outline, over the diagonal. Generous,
    /// because people rarely land back on the exact point they started from.
    public var closingTolerance: CGFloat = 0.42

    /// Closed-shape fit limits, each a mean deviation over the diagonal.
    public var circleTolerance: CGFloat = 0.075
    public var ellipseTolerance: CGFloat = 0.09
    public var rectangleTolerance: CGFloat = 0.07

    /// Caps on a fit's 90th-percentile residual, over the diagonal. The mean alone lets
    /// corner-heavy outlines such as a rotated square, or a scribble that happens to fill an
    /// oval band, slip through once the mean tolerances are loose enough to be usefully
    /// sensitive. A high percentile catches those while staying immune to one stray wobble.
    public var circleSpreadTolerance: CGFloat = 0.06
    public var shapeSpreadTolerance: CGFloat = 0.09

    /// Fraction of a full turn a stroke must cover before it can snap to a circle.
    public var circleCoverage: CGFloat = 0.68
    /// Ovals may leave a slightly larger gap than circles and still snap when coverage is high.
    public var ovalCoverage: CGFloat = 0.62
    /// Favour a true circle unless an ellipse fits clearly better.
    public var circlePreference: CGFloat = 1.25

    /// Corner-detection tolerance for multi-segment strokes, over the diagonal.
    public var cornerTolerance: CGFloat = 0.03
    /// Straightness required of each segment, relative to that segment's length. Loose enough for
    /// a shaky hand; it is the bow check below, not this one, that rules out smooth curves.
    public var segmentRMSTolerance: CGFloat = 0.045
    /// A run may bow by this much of its length before it counts as curved rather than straight.
    public var bowTolerance: CGFloat = 0.014
    /// ...or by this share of its own wobble, which tolerates a slight bias on a clean run.
    public var bowShare: CGFloat = 0.65

    /// Smallest turn at an interior corner, in degrees, for it to count as a real corner.
    public var minimumCornerAngle: CGFloat = 11
    public var maximumCorners = 9
    /// Shortest run that counts as its own segment, as a share of the diagonal. Small enough to
    /// keep the short edges of a many-sided polygon or a zig-zag.
    public var minimumSegmentShare: CGFloat = 0.055

    /// Lines and segments within this many degrees of an axis are snapped flat.
    public var axisSnapDegrees: CGFloat = 8
    /// Target spacing for arc-length resampling before fitting.
    public var resampleSpacing: CGFloat = 2.5
    /// Side-length ratio within which a quadrilateral is treated as a square/rectangle pair.
    public var sideEqualityTolerance: CGFloat = 0.14
    /// Corner angle may differ from 90° by this many degrees and still regularize to a rectangle.
    public var rightAngleTolerance: CGFloat = 16
    /// Two sides of a triangle may differ by this fraction and still count as an isosceles pair.
    public var isoscelesTolerance: CGFloat = 0.16
    /// Endpoint gap (over diagonal) that still closes a 3-corner stroke into a triangle.
    public var triangleClosingTolerance: CGFloat = 0.55
    /// Ellipse aspect at or above this stays an oval; below it collapses to a true circle.
    public var circleOvalAspectThreshold: CGFloat = 1.18
    /// Circle residual peak/mean above this with four angular spikes means "corners", not a circle.
    public var circleCornerPeakRatio: CGFloat = 3.4

    public static let `default` = ShapeRecognizer()

    public init() {}

    public func recognize(_ rawPoints: [CGPoint]) -> RecognizedShape? {
        let deduped = Self.removingDuplicates(rawPoints)
        let points = Self.resample(deduped, spacing: resampleSpacing)
        guard points.count >= minimumPointCount,
              let first = points.first,
              let last = points.last
        else { return nil }

        let box = Self.boundingBox(of: points)
        let diagonal = hypot(box.width, box.height)
        guard diagonal >= minimumSize else { return nil }

        if let line = fitLine(points) {
            return line
        }

        // Arrow wings are easier to see on the denser original samples when available.
        if let arrow = fitArrow(points.count >= 12 ? points : deduped) {
            return arrow
        }

        let isClosed = Self.distance(first, last) <= closingTolerance * diagonal

        var candidates: [(shape: RecognizedShape, error: CGFloat, isCircle: Bool)] = []

        if let fit = fitCircle(points) {
            let residuals = circleResiduals(points, center: fit.center, radius: fit.radius)
            let summary = Self.summarize(residuals)
            let error = summary.mean / diagonal
            let coverage = Self.angularCoverage(points, about: fit.center)
            let cornered = hasCornerEvidence(
                points,
                center: fit.center,
                radius: fit.radius,
                residuals: residuals
            )
            if coverage >= circleCoverage * 2 * .pi,
               summary.spread <= circleSpreadTolerance * diagonal,
               !cornered {
                candidates.append((
                    .ellipse(
                        center: fit.center,
                        radii: CGSize(width: fit.radius, height: fit.radius),
                        rotation: 0
                    ),
                    error,
                    true
                ))
            }
        }

        if isClosed {
            if let ellipse = fitRotatedEllipse(points) {
                let shape = normalizedEllipse(ellipse)
                let fit = Self.summarize(
                    ellipseResiduals(
                        points,
                        center: ellipse.center,
                        radii: ellipse.radii,
                        rotation: ellipse.rotation
                    )
                )
                if fit.spread <= shapeSpreadTolerance * diagonal {
                    let isCircle: Bool
                    if case let .ellipse(_, radii, _) = shape {
                        isCircle = Self.aspect(of: radii) < circleOvalAspectThreshold
                    } else {
                        isCircle = false
                    }
                    candidates.append((shape, fit.mean / diagonal, isCircle))
                }
            }

            let fit = Self.summarize(rectangleResiduals(points, in: box))
            if fit.spread <= shapeSpreadTolerance * diagonal {
                candidates.append((.rectangle(box), fit.mean / diagonal, false))
            }
        } else if let ellipse = fitRotatedEllipse(points) {
            let fit = Self.summarize(
                ellipseResiduals(
                    points,
                    center: ellipse.center,
                    radii: ellipse.radii,
                    rotation: ellipse.rotation
                )
            )
            let coverage = Self.angularCoverage(points, about: ellipse.center)
            let aspect = Self.aspect(of: ellipse.radii)
            if aspect >= circleOvalAspectThreshold,
               coverage >= ovalCoverage * 2 * .pi,
               fit.spread <= shapeSpreadTolerance * diagonal,
               fit.mean / diagonal <= ellipseTolerance {
                candidates.append((
                    .ellipse(center: ellipse.center, radii: ellipse.radii, rotation: ellipse.rotation),
                    fit.mean / diagonal,
                    false
                ))
            }
        }

        let best = bestCandidate(candidates)

        if case .rectangle? = best {
            if let oval = preferredOval(in: candidates) {
                return oval
            }
            return best
        }

        // Triangles, boxes, and polylines override a soft circle/ellipse when they fit.
        if let segments = resolveSegments(points, diagonal: diagonal, isClosed: isClosed) {
            return segments
        }

        return best
    }

    /// Segment fit with near-closed triangle/box promotion (open 3–4 corner runs become polygons).
    private func resolveSegments(
        _ points: [CGPoint],
        diagonal: CGFloat,
        isClosed: Bool
    ) -> RecognizedShape? {
        if let segments = fitSegments(points, diagonal: diagonal, isClosed: isClosed) {
            if case let .polyline(corners) = segments, let arrow = arrowFromCorners(corners) {
                return arrow
            }
            return regularize(closeIfTriangle(segments, diagonal: diagonal))
        }

        // Retry as closed when the gap is still plausible for a hand-drawn triangle/box.
        // Only keep 3–4 corner results so an open circular arc is not forced into an n-gon.
        if !isClosed,
           let first = points.first,
           let last = points.last,
           Self.distance(first, last) <= triangleClosingTolerance * diagonal,
           let segments = fitSegments(points, diagonal: diagonal, isClosed: true) {
            switch segments {
            case let .polygon(corners) where corners.count == 3 || corners.count == 4:
                return regularize(segments)
            default:
                break
            }
        }

        // Dedicated triangle fallback: looser gates for rounded corners / bowed sides.
        if let triangle = fitTriangle(points, diagonal: diagonal) {
            return regularize(triangle)
        }

        return nil
    }

    /// Looser 3-side fit used when generic `fitSegments` rejects a hand-drawn triangle.
    private func fitTriangle(_ points: [CGPoint], diagonal: CGFloat) -> RecognizedShape? {
        let rmsTolerance = segmentRMSTolerance * 1.4
        let bowLimit = bowTolerance * 1.4
        let minimumSegment = max(10, 0.04 * diagonal)
        let intersectionLimit = 0.45 * diagonal
        let simplifyFactors: [CGFloat] = [1, 1.6, 2.2]

        for factor in simplifyFactors {
            let tolerance = cornerTolerance * factor * diagonal
            if let open = fitTriangleRuns(
                points,
                isClosed: false,
                simplifyTolerance: tolerance,
                minimumSegment: minimumSegment,
                rmsTolerance: rmsTolerance,
                bowLimit: bowLimit,
                intersectionLimit: intersectionLimit
            ) {
                if let closed = closeTriangleCandidate(open, diagonal: diagonal),
                   Self.isValidTriangle(closed, diagonal: diagonal) {
                    return .polygon(closed)
                }
            }

            let gapOK: Bool = {
                guard let first = points.first, let last = points.last else { return false }
                return Self.distance(first, last) <= triangleClosingTolerance * diagonal
            }()
            if gapOK,
               let closed = fitTriangleRuns(
                   points,
                   isClosed: true,
                   simplifyTolerance: tolerance,
                   minimumSegment: minimumSegment,
                   rmsTolerance: rmsTolerance,
                   bowLimit: bowLimit,
                   intersectionLimit: intersectionLimit
               ),
               case let .polygon(corners) = closed,
               Self.isValidTriangle(corners, diagonal: diagonal) {
                return .polygon(corners)
            }
        }

        return nil
    }

    /// Extract a 3-gon from an open polyline candidate when the free ends nearly meet.
    private func closeTriangleCandidate(_ shape: RecognizedShape, diagonal: CGFloat) -> [CGPoint]? {
        switch shape {
        case let .polygon(corners) where corners.count == 3:
            return corners
        case let .polyline(corners):
            guard let first = corners.first, let last = corners.last else { return nil }
            guard Self.distance(first, last) <= triangleClosingTolerance * diagonal else { return nil }
            if corners.count == 4 {
                return [corners[0], corners[1], corners[2]]
            }
            if corners.count == 3 {
                return corners
            }
            return nil
        default:
            return nil
        }
    }

    private static func isValidTriangle(_ corners: [CGPoint], diagonal: CGFloat) -> Bool {
        guard corners.count == 3 else { return false }
        let area = abs(
            (corners[1].x - corners[0].x) * (corners[2].y - corners[0].y)
                - (corners[2].x - corners[0].x) * (corners[1].y - corners[0].y)
        ) / 2
        guard area >= 0.02 * diagonal * diagonal else { return false }

        for index in 0..<3 {
            let previous = corners[(index + 2) % 3]
            let current = corners[index]
            let next = corners[(index + 1) % 3]
            // turnAngle is 0 when collinear; real triangle corners turn well past that.
            guard Self.turnAngle(previous, current, next) >= 12 else { return false }
        }
        return true
    }

    private func fitTriangleRuns(
        _ points: [CGPoint],
        isClosed: Bool,
        simplifyTolerance: CGFloat,
        minimumSegment: CGFloat,
        rmsTolerance: CGFloat,
        bowLimit: CGFloat,
        intersectionLimit: CGFloat
    ) -> RecognizedShape? {
        var working = points
        if isClosed, let first = points.first, let last = points.last,
           Self.distance(first, last) > minimumSegment {
            working.append(first)
        }

        let indices = mergingRoundedCorners(
            Self.simplifyIndices(working, tolerance: simplifyTolerance),
            in: working,
            shorterThan: minimumSegment
        )

        let runCount = indices.count - 1
        // Open triangle: 3 sides (start + 2 bends + end). Closed: 3 sides.
        guard runCount == 3 else { return nil }

        var axes: [Axis] = []
        for index in 0..<runCount {
            let lower = indices[index]
            let upper = indices[index + 1]
            let chord = Self.distance(working[lower], working[upper])
            guard chord >= minimumSegment else { return nil }

            let trim = max(1, (upper - lower) / 7)
            let core = (upper - lower) > (2 * trim + 2)
                ? working[(lower + trim)...(upper - trim)]
                : working[lower...upper]

            let axis = fitAxis(core)
            var squaredSum: CGFloat = 0
            for point in core {
                let deviation = Self.offset(of: point, from: axis)
                squaredSum += deviation * deviation
            }
            let rms = sqrt(squaredSum / CGFloat(core.count))
            guard rms <= rmsTolerance * chord else { return nil }

            guard let bow = Self.bow(of: core) else { return nil }
            guard bow.offset <= bowLimit * chord || bow.offset <= bowShare * bow.rms else {
                return nil
            }
            axes.append(axis)
        }

        let turns = isClosed ? Array(0..<runCount) : Array(1..<runCount)
        for index in turns {
            let previous = axes[(index + runCount - 1) % runCount].direction
            let current = axes[index].direction
            let cross = abs(previous.x * current.y - previous.y * current.x)
            let dot = abs(previous.x * current.x + previous.y * current.y)
            let degrees = atan2(cross, dot) * 180 / .pi
            guard degrees >= minimumCornerAngle else { return nil }
        }

        if isClosed {
            var corners: [CGPoint] = []
            for index in 0..<runCount {
                let previous = axes[(index + runCount - 1) % runCount]
                guard let corner = Self.intersection(previous, axes[index]),
                      Self.distance(corner, working[indices[index]]) <= intersectionLimit
                else { return nil }
                corners.append(corner)
            }
            return .polygon(corners)
        }

        guard let first = working.first, let last = working.last else { return nil }
        var corners: [CGPoint] = [Self.projection(of: first, onto: axes[0])]
        for index in 1..<runCount {
            guard let corner = Self.intersection(axes[index - 1], axes[index]),
                  Self.distance(corner, working[indices[index]]) <= intersectionLimit
            else { return nil }
            corners.append(corner)
        }
        corners.append(Self.projection(of: last, onto: axes[runCount - 1]))
        return .polyline(corners)
    }

    /// Open polylines that are clearly a triangle get closed into a 3-gon.
    private func closeIfTriangle(_ shape: RecognizedShape, diagonal: CGFloat) -> RecognizedShape {
        guard case let .polyline(corners) = shape else { return shape }

        // start + two bends + end  →  four points describing three sides
        if corners.count == 4,
           let first = corners.first,
           let last = corners.last,
           Self.distance(first, last) <= triangleClosingTolerance * diagonal {
            return .polygon([corners[0], corners[1], corners[2]])
        }

        // Already three corners whose free ends nearly meet
        if corners.count == 3,
           let first = corners.first,
           let last = corners.last,
           Self.distance(first, last) <= triangleClosingTolerance * diagonal {
            return .polygon(corners)
        }

        return shape
    }

    /// Collapse near-round ellipses to true circles.
    private func normalizedEllipse(
        _ ellipse: (center: CGPoint, radii: CGSize, rotation: CGFloat)
    ) -> RecognizedShape {
        let aspect = Self.aspect(of: ellipse.radii)
        if aspect < circleOvalAspectThreshold {
            let radius = (ellipse.radii.width + ellipse.radii.height) / 2
            return .ellipse(
                center: ellipse.center,
                radii: CGSize(width: radius, height: radius),
                rotation: 0
            )
        }
        return .ellipse(center: ellipse.center, radii: ellipse.radii, rotation: ellipse.rotation)
    }

    private static func aspect(of radii: CGSize) -> CGFloat {
        max(radii.width, radii.height) / max(0.001, min(radii.width, radii.height))
    }

    /// True when radial residuals spike in roughly four angular sectors (a box, not a circle).
    private func hasCornerEvidence(
        _ points: [CGPoint],
        center: CGPoint,
        radius: CGFloat,
        residuals: [CGFloat]
    ) -> Bool {
        guard radius > 0, points.count == residuals.count, !residuals.isEmpty else { return false }

        let mean = residuals.reduce(0, +) / CGFloat(residuals.count)
        guard mean > 0 else { return false }
        let peak = residuals.max() ?? 0
        guard peak >= circleCornerPeakRatio * mean else { return false }

        // Bin residuals by angle; a box lights up four roughly orthogonal sectors.
        var bins = [CGFloat](repeating: 0, count: 8)
        var counts = [CGFloat](repeating: 0, count: 8)
        for (point, residual) in zip(points, residuals) {
            let angle = atan2(point.y - center.y, point.x - center.x)
            var normalized = angle / (2 * .pi)
            if normalized < 0 { normalized += 1 }
            let index = min(7, Int(normalized * 8))
            bins[index] = max(bins[index], residual)
            counts[index] += 1
        }
        let activePeaks = bins.enumerated().filter {
            counts[$0.offset] > 0 && $0.element >= circleCornerPeakRatio * mean
        }.map(\.offset)

        // Need four peaks and at least one opposite pair — noisy circles rarely meet both.
        guard activePeaks.count >= 4 else { return false }
        return activePeaks.contains { activePeaks.contains(($0 + 4) % 8) }
    }

    /// When a rectangle and an oval both look plausible, keep the oval if it is clearly elongated.
    private func preferredOval(
        in candidates: [(shape: RecognizedShape, error: CGFloat, isCircle: Bool)]
    ) -> RecognizedShape? {
        let rectError = candidates.first(where: {
            if case .rectangle = $0.shape { return true }
            return false
        })?.error ?? .greatestFiniteMagnitude

        var bestOval: (shape: RecognizedShape, error: CGFloat)?
        for candidate in candidates where !candidate.isCircle {
            guard case let .ellipse(_, radii, _) = candidate.shape else { continue }
            guard Self.aspect(of: radii) >= circleOvalAspectThreshold,
                  candidate.error <= ellipseTolerance
            else { continue }
            if bestOval == nil || candidate.error < bestOval!.error {
                bestOval = (candidate.shape, candidate.error)
            }
        }
        guard let oval = bestOval, oval.error <= rectError * 1.4 else { return nil }
        return oval.shape
    }

    private func bestCandidate(
        _ candidates: [(shape: RecognizedShape, error: CGFloat, isCircle: Bool)]
    ) -> RecognizedShape? {
        func tolerance(for candidate: (shape: RecognizedShape, error: CGFloat, isCircle: Bool)) -> CGFloat {
            if candidate.isCircle { return circleTolerance }
            switch candidate.shape {
            case .rectangle: return rectangleTolerance
            default: return ellipseTolerance
            }
        }

        var viable = candidates.filter { $0.error <= tolerance(for: $0) }

        // Soft ovals that are nearly round become circles so they don't steal true circles.
        viable = viable.map { candidate in
            guard !candidate.isCircle,
                  case let .ellipse(center, radii, _) = candidate.shape,
                  Self.aspect(of: radii) < circleOvalAspectThreshold
            else { return candidate }
            let radius = (radii.width + radii.height) / 2
            return (
                .ellipse(center: center, radii: CGSize(width: radius, height: radius), rotation: 0),
                candidate.error,
                true
            )
        }

        guard let lowest = viable.min(by: { $0.error < $1.error }) else { return nil }

        let circle = viable.first(where: { $0.isCircle })

        // Prefer a true circle when it is competitive with the best other fit.
        if let circle,
           circle.error <= lowest.error * circlePreference {
            // Prefer rectangle over a soft circle when the bbox is boxy.
            if let rect = viable.first(where: {
                if case .rectangle = $0.shape { return true }
                return false
            }),
               rect.error <= circle.error * 1.15 {
                return rect.shape
            }
            return circle.shape
        }

        return lowest.shape
    }

    // MARK: - Line

    /// Total-least-squares line fit; endpoints come from the extreme projections onto the fit.
    private func fitLine(_ points: [CGPoint]) -> RecognizedShape? {
        let count = CGFloat(points.count)
        let mean = Self.centroid(of: points)

        var sxx: CGFloat = 0, syy: CGFloat = 0, sxy: CGFloat = 0
        for point in points {
            let dx = point.x - mean.x
            let dy = point.y - mean.y
            sxx += dx * dx
            syy += dy * dy
            sxy += dx * dy
        }

        let angle = 0.5 * atan2(2 * sxy, sxx - syy)
        let direction = CGPoint(x: cos(angle), y: sin(angle))
        let normal = CGPoint(x: -direction.y, y: direction.x)

        var lowest = CGFloat.greatestFiniteMagnitude
        var highest = -CGFloat.greatestFiniteMagnitude
        var squaredSum: CGFloat = 0
        var largest: CGFloat = 0

        for point in points {
            let dx = point.x - mean.x
            let dy = point.y - mean.y
            let along = dx * direction.x + dy * direction.y
            let across = abs(dx * normal.x + dy * normal.y)
            lowest = min(lowest, along)
            highest = max(highest, along)
            squaredSum += across * across
            largest = max(largest, across)
        }

        let length = highest - lowest
        guard length >= minimumSize else { return nil }

        let rms = sqrt(squaredSum / count)
        guard rms <= lineRMSTolerance * length,
              largest <= lineMaximumTolerance * length
        else { return nil }

        // A shallow bend fits a straight line deceptively well, because the fit tilts to split
        // the difference and halves the apparent deviation. Checking the lean against the chord
        // catches it, so a wide "V" is passed on to the segment fit instead of being flattened.
        // The ends are trimmed so a hook while starting or lifting doesn't read as a bend.
        if let bend = Self.bow(of: Self.interior(of: points, trimming: 0.1)) {
            guard bend.offset <= lineBendTolerance * length else { return nil }
        }

        var from = CGPoint(x: mean.x + direction.x * lowest, y: mean.y + direction.y * lowest)
        var to = CGPoint(x: mean.x + direction.x * highest, y: mean.y + direction.y * highest)

        // Keep the stroke's drawing direction.
        if let start = points.first, Self.distance(start, to) < Self.distance(start, from) {
            swap(&from, &to)
        }
        let snapped = snapToAxis(from: from, to: to)
        return .line(from: snapped.0, to: snapped.1)
    }

    /// A shaft with a V-shaped head at the far end. The full stroke fails the line fit because
    /// the wings pull the RMS up, so the shaft is fitted from the first 70% of samples.
    private func fitArrow(_ points: [CGPoint]) -> RecognizedShape? {
        guard points.count >= 12 else { return nil }
        let shaftCount = max(8, points.count * 7 / 10)
        let shaft = Array(points.prefix(shaftCount))
        guard case let .line(from, to) = fitLine(shaft) else { return nil }

        let length = Self.distance(from, to)
        guard length >= minimumSize * 1.4 else { return nil }

        let dx = to.x - from.x
        let dy = to.y - from.y
        let ux = dx / length
        let uy = dy / length
        let nx = -uy
        let ny = ux

        let head = Array(points.suffix(from: shaftCount - 2))
        var minSide = CGFloat.greatestFiniteMagnitude
        var maxSide = -CGFloat.greatestFiniteMagnitude
        var farthest: CGFloat = 0

        for point in head {
            let along = (point.x - to.x) * ux + (point.y - to.y) * uy
            let across = (point.x - to.x) * nx + (point.y - to.y) * ny
            minSide = min(minSide, across)
            maxSide = max(maxSide, across)
            farthest = max(farthest, hypot(point.x - to.x, point.y - to.y))
            // A true head sits at the tip, not back down the shaft.
            if along < -0.28 * length { return nil }
        }

        let wing = 0.07 * length
        guard maxSide > wing, minSide < -wing else { return nil }
        guard farthest > 0.1 * length, farthest < 0.48 * length else { return nil }
        return .arrow(from: from, to: to)
    }

    /// A polyline that is a long first run with two short wings at the far end.
    private func arrowFromCorners(_ corners: [CGPoint]) -> RecognizedShape? {
        guard corners.count >= 4 else { return nil }
        let start = corners[0]
        let tip = corners[1]
        let shaft = Self.distance(start, tip)
        guard shaft >= minimumSize * 1.4 else { return nil }

        let rest = Array(corners.dropFirst(2))
        let dx = tip.x - start.x
        let dy = tip.y - start.y
        let ux = dx / shaft
        let uy = dy / shaft
        let nx = -uy
        let ny = ux

        var minSide = CGFloat.greatestFiniteMagnitude
        var maxSide = -CGFloat.greatestFiniteMagnitude
        for point in rest {
            let dist = Self.distance(point, tip)
            guard dist > 0.08 * shaft, dist < 0.5 * shaft else { return nil }
            let across = (point.x - tip.x) * nx + (point.y - tip.y) * ny
            minSide = min(minSide, across)
            maxSide = max(maxSide, across)
        }
        guard maxSide > 0.04 * shaft, minSide < -0.04 * shaft else { return nil }
        return .arrow(from: start, to: tip)
    }

    /// Flattens a segment that sits within `axisSnapDegrees` of horizontal or vertical.
    private func snapToAxis(from: CGPoint, to: CGPoint) -> (CGPoint, CGPoint) {
        let degrees = abs(atan2(to.y - from.y, to.x - from.x) * 180 / .pi)
        let fromHorizontal = min(degrees, 180 - degrees)
        let fromVertical = abs(degrees - 90)

        if fromHorizontal <= axisSnapDegrees {
            let y = (from.y + to.y) / 2
            return (CGPoint(x: from.x, y: y), CGPoint(x: to.x, y: y))
        }
        if fromVertical <= axisSnapDegrees {
            let x = (from.x + to.x) / 2
            return (CGPoint(x: x, y: from.y), CGPoint(x: x, y: to.y))
        }
        return (from, to)
    }

    // MARK: - Straight segments

    /// An infinite line, as a point on it plus a unit direction.
    private struct Axis {
        var origin: CGPoint
        var direction: CGPoint
    }

    /// Straightens a stroke made of several straight runs, such as an "L", "[" or a rotated box.
    ///
    /// Each run is fitted from its interior only, because the ends of a run are where a
    /// hand-drawn corner rounds off. Corners then come from intersecting neighbouring fits,
    /// which stays crisp even when the drawn corner is a wide curve.
    private func fitSegments(_ points: [CGPoint], diagonal: CGFloat, isClosed: Bool) -> RecognizedShape? {
        let minimumSegment = max(12, minimumSegmentShare * diagonal)

        // Close the loop so the final edge is fitted too, unless the stroke already ends back
        // where it began — appending then would leave a degenerate zero-length run.
        var working = points
        if isClosed, let first = points.first, let last = points.last,
           Self.distance(first, last) > minimumSegment {
            working.append(first)
        }
        let indices = mergingRoundedCorners(
            Self.simplifyIndices(working, tolerance: cornerTolerance * diagonal),
            in: working,
            shorterThan: minimumSegment
        )

        let runCount = indices.count - 1
        guard runCount >= 2 else { return nil }

        let cornerCount = isClosed ? runCount : runCount + 1
        guard cornerCount >= 3, cornerCount <= maximumCorners else { return nil }

        var axes: [Axis] = []
        for index in 0..<runCount {
            let lower = indices[index]
            let upper = indices[index + 1]
            let chord = Self.distance(working[lower], working[upper])
            guard chord >= minimumSegment else { return nil }

            // Ignore the corner-rounding at each end when judging straightness.
            let trim = max(1, (upper - lower) / 7)
            let core = (upper - lower) > (2 * trim + 2)
                ? working[(lower + trim)...(upper - trim)]
                : working[lower...upper]

            let axis = fitAxis(core)
            var squaredSum: CGFloat = 0
            for point in core {
                let deviation = Self.offset(of: point, from: axis)
                squaredSum += deviation * deviation
            }
            let count = CGFloat(core.count)
            let rms = sqrt(squaredSum / count)
            guard rms <= segmentRMSTolerance * chord else { return nil }

            // A curve bows to one side of its own chord, which is what keeps a smooth arc from
            // being chopped into a chain of chords.
            guard let bow = Self.bow(of: core) else { return nil }
            guard bow.offset <= bowTolerance * chord || bow.offset <= bowShare * bow.rms else {
                return nil
            }

            axes.append(axis)
        }

        // Neighbouring runs must actually turn, otherwise this is one line split by noise.
        // A closed stroke also turns between its last run and its first.
        let turns = isClosed ? Array(0..<runCount) : Array(1..<runCount)
        for index in turns {
            let previous = axes[(index + runCount - 1) % runCount].direction
            let current = axes[index].direction
            let cross = abs(previous.x * current.y - previous.y * current.x)
            let dot = abs(previous.x * current.x + previous.y * current.y)
            let degrees = atan2(cross, dot) * 180 / .pi
            guard degrees >= minimumCornerAngle else { return nil }
        }

        var corners: [CGPoint] = []
        let limit = 0.35 * diagonal

        if isClosed {
            for index in 0..<runCount {
                let previous = axes[(index + runCount - 1) % runCount]
                guard let corner = Self.intersection(previous, axes[index]),
                      Self.distance(corner, working[indices[index]]) <= limit
                else { return nil }
                corners.append(corner)
            }
            return .polygon(corners)
        }

        guard let first = working.first, let last = working.last else { return nil }
        corners.append(Self.projection(of: first, onto: axes[0]))
        for index in 1..<runCount {
            guard let corner = Self.intersection(axes[index - 1], axes[index]),
                  Self.distance(corner, working[indices[index]]) <= limit
            else { return nil }
            corners.append(corner)
        }
        corners.append(Self.projection(of: last, onto: axes[runCount - 1]))

        return .polyline(axisAligned(corners))
    }

    /// Total-least-squares direction of a run of points.
    private func fitAxis(_ points: ArraySlice<CGPoint>) -> Axis {
        let mean = Self.centroid(of: Array(points))
        var sxx: CGFloat = 0, syy: CGFloat = 0, sxy: CGFloat = 0
        for point in points {
            let dx = point.x - mean.x
            let dy = point.y - mean.y
            sxx += dx * dx
            syy += dy * dy
            sxy += dx * dy
        }
        let angle = 0.5 * atan2(2 * sxy, sxx - syy)
        return Axis(origin: mean, direction: CGPoint(x: cos(angle), y: sin(angle)))
    }

    /// How consistently a run of points leans to one side of its own chord.
    ///
    /// This has to be measured against the chord rather than a least-squares fit: that fit runs
    /// through the centroid, so its signed offsets always average to zero no matter how curved
    /// the run is. A curve leaves `offset` close to `rms`; random wobble cancels to near zero.
    private struct Bow {
        var offset: CGFloat
        var rms: CGFloat
    }

    private static func bow(of points: ArraySlice<CGPoint>) -> Bow? {
        guard points.count > 2 else { return nil }

        // Anchor the chord on averaged ends rather than the two extreme points: a single jittered
        // endpoint would tilt the reference and make the measurement scale with the hand's
        // wobble instead of averaging out over the run.
        let group = max(1, points.count / 8)
        let head = centroid(of: Array(points.prefix(group)))
        let tail = centroid(of: Array(points.suffix(group)))
        let span = distance(head, tail)
        guard span > 0 else { return nil }

        let axis = Axis(
            origin: head,
            direction: CGPoint(x: (tail.x - head.x) / span, y: (tail.y - head.y) / span)
        )

        var sum: CGFloat = 0
        var squaredSum: CGFloat = 0
        for point in points {
            let deviation = offset(of: point, from: axis)
            sum += deviation
            squaredSum += deviation * deviation
        }
        let count = CGFloat(points.count)
        return Bow(offset: abs(sum / count), rms: sqrt(squaredSum / count))
    }

    /// The middle of a run, with the ends dropped. Hooks when starting or lifting live at the
    /// ends, as does the rounding of a hand-drawn corner, so straightness is judged in here.
    private static func interior(of points: [CGPoint], trimming share: CGFloat) -> ArraySlice<CGPoint> {
        let trim = Int(share * CGFloat(points.count))
        guard trim > 0, points.count > 2 * trim + 2 else { return points[points.indices] }
        return points[trim..<(points.count - trim)]
    }

    /// Signed perpendicular offset from the axis; the sign says which side the point falls on.
    private static func offset(of point: CGPoint, from axis: Axis) -> CGFloat {
        let dx = point.x - axis.origin.x
        let dy = point.y - axis.origin.y
        return dx * axis.direction.y - dy * axis.direction.x
    }

    private static func projection(of point: CGPoint, onto axis: Axis) -> CGPoint {
        let dx = point.x - axis.origin.x
        let dy = point.y - axis.origin.y
        let along = dx * axis.direction.x + dy * axis.direction.y
        return CGPoint(
            x: axis.origin.x + axis.direction.x * along,
            y: axis.origin.y + axis.direction.y * along
        )
    }

    private static func intersection(_ lhs: Axis, _ rhs: Axis) -> CGPoint? {
        let cross = lhs.direction.x * rhs.direction.y - lhs.direction.y * rhs.direction.x
        guard abs(cross) > 1e-6 else { return nil }

        let dx = rhs.origin.x - lhs.origin.x
        let dy = rhs.origin.y - lhs.origin.y
        let along = (dx * rhs.direction.y - dy * rhs.direction.x) / cross
        return CGPoint(
            x: lhs.origin.x + lhs.direction.x * along,
            y: lhs.origin.y + lhs.direction.y * along
        )
    }

    /// Hand-drawn corners are rounded, so simplification often reports them as two nearby
    /// corners joined by a stub. This collapses those stubs, keeping the sharper corner and
    /// leaving the stroke's endpoints in place.
    private func mergingRoundedCorners(
        _ indices: [Int],
        in points: [CGPoint],
        shorterThan minimumSegment: CGFloat
    ) -> [Int] {
        var result = indices

        while result.count > 3 {
            var shortest: (position: Int, length: CGFloat)?
            for position in 0..<(result.count - 1) {
                let length = Self.distance(points[result[position]], points[result[position + 1]])
                if length < minimumSegment, length < (shortest?.length ?? .greatestFiniteMagnitude) {
                    shortest = (position, length)
                }
            }
            guard let stub = shortest else { break }

            let first = stub.position
            let second = stub.position + 1
            let firstIsInterior = first > 0
            let secondIsInterior = second < result.count - 1
            guard firstIsInterior || secondIsInterior else { break }

            let dropIndex: Int
            if firstIsInterior && secondIsInterior {
                // Keep whichever corner turns more sharply.
                let firstTurn = Self.turnAngle(
                    points[result[first - 1]], points[result[first]], points[result[second]]
                )
                let secondTurn = Self.turnAngle(
                    points[result[first]], points[result[second]], points[result[second + 1]]
                )
                dropIndex = firstTurn >= secondTurn ? second : first
            } else {
                dropIndex = firstIsInterior ? first : second
            }
            result.remove(at: dropIndex)
        }

        return result
    }

    /// Snaps near-axis segments flat, cascading from the first corner so shared corners agree.
    private func axisAligned(_ corners: [CGPoint]) -> [CGPoint] {
        guard corners.count > 1 else { return corners }

        var result = corners
        for index in 0..<(result.count - 1) {
            let start = result[index]
            let end = result[index + 1]
            let degrees = abs(atan2(end.y - start.y, end.x - start.x) * 180 / .pi)

            if min(degrees, 180 - degrees) <= axisSnapDegrees {
                result[index + 1] = CGPoint(x: end.x, y: start.y)
            } else if abs(degrees - 90) <= axisSnapDegrees {
                result[index + 1] = CGPoint(x: start.x, y: end.y)
            }
        }
        return result
    }

    // MARK: - Closed shape fits

    /// Algebraic (Kåsa) circle fit refined by a few Gauss-Newton steps on the true
    /// geometric residual, which removes the algebraic fit's bias toward larger radii.
    private func fitCircle(_ points: [CGPoint]) -> (center: CGPoint, radius: CGFloat)? {
        var sx: CGFloat = 0, sy: CGFloat = 0
        var sxx: CGFloat = 0, syy: CGFloat = 0, sxy: CGFloat = 0
        var sz: CGFloat = 0, sxz: CGFloat = 0, syz: CGFloat = 0

        for point in points {
            let z = point.x * point.x + point.y * point.y
            sx += point.x
            sy += point.y
            sxx += point.x * point.x
            syy += point.y * point.y
            sxy += point.x * point.y
            sz += z
            sxz += point.x * z
            syz += point.y * z
        }

        let matrix = (
            (sxx, sxy, sx),
            (sxy, syy, sy),
            (sx, sy, CGFloat(points.count))
        )
        guard let solution = Self.solve3x3(matrix, (sxz, syz, sz)) else { return nil }

        var center = CGPoint(x: solution.0 / 2, y: solution.1 / 2)
        let radiusSquared = solution.2 + center.x * center.x + center.y * center.y
        guard radiusSquared > 0 else { return nil }
        var radius = sqrt(radiusSquared)

        for _ in 0..<8 {
            var jtj = ((CGFloat.zero, CGFloat.zero, CGFloat.zero),
                       (CGFloat.zero, CGFloat.zero, CGFloat.zero),
                       (CGFloat.zero, CGFloat.zero, CGFloat.zero))
            var jtf = (CGFloat.zero, CGFloat.zero, CGFloat.zero)

            for point in points {
                let dx = point.x - center.x
                let dy = point.y - center.y
                let d = hypot(dx, dy)
                guard d > 1e-9 else { continue }

                // Residual d - R, with gradient (-dx/d, -dy/d, -1).
                let g = (-dx / d, -dy / d, CGFloat(-1))
                let residual = d - radius

                jtj.0.0 += g.0 * g.0; jtj.0.1 += g.0 * g.1; jtj.0.2 += g.0 * g.2
                jtj.1.0 += g.1 * g.0; jtj.1.1 += g.1 * g.1; jtj.1.2 += g.1 * g.2
                jtj.2.0 += g.2 * g.0; jtj.2.1 += g.2 * g.1; jtj.2.2 += g.2 * g.2

                jtf.0 += g.0 * residual
                jtf.1 += g.1 * residual
                jtf.2 += g.2 * residual
            }

            guard let step = Self.solve3x3(jtj, (-jtf.0, -jtf.1, -jtf.2)) else { break }

            center = CGPoint(x: center.x + step.0, y: center.y + step.1)
            radius += step.2
            guard radius > 0 else { return nil }

            if hypot(step.0, step.1) + abs(step.2) < 1e-4 { break }
        }

        guard radius > 0, center.x.isFinite, center.y.isFinite, radius.isFinite else { return nil }
        return (center, radius)
    }

    /// PCA-aligned ellipse: rotate into principal axes, then fit an axis-aligned ellipse there.
    private func fitRotatedEllipse(
        _ points: [CGPoint]
    ) -> (center: CGPoint, radii: CGSize, rotation: CGFloat)? {
        let center = Self.centroid(of: points)
        var sxx: CGFloat = 0, syy: CGFloat = 0, sxy: CGFloat = 0
        for point in points {
            let dx = point.x - center.x
            let dy = point.y - center.y
            sxx += dx * dx
            syy += dy * dy
            sxy += dx * dy
        }
        let rotation = 0.5 * atan2(2 * sxy, sxx - syy)
        let cosR = cos(-rotation)
        let sinR = sin(-rotation)

        var suu: CGFloat = 0, suv: CGFloat = 0, svv: CGFloat = 0, su: CGFloat = 0, sv: CGFloat = 0
        for point in points {
            let dx = point.x - center.x
            let dy = point.y - center.y
            let u = dx * cosR - dy * sinR
            let v = dx * sinR + dy * cosR
            let uu = u * u
            let vv = v * v
            suu += uu * uu
            suv += uu * vv
            svv += vv * vv
            su += uu
            sv += vv
        }

        let determinant = suu * svv - suv * suv
        guard abs(determinant) > 1e-9 else { return nil }

        let a = (su * svv - sv * suv) / determinant
        let b = (sv * suu - su * suv) / determinant
        guard a > 0, b > 0 else { return nil }

        let rx = 1 / sqrt(a)
        let ry = 1 / sqrt(b)
        guard rx.isFinite, ry.isFinite, rx > 0, ry > 0 else { return nil }

        // Near-circles stay unrotated so adjust/transform stay simple.
        let aspect = max(rx, ry) / max(0.001, min(rx, ry))
        let angle = aspect < 1.08 ? 0 : rotation
        return (center, CGSize(width: rx, height: ry), angle)
    }

    /// Radial distance from each point to the fitted circle, in points.
    private func circleResiduals(_ points: [CGPoint], center: CGPoint, radius: CGFloat) -> [CGFloat] {
        guard radius > 0 else { return [.greatestFiniteMagnitude] }
        return points.map { abs(Self.distance($0, center) - radius) }
    }

    /// Approximate distance from each point to a (possibly rotated) ellipse outline, in points.
    private func ellipseResiduals(
        _ points: [CGPoint],
        center: CGPoint,
        radii: CGSize,
        rotation: CGFloat
    ) -> [CGFloat] {
        guard radii.width > 0, radii.height > 0 else { return [.greatestFiniteMagnitude] }
        let scale = sqrt(radii.width * radii.height)
        let cosR = cos(-rotation)
        let sinR = sin(-rotation)
        return points.map { point in
            let dx = point.x - center.x
            let dy = point.y - center.y
            let u = (dx * cosR - dy * sinR) / radii.width
            let v = (dx * sinR + dy * cosR) / radii.height
            return abs(hypot(u, v) - 1) * scale
        }
    }

    /// Distance from each point to the nearest edge of the bounding box, in points.
    private func rectangleResiduals(_ points: [CGPoint], in box: CGRect) -> [CGFloat] {
        guard box.width > 0 || box.height > 0 else { return [.greatestFiniteMagnitude] }
        return points.map { point in
            let edges = [
                point.x - box.minX,
                box.maxX - point.x,
                point.y - box.minY,
                box.maxY - point.y
            ]
            return max(0, edges.min() ?? 0)
        }
    }

    /// Square up near-rectangles and tidy near-regular triangles after segment fitting.
    private func regularize(_ shape: RecognizedShape) -> RecognizedShape {
        switch shape {
        case let .polygon(corners) where corners.count == 4:
            return regularizeQuadrilateral(corners)
        case let .polygon(corners) where corners.count == 3:
            return regularizeTriangle(corners)
        default:
            return shape
        }
    }

    private func regularizeQuadrilateral(_ corners: [CGPoint]) -> RecognizedShape {
        guard corners.count == 4 else { return .polygon(corners) }

        let edges = (0..<4).map { index in
            Self.distance(corners[index], corners[(index + 1) % 4])
        }
        let angles = (0..<4).map { index -> CGFloat in
            let previous = corners[(index + 3) % 4]
            let current = corners[index]
            let next = corners[(index + 1) % 4]
            return Self.turnAngle(previous, current, next)
        }

        let oppositeEqual =
            abs(edges[0] - edges[2]) <= sideEqualityTolerance * max(edges[0], edges[2])
            && abs(edges[1] - edges[3]) <= sideEqualityTolerance * max(edges[1], edges[3])
        let rightAngles = angles.allSatisfy { abs($0 - 90) <= rightAngleTolerance }
        guard oppositeEqual, rightAngles else { return .polygon(corners) }

        let center = Self.centroid(of: corners)
        let axis0 = atan2(corners[1].y - corners[0].y, corners[1].x - corners[0].x)
        var width = (edges[0] + edges[2]) / 2
        var height = (edges[1] + edges[3]) / 2

        // Near-square: force equal sides so a hand-drawn square does not stay a stretched box.
        if abs(width - height) <= sideEqualityTolerance * max(width, height) {
            let side = (width + height) / 2
            width = side
            height = side
        }

        let halfW = width / 2
        let halfH = height / 2

        // Snap to axis-aligned rectangle when the frame is nearly horizontal/vertical.
        let degrees = abs(axis0 * 180 / .pi)
        let fromHorizontal = min(degrees.truncatingRemainder(dividingBy: 90), 90 - degrees.truncatingRemainder(dividingBy: 90))
        if fromHorizontal <= axisSnapDegrees {
            return .rectangle(
                CGRect(x: center.x - halfW, y: center.y - halfH, width: width, height: height)
            )
        }

        let cosR = cos(axis0)
        let sinR = sin(axis0)
        let local = [
            CGPoint(x: -halfW, y: -halfH),
            CGPoint(x: halfW, y: -halfH),
            CGPoint(x: halfW, y: halfH),
            CGPoint(x: -halfW, y: halfH)
        ]
        let world = local.map { point in
            CGPoint(
                x: center.x + point.x * cosR - point.y * sinR,
                y: center.y + point.x * sinR + point.y * cosR
            )
        }
        return .polygon(world)
    }

    private func regularizeTriangle(_ corners: [CGPoint]) -> RecognizedShape {
        guard corners.count == 3 else { return .polygon(corners) }
        let edges = [
            Self.distance(corners[0], corners[1]),
            Self.distance(corners[1], corners[2]),
            Self.distance(corners[2], corners[0])
        ]
        let mean = edges.reduce(0, +) / 3
        guard mean > 0 else { return .polygon(corners) }

        // Near-equilateral: push vertices onto a circle around the centroid.
        if edges.allSatisfy({ abs($0 - mean) <= sideEqualityTolerance * mean }) {
            let center = Self.centroid(of: corners)
            let radius = edges.reduce(0, +) / 6
            let base = atan2(corners[0].y - center.y, corners[0].x - center.x)
            let regular = (0..<3).map { index -> CGPoint in
                let angle = base + CGFloat(index) * 2 * .pi / 3
                return CGPoint(x: center.x + cos(angle) * radius, y: center.y + sin(angle) * radius)
            }
            return .polygon(regular)
        }

        // Near-isosceles: average the two matching legs so the apex sits cleanly.
        if let pair = isoscelesPair(edges) {
            let (a, b, baseIndex) = pair
            let leg = (edges[a] + edges[b]) / 2
            let apex = corners[(baseIndex + 2) % 3]
            let left = corners[baseIndex]
            let right = corners[(baseIndex + 1) % 3]
            let baseMid = CGPoint(x: (left.x + right.x) / 2, y: (left.y + right.y) / 2)
            let baseDir = CGPoint(x: right.x - left.x, y: right.y - left.y)
            let baseLen = hypot(baseDir.x, baseDir.y)
            guard baseLen > 1 else { return .polygon(corners) }
            let nx = -baseDir.y / baseLen
            let ny = baseDir.x / baseLen
            let side = (apex.x - baseMid.x) * nx + (apex.y - baseMid.y) * ny >= 0 ? 1.0 : -1.0
            let height = sqrt(max(0, leg * leg - (baseLen / 2) * (baseLen / 2)))
            let cleanApex = CGPoint(
                x: baseMid.x + nx * height * side,
                y: baseMid.y + ny * height * side
            )
            return .polygon([left, right, cleanApex])
        }

        return .polygon(corners)
    }

    /// Returns the two equal-leg edge indices and the base-edge start corner index, if any.
    private func isoscelesPair(_ edges: [CGFloat]) -> (Int, Int, Int)? {
        guard edges.count == 3 else { return nil }
        for base in 0..<3 {
            let a = (base + 1) % 3
            let b = (base + 2) % 3
            let longer = max(edges[a], edges[b])
            if abs(edges[a] - edges[b]) <= isoscelesTolerance * longer {
                return (a, b, base)
            }
        }
        return nil
    }

    /// Mean and 90th-percentile of a residual set, in points.
    private static func summarize(_ residuals: [CGFloat]) -> (mean: CGFloat, spread: CGFloat) {
        guard !residuals.isEmpty else { return (.greatestFiniteMagnitude, .greatestFiniteMagnitude) }
        let mean = residuals.reduce(0, +) / CGFloat(residuals.count)
        let sorted = residuals.sorted()
        let index = min(sorted.count - 1, Int(0.9 * CGFloat(sorted.count)))
        return (mean, sorted[index])
    }

    // MARK: - Geometry helpers

    /// Evenly spaced samples along the polyline so stroke speed stops skewing every fit.
    public static func resample(_ points: [CGPoint], spacing: CGFloat) -> [CGPoint] {
        guard points.count >= 2, spacing > 0 else { return points }

        var total: CGFloat = 0
        var lengths: [CGFloat] = [0]
        for index in 1..<points.count {
            total += distance(points[index - 1], points[index])
            lengths.append(total)
        }
        guard total >= spacing else { return points }

        var result: [CGPoint] = [points[0]]
        var target = spacing
        var segment = 1
        while target < total, segment < points.count {
            while segment < points.count, lengths[segment] < target {
                segment += 1
            }
            guard segment < points.count else { break }
            let previous = lengths[segment - 1]
            let next = lengths[segment]
            let span = next - previous
            let t = span > 0 ? (target - previous) / span : 0
            let a = points[segment - 1]
            let b = points[segment]
            result.append(
                CGPoint(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t)
            )
            target += spacing
        }
        if let last = points.last, let previous = result.last, distance(previous, last) > spacing * 0.25 {
            result.append(last)
        } else if let last = points.last {
            if result.isEmpty {
                result.append(last)
            } else {
                result[result.count - 1] = last
            }
        }
        return result
    }

    /// How much of a full turn the stroke spans around `center`, in radians.
    public static func angularCoverage(_ points: [CGPoint], about center: CGPoint) -> CGFloat {
        guard points.count > 2 else { return 0 }

        let angles = points
            .map { atan2($0.y - center.y, $0.x - center.x) }
            .sorted()

        var largestGap: CGFloat = 0
        for index in 0..<(angles.count - 1) {
            largestGap = max(largestGap, angles[index + 1] - angles[index])
        }
        // Wrap-around gap between the last and first angle.
        let wrap = (angles[0] + 2 * .pi) - angles[angles.count - 1]
        largestGap = max(largestGap, wrap)

        return max(0, 2 * .pi - largestGap)
    }

    /// Turn at `b` between segments a→b and b→c, in degrees (0 means perfectly straight).
    public static func turnAngle(_ a: CGPoint, _ b: CGPoint, _ c: CGPoint) -> CGFloat {
        let first = atan2(b.y - a.y, b.x - a.x)
        let second = atan2(c.y - b.y, c.x - b.x)
        var delta = abs(second - first) * 180 / .pi
        if delta > 180 { delta = 360 - delta }
        return delta
    }

    static func solve3x3(
        _ matrix: ((CGFloat, CGFloat, CGFloat), (CGFloat, CGFloat, CGFloat), (CGFloat, CGFloat, CGFloat)),
        _ vector: (CGFloat, CGFloat, CGFloat)
    ) -> (CGFloat, CGFloat, CGFloat)? {
        let (r0, r1, r2) = matrix

        func determinant(
            _ a: (CGFloat, CGFloat, CGFloat),
            _ b: (CGFloat, CGFloat, CGFloat),
            _ c: (CGFloat, CGFloat, CGFloat)
        ) -> CGFloat {
            a.0 * (b.1 * c.2 - b.2 * c.1)
                - a.1 * (b.0 * c.2 - b.2 * c.0)
                + a.2 * (b.0 * c.1 - b.1 * c.0)
        }

        let base = determinant(r0, r1, r2)
        guard abs(base) > 1e-9 else { return nil }

        let dx = determinant((vector.0, r0.1, r0.2), (vector.1, r1.1, r1.2), (vector.2, r2.1, r2.2))
        let dy = determinant((r0.0, vector.0, r0.2), (r1.0, vector.1, r1.2), (r2.0, vector.2, r2.2))
        let dz = determinant((r0.0, r0.1, vector.0), (r1.0, r1.1, vector.1), (r2.0, r2.1, vector.2))

        return (dx / base, dy / base, dz / base)
    }

    public static func centroid(of points: [CGPoint]) -> CGPoint {
        guard !points.isEmpty else { return .zero }
        let count = CGFloat(points.count)
        let sum = points.reduce(CGPoint.zero) { CGPoint(x: $0.x + $1.x, y: $0.y + $1.y) }
        return CGPoint(x: sum.x / count, y: sum.y / count)
    }

    public static func removingDuplicates(_ points: [CGPoint]) -> [CGPoint] {
        var result: [CGPoint] = []
        for point in points {
            if let previous = result.last, distance(previous, point) < 0.5 { continue }
            result.append(point)
        }
        return result
    }

    public static func boundingBox(of points: [CGPoint]) -> CGRect {
        guard let first = points.first else { return .zero }
        var minX = first.x, maxX = first.x, minY = first.y, maxY = first.y
        for point in points.dropFirst() {
            minX = min(minX, point.x)
            maxX = max(maxX, point.x)
            minY = min(minY, point.y)
            maxY = max(maxY, point.y)
        }
        return CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
    }

    public static func distance(_ lhs: CGPoint, _ rhs: CGPoint) -> CGFloat {
        hypot(lhs.x - rhs.x, lhs.y - rhs.y)
    }

    public static func perpendicularDistance(_ point: CGPoint, from start: CGPoint, to end: CGPoint) -> CGFloat {
        let dx = end.x - start.x
        let dy = end.y - start.y
        let lengthSquared = dx * dx + dy * dy
        guard lengthSquared > 0 else { return distance(point, start) }
        let area = abs(dy * (point.x - start.x) - dx * (point.y - start.y))
        return area / sqrt(lengthSquared)
    }

    /// Ramer–Douglas–Peucker simplification returning the indices of the corners it keeps.
    public static func simplifyIndices(_ points: [CGPoint], tolerance: CGFloat) -> [Int] {
        guard points.count > 2 else { return Array(points.indices) }

        var keep = [Bool](repeating: false, count: points.count)
        keep[0] = true
        keep[points.count - 1] = true

        var pending = [(0, points.count - 1)]
        while let (start, end) = pending.popLast() {
            guard end > start + 1 else { continue }

            var farthest = start
            var largest: CGFloat = 0
            for index in (start + 1)..<end {
                let value = perpendicularDistance(points[index], from: points[start], to: points[end])
                if value > largest {
                    largest = value
                    farthest = index
                }
            }

            if largest > tolerance {
                keep[farthest] = true
                pending.append((start, farthest))
                pending.append((farthest, end))
            }
        }

        return points.indices.filter { keep[$0] }
    }

    public static func simplify(_ points: [CGPoint], tolerance: CGFloat) -> [CGPoint] {
        simplifyIndices(points, tolerance: tolerance).map { points[$0] }
    }
}
