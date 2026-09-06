import CoreGraphics
import Foundation

/// A clean geometric shape inferred from a freehand stroke.
public enum RecognizedShape: Equatable {
    case line(from: CGPoint, to: CGPoint)
    case arrow(from: CGPoint, to: CGPoint)
    case rectangle(CGRect)
    case ellipse(CGRect)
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
    public var ellipseTolerance: CGFloat = 0.075
    public var rectangleTolerance: CGFloat = 0.07

    /// Caps on a fit's 90th-percentile residual, over the diagonal. The mean alone lets
    /// corner-heavy outlines such as a rotated square, or a scribble that happens to fill an
    /// oval band, slip through once the mean tolerances are loose enough to be usefully
    /// sensitive. A high percentile catches those while staying immune to one stray wobble.
    public var circleSpreadTolerance: CGFloat = 0.06
    public var shapeSpreadTolerance: CGFloat = 0.075

    /// Fraction of a full turn a stroke must cover before it can snap to a circle.
    public var circleCoverage: CGFloat = 0.68
    /// Favour a true circle unless an ellipse fits clearly better.
    public var circlePreference: CGFloat = 1.25

    /// Corner-detection tolerance for multi-segment strokes, over the diagonal.
    public var cornerTolerance: CGFloat = 0.03
    /// Straightness required of each segment, relative to that segment's length. Loose enough for
    /// a shaky hand; it is the bow check below, not this one, that rules out smooth curves.
    public var segmentRMSTolerance: CGFloat = 0.04
    /// A run may bow by this much of its length before it counts as curved rather than straight.
    public var bowTolerance: CGFloat = 0.012
    /// ...or by this share of its own wobble, which tolerates a slight bias on a clean run.
    public var bowShare: CGFloat = 0.6

    /// Smallest turn at an interior corner, in degrees, for it to count as a real corner.
    public var minimumCornerAngle: CGFloat = 13
    public var maximumCorners = 9
    /// Shortest run that counts as its own segment, as a share of the diagonal. Small enough to
    /// keep the short edges of a many-sided polygon or a zig-zag.
    public var minimumSegmentShare: CGFloat = 0.06

    /// Lines and segments within this many degrees of an axis are snapped flat.
    public var axisSnapDegrees: CGFloat = 8

    public static let `default` = ShapeRecognizer()

    public init() {}

    public func recognize(_ rawPoints: [CGPoint]) -> RecognizedShape? {
        let points = Self.removingDuplicates(rawPoints)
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

        if let arrow = fitArrow(points) {
            return arrow
        }

        let isClosed = Self.distance(first, last) <= closingTolerance * diagonal

        var candidates: [(shape: RecognizedShape, error: CGFloat, isCircle: Bool)] = []

        // A circle only needs to cover most of a turn, so nearly-closed loops still snap.
        if let fit = fitCircle(points) {
            let residuals = Self.summarize(circleResiduals(points, center: fit.center, radius: fit.radius))
            let error = residuals.mean / diagonal
            let coverage = Self.angularCoverage(points, about: fit.center)
            if coverage >= circleCoverage * 2 * .pi,
               residuals.spread <= circleSpreadTolerance * diagonal {
                let bounds = CGRect(
                    x: fit.center.x - fit.radius,
                    y: fit.center.y - fit.radius,
                    width: fit.radius * 2,
                    height: fit.radius * 2
                )
                candidates.append((.ellipse(bounds), error, true))
            }
        }

        if isClosed {
            if let bounds = fitEllipse(points, center: Self.centroid(of: points)) {
                let fit = Self.summarize(ellipseResiduals(points, in: bounds))
                if fit.spread <= shapeSpreadTolerance * diagonal {
                    candidates.append((.ellipse(bounds), fit.mean / diagonal, false))
                }
            }

            let fit = Self.summarize(rectangleResiduals(points, in: box))
            if fit.spread <= shapeSpreadTolerance * diagonal {
                candidates.append((.rectangle(box), fit.mean / diagonal, false))
            }
        }

        let best = bestCandidate(candidates)

        // An axis-aligned box is both common and unambiguous, so take it directly.
        if case .rectangle = best {
            return best
        }

        // Otherwise prefer a straight-segment fit when one validates: a smooth curve can never
        // pass the segment checks, while corner-heavy outlines such as a rotated square score
        // deceptively well against an ellipse.
        if let segments = fitSegments(points, diagonal: diagonal, isClosed: isClosed) {
            if case let .polyline(corners) = segments, let arrow = arrowFromCorners(corners) {
                return arrow
            }
            return segments
        }
        return best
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

        let viable = candidates.filter { $0.error <= tolerance(for: $0) }
        guard let lowest = viable.min(by: { $0.error < $1.error }) else { return nil }

        // Prefer a true circle when it is competitive with the best other fit.
        if let circle = viable.first(where: { $0.isCircle }),
           circle.error <= lowest.error * circlePreference {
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

    /// Least-squares axis-aligned ellipse about a fixed centre: solves A·u + B·v = 1.
    private func fitEllipse(_ points: [CGPoint], center: CGPoint) -> CGRect? {
        var suu: CGFloat = 0, suv: CGFloat = 0, svv: CGFloat = 0, su: CGFloat = 0, sv: CGFloat = 0

        for point in points {
            let u = (point.x - center.x) * (point.x - center.x)
            let v = (point.y - center.y) * (point.y - center.y)
            suu += u * u
            suv += u * v
            svv += v * v
            su += u
            sv += v
        }

        let determinant = suu * svv - suv * suv
        guard abs(determinant) > 1e-9 else { return nil }

        let a = (su * svv - sv * suv) / determinant
        let b = (sv * suu - su * suv) / determinant
        guard a > 0, b > 0 else { return nil }

        let semiMajor = 1 / sqrt(a)
        let semiMinor = 1 / sqrt(b)
        guard semiMajor.isFinite, semiMinor.isFinite, semiMajor > 0, semiMinor > 0 else { return nil }

        return CGRect(
            x: center.x - semiMajor,
            y: center.y - semiMinor,
            width: semiMajor * 2,
            height: semiMinor * 2
        )
    }

    /// Radial distance from each point to the fitted circle, in points.
    private func circleResiduals(_ points: [CGPoint], center: CGPoint, radius: CGFloat) -> [CGFloat] {
        guard radius > 0 else { return [.greatestFiniteMagnitude] }
        return points.map { abs(Self.distance($0, center) - radius) }
    }

    /// Approximate distance from each point to the ellipse outline, in points.
    private func ellipseResiduals(_ points: [CGPoint], in box: CGRect) -> [CGFloat] {
        let semiMajor = box.width / 2
        let semiMinor = box.height / 2
        guard semiMajor > 0, semiMinor > 0 else { return [.greatestFiniteMagnitude] }

        let center = CGPoint(x: box.midX, y: box.midY)
        let scale = sqrt(semiMajor * semiMinor)
        return points.map { point in
            let nx = (point.x - center.x) / semiMajor
            let ny = (point.y - center.y) / semiMinor
            return abs(hypot(nx, ny) - 1) * scale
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

    /// Mean and 90th-percentile of a residual set, in points.
    private static func summarize(_ residuals: [CGFloat]) -> (mean: CGFloat, spread: CGFloat) {
        guard !residuals.isEmpty else { return (.greatestFiniteMagnitude, .greatestFiniteMagnitude) }
        let mean = residuals.reduce(0, +) / CGFloat(residuals.count)
        let sorted = residuals.sorted()
        let index = min(sorted.count - 1, Int(0.9 * CGFloat(sorted.count)))
        return (mean, sorted[index])
    }

    // MARK: - Geometry helpers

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
