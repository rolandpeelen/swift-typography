import Foundation

/// One line of a paragraph, with the spacing that fits it to its width.
public struct Line: Hashable, Sendable {
  /// Index of the first word on the line.
  public var start: Int = 0
  /// Index past the last word on the line.
  public var end: Int = 0
  /// The measure this line was fitted to.
  public var width: Double = 0
  public var naturalWidth: Double = 0
  /// Extra space to add to every stretchable space, in points.
  public var wordSpacing: Double = 0
  /// Extra space to add after every grapheme, in points.
  public var letterSpacing: Double = 0
  /// Optical credit past the right margin.
  public var endHang: Double = 0
  /// Optical credit past the left margin. Render the line at `-startHang`.
  public var startHang: Double = 0
  /// Width left over: positive when underfull, negative when overfull.
  public var residual: Double = 0
  /// Whether finishing the line spaced its words past the preferred limits.
  public var isRelaxed: Bool = false
  public var demerits: Double = 0
  public var isLast: Bool = false
  /// UTF-16 offset in the first word where the line starts.
  public var startOffset: Int?
  /// UTF-16 offset in the last word where the line ends.
  public var endOffset: Int?
  /// Whether to draw a generated hyphen after the line.
  public var isHyphenated: Bool = false
  /// 0 tight, 1 decent, 2 loose, 3 very loose.
  public var fitness: Int = 0

  public init() {}
}

private let compressionPenalty = 2.0
private let emergencyStretch = 0.15
private let cubeRootOfTwo = cbrt(2.0)

@inline(__always) private func cube(_ value: Double) -> Double { value * value * value }

@inline(__always) private func sign(_ value: Double) -> Double {
  value > 0 ? 1 : value < 0 ? -1 : value
}

@inline(__always)
private func isBeyondStretch(_ delta: Double, _ capacity: Double) -> Bool {
  delta > capacity * cubeRootOfTwo + 0.01
}

@inline(__always)
func getCapacity(_ space: Double, _ spaces: Int, _ characters: Double, _ options: JustificationOptions)
  -> Double
{
  Double(spaces) * space * options.stretch + characters * options.letterSpacing
}

func isLoosenedWithout(
  _ natural: Double, _ spaces: Int, _ characters: Double, _ space: Double,
  _ options: JustificationOptions
) -> Bool {
  natural + getCapacity(space, spaces, characters, options) * cubeRootOfTwo >= 0
}

func isTooLoose(
  _ space: Double, _ spaces: Int, _ natural: Double, _ characters: Double, _ width: Double,
  _ options: JustificationOptions
) -> Bool {
  isBeyondStretch(width - natural, getCapacity(space, spaces, characters, options))
}

func isClearlyTooLoose(
  _ space: Double, _ spaces: Int, _ natural: Double, _ characters: Double, _ width: Double,
  _ options: JustificationOptions
) -> Bool {
  let capacity = getCapacity(space, spaces, characters, options)
  return isBeyondStretch(width - natural - 1e-9 * (width + natural + capacity), capacity)
}

func isClearlyTooTight(
  _ space: Double, _ spaces: Int, _ natural: Double, _ characters: Double, _ width: Double,
  _ options: JustificationOptions
) -> Bool {
  let capacity = Double(spaces) * space * options.shrink + characters * options.letterSpacing
  return width - natural + capacity < -0.01 - 1e-9 * (width + natural + capacity)
}

func getEmergencyLooseFloor(
  _ width: Double, _ natural: Double, _ characters: Double, _ spaces: Int, _ endHang: Double,
  _ space: Double, _ options: JustificationOptions
) -> Double {
  let delta = width + endHang - natural
  if !(delta > 0) { return 1 }
  let capacity = getCapacity(space, spaces, characters, options)
  return 1
    + 100
    * cube(
      delta / max(space, capacity + min(width * emergencyStretch, Double(spaces) * space)))
}

func getOverflowCost(_ residual: Double, _ mode: JustificationOptions.Mode) -> Double {
  mode == .balanced ? 1e6 + residual * residual * 1e4 : 1e4 + residual * residual * 100
}

private func finishLine(
  _ line: inout Line, _ spaces: Int, _ space: Double, _ options: JustificationOptions
) {
  if options.mode == .strict || spaces == 0 || line.residual == 0 { return }
  let wordSpacing = max(
    -space * options.shrink, line.wordSpacing + line.residual / Double(spaces))
  let adjustment = wordSpacing - line.wordSpacing
  line.isRelaxed = abs(adjustment) > 1e-9
  line.residual -= adjustment * Double(spaces)
  if abs(line.residual) < 1e-9 { line.residual = 0 }
  line.wordSpacing = wordSpacing
}

/// Fit a line of measured extent to a width, and score it.
func fitLine(
  width: Double,
  natural: Double,
  characters: Double,
  spaces: Int,
  endHang: Double,
  startHang: Double,
  isLast: Bool,
  isContinued: Bool,
  space: Double,
  options: JustificationOptions,
  isEmergency: Bool
) -> Line {
  var line = Line()
  let target = width + endHang + startHang
  let delta = isLast && natural <= target ? 0 : target - natural
  let spaceBudget = Double(spaces) * space * (delta >= 0 ? options.stretch : options.shrink)
  let letterSpacingBudget = characters * options.letterSpacing
  let capacity = spaceBudget + letterSpacingBudget
  let ratio = capacity > 0 ? min(1, abs(delta) / capacity) : 0
  let deltaSign = sign(delta)
  let residual = delta - deltaSign * ratio * capacity
  let unbounded =
    capacity > 0 ? delta / capacity : delta == 0 ? 0 : deltaSign * Double.infinity
  line.width = width
  line.naturalWidth = natural
  line.wordSpacing = spaces > 0 ? (deltaSign * ratio * spaceBudget) / Double(spaces) : 0
  line.letterSpacing = deltaSign * ratio * options.letterSpacing
  line.endHang = endHang
  line.startHang = startHang
  line.residual = residual
  line.isRelaxed = false
  line.isLast = isLast
  line.fitness = unbounded < -0.5 ? 0 : unbounded <= 0.5 ? 1 : unbounded <= 1 ? 2 : 3
  finishLine(&line, spaces, space, options)
  let isOverfull = abs(line.residual) > 0.01
  if options.mode == .balanced && !isEmergency
    && (isBeyondStretch(delta, capacity) || isOverfull)
  {
    line.demerits = .infinity
    return line
  }
  let strain: Double
  if isEmergency && delta > 0 {
    strain =
      100
      * cube(
        delta / max(space, capacity + min(width * emergencyStretch, Double(spaces) * space)))
  } else if options.mode == .balanced {
    strain = 100 * cube(ratio + abs(residual) / max(capacity, Double(spaces) * space, space))
  } else {
    strain = 100 * cube(ratio)
  }
  let endingCost =
    isLast && isContinued
    ? min(
      10000,
      100
        * cube(
          max(0, options.lastLineFill * width - natural)
            / max(space, Double(spaces) * space * options.stretch + letterSpacingBudget)))
    : 0
  line.demerits =
    1
    + strain * (delta < 0 ? compressionPenalty : 1)
    + (isOverfull
      ? getOverflowCost(line.residual, line.residual < 0 ? options.mode : .strict) : 0)
    + endingCost
  return line
}
