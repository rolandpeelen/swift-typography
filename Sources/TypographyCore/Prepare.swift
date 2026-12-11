import Foundation

/// A styled piece of a paragraph.
public struct Run<Style: Hashable & Sendable>: Hashable, Sendable {
  public enum Kind: Hashable, Sendable {
    case text
    /// Lines never break inside the run, such as inline code. Single spaces separate its words.
    case unbreakable
  }

  public var kind: Kind
  public var text: String
  public var style: Style?
  /// Width the run's box adds before its text, such as padding and a border. Unbreakable only.
  public var startEdge: Double?
  /// Width the run's box adds after its text. Unbreakable only.
  public var endEdge: Double?

  public init(
    _ text: String, style: Style? = nil, kind: Kind = .text, startEdge: Double? = nil,
    endEdge: Double? = nil
  ) {
    self.kind = kind
    self.text = text
    self.style = style
    self.startEdge = startEdge
    self.endEdge = endEdge
  }
}

/// The style of a paragraph that has only one.
public enum NoStyle: Hashable, Sendable {}

/// Measured breaks inside a word.
public struct WordFragments: Hashable, Sendable {
  /// UTF-16 offsets of the breaks in the word, from 0 to its length.
  public var offsets: [Int]
  /// Width of the piece between two offsets, at `start * offsets.count + end`.
  public var widths: [Double]
  /// Width of the same piece with a hyphen after it.
  public var hyphenWidths: [Double]
  public var characters: [Double]
  /// Optical credit at the start of the piece from each offset.
  public var startProtrusions: [Double]?
  /// Optical credit at the end of a generated hyphen.
  public var hyphenProtrusion: Double?
  /// Whether the source has a hyphen at each offset, so a break there adds no glyph.
  public var isExplicit: [Bool]?
}

/// A paragraph measured once, to break into lines at any width.
public struct Prepared<Style: Hashable & Sendable>: Sendable {
  public var words: [String]
  /// Prefix sums of word widths.
  public var widths: [Double]
  /// Prefix sums of the graphemes in each word that take letter spacing.
  public var characters: [Double]
  /// Width of each word's trailing punctuation.
  public var endHangs: [Double]
  /// Width of each word's opening quote.
  public var startHangs: [Double]
  /// Supplied optical credit at each word's start, which competes with its quote credit.
  public var startProtrusions: [Double]?
  /// Supplied optical credit at each word's end, which competes with its punctuation credit.
  public var endProtrusions: [Double]?
  /// Prefix sums of the kerning across each space, from `addKerning`.
  public var kerning: [Double]?
  /// Prefix sums of how much wider each space is than `space`, when runs style spaces differently.
  public var spaceDeltas: [Double]?
  /// Prefix sums of the U+00A0 spaces, and the spaces an unbreakable run joins, inside each word.
  public var noBreakSpaces: [Int]?
  /// Width of the first space, which stretch and shrink are relative to.
  public var space: Double
  /// UTF-16 offset of each word in the joined source text.
  public var starts: [Int]
  /// The styled runs the text came from.
  public var runs: [Run<Style>]
  /// Measured breaks inside each word that has any.
  public var hyphenation: [WordFragments?]?
  /// Whether the paragraph has a cursive script, which takes no letter spacing.
  public var hasCursiveScript: Bool
}

// MARK: - Characters

private let nbsp: UInt16 = 0xA0
private let softHyphenUnit: UInt16 = 0xAD
private let trailingPunctuation: Set<UInt16> = [
  0x2E, 0x2C, 0x3B, 0x3A, 0x21, 0x3F, 0x2026, 0x2019, 0x201D, 0x27, 0x22, 0xBB, 0x203A, 0xAB,
  0x2039, 0x060C, 0x061B, 0x061F,
]
private let openingQuotes: Set<UInt16> = [
  0x201C, 0x2018, 0x22, 0x27, 0xAB, 0x2039, 0xBB, 0x203A, 0x201E, 0x201A,
]

@inline(__always) func isWordBreak(_ code: UInt16) -> Bool {
  code == 0x20 || code == 0x09 || code == 0x0A || code == 0x0C || code == 0x0D
}

@inline(__always) func isNoBreakSpace(_ code: UInt16) -> Bool {
  code == 0x20 || code == 0xA0 || code == 0x2007 || code == 0x202F
}

@inline(__always) private func isAsciiLetterOrNumber(_ code: UInt16) -> Bool {
  isAsciiLetter(code) || (code >= 0x30 && code <= 0x39)
}

func isLetterOrNumber(_ scalar: Unicode.Scalar) -> Bool {
  switch scalar.properties.generalCategory {
  case .uppercaseLetter, .lowercaseLetter, .titlecaseLetter, .modifierLetter, .otherLetter,
    .decimalNumber, .letterNumber, .otherNumber:
    return true
  default:
    return false
  }
}

func string<C: Collection>(_ units: C) -> String where C.Element == UInt16 {
  String(decoding: units, as: UTF16.self)
}

private func isExplicitHyphen(_ word: [UInt16], _ index: Int) -> Bool {
  let code = word[index]
  if code != 0x2D && code != 0x2010 { return false }
  guard index > 0, index + 1 < word.count else { return false }
  let before = word[index - 1]
  let after = word[index + 1]
  let isBefore =
    before < 0x80
    ? isAsciiLetterOrNumber(before)
    : string(word[max(0, index - 2)..<index]).unicodeScalars.last.map(isLetterOrNumber) ?? false
  let isAfter =
    after < 0x80
    ? isAsciiLetterOrNumber(after)
    : string(word[(index + 1)..<min(word.count, index + 3)]).unicodeScalars.first.map(
      isLetterOrNumber) ?? false
  return isBefore && isAfter
}

private func getBreakOffsets(
  _ word: [UInt16], _ start: Int, _ isBreakableAt: (Int) -> Bool
) -> [Int] {
  let hasHyphen = word.contains(0x2D) || word.contains(0x2010)
  let hasSoftHyphen = word.contains(softHyphenUnit)
  if !(hasHyphen || hasSoftHyphen) || word.contains(where: isNoBreakSpace) { return [] }
  var offsets: [Int] = []
  if hasHyphen && word.count > 2 {
    for index in 1..<(word.count - 1)
    where isExplicitHyphen(word, index) && isBreakableAt(start + index + 1) {
      offsets.append(index + 1)
    }
  }
  if hasSoftHyphen && word.count > 2 {
    for index in 1..<(word.count - 1)
    where word[index] == softHyphenUnit && isBreakableAt(start + index + 1) {
      offsets.append(index + 1)
    }
  }
  return hasHyphen && hasSoftHyphen ? offsets.sorted() : offsets
}

private func getFragments(
  _ wordWidth: Double,
  _ offsets: [Int],
  _ explicitOffsets: Set<Int>,
  _ letters: [Double],
  _ measurePiece: (Int, Int, Bool) throws -> Double
) rethrows -> WordFragments {
  let count = offsets.count
  var widths = [Double](repeating: 0, count: count * count)
  var hyphenWidths = [Double](repeating: 0, count: count * count)
  var characters = [Double](repeating: 0, count: count * count)
  let isExplicit = offsets.map { explicitOffsets.contains($0) }
  for startIndex in 0..<(count - 1) {
    for endIndex in (startIndex + 1)..<count {
      let cell = startIndex * count + endIndex
      widths[cell] =
        startIndex == 0 && endIndex == count - 1
        ? wordWidth
        : try measurePiece(offsets[startIndex], offsets[endIndex], false)
      if endIndex < count - 1 {
        hyphenWidths[cell] =
          isExplicit[endIndex]
          ? widths[cell]
          : try measurePiece(offsets[startIndex], offsets[endIndex], true)
      }
      characters[cell] = letters[offsets[endIndex]] - letters[offsets[startIndex]]
    }
  }
  return WordFragments(
    offsets: offsets,
    widths: widths,
    hyphenWidths: hyphenWidths,
    characters: characters,
    startProtrusions: nil,
    hyphenProtrusion: nil,
    isExplicit: isExplicit.contains(true) ? isExplicit : nil
  )
}

// MARK: - Source measure

/// A string compared by its UTF-16 units. Swift's `String` compares canonically equivalent texts as
/// equal, such as a precomposed é and an e with a combining accent, but they can measure apart.
struct ExactString: Hashable {
  let value: String

  init(_ value: String) { self.value = value }

  static func == (left: ExactString, right: ExactString) -> Bool {
    left.value.utf16.elementsEqual(right.value.utf16)
  }

  func hash(into hasher: inout Hasher) {
    for unit in value.utf16 { hasher.combine(unit) }
  }
}

/// Measures pieces of the joined source text in the styles of the runs they cross.
private final class SourceMeasure<Style: Hashable & Sendable> {
  let runs: [Run<Style>]
  let text: [UInt16]
  let runEnds: [Int]
  let joinedRuns: [Int]?
  private let edges: [Double]?
  private let measure: (String, Style?) -> Double
  private let message: String
  private var widthsByStyle: [Style?: [ExactString: Double]] = [:]

  init(_ runs: [Run<Style>], _ measure: @escaping (String, Style?) -> Double, _ message: String)
    throws
  {
    self.runs = runs
    self.measure = measure
    self.message = message
    var text: [UInt16] = []
    for run in runs { text.append(contentsOf: run.text.utf16) }
    self.text = text
    var runEnds = [Int](repeating: 0, count: runs.count)
    let hasUnbreakable = runs.contains { $0.kind == .unbreakable }
    var joinedRuns = hasUnbreakable ? [Int](repeating: 0, count: text.count) : nil
    var edges = hasUnbreakable ? [Double](repeating: 0, count: runs.count * 2) : nil
    var runEnd = 0
    for (runIndex, run) in runs.enumerated() {
      let runStart = runEnd
      let runUnits = Array(run.text.utf16)
      runEnd += runUnits.count
      runEnds[runIndex] = runEnd
      if run.kind != .unbreakable {
        if run.startEdge != nil || run.endEdge != nil {
          throw InvalidInputError("Only an unbreakable run can have edges")
        }
        continue
      }
      let startEdge = run.startEdge ?? 0
      let endEdge = run.endEdge ?? 0
      if !isFiniteNonnegative(startEdge) || !isFiniteNonnegative(endEdge) {
        throw InvalidInputError("Run edges must be finite and nonnegative")
      }
      if (startEdge > 0 && (runUnits.isEmpty || isWordBreak(runUnits[0])))
        || (endEdge > 0 && (runUnits.isEmpty || isWordBreak(runUnits[runUnits.count - 1])))
      {
        throw InvalidInputError("A run's edges must sit on text, not on a space")
      }
      edges![runIndex * 2] = startEdge
      edges![runIndex * 2 + 1] = endEdge
      var first = runStart
      var last = runEnd - 1
      while first <= last && isWordBreak(text[first]) { first += 1 }
      while last >= first && isWordBreak(text[last]) { last -= 1 }
      if first <= last {
        for index in first...last {
          let code = text[index]
          if isWordBreak(code)
            && (code != 0x20 || (index + 1 < text.count && isWordBreak(text[index + 1])))
          {
            throw InvalidInputError(
              "An unbreakable run can only separate its words with single spaces")
          }
          joinedRuns![index] = runIndex + 1
        }
      }
    }
    self.runEnds = runEnds
    self.joinedRuns = joinedRuns
    self.edges = edges
  }

  func isBreakableAt(_ position: Int) -> Bool {
    guard let joinedRuns else { return true }
    let before = joinedRuns[position - 1]
    return before == 0 || before != (position < joinedRuns.count ? joinedRuns[position] : -1)
  }

  func measurePiece(_ piece: String, _ style: Style?) throws -> Double {
    let key = ExactString(piece)
    if let width = widthsByStyle[style]?[key] { return width }
    let width = measure(piece, style)
    if !isFiniteNonnegative(width) { throw InvalidInputError(message) }
    widthsByStyle[style, default: [:]][key] = width
    return width
  }

  func getRunIndex(_ position: Int) -> Int {
    var firstRun = 0
    var lastRun = runs.count - 1
    while firstRun < lastRun {
      let middleRun = (firstRun + lastRun) >> 1
      if runEnds[middleRun] > position { lastRun = middleRun } else { firstRun = middleRun + 1 }
    }
    return firstRun
  }

  func measureSource(_ sourceStart: Int, _ sourceEnd: Int, _ hasHyphen: Bool) throws -> Double {
    let firstRun = getRunIndex(sourceStart)
    var width = 0.0
    var runStart = firstRun > 0 ? runEnds[firstRun - 1] : 0
    var runIndex = firstRun
    while runStart < sourceEnd {
      let pieceStart = max(sourceStart, runStart)
      let pieceEnd = min(sourceEnd, runEnds[runIndex])
      if pieceStart < pieceEnd {
        var piece = string(text[pieceStart..<pieceEnd])
        if hasHyphen && pieceEnd == sourceEnd { piece += "-" }
        width += try measurePiece(piece, runs[runIndex].style)
        if let edges, pieceStart == runStart { width += edges[runIndex * 2] }
        if let edges, pieceEnd == runEnds[runIndex] { width += edges[runIndex * 2 + 1] }
      }
      runStart = runEnds[runIndex]
      runIndex += 1
    }
    return width
  }
}

// MARK: - prepare

/// Measure a paragraph once, to break it into lines at any width.
///
/// `measure` returns the width of a text in points. `prepare` calls it once for each distinct
/// text in each style.
public func prepare<Style>(
  _ runs: [Run<Style>],
  measure: (String, Style?) -> Double
) throws -> Prepared<Style> {
  try withoutActuallyEscaping(measure) { measure in
    let source = try SourceMeasure(runs, measure, "Invalid measured word width")
    let text = source.text
    let runEnds = source.runEnds
    let joinedRuns = source.joinedRuns
    var words: [String] = []
    var wordUnits: [ArraySlice<UInt16>] = []
    var starts: [Int] = []
    var index = 0
    while index < text.count {
      if isWordBreak(text[index]) {
        index += 1
        continue
      }
      let start = index
      while index < text.count
        && (!isWordBreak(text[index]) || (joinedRuns != nil && joinedRuns![index] > 0))
      {
        index += 1
      }
      wordUnits.append(text[start..<index])
      words.append(string(text[start..<index]))
      starts.append(start)
      index += 1
    }
    let wordCount = words.count
    var widths = [Double](repeating: 0, count: wordCount + 1)
    var characters = [Double](repeating: 0, count: wordCount + 1)
    var endHangs = [Double](repeating: 0, count: wordCount)
    var startHangs = [Double](repeating: 0, count: wordCount)
    var letterCounter = LetterCounter()
    var gapRun = 0
    func measureGap(_ wordIndex: Int) throws -> Double {
      let offset = wordCount > 1 ? starts[wordIndex] + wordUnits[wordIndex].count : 0
      while gapRun < runs.count - 1 && runEnds[gapRun] <= offset { gapRun += 1 }
      let style = runs.indices.contains(gapRun) && runEnds[gapRun] > offset ? runs[gapRun].style : nil
      return try source.measurePiece(" ", style)
    }
    let space = try measureGap(0)
    if space <= 0 { throw InvalidInputError("Space width must be positive") }
    var spaceDeltas: [Double]?
    var noBreakSpaces: [Int]?
    var hyphenation: [WordFragments?]?
    for wordIndex in 0..<wordCount {
      let word = Array(wordUnits[wordIndex])
      let start = starts[wordIndex]
      let end = start + word.count
      let width = try source.measureSource(start, end, false)
      let quoteLength =
        !isAsciiLetterOrNumber(word[0]) && openingQuotes.contains(word[0]) ? 1 : 0
      var punctuationLength = 0
      if !isAsciiLetterOrNumber(word[word.count - 1]) {
        var first = word.count
        while first > quoteLength && trailingPunctuation.contains(word[first - 1]) { first -= 1 }
        punctuationLength = word.count - first
      }
      if punctuationLength > 0 {
        endHangs[wordIndex] = min(
          width, try source.measureSource(end - punctuationLength, end, false))
      }
      if quoteLength > 0 {
        startHangs[wordIndex] = min(
          width, try source.measureSource(start, start + quoteLength, false))
      }
      widths[wordIndex + 1] = widths[wordIndex] + width
      let gap = wordIndex > 0 && runs.count > 1 ? try measureGap(wordIndex - 1) : space
      if spaceDeltas != nil || gap != space {
        if spaceDeltas == nil { spaceDeltas = [Double](repeating: 0, count: wordCount) }
        spaceDeltas![wordIndex] = spaceDeltas![wordIndex - 1] + gap - space
      }
      let wordNoBreakSpaces =
        word.count(where: { $0 == nbsp })
        + (joinedRuns == nil ? 0 : word.count(where: { $0 == 0x20 }))
      if noBreakSpaces != nil || wordNoBreakSpaces > 0 {
        if noBreakSpaces == nil { noBreakSpaces = [Int](repeating: 0, count: wordCount + 1) }
        noBreakSpaces![wordIndex + 1] = noBreakSpaces![wordIndex] + wordNoBreakSpaces
      }
      let breakOffsets = getBreakOffsets(word, start, source.isBreakableAt)
      var letters: [Double]? =
        breakOffsets.isEmpty ? nil : [Double](repeating: 0, count: word.count + 1)
      characters[wordIndex + 1] =
        characters[wordIndex] + letterCounter.count(words[wordIndex], unitsAtOffsets: &letters)
      if let letters {
        if hyphenation == nil {
          hyphenation = [WordFragments?](repeating: nil, count: wordCount)
        }
        hyphenation![wordIndex] = try getFragments(
          width,
          [0] + breakOffsets + [word.count],
          Set(breakOffsets.filter { word[$0 - 1] != softHyphenUnit }),
          letters,
          { pieceStart, pieceEnd, hasHyphen in
            try source.measureSource(start + pieceStart, start + pieceEnd, hasHyphen)
          }
        )
      }
    }
    if let total = widths.last, !total.isFinite {
      throw InvalidInputError("Paragraph width must be finite")
    }
    return Prepared(
      words: words,
      widths: widths,
      characters: characters,
      endHangs: endHangs,
      startHangs: startHangs,
      startProtrusions: nil,
      endProtrusions: nil,
      kerning: nil,
      spaceDeltas: spaceDeltas,
      noBreakSpaces: noBreakSpaces,
      space: space,
      starts: starts,
      runs: runs,
      hyphenation: hyphenation,
      hasCursiveScript: letterCounter.hasCursive
    )
  }
}

/// Measure a paragraph in one style.
public func prepare(_ text: String, measure: (String) -> Double) throws -> Prepared<NoStyle> {
  try prepare([Run<NoStyle>(text)]) { piece, _ in measure(piece) }
}

// MARK: - addHyphenation

extension Prepared {
  /// Add measured breaks inside words, from a hyphenation dictionary.
  ///
  /// `hyphenate` splits a word into the pieces it may break between.
  public func addingHyphenation(
    _ hyphenate: (String, Int) -> [String],
    measure: (String, Style?) -> Double
  ) throws -> Prepared {
    if startProtrusions != nil {
      throw InvalidInputError("Add hyphenation before optical margins")
    }
    return try withoutActuallyEscaping(measure) { measure in
      var letterCounter = LetterCounter()
      let source = try SourceMeasure(runs, measure, "Invalid measured fragment width")
      var result: [WordFragments?] = []
      result.reserveCapacity(words.count)
      for (wordIndex, word) in words.enumerated() {
        let units = Array(word.utf16)
        let existing = hyphenation?[wordIndex]
        let parts =
          units.contains(where: isNoBreakSpace) || units.contains(softHyphenUnit)
          ? [word] : hyphenate(word, wordIndex)
        var end = 0
        for part in parts where end >= 0 {
          let partUnits = Array(part.utf16)
          end =
            !partUnits.isEmpty && end + partUnits.count <= units.count
              && units[end..<(end + partUnits.count)].elementsEqual(partUnits)
            ? end + partUnits.count : -1
        }
        if end != units.count {
          throw InvalidInputError("Hyphenation must partition the source word")
        }
        var letters: [Double]? =
          parts.count > 1 ? [Double](repeating: 0, count: units.count + 1) : nil
        _ = letterCounter.count(word, unitsAtOffsets: &letters)
        guard let letters else {
          result.append(existing)
          continue
        }
        var offsets = [0]
        var offset = 0
        for part in parts {
          offset += part.utf16.count
          if source.isBreakableAt(starts[wordIndex] + offset) { offsets.append(offset) }
        }
        if offsets.count == 2 {
          result.append(existing)
          continue
        }
        if offsets.contains(where: { letters[$0].isNaN }) {
          throw InvalidInputError("Hyphenation must not split a grapheme")
        }
        var explicitOffsets = Set<Int>()
        if let existing, let isExplicit = existing.isExplicit {
          for (index, existingOffset) in existing.offsets.enumerated() where isExplicit[index] {
            explicitOffsets.insert(existingOffset)
          }
        }
        let start = starts[wordIndex]
        result.append(
          try getFragments(
            widths[wordIndex + 1] - widths[wordIndex],
            explicitOffsets.isEmpty ? offsets : Set(offsets).union(explicitOffsets).sorted(),
            explicitOffsets,
            letters,
            { pieceStart, pieceEnd, hasHyphen in
              try source.measureSource(start + pieceStart, start + pieceEnd, hasHyphen)
            }
          ))
      }
      var copy = self
      copy.hyphenation = result
      return copy
    }
  }

  /// Measure the kerning across each space, for renderers that set each line as one run of text.
  ///
  /// `measure` is the callback you passed to `prepare`.
  public func addingKerning(measure: (String, Style?) -> Double) throws -> Prepared {
    try withoutActuallyEscaping(measure) { measure in
      var kerning = [Double](repeating: 0, count: words.count)
      let source = try SourceMeasure(runs, measure, "Invalid measured kerning width")
      func hasOneStyle(_ fromRun: Int, _ toRun: Int) -> Bool {
        guard fromRun < toRun else { return true }
        for runIndex in (fromRun + 1)...toRun
        where !runs[runIndex].text.isEmpty && runs[runIndex].style != runs[fromRun].style {
          return false
        }
        return true
      }
      if words.count > 1 {
        for wordIndex in 1..<words.count {
          let word = words[wordIndex - 1]
          let last = getEdgeGraphemes(word).last
          let first = getEdgeGraphemes(words[wordIndex]).first
          let wordEnd = starts[wordIndex - 1] + word.utf16.count
          let spaceRun = source.getRunIndex(wordEnd)
          let isKernedBefore = hasOneStyle(
            source.getRunIndex(wordEnd - last.utf16.count), spaceRun)
          let isKernedAfter = hasOneStyle(
            spaceRun, source.getRunIndex(starts[wordIndex] + first.utf16.count - 1))
          let style = runs.indices.contains(spaceRun) ? runs[spaceRun].style : nil
          let measurePiece = { (piece: String) in try source.measurePiece(piece, style) }
          if isKernedBefore && isKernedAfter {
            kerning[wordIndex] =
              kerning[wordIndex - 1] + (try measurePiece("\(last) \(first)"))
              - (try measurePiece(last)) - (try measurePiece(" ")) - (try measurePiece(first))
          } else {
            var value = kerning[wordIndex - 1]
            if isKernedBefore {
              value += try measurePiece("\(last) ") - measurePiece(last) - measurePiece(" ")
            }
            if isKernedAfter {
              value += try measurePiece(" \(first)") - measurePiece(" ") - measurePiece(first)
            }
            kerning[wordIndex] = value
          }
          if !kerning[wordIndex].isFinite {
            throw InvalidInputError("Invalid measured kerning width")
          }
        }
      }
      var copy = self
      copy.kerning = kerning
      return copy
    }
  }

  /// How far the first and last letters of a text may hang past the edges, in points.
  public struct OpticalMargins: Hashable, Sendable {
    public var start: Double
    public var end: Double

    public init(start: Double, end: Double) {
      self.start = start
      self.end = end
    }
  }

  /// Add font-aware optical margins, measured on words, word endings and the hyphen.
  public func addingOpticalMargins(_ measure: (String, Int) -> OpticalMargins) throws
    -> Prepared
  {
    var startProtrusions = [Double](repeating: 0, count: words.count)
    var endProtrusions = [Double](repeating: 0, count: words.count)
    func measureEdges(_ text: String, _ wordIndex: Int) throws -> OpticalMargins {
      let margins = measure(text, wordIndex)
      if !isFiniteNonnegative(margins.start) || !isFiniteNonnegative(margins.end) {
        throw InvalidInputError("Optical margins must be finite and nonnegative")
      }
      return margins
    }
    var newHyphenation: [WordFragments?] = []
    for (wordIndex, word) in words.enumerated() {
      let margins = try measureEdges(word, wordIndex)
      let width = widths[wordIndex + 1] - widths[wordIndex]
      startProtrusions[wordIndex] = min(width, margins.start)
      endProtrusions[wordIndex] = min(width, margins.end)
      guard var fragments = hyphenation?[wordIndex] else {
        newHyphenation.append(nil)
        continue
      }
      let units = Array(word.utf16)
      fragments.startProtrusions = try fragments.offsets.map { offset in
        offset == units.count ? 0 : try measureEdges(string(units[offset...]), wordIndex).start
      }
      fragments.hyphenProtrusion = try measureEdges("-", wordIndex).end
      newHyphenation.append(fragments)
    }
    var copy = self
    copy.startProtrusions = startProtrusions
    copy.endProtrusions = endProtrusions
    copy.hyphenation = newHyphenation
    return copy
  }
}

extension Prepared where Style == NoStyle {
  /// Add measured breaks inside words, from a hyphenation dictionary.
  public func addingHyphenation(
    _ hyphenate: (String) -> [String], measure: (String) -> Double
  ) throws -> Prepared {
    try addingHyphenation({ word, _ in hyphenate(word) }, measure: { text, _ in measure(text) })
  }

  /// Measure the kerning across each space.
  public func addingKerning(measure: (String) -> Double) throws -> Prepared {
    try addingKerning(measure: { text, _ in measure(text) })
  }
}
