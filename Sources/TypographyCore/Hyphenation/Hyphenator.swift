import Foundation

/// TeX hyphenation patterns, packed as a sorted trie of pattern letters and their digit values.
public struct PatternSource: Sendable {
  public var trie: String
  public var values: String
  public var letters: String
  public var exceptions: String

  public init(trie: String, values: String, letters: String, exceptions: String) {
    self.trie = trie
    self.values = values
    self.letters = letters
    self.exceptions = exceptions
  }
}

private let dot: UInt16 = 46
private let zero: UInt16 = 48

/// A compiled set of Liang patterns.
final class PatternLanguage: @unchecked Sendable {
  private let symbols: [Int]
  private let symbolCount: Int
  private let children: [Int: Int32]
  private let valueStarts: [Int32]
  private let values: [UInt8]
  let exceptions: [String: [Int]]
  let plainWord: NSRegularExpression

  init(_ source: PatternSource, plainWord: String) {
    let entries = Array(source.trie.utf16)
    let letters = Array(source.letters.utf16)
    var symbols = [Int](repeating: 0, count: 0x10000)
    for (index, letter) in letters.enumerated() {
      symbols[Int(letter)] = index + 1
      let upper = Array(string([letter]).uppercased().utf16)
      if upper.count == 1 { symbols[Int(upper[0])] = index + 1 }
    }
    let symbolCount = letters.count + 1
    var children: [Int: Int32] = [:]
    var valueStarts: [Int32] = [-1]
    var path = [Int](repeating: 0, count: 256)
    var nodeCount = 1
    var valueStart: Int32 = 0
    var index = 0
    while index < entries.count {
      var depth = Int(entries[index] - zero)
      let end = index + 2 + Int(entries[index + 1] - zero)
      index += 2
      while index < end {
        let node = nodeCount
        nodeCount += 1
        valueStarts.append(-1)
        children[path[depth] * symbolCount + symbols[Int(entries[index])]] = Int32(node)
        depth += 1
        path[depth] = node
        index += 1
      }
      valueStarts[path[depth]] = valueStart
      valueStart += Int32(depth + 1)
    }
    self.symbols = symbols
    self.symbolCount = symbolCount
    self.children = children
    self.valueStarts = valueStarts
    self.values = source.values.utf8.map { $0 &- 48 }
    var exceptions: [String: [Int]] = [:]
    for entry in source.exceptions.split(whereSeparator: \.isWhitespace) {
      var breaks: [Int] = []
      var offset = 0
      for part in entry.split(separator: "-", omittingEmptySubsequences: false).dropLast() {
        offset += part.utf16.count
        breaks.append(offset)
      }
      exceptions[entry.replacingOccurrences(of: "-", with: "")] = breaks
    }
    self.exceptions = exceptions
    self.plainWord = try! NSRegularExpression(pattern: plainWord)
  }

  /// Liang's algorithm: the offsets inside a word where its patterns allow a break.
  func patternBreaks(_ word: [UInt16]) -> [Int] {
    let length = word.count + 2
    var found = [UInt8](repeating: 0, count: length + 1)
    for start in 0..<length {
      var node = 0
      for end in start..<length {
        let code = end == 0 || end == length - 1 ? dot : word[end - 1]
        guard let child = children[node * symbolCount + symbols[Int(code)]] else { break }
        node = Int(child)
        let valueStart = Int(valueStarts[node])
        if valueStart < 0 { continue }
        for index in 0...(end - start + 1) {
          found[start + index] = max(found[start + index], values[valueStart + index])
        }
      }
    }
    var breaks: [Int] = []
    if word.count > 1 {
      for index in 1..<word.count where found[index + 1] % 2 == 1 { breaks.append(index) }
    }
    return breaks
  }
}

private let basicWordCore = try! NSRegularExpression(
  pattern:
    #"^(["'(\[{‘‚-“„‟]*)([A-Za-z][A-Za-z'\-‐’]*?)([!-#%-*,-/:;?@\[-\]_\{\}‐-‧]*)$"#
)
private let wordCore = try! NSRegularExpression(
  pattern: #"^([\p{Ps}\p{Pi}"'¿¡]*)(\p{L}[\p{L}'’\-‐]*?)(\p{P}*)$"#)

@inline(__always) private func isHyphen(_ code: UInt16) -> Bool { code == 0x2D || code == 0x2010 }

@inline(__always) private func isSeparator(_ code: UInt16) -> Bool {
  isHyphen(code) || code == 0x27 || code == 0x2019
}

private func hasOnlyBasicCharacters(_ word: [UInt16]) -> Bool {
  word.allSatisfy { $0 < 0x80 || ($0 >= 0x2010 && $0 <= 0x2027) }
}

private func matches(_ regex: NSRegularExpression, _ text: String) -> NSTextCheckingResult? {
  regex.firstMatch(in: text, range: NSRange(location: 0, length: text.utf16.count))
}

/// Splits words into the pieces a line may break between, with Liang's algorithm and TeX's
/// hyphenation patterns.
public struct Hyphenator: Sendable {
  public enum Language: String, CaseIterable, Hashable, Sendable {
    /// TeX's US English patterns.
    case english
    /// TeX's Spanish patterns.
    case spanish
    /// TeX's Galician patterns.
    case galician
    /// TeX's Dutch patterns.
    case dutch
    /// TeX's German patterns, in the 1996 spelling.
    case german
    /// TeX's French patterns.
    case french

    var patterns: PatternLanguage {
      switch self {
      case .english: compiledEnglish
      case .spanish: compiledSpanish
      case .galician: compiledGalician
      case .dutch: compiledDutch
      case .german: compiledGerman
      case .french: compiledFrench
      }
    }

    /// TeX's defaults: the shortest run of letters to hyphenate, and the fewest letters before
    /// the first break and after the last.
    public var defaultLimits: (minWordLength: Int, minLeft: Int, minRight: Int) {
      switch self {
      case .english: (5, 2, 3)
      case .spanish, .galician: (4, 2, 2)
      case .dutch, .german: (5, 2, 2)
      case .french: (5, 2, 3)
      }
    }
  }

  public let language: Language
  public let minWordLength: Int
  public let minLeft: Int
  public let minRight: Int

  public init(
    _ language: Language, minWordLength: Int? = nil, minLeft: Int? = nil, minRight: Int? = nil
  ) {
    let limits = language.defaultLimits
    self.language = language
    self.minWordLength = max(1, minWordLength ?? limits.minWordLength)
    self.minLeft = max(1, minLeft ?? limits.minLeft)
    self.minRight = max(1, minRight ?? limits.minRight)
  }

  public static let english = Hyphenator(.english)
  public static let spanish = Hyphenator(.spanish)
  public static let galician = Hyphenator(.galician)
  public static let dutch = Hyphenator(.dutch)
  public static let german = Hyphenator(.german)
  public static let french = Hyphenator(.french)

  /// Split a word into the pieces a line may break between. A word without breaks comes back
  /// whole.
  public func hyphenate(_ word: String) -> [String] {
    let units = Array(word.utf16)
    guard
      let core = matches(hasOnlyBasicCharacters(units) ? basicWordCore : wordCore, word)
    else { return [word] }
    let language = language.patterns
    var breaks: [Int] = []
    let coreStart = core.range(at: 1).length
    let coreEnd = coreStart + core.range(at: 2).length
    var runStart = coreStart
    for index in coreStart...coreEnd {
      if index < coreEnd && !isSeparator(units[index]) { continue }
      if index > runStart && runStart > coreStart && isHyphen(units[runStart - 1])
        && !(runStart >= 2 && isSeparator(units[runStart - 2]))
      {
        breaks.append(runStart)
      }
      if index - runStart >= minWordLength {
        let runUnits = Array(units[runStart..<index])
        let run = string(runUnits)
        if matches(language.plainWord, run) != nil {
          let points = language.exceptions[run.lowercased()] ?? language.patternBreaks(runUnits)
          for point in points where point >= minLeft && point <= runUnits.count - minRight {
            breaks.append(runStart + point)
          }
        }
      }
      runStart = index + 1
    }
    if breaks.isEmpty { return [word] }
    let bounds = [0] + breaks + [units.count]
    return (0..<(bounds.count - 1)).map { string(units[bounds[$0]..<bounds[$0 + 1]]) }
  }
}

private let compiledEnglish = PatternLanguage(.english, plainWord: "^[A-Za-z][a-z]*$")
private let compiledSpanish = PatternLanguage(.spanish, plainWord: #"^\p{L}\p{Ll}*$"#)
private let compiledGalician = PatternLanguage(.galician, plainWord: #"^\p{L}\p{Ll}*$"#)
private let compiledDutch = PatternLanguage(.dutch, plainWord: #"^\p{L}\p{Ll}*$"#)
private let compiledGerman = PatternLanguage(.german, plainWord: #"^\p{L}\p{Ll}*$"#)
private let compiledFrench = PatternLanguage(.french, plainWord: #"^\p{L}\p{Ll}*$"#)
