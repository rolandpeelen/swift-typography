import Foundation

/// Thrown when a width isn't finite, a measurement is negative or an option is out of range.
public struct InvalidInputError: Error, CustomStringConvertible, Sendable, Equatable {
  public let message: String

  public init(_ message: String) {
    self.message = message
  }

  public var description: String { message }
}

/// How `breakLines` trades spacing for fit.
public struct JustificationOptions: Hashable, Sendable {
  public enum Mode: Hashable, Sendable {
    /// Spaces may stretch past `stretch` when that balances the paragraph better.
    case balanced
    /// Spaces never stretch past `stretch`.
    case strict
  }

  public enum LineCount: Hashable, Sendable {
    /// Set exactly this many lines.
    case exactly(Int)
    /// Set as many lines as the paragraph takes set ragged (`text-align: left`).
    case ragged
  }

  /// How far a space may stretch, as a fraction of its width. Balanced mode may exceed it.
  public var stretch: Double
  /// How far a space may shrink, as a fraction of its width, at most 1.
  public var shrink: Double
  /// `strict` keeps the stretch and shrink limits hard.
  public var mode: Mode
  /// The largest letter spacing in points per grapheme.
  public var letterSpacing: Double
  /// The fraction of trailing punctuation that may hang past the right edge.
  public var hangPunctuation: Double
  /// The fraction of an opening quote that may hang past the left edge.
  public var hangQuotes: Double
  /// The strength of supplied optical margins, from 0 to 1.
  public var protrusion: Double
  /// The fraction of the width the last line should fill.
  public var lastLineFill: Double
  /// Set exactly this many lines, or as many as the paragraph takes set ragged.
  public var lineCount: LineCount?

  public init(
    stretch: Double = 0.6,
    shrink: Double = 0.25,
    mode: Mode = .balanced,
    letterSpacing: Double = 0.3,
    hangPunctuation: Double = 1,
    hangQuotes: Double = 0.3,
    protrusion: Double = 1,
    lastLineFill: Double = 0.33,
    lineCount: LineCount? = nil
  ) {
    self.stretch = stretch
    self.shrink = shrink
    self.mode = mode
    self.letterSpacing = letterSpacing
    self.hangPunctuation = hangPunctuation
    self.hangQuotes = hangQuotes
    self.protrusion = protrusion
    self.lastLineFill = lastLineFill
    self.lineCount = lineCount
  }

  /// fast-justify's defaults.
  public static let `default` = JustificationOptions()

  func validated() throws -> JustificationOptions {
    if case .exactly(let count) = lineCount, count <= 0 {
      throw InvalidInputError("Invalid line count")
    }
    let values = [
      stretch, shrink, letterSpacing, hangPunctuation, hangQuotes, protrusion, lastLineFill,
    ]
    guard values.allSatisfy(isFiniteNonnegative) else {
      throw InvalidInputError("Policy values must be finite and nonnegative")
    }
    if shrink > 1 || lastLineFill > 1 || hangPunctuation > 1 || hangQuotes > 1 || protrusion > 1 {
      throw InvalidInputError(
        "Shrink, lastLineFill, hangPunctuation, hangQuotes, and protrusion must be at most 1")
    }
    return self
  }
}

@inline(__always)
func isFiniteNonnegative(_ value: Double) -> Bool {
  value.isFinite && value >= 0
}

func validatedWidths(_ widths: [Double]) throws -> [Double] {
  guard !widths.isEmpty, widths.allSatisfy({ $0.isFinite && $0 > 0 }) else {
    throw InvalidInputError("Measure must be positive")
  }
  return widths
}
