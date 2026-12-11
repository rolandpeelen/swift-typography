import CoreGraphics
import CoreText
import Foundation
import TypographyCore

/// How far apart the baselines of consecutive lines sit.
public enum LineHeightRule: Hashable, Sendable {
  /// The font's own line height, as `Text` sets it without a `lineHeight`.
  case natural
  /// A multiple of the font's point size.
  case multiple(CGFloat)
  /// A fixed distance in points.
  case exact(CGFloat)
  /// The point size plus this many points.
  case leading(CGFloat)
}

/// Everything about a paragraph's look that changes where its lines break or sit.
public struct JustifiedTextStyle: Equatable, @unchecked Sendable {
  /// The font to set the text in.
  public var font: CTFont
  /// Extra space after every grapheme, in points, such as `Text.kerning(_:)` or `tracking(_:)`.
  public var tracking: CGFloat
  /// The distance between baselines.
  public var lineHeight: LineHeightRule
  /// Extra space between lines, in points, as `View.lineSpacing(_:)` adds.
  public var lineSpacing: CGFloat
  /// How the paragraph trades spacing for fit.
  public var options: JustificationOptions
  /// Breaks inside words, or `nil` to break only at spaces, hyphens and soft hyphens.
  public var hyphenator: Hyphenator?

  public init(
    font: CTFont,
    tracking: CGFloat = 0,
    lineHeight: LineHeightRule = .natural,
    lineSpacing: CGFloat = 0,
    options: JustificationOptions = .default,
    hyphenator: Hyphenator? = nil
  ) {
    self.font = font
    self.tracking = tracking
    self.lineHeight = lineHeight
    self.lineSpacing = lineSpacing
    self.options = options
    self.hyphenator = hyphenator
  }

  public static func == (left: JustifiedTextStyle, right: JustifiedTextStyle) -> Bool {
    CFEqual(left.font, right.font) && left.tracking == right.tracking
      && left.lineHeight == right.lineHeight && left.lineSpacing == right.lineSpacing
      && left.options == right.options && left.hyphenator == right.hyphenator
  }

  /// Whether a change from `other` only moves lines, without measuring the words again.
  func measuresLike(_ other: JustifiedTextStyle) -> Bool {
    CFEqual(font, other.font) && tracking == other.tracking && hyphenator == other.hyphenator
  }

  /// The distance from the top of a line to its baseline, and from one baseline to the next,
  /// as SwiftUI's `Text` sets them.
  var verticalMetrics: (firstBaseline: CGFloat, lineHeight: CGFloat) {
    let pointSize = CTFontGetSize(font)
    switch lineHeight {
    case .natural:
      let ascent = CTFontGetAscent(font).rounded()
      let descent = CTFontGetDescent(font).rounded()
      let leading = CTFontGetLeading(font).rounded()
      return (ascent, ascent + descent + leading)
    case .multiple(let factor): return (pointSize, pointSize * factor)
    case .exact(let points): return (pointSize, points)
    case .leading(let increase): return (pointSize, pointSize + increase)
    }
  }
}

extension Hyphenator: Equatable {
  public static func == (left: Hyphenator, right: Hyphenator) -> Bool {
    left.language == right.language && left.minWordLength == right.minWordLength
      && left.minLeft == right.minLeft && left.minRight == right.minRight
  }
}

let fontAttribute = NSAttributedString.Key(kCTFontAttributeName as String)

/// Measures text the way `TypesetLine` draws it: one CoreText line, plus tracking after every
/// grapheme.
struct TextMeasurer {
  let font: CTFont
  let tracking: CGFloat

  func ctLine(_ text: String) -> CTLine {
    CTLineCreateWithAttributedString(
      NSAttributedString(string: text, attributes: [fontAttribute: font]))
  }

  func measure(_ text: String) -> Double {
    let width = CTLineGetTypographicBounds(ctLine(text), nil, nil, nil)
    return tracking == 0 ? width : width + tracking * Double(letterSpacedGraphemeCount(text))
  }
}
