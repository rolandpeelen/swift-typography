import CoreGraphics
import CoreText
import Foundation
import TypographyCore

/// Glyphs in one font, placed relative to their line's origin on its baseline, y up.
public struct GlyphRun: @unchecked Sendable {
  public var font: CTFont
  public var glyphs: [CGGlyph]
  public var positions: [CGPoint]
  /// Whether the font draws its own colors, such as an emoji font. Fill these as images, not
  /// with the text color.
  public var isColor: Bool
}

/// One line of a laid-out text.
public struct TypesetLine: Sendable {
  /// The text the line shows, with its generated hyphen.
  public var text: String
  /// Where the line starts on its baseline, from the top left of the text, y down. Hanging
  /// punctuation makes `x` negative.
  public var origin: CGPoint
  public var runs: [GlyphRun]
  /// The spacing fast-justify chose, or `nil` for an empty line.
  public var line: Line?
}

/// A text set at one width.
public struct TextLayout: Sendable {
  /// The width the text was set at.
  public var width: CGFloat
  /// The size the text takes. Its width is less than `width` when no line wraps.
  public var size: CGSize
  public var lines: [TypesetLine]
  public var firstBaseline: CGFloat
  public var lastBaseline: CGFloat
  /// How far glyphs may reach past the left and right edges, for hanging punctuation.
  public var horizontalOverhang: CGFloat

  static let empty = TextLayout(
    width: 0, size: .zero, lines: [], firstBaseline: 0, lastBaseline: 0, horizontalOverhang: 0)
}

/// Prepares a text once for a style, and sets it at any width.
///
/// It measures every word when the text or the font changes, and only breaks lines again when the
/// width changes. It is safe to use from any thread.
public final class JustifiedTextEngine: @unchecked Sendable {
  private struct Paragraph {
    var prepared: Prepared<NoStyle>?
    /// The width of the paragraph set on one line.
    var naturalWidth: Double
  }

  private let lock = NSLock()
  private var text = ""
  private var style: JustifiedTextStyle?
  private var paragraphs: [Paragraph] = []
  private var layouts: [(width: CGFloat, layout: TextLayout)] = []
  private var paths: [(width: CGFloat, path: CGPath)] = []

  public init() {}

  public init(text: String, style: JustifiedTextStyle) {
    update(text: text, style: style)
  }

  /// Set the text and style, measuring the words again only when that changes how they measure.
  public func update(text: String, style: JustifiedTextStyle) {
    lock.lock()
    defer { lock.unlock() }
    if text == self.text, let current = self.style {
      if current == style { return }
      if current.measuresLike(style) {
        self.style = style
        layouts.removeAll()
        paths.removeAll()
        return
      }
    }
    self.text = text
    self.style = style
    layouts.removeAll()
    paths.removeAll()
    let measurer = TextMeasurer(font: style.font, tracking: style.tracking)
    paragraphs = text.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline).map {
      Self.prepareParagraph(String($0), style: style, measurer: measurer)
    }
  }

  /// The width the text takes on as few lines as its line breaks allow.
  public var idealWidth: CGFloat {
    lock.lock()
    defer { lock.unlock() }
    return Self.idealWidth(of: paragraphs)
  }

  /// Set the text at a width, or at its ideal width when `width` is `nil` or infinite.
  public func layout(width proposedWidth: CGFloat?) -> TextLayout {
    lock.lock()
    defer { lock.unlock() }
    guard let style else { return .empty }
    let width: CGFloat
    if let proposedWidth, proposedWidth.isFinite {
      width = max(proposedWidth, 1)
    } else {
      width = max(Self.idealWidth(of: paragraphs), 1)
    }
    if let cached = layouts.first(where: { $0.width == width }) { return cached.layout }
    let layout = Self.makeLayout(paragraphs, width: width, style: style)
    if layouts.count >= 4 { layouts.removeFirst() }
    layouts.append((width, layout))
    return layout
  }

  /// The outlines of the glyphs that take the text color, set at a width, in a space whose y
  /// axis points down.
  public func glyphPath(width: CGFloat?) -> CGPath {
    let layout = layout(width: width)
    lock.lock()
    defer { lock.unlock() }
    if let cached = paths.first(where: { $0.width == layout.width }) { return cached.path }
    let path = layout.glyphPath()
    if paths.count >= 2 { paths.removeFirst() }
    paths.append((layout.width, path))
    return path
  }

  // MARK: - Preparing

  private static func prepareParagraph(
    _ text: String, style: JustifiedTextStyle, measurer: TextMeasurer
  ) -> Paragraph {
    guard text.contains(where: { !$0.isWhitespace }) else {
      return Paragraph(prepared: nil, naturalWidth: 0)
    }
    do {
      var prepared = try prepare(text, measure: measurer.measure)
      if let hyphenator = style.hyphenator {
        prepared = try prepared.addingHyphenation(hyphenator.hyphenate, measure: measurer.measure)
      }
      prepared = try prepared.addingKerning(measure: measurer.measure)
      let count = prepared.words.count
      let natural =
        prepared.widths[count] + Double(max(count - 1, 0)) * prepared.space
        + (prepared.kerning?[count - 1] ?? 0) + (prepared.spaceDeltas?[count - 1] ?? 0)
      return Paragraph(prepared: prepared, naturalWidth: natural)
    } catch {
      return Paragraph(prepared: nil, naturalWidth: measurer.measure(text))
    }
  }

  private static func idealWidth(of paragraphs: [Paragraph]) -> CGFloat {
    // Round up to whole points so that pixel rounding can't wrap a line set at this width.
    (paragraphs.map(\.naturalWidth).max() ?? 0).rounded(.up)
  }

  // MARK: - Setting

  private static func makeLayout(
    _ paragraphs: [Paragraph], width: CGFloat, style: JustifiedTextStyle
  ) -> TextLayout {
    let measurer = TextMeasurer(font: style.font, tracking: style.tracking)
    let metrics = style.verticalMetrics
    let pitch = metrics.lineHeight + style.lineSpacing
    var lines: [TypesetLine] = []
    var isWrapped = false
    var overhang: CGFloat = 0
    for paragraph in paragraphs {
      let baseline = metrics.firstBaseline + CGFloat(lines.count) * pitch
      guard let prepared = paragraph.prepared else {
        lines.append(TypesetLine(text: "", origin: CGPoint(x: 0, y: baseline), runs: [], line: nil))
        continue
      }
      let set = breakParagraph(prepared, width: width, options: style.options)
      isWrapped = isWrapped || set.count > 1
      for line in set {
        let text = prepared.text(of: line)
        let origin = CGPoint(
          x: -line.startHang, y: metrics.firstBaseline + CGFloat(lines.count) * pitch)
        overhang = max(overhang, line.startHang, line.endHang)
        lines.append(
          TypesetLine(
            text: text, origin: origin,
            runs: typeset(text, line: line, measurer: measurer), line: line))
      }
    }
    let count = CGFloat(lines.count)
    let height = count == 0 ? 0 : count * metrics.lineHeight + (count - 1) * style.lineSpacing
    let usedWidth = isWrapped ? width : min(width, idealWidth(of: paragraphs))
    return TextLayout(
      width: width,
      size: CGSize(width: usedWidth, height: height),
      lines: lines,
      firstBaseline: metrics.firstBaseline,
      lastBaseline: metrics.firstBaseline + max(count - 1, 0) * pitch,
      horizontalOverhang: overhang
    )
  }

  private static func breakParagraph(
    _ prepared: Prepared<NoStyle>, width: CGFloat, options: JustificationOptions
  ) -> [Line] {
    if let layout = try? breakLines(prepared, width: Double(width), options: options) {
      return layout.lines
    }
    return greedyLines(prepared, width: Double(width))
  }

  /// Ragged lines, for a paragraph fast-justify can't score.
  private static func greedyLines(_ prepared: Prepared<NoStyle>, width: Double) -> [Line] {
    var lines: [Line] = []
    var start = 0
    let count = prepared.words.count
    while start < count {
      var end = start + 1
      while end < count
        && prepared.widths[end + 1] - prepared.widths[start] + Double(end - start)
          * prepared.space <= width
      {
        end += 1
      }
      var line = Line()
      line.start = start
      line.end = end
      line.width = width
      line.isLast = end == count
      lines.append(line)
      start = end
    }
    return lines
  }

  /// Lay out a line's text with CoreText, then move each glyph by the letter and word spacing
  /// before it.
  static func typeset(_ text: String, line: Line, measurer: TextMeasurer) -> [GlyphRun] {
    let units = text.utf16.count
    var offsets = [CGFloat](repeating: 0, count: units + 1)
    let letterSpacing = measurer.tracking + line.letterSpacing
    let wordSpacing = line.wordSpacing
    var offset: CGFloat = 0
    var index = 0
    for character in text {
      let length = character.utf16.count
      for unit in index..<(index + length) { offsets[unit] = offset }
      if takesLetterSpacing(character) { offset += letterSpacing }
      if character == " " || character == "\u{A0}" { offset += wordSpacing }
      index += length
    }
    offsets[units] = offset
    let ctLine = measurer.ctLine(text)
    let ctRuns = CTLineGetGlyphRuns(ctLine) as? [CTRun] ?? []
    return ctRuns.map { run in
      let count = CTRunGetGlyphCount(run)
      let range = CFRange(location: 0, length: count)
      var glyphs = [CGGlyph](repeating: 0, count: count)
      var positions = [CGPoint](repeating: .zero, count: count)
      var indices = [CFIndex](repeating: 0, count: count)
      CTRunGetGlyphs(run, range, &glyphs)
      CTRunGetPositions(run, range, &positions)
      CTRunGetStringIndices(run, range, &indices)
      for glyph in 0..<count {
        positions[glyph].x += offsets[min(max(indices[glyph], 0), units)]
      }
      let attributes = CTRunGetAttributes(run) as NSDictionary
      let font = attributes[kCTFontAttributeName] as! CTFont? ?? measurer.font
      let isColor = CTFontGetSymbolicTraits(font).contains(.traitColorGlyphs)
      return GlyphRun(font: font, glyphs: glyphs, positions: positions, isColor: isColor)
    }
  }
}

extension TextLayout {
  /// Draw the text into a context whose y axis points down, filling glyphs with its current fill
  /// color.
  public func draw(in context: CGContext, at point: CGPoint = .zero, onlyColorGlyphs: Bool = false) {
    for line in lines {
      for run in line.runs where run.isColor || !onlyColorGlyphs {
        context.saveGState()
        context.translateBy(x: point.x + line.origin.x, y: point.y + line.origin.y)
        context.scaleBy(x: 1, y: -1)
        context.textMatrix = .identity
        CTFontDrawGlyphs(run.font, run.glyphs, run.positions, run.glyphs.count, context)
        context.restoreGState()
      }
    }
  }

  /// The outlines of the glyphs that take the text color, in a space whose y axis points down.
  public func glyphPath(at point: CGPoint = .zero) -> CGPath {
    let path = CGMutablePath()
    for line in lines {
      for run in line.runs where !run.isColor {
        for (glyph, position) in zip(run.glyphs, run.positions) {
          var transform = CGAffineTransform(
            a: 1, b: 0, c: 0, d: -1,
            tx: point.x + line.origin.x + position.x,
            ty: point.y + line.origin.y - position.y)
          if let outline = CTFontCreatePathForGlyph(run.font, glyph, &transform) {
            path.addPath(outline)
          }
        }
      }
    }
    return path
  }

  /// Whether any glyph comes from a color font, such as an emoji.
  public var hasColorGlyphs: Bool {
    lines.contains { $0.runs.contains(where: \.isColor) }
  }
}
