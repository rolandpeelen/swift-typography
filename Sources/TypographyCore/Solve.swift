import Foundation

/// The lines `breakLines` chose for a paragraph.
public struct ParagraphLayout: Hashable, Sendable {
  public var lines: [Line]
  public var demerits: Double
  /// Number of lines the search scored.
  public var candidates: Int
}

private enum Pass { case fit, emergency, overflow }

private let fitnessClasses = 4
private let adjacentPenalty = 100.0
private let hyphenPenalty = 50.0
private let consecutiveHyphenPenalty = 200.0
private let finalHyphenPenalty = 200.0
private let explicitHyphenPenalty = 20.0
private let dominanceMargin = 1e-9

@inline(__always)
private func getLineWidth(_ widths: [Double], _ lineIndex: Int) -> Double {
  widths[min(lineIndex, widths.count - 1)]
}

private struct Search {
  var lineCount: Int
  var stateCount: Int
  var openLineCount: Int
  var finalOffset: Int
  var finalCount: Int
  var costs: [Double]
  var previous: [Int]

  init(targetLines: Int, widthCount: Int, breakCount: Int) {
    lineCount = targetLines > 0 ? targetLines + 1 : widthCount
    stateCount = fitnessClasses * lineCount
    openLineCount = targetLines > 0 ? targetLines : lineCount
    finalOffset = targetLines * fitnessClasses
    finalCount = targetLines > 0 ? fitnessClasses : stateCount
    costs = [Double](repeating: .infinity, count: (breakCount + 1) * stateCount)
    previous = [Int](repeating: 0, count: (breakCount + 1) * stateCount)
  }

  mutating func reset() {
    for index in costs.indices { costs[index] = .infinity }
    costs[1] = 0
  }

  func hasFiniteCost(_ from: Int, _ count: Int) -> Bool {
    for slot in from..<(from + count) where costs[slot] != .infinity { return true }
    return false
  }

  func hasReachedEnd(_ lastBreak: Int) -> Bool {
    hasFiniteCost(lastBreak * stateCount + finalOffset, finalCount)
  }

  func cheapestSlot(_ from: Int, _ count: Int) -> Int {
    var cheapest = from
    for slot in (from + 1)..<(from + count) where costs[slot] < costs[cheapest] {
      cheapest = slot
    }
    return cheapest
  }

  func cheapestCost(_ from: Int) -> Double {
    min(costs[from], costs[from + 1], costs[from + 2], costs[from + 3])
  }

  mutating func addCandidate(_ base: Int, _ target: Int, _ line: Line, _ isContinued: Bool) {
    for fitness in 0..<fitnessClasses {
      let cost =
        costs[base + fitness] + line.demerits
        + (isContinued && abs(fitness - line.fitness) > 1 ? adjacentPenalty : 0)
      if cost < costs[target] {
        costs[target] = cost
        previous[target] = base + fitness
      }
    }
  }

  func overflowThreshold(_ start: Int, _ end: Int) -> Double {
    var worst = 0.0
    let last = min(start, lineCount - 1)
    var lineIndex = min(2, lineCount - 1)
    while lineIndex <= last {
      let from = end * stateCount + lineIndex * fitnessClasses
      worst = max(
        worst,
        min(costs[from], (cheapestCost(from) + adjacentPenalty) * (1 + dominanceMargin)))
      lineIndex += 1
    }
    return worst
  }
}

private struct BreakGraph {
  var lastBreak: Int
  /// The word a line starting at each break begins in.
  var words: [Int]
  var parts: [Int]
  var offsets: [Int]
  var isExplicit: [Int]
  /// The word a line ending at each break ends in.
  var lastWords: [Int]
  var startNaturals: [Double]
  var endNaturals: [Double]
  var startCharacters: [Double]
  var endCharacters: [Double]
  var startSpaces: [Int]
  var endSpaces: [Int]
}

@inline(__always)
private func getCell(_ fragments: WordFragments, _ startIndex: Int, _ endIndex: Int) -> Int {
  startIndex * fragments.offsets.count + endIndex
}

private func createBreakGraph<Style>(_ prepared: Prepared<Style>) -> BreakGraph {
  let hyphenation = prepared.hyphenation
  let wordCount = prepared.words.count
  var lastBreak = wordCount
  if let hyphenation {
    for fragments in hyphenation {
      if let fragments { lastBreak += fragments.offsets.count - 2 }
    }
  }
  let size = lastBreak + 1
  let noBreakSpaces = prepared.noBreakSpaces
  var graph = BreakGraph(
    lastBreak: lastBreak,
    words: [Int](repeating: 0, count: size),
    parts: [Int](repeating: 0, count: size),
    offsets: [Int](repeating: 0, count: size),
    isExplicit: [Int](repeating: 0, count: size),
    lastWords: [Int](repeating: 0, count: size),
    startNaturals: [Double](repeating: 0, count: size),
    endNaturals: [Double](repeating: 0, count: size),
    startCharacters: [Double](repeating: 0, count: size),
    endCharacters: [Double](repeating: 0, count: size),
    startSpaces: [Int](repeating: 0, count: size),
    endSpaces: [Int](repeating: 0, count: size)
  )
  let widths = prepared.widths
  let characters = prepared.characters
  let kerning = prepared.kerning
  let spaceDeltas = prepared.spaceDeltas
  var node = 0
  for wordIndex in 0..<wordCount {
    let kern = (kerning?[wordIndex] ?? 0) + (spaceDeltas?[wordIndex] ?? 0)
    let spacesBefore = wordIndex + (noBreakSpaces?[wordIndex] ?? 0)
    let charactersBefore = characters[wordIndex] + Double(wordIndex)
    graph.startNaturals[node] = widths[wordIndex] + kern
    graph.startCharacters[node] = charactersBefore
    if noBreakSpaces != nil { graph.startSpaces[node] = spacesBefore }
    node += 1
    if let fragments = hyphenation?[wordIndex] {
      let count = fragments.offsets.count
      for partIndex in 1..<(count - 1) {
        let isExplicit = fragments.isExplicit?[partIndex] == true ? 1 : 0
        let head = getCell(fragments, partIndex, count - 1)
        let tail = getCell(fragments, 0, partIndex)
        graph.words[node] = wordIndex
        graph.lastWords[node] = wordIndex
        graph.parts[node] = partIndex
        graph.offsets[node] = fragments.offsets[partIndex]
        graph.isExplicit[node] = isExplicit
        graph.startNaturals[node] = widths[wordIndex + 1] - fragments.widths[head] + kern
        graph.startCharacters[node] =
          characters[wordIndex + 1] - fragments.characters[head] + Double(wordIndex)
        graph.endNaturals[node] = widths[wordIndex] + fragments.hyphenWidths[tail] + kern
        graph.endCharacters[node] =
          charactersBefore + fragments.characters[tail] + 1 - Double(isExplicit)
        if noBreakSpaces != nil {
          graph.startSpaces[node] = spacesBefore
          graph.endSpaces[node] = spacesBefore
        }
        node += 1
      }
    }
    graph.words[node] = wordIndex + 1
    graph.lastWords[node] = wordIndex
    graph.endNaturals[node] = widths[wordIndex + 1] + kern
    graph.endCharacters[node] = characters[wordIndex + 1] + Double(wordIndex)
    if let noBreakSpaces {
      graph.endSpaces[node] = wordIndex + noBreakSpaces[wordIndex + 1]
    }
  }
  if noBreakSpaces == nil {
    graph.startSpaces = graph.words
    graph.endSpaces = graph.lastWords
  }
  return graph
}

private func hasMonotoneWidths<Style>(_ prepared: Prepared<Style>, _ options: JustificationOptions)
  -> Bool
{
  if !(prepared.space * (1 - options.shrink) >= options.letterSpacing) { return false }
  let kerning = prepared.kerning
  let spaceDeltas = prepared.spaceDeltas
  if kerning != nil || spaceDeltas != nil, prepared.words.count > 1 {
    for wordIndex in 1..<prepared.words.count {
      let adjustment =
        (kerning.map { $0[wordIndex] - $0[wordIndex - 1] } ?? 0)
        + (spaceDeltas.map { $0[wordIndex] - $0[wordIndex - 1] } ?? 0)
      if !(prepared.space * (1 - options.shrink) + adjustment >= options.letterSpacing) {
        return false
      }
    }
  }
  let noBreakSpaces = prepared.noBreakSpaces
  for wordIndex in 0..<prepared.words.count {
    let width = prepared.widths[wordIndex + 1] - prepared.widths[wordIndex]
    let characters = prepared.characters[wordIndex + 1] - prepared.characters[wordIndex]
    let shrinkableSpaces =
      noBreakSpaces.map { Double($0[wordIndex + 1] - $0[wordIndex]) * prepared.space } ?? 0
    if !(width >= characters * options.letterSpacing + shrinkableSpaces * options.shrink) {
      return false
    }
  }
  return true
}

private func hasMonotoneFragments(
  _ hyphenation: [WordFragments?]?, _ options: JustificationOptions
) -> Bool {
  guard let hyphenation else { return true }
  for case let fragments? in hyphenation {
    let count = fragments.offsets.count
    for endIndex in 1..<count {
      for startIndex in 0..<endIndex {
        let cell = startIndex * count + endIndex
        let characters = fragments.characters[cell]
        if !(fragments.widths[cell] >= characters * options.letterSpacing) { return false }
        if endIndex < count - 1
          && !(fragments.hyphenWidths[cell] >= characters * options.letterSpacing)
        {
          return false
        }
        if startIndex == 0 { continue }
        let previous = cell - count
        let addedCharacters = fragments.characters[previous] - characters
        if !(fragments.widths[previous] - fragments.widths[cell]
          >= addedCharacters * options.letterSpacing)
          || (endIndex < count - 1
            && !(fragments.hyphenWidths[previous] - fragments.hyphenWidths[cell]
              >= addedCharacters * options.letterSpacing))
        {
          return false
        }
      }
    }
  }
  return true
}

private struct Reach {
  var widest: Double
  var narrowest: Double
  var maxOpening: Double
}

private func getFartherOverflowCost(
  _ options: JustificationOptions, _ line: Line, _ reach: Reach
) -> Double {
  let overflowBound =
    line.residual + (reach.widest - line.width) + reach.maxOpening - line.startHang
  return overflowBound < -0.01 ? 1 + getOverflowCost(overflowBound, options.mode) : 0
}

/// Chooses every break in a paragraph together, with Knuth and Plass's algorithm.
///
/// A solver keeps its last layout to bound the next search, so reuse one to set the same
/// paragraph at several widths.
public final class LineBreaker<Style: Hashable & Sendable> {
  private let prepared: Prepared<Style>
  private let options: JustificationOptions
  private let graph: BreakGraph
  private let space: Double
  private var startHangs: [Double]
  private var endHangs: [Double]
  private let maxOpening: Double
  private let isMonotone: Bool
  private let isCapacityMonotone: Bool
  private var reachable: [Int]
  private var firstLines: [Int]
  private var lastLines: [Int]
  private var cheapest: [Double]
  private var cheapestAfter: [Double]
  private var layoutEnds: [Int]
  private var layoutLineCount = 0
  private var lastSearch: Search?

  public init(_ prepared: Prepared<Style>, options: JustificationOptions = .default) throws {
    var options = try options.validated()
    if prepared.hasCursiveScript { options.letterSpacing = 0 }
    self.prepared = prepared
    self.options = options
    let graph = createBreakGraph(prepared)
    self.graph = graph
    space = prepared.space
    let size = graph.lastBreak + 1
    startHangs = [Double](repeating: 0, count: size)
    endHangs = [Double](repeating: 0, count: size)
    reachable = [Int](repeating: 0, count: size)
    firstLines = [Int](repeating: 0, count: size)
    lastLines = [Int](repeating: 0, count: size)
    cheapest = [Double](repeating: 0, count: size)
    cheapestAfter = [Double](repeating: 0, count: size)
    layoutEnds = [Int](repeating: 0, count: size)
    for index in 0..<graph.lastBreak {
      let firstWord = graph.words[index]
      let isPiece = graph.offsets[index] > 0
      let protrusion =
        isPiece
        ? prepared.hyphenation?[firstWord]?.startProtrusions?[graph.parts[index]]
        : prepared.startProtrusions?[firstWord]
      startHangs[index] = max(
        (isPiece ? 0 : prepared.startHangs[firstWord]) * options.hangQuotes,
        (protrusion ?? 0) * options.protrusion)
    }
    if graph.lastBreak >= 1 {
      for index in 1...graph.lastBreak {
        let lastWord = graph.lastWords[index]
        let isPiece = graph.offsets[index] > 0
        let protrusion =
          isPiece
          ? prepared.hyphenation?[lastWord]?.hyphenProtrusion
          : prepared.endProtrusions?[lastWord]
        endHangs[index] = max(
          (isPiece ? 0 : prepared.endHangs[lastWord]) * options.hangPunctuation,
          (protrusion ?? 0) * options.protrusion)
      }
    }
    maxOpening = startHangs.max() ?? 0
    let isBounded =
      hasMonotoneWidths(prepared, options) && hasMonotoneFragments(prepared.hyphenation, options)
    isMonotone = isBounded
    isCapacityMonotone = isBounded
  }

  // MARK: Measuring candidates

  private func getPieceCell(_ fragments: WordFragments, _ start: Int, _ end: Int) -> Int {
    getCell(
      fragments, graph.parts[start],
      graph.offsets[end] > 0 ? graph.parts[end] : fragments.offsets.count - 1)
  }

  private func getPieceNatural(_ start: Int, _ end: Int) -> Double {
    guard let fragments = prepared.hyphenation?[graph.words[start]] else { return 0 }
    let cell = getPieceCell(fragments, start, end)
    return graph.offsets[end] > 0 ? fragments.hyphenWidths[cell] : fragments.widths[cell]
  }

  private func getNatural(_ start: Int, _ end: Int) -> Double {
    let gaps = graph.lastWords[end] - graph.words[start]
    return gaps == 0 && graph.offsets[start] + graph.offsets[end] > 0
      ? getPieceNatural(start, end)
      : graph.endNaturals[end] - graph.startNaturals[start] + Double(gaps) * space
  }

  private func countPieceCharacters(_ start: Int, _ end: Int) -> Double {
    guard let fragments = prepared.hyphenation?[graph.words[start]] else { return 0 }
    return fragments.characters[getPieceCell(fragments, start, end)]
      + (graph.offsets[end] > 0 ? 1 - Double(graph.isExplicit[end]) : 0)
  }

  private func countCharacters(_ start: Int, _ end: Int) -> Double {
    graph.lastWords[end] == graph.words[start] && graph.offsets[start] + graph.offsets[end] > 0
      ? countPieceCharacters(start, end)
      : graph.endCharacters[end] - graph.startCharacters[start]
  }

  private func getWidestShrunkSegment() -> Double {
    var widest = -Double.infinity
    for start in 0..<graph.lastBreak where graph.offsets[start + 1] <= 0 {
      widest = max(
        widest,
        getNatural(start, start + 1)
          - Double(graph.endSpaces[start + 1] - graph.startSpaces[start]) * space
          * options.shrink
          - countCharacters(start, start + 1) * options.letterSpacing)
    }
    return widest
  }

  private func isOverflowForced(_ widest: Double) -> Bool {
    isMonotone
      && getWidestShrunkSegment() - (endHangs.max() ?? 0) - maxOpening > widest + 0.01
  }

  private func getHyphenPenalty(_ start: Int, _ end: Int) -> Double {
    let isAfterHyphen = graph.offsets[start] > 0
    if graph.offsets[end] == 0 {
      return end == graph.lastBreak && isAfterHyphen ? finalHyphenPenalty : 0
    }
    return (graph.isExplicit[end] == 0 ? hyphenPenalty : explicitHyphenPenalty)
      + (isAfterHyphen ? consecutiveHyphenPenalty : 0)
  }

  private func fitCandidate(
    _ start: Int, _ end: Int, _ width: Double, _ natural: Double, _ characters: Double,
    _ isEmergency: Bool
  ) -> Line {
    var line = fitLine(
      width: width,
      natural: natural,
      characters: characters,
      spaces: graph.endSpaces[end] - graph.startSpaces[start],
      endHang: endHangs[end],
      startHang: startHangs[start],
      isLast: end == graph.lastBreak,
      isContinued: start > 0,
      space: space,
      options: options,
      isEmergency: isEmergency
    )
    if graph.offsets[start] + graph.offsets[end] > 0 {
      line.demerits += getHyphenPenalty(start, end)
    }
    return line
  }

  // MARK: Layouts that bound the search

  private func getLayoutCost(_ widths: [Double], _ pass: Pass) -> Double {
    var cost = 0.0
    var fitness = 1
    var start = 0
    var index = layoutLineCount - 1
    while index >= 0 {
      let end = layoutEnds[index]
      let line = fitCandidate(
        start, end, getLineWidth(widths, layoutLineCount - 1 - index), getNatural(start, end),
        countCharacters(start, end), pass != .fit)
      if line.demerits == .infinity || (pass == .emergency && line.residual < -0.01) {
        return .infinity
      }
      cost += line.demerits + (start > 0 && abs(fitness - line.fitness) > 1 ? adjacentPenalty : 0)
      fitness = line.fitness
      start = end
      index -= 1
    }
    return cost
  }

  private func reverseLayoutEnds() {
    layoutEnds[0..<layoutLineCount].reverse()
  }

  private func setFirstFitLayout(_ widths: [Double]) {
    layoutLineCount = 0
    var start = 0
    while start < graph.lastBreak {
      var end = start + 1
      while end < graph.lastBreak
        && getNatural(start, end + 1) <= getLineWidth(widths, layoutLineCount)
      {
        end += 1
      }
      layoutEnds[layoutLineCount] = end
      layoutLineCount += 1
      start = end
    }
    reverseLayoutEnds()
  }

  private func setGreedyLayout(_ widths: [Double]) {
    var start = 0
    while start < graph.lastBreak {
      let width = getLineWidth(widths, layoutLineCount)
      var end = start + 1
      var natural = getNatural(start, end)
      while end < graph.lastBreak {
        let next = getNatural(start, end + 1)
        if next > width {
          if next - width < width - natural
            && next - width
              <= Double(graph.endSpaces[end + 1] - graph.startSpaces[start]) * space
              * options.shrink
              + countCharacters(start, end + 1) * options.letterSpacing
          {
            end += 1
          }
          break
        }
        natural = next
        end += 1
      }
      layoutEnds[layoutLineCount] = end
      layoutLineCount += 1
      start = end
    }
    reverseLayoutEnds()
  }

  // MARK: Search

  /// Break the paragraph for one width, or one width per line with the last repeating.
  public func breakLines(_ widths: [Double]) throws -> ParagraphLayout {
    let widths = try validatedWidths(widths)
    let lastBreak = graph.lastBreak
    if lastBreak == 0 { return ParagraphLayout(lines: [], demerits: 0, candidates: 0) }
    if options.lineCount == .ragged {
      setFirstFitLayout(widths)
    } else if layoutLineCount == 0 {
      setGreedyLayout(widths)
    }
    let lineTarget: Int
    switch options.lineCount {
    case .ragged: lineTarget = layoutLineCount
    case .exactly(let count): lineTarget = count
    case nil: lineTarget = 0
    }
    let targetLines = lineTarget <= lastBreak ? lineTarget : 0
    var search: Search
    if let lastSearch,
      lastSearch.lineCount == (targetLines > 0 ? targetLines + 1 : widths.count)
    {
      search = lastSearch
    } else {
      search = Search(targetLines: targetLines, widthCount: widths.count, breakCount: lastBreak)
    }
    let reach = Reach(
      widest: widths.max()!, narrowest: widths.min()!, maxOpening: maxOpening)
    let stateCount = search.stateCount
    let lineCount = search.lineCount
    let openLineCount = search.openLineCount
    let narrowest = reach.narrowest
    var scoredCandidates = 0
    let isBounded =
      layoutLineCount > 0 && (targetLines == 0 || layoutLineCount == targetLines)

    func runPass(_ pass: Pass) -> Bool {
      let isEmergency = pass != .fit
      let isRejecting = !isEmergency && options.mode == .balanced
      let isRejectingOverflow = isRejecting || pass == .emergency
      let costBound =
        isBounded ? getLayoutCost(widths, pass) * (1 + dominanceMargin) : Double.infinity
      search.reset()
      var candidates = 0
      var reachableCount = 1
      var looseFrom = 1
      reachable[0] = 0
      for end in 1...lastBreak {
        let isSkippingLoose = isRejecting && end < lastBreak
        let isBoundingLoose =
          isEmergency && isCapacityMonotone && lineCount == 1 && end < lastBreak
        let lastWord = graph.lastWords[end]
        let endNatural = graph.endNaturals[end]
        let endCharacter = graph.endCharacters[end]
        let endSpace = graph.endSpaces[end]
        let room = widths[0] + endHangs[end] + maxOpening
        if (isSkippingLoose && isMonotone) || isBoundingLoose {
          while looseFrom < reachableCount {
            let start = reachable[looseFrom]
            let gaps = lastWord - graph.words[start]
            let isPiece = gaps == 0 && graph.offsets[start] + graph.offsets[end] > 0
            let characters =
              isPiece
              ? countPieceCharacters(start, end) : endCharacter - graph.startCharacters[start]
            let natural =
              isPiece
              ? getPieceNatural(start, end)
              : endNatural - graph.startNaturals[start] + Double(gaps) * space
            if isClearlyTooLoose(
              space, endSpace - graph.startSpaces[start], natural, characters, narrowest, options)
            {
              break
            }
            looseFrom += 1
          }
        } else {
          looseFrom = reachableCount
        }
        var index = looseFrom - 1
        while index >= 0 {
          defer { index -= 1 }
          let start = reachable[index]
          let gaps = lastWord - graph.words[start]
          let isPiece = gaps == 0 && graph.offsets[start] + graph.offsets[end] > 0
          let natural =
            isPiece
            ? getPieceNatural(start, end)
            : endNatural - graph.startNaturals[start] + Double(gaps) * space
          let characters =
            isPiece
            ? countPieceCharacters(start, end) : endCharacter - graph.startCharacters[start]
          let spaces = endSpace - graph.startSpaces[start]
          if isSkippingLoose
            && isTooLoose(space, spaces, natural, characters, narrowest, options)
          {
            continue
          }
          if lineCount == 1 && isRejectingOverflow && index > 0 && isMonotone && natural > room
            && isClearlyTooTight(space, spaces, natural, characters, room, options)
          {
            candidates += 1
            break
          }
          var line: Line?
          let lastOpenLine = lineCount > 1 ? min(lastLines[start], openLineCount - 1) : 0
          var lineIndex = lineCount > 1 ? firstLines[start] : 0
          while lineIndex <= lastOpenLine {
            defer { lineIndex += 1 }
            let base = start * stateCount + lineIndex * fitnessClasses
            if lineCount > 1 && !search.hasFiniteCost(base, fitnessClasses) { continue }
            if line == nil || lineIndex < widths.count {
              line = fitCandidate(
                start, end, getLineWidth(widths, lineIndex), natural, characters, isEmergency)
              candidates += 1
            }
            let fitted = line!
            if fitted.demerits == .infinity || (pass == .emergency && fitted.residual < -0.01) {
              continue
            }
            search.addCandidate(
              base,
              end * stateCount + min(lineIndex + 1, lineCount - 1) * fitnessClasses
                + fitted.fitness,
              fitted,
              start > 0)
          }
          guard let line, index != 0, isMonotone else { continue }
          let fartherCost = getFartherOverflowCost(options, line, reach)
          if fartherCost > 0 && (isRejectingOverflow || fartherCost > costBound) { break }
          if fartherCost > 0 && fartherCost >= search.overflowThreshold(start, end) {
            if lineCount <= 2 { break }
            index = 1
          }
        }
        if isBoundingLoose {
          var windowCheapest = Double.infinity
          var index = reachableCount - 1
          while index >= looseFrom {
            windowCheapest = min(windowCheapest, cheapest[reachable[index]])
            cheapestAfter[index] = windowCheapest
            index -= 1
          }
          index = looseFrom
          while index < reachableCount {
            let start = reachable[index]
            let natural = getNatural(start, end)
            let characters = countCharacters(start, end)
            let line = fitCandidate(start, end, widths[0], natural, characters, true)
            candidates += 1
            search.addCandidate(
              start * stateCount, end * stateCount + line.fitness, line, start > 0)
            if index + 1 < reachableCount
              && cheapestAfter[index + 1]
                + getEmergencyLooseFloor(
                  widths[0], natural, characters,
                  graph.endSpaces[end] - graph.startSpaces[start], endHangs[end], space, options)
                > (search.cheapestCost(end * stateCount) + adjacentPenalty)
                * (1 + dominanceMargin)
            {
              break
            }
            index += 1
          }
        }
        if lineCount > 1 {
          var firstLine = 0
          while firstLine < lineCount
            && !search.hasFiniteCost(
              end * stateCount + firstLine * fitnessClasses, fitnessClasses)
          {
            firstLine += 1
          }
          if firstLine < lineCount {
            var lastLine = lineCount - 1
            while !search.hasFiniteCost(
              end * stateCount + lastLine * fitnessClasses, fitnessClasses)
            {
              lastLine -= 1
            }
            firstLines[end] = firstLine
            lastLines[end] = lastLine
            reachable[reachableCount] = end
            reachableCount += 1
          }
        } else {
          let endCost = search.cheapestCost(end * stateCount)
          if endCost < .infinity && endCost <= costBound {
            if isBoundingLoose { cheapest[end] = endCost }
            reachable[reachableCount] = end
            reachableCount += 1
          }
        }
      }
      scoredCandidates += candidates
      return search.hasReachedEnd(lastBreak)
    }

    let isEmergency = !runPass(.fit)
    if isEmergency && (isOverflowForced(reach.widest) || !runPass(.emergency))
      && !runPass(.overflow)
    {
      lastSearch = search
      throw InvalidInputError("Measurements are too large to score")
    }
    lastSearch = search

    // Trace the cheapest path back from the last break.
    layoutLineCount = 0
    let terminal = search.cheapestSlot(
      lastBreak * stateCount + search.finalOffset, search.finalCount)
    var lines: [Line] = []
    var slot = terminal
    while slot >= stateCount {
      let source = search.previous[slot]
      let start = source / stateCount
      let end = slot / stateCount
      let lineIndex = (source % stateCount) / fitnessClasses
      layoutEnds[layoutLineCount] = end
      layoutLineCount += 1
      var line = fitCandidate(
        start, end, getLineWidth(widths, lineIndex), getNatural(start, end),
        countCharacters(start, end), isEmergency)
      line.start = graph.words[start]
      line.end = graph.lastWords[end] + 1
      line.startOffset = graph.offsets[start] > 0 ? graph.offsets[start] : nil
      line.endOffset = graph.offsets[end] > 0 ? graph.offsets[end] : nil
      line.isHyphenated = graph.offsets[end] > 0 && graph.isExplicit[end] == 0
      if start > 0 && abs((source % fitnessClasses) - line.fitness) > 1 {
        line.demerits += adjacentPenalty
      }
      lines.append(line)
      slot = source
    }
    return ParagraphLayout(lines: lines.reversed(), demerits: search.costs[terminal], candidates: scoredCandidates)
  }

  /// Break the paragraph for one width.
  public func breakLines(_ width: Double) throws -> ParagraphLayout {
    try breakLines([width])
  }
}

/// Choose every break in a paragraph together, for a width.
public func breakLines<Style>(
  _ prepared: Prepared<Style>, width: Double, options: JustificationOptions = .default
) throws -> ParagraphLayout {
  try LineBreaker(prepared, options: options).breakLines([width])
}

/// Choose every break in a paragraph together, for one width per line with the last repeating.
public func breakLines<Style>(
  _ prepared: Prepared<Style>, widths: [Double], options: JustificationOptions = .default
) throws -> ParagraphLayout {
  try LineBreaker(prepared, options: options).breakLines(widths)
}

extension Prepared {
  /// The text a line displays, with its generated hyphen.
  public func text(of line: Line) -> String {
    guard line.start < line.end else { return "" }
    var pieces = Array(words[line.start..<line.end])
    if let endOffset = line.endOffset {
      pieces[pieces.count - 1] = string(Array(pieces[pieces.count - 1].utf16)[..<endOffset])
    }
    if let startOffset = line.startOffset {
      pieces[0] = string(Array(pieces[0].utf16)[startOffset...])
    }
    return pieces.joined(separator: " ") + (line.isHyphenated ? "-" : "")
  }
}
