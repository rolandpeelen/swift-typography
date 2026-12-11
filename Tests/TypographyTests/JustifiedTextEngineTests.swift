import CoreText
import Foundation
import Testing

@testable import Typography

private let note = """
  Deep garnet with a bricking rim. The nose opens on dried cherry, violets and a thread of tobacco \
  leaf, then turns savoury: leather, forest floor, a little orange peel. On the palate it’s \
  medium-bodied and silky, with fine, resolved tannins and bright acidity that carries the fruit \
  through a long, mineral finish. Drinking beautifully now, but there’s no hurry — it will hold \
  for another five to eight years.
  """

private func style(
  size: CGFloat = 18, tracking: CGFloat = 0, lineHeight: LineHeightRule = .natural,
  lineSpacing: CGFloat = 0, hyphenator: Hyphenator? = nil
) -> JustifiedTextStyle {
  JustifiedTextStyle(
    font: CTFontCreateWithName("Georgia" as CFString, size, nil), tracking: tracking,
    lineHeight: lineHeight, lineSpacing: lineSpacing, hyphenator: hyphenator)
}

/// Where the last glyph of a typeset line ends, from the text's left edge.
private func inkEnd(_ line: TypesetLine) -> CGFloat {
  var end = -CGFloat.infinity
  for run in line.runs {
    var advances = [CGSize](repeating: .zero, count: run.glyphs.count)
    CTFontGetAdvancesForGlyphs(run.font, .horizontal, run.glyphs, &advances, run.glyphs.count)
    for (position, advance) in zip(run.positions, advances) {
      end = max(end, position.x + advance.width)
    }
  }
  return line.origin.x + end
}

@Suite struct JustifiedTextEngineTests {
  @Test(arguments: [
    (tracking: 0.0, hyphenator: Hyphenator?.none, width: 300.0),
    (tracking: 0.0, hyphenator: Hyphenator.english, width: 240.0),
    (tracking: 1.0, hyphenator: Hyphenator?.none, width: 320.0),
  ])
  func justifiedLinesReachTheRightEdge(
    tracking: Double, hyphenator: Hyphenator?, width: Double
  ) {
    let engine = JustifiedTextEngine(
      text: note, style: style(tracking: tracking, hyphenator: hyphenator))
    let layout = engine.layout(width: width)
    #expect(layout.lines.count > 3)
    for typeset in layout.lines {
      let line = try! #require(typeset.line)
      if line.isLast { continue }
      // The glyphs end one letter space before the edge, as CSS letter spacing ends a line.
      let expected =
        width + line.endHang - line.residual - (tracking + line.letterSpacing)
      #expect(abs(inkEnd(typeset) - expected) < 0.02, "\(typeset.text)")
    }
  }

  @Test func lastLineIsNotStretched() throws {
    let layout = JustifiedTextEngine(text: note, style: style()).layout(width: 300)
    let last = try #require(layout.lines.last?.line)
    #expect(last.isLast)
    #expect(last.wordSpacing == 0 && last.letterSpacing == 0)
  }

  @Test func newlinesStartParagraphs() {
    let layout = JustifiedTextEngine(text: "One line.\n\nAnother line.", style: style())
      .layout(width: 300)
    #expect(layout.lines.map(\.text) == ["One line.", "", "Another line."])
  }

  @Test func shortTextHugsItsWidth() {
    let engine = JustifiedTextEngine(text: "Short line", style: style())
    let layout = engine.layout(width: 300)
    #expect(layout.lines.count == 1)
    #expect(layout.size.width < 300)
    #expect(layout.size.width == engine.idealWidth)
    #expect(engine.layout(width: nil).lines.count == 1)
  }

  @Test func wrappedTextFillsItsWidth() {
    #expect(JustifiedTextEngine(text: note, style: style()).layout(width: 300).size.width == 300)
  }

  // Measured from SwiftUI's `Text` in Georgia at 18 points.
  @Test(arguments: [
    (LineHeightRule.natural, 0, 17, 21),
    (.multiple(1.25), 0, 18, 22.5),
    (.exact(30), 0, 18, 30),
    (.leading(4), 0, 18, 22),
    (.natural, 10, 17, 21),
  ] as [(LineHeightRule, CGFloat, CGFloat, CGFloat)])
  func linesSitWhereTextPutsThem(
    rule: LineHeightRule, spacing: CGFloat, firstBaseline: CGFloat, lineHeight: CGFloat
  ) {
    let layout = JustifiedTextEngine(
      text: "Hello\nWorld\nAgain", style: style(lineHeight: rule, lineSpacing: spacing)
    ).layout(width: 300)
    #expect(layout.firstBaseline == firstBaseline)
    #expect(layout.lastBaseline == firstBaseline + 2 * (lineHeight + spacing))
    #expect(layout.size.height == 3 * lineHeight + 2 * spacing)
  }

  @Test func changingOnlyLineHeightKeepsMeasurements() {
    let engine = JustifiedTextEngine(text: note, style: style())
    let before = engine.layout(width: 300)
    engine.update(text: note, style: style(lineHeight: .multiple(1.5)))
    let after = engine.layout(width: 300)
    #expect(before.lines.map(\.text) == after.lines.map(\.text))
    #expect(after.size.height > before.size.height)
  }

  @Test func emptyTextTakesOneLine() {
    #expect(JustifiedTextEngine(text: "", style: style()).layout(width: 300).size.height == 21)
  }
}
