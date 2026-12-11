import Foundation
import Testing

@testable import TypographyCore

/// Compares this port with fast-justify itself. `Scripts/parity/generate.mjs` runs the JavaScript
/// library on the same paragraphs, widths, options and measure function, and records its lines.
struct ParityFixture: Decodable {
  struct Options: Decodable {
    var mode: String?
    var lineCount: LineCountValue?
    var letterSpacing: Double?
    var hangPunctuation: Double?
    var hangQuotes: Double?
    var stretch: Double?
    var shrink: Double?
    var lastLineFill: Double?

    enum LineCountValue: Decodable {
      case ragged, count(Int)
      init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if let count = try? container.decode(Int.self) { self = .count(count) } else { self = .ragged }
      }
    }

    var resolved: JustificationOptions {
      var options = JustificationOptions()
      if mode == "strict" { options.mode = .strict }
      switch lineCount {
      case .ragged: options.lineCount = .ragged
      case .count(let count): options.lineCount = .exactly(count)
      case nil: break
      }
      if let letterSpacing { options.letterSpacing = letterSpacing }
      if let hangPunctuation { options.hangPunctuation = hangPunctuation }
      if let hangQuotes { options.hangQuotes = hangQuotes }
      if let stretch { options.stretch = stretch }
      if let shrink { options.shrink = shrink }
      if let lastLineFill { options.lastLineFill = lastLineFill }
      return options
    }
  }

  struct Result: Decodable {
    var demerits: Double?
    var lines: [[Double?]]?
    var texts: [String]?
    var error: String?
  }

  struct Case: Decodable {
    var text: Int
    var variant: String
    var widths: [Double]
    var options: Int
    var result: Result
  }

  struct RunCase: Decodable {
    var runs: Int
    var variant: String
    var widths: [Double]
    var result: Result
  }

  struct RunInput: Decodable {
    var text: String
    var kind: String?
    var style: String?
    var startEdge: Double?
    var endEdge: Double?
  }

  struct Hyphenation: Decodable {
    var english: [[String]]
    var englishWords: [String]
    var spanish: [[String]]
    var spanishWords: [String]
    var galician: [[String]]
  }

  var paragraphs: [String]
  var runs: [[RunInput]]
  var options: [Options]
  var cases: [Case]
  var runCases: [RunCase]
  var hyphenation: Hyphenation

  static let shared: ParityFixture = {
    let url = Bundle.module.url(forResource: "parity", withExtension: "json", subdirectory: "Fixtures")!
    return try! JSONDecoder().decode(ParityFixture.self, from: Data(contentsOf: url))
  }()
}

private func glyphWidth(_ scalar: Unicode.Scalar) -> Double {
  if scalar == " " || scalar == "\u{a0}" { return 4.25 }
  if scalar.value == 0xAD { return 0 }
  return 5 + Double((Int(scalar.value) * 7919) % 13) * 0.5
}

private let kernPairs: [String: Double] = [
  "Te": -0.8, "To": -0.9, "AV": -1.2, "y.": -0.6, "r,": -0.4, "e ": -0.2, " T": -0.3, "o ": -0.1,
  "f ": 0.3, " A": -0.25,
]

func measurePlain(_ text: String) -> Double {
  let scalars = Array(text.unicodeScalars)
  var total = 0.0
  for index in scalars.indices {
    total += glyphWidth(scalars[index])
    if index > 0 {
      total += kernPairs[String(scalars[index - 1]) + String(scalars[index])] ?? 0
    }
  }
  return total
}

func measureStyled(_ text: String, _ style: String?) -> Double {
  switch style {
  case "code": Double(text.unicodeScalars.count) * 6
  case "italic": measurePlain(text) * 0.95
  default: measurePlain(text)
  }
}

private func compare<Style>(
  _ prepared: Prepared<Style>, _ widths: [Double], _ options: JustificationOptions,
  _ expected: ParityFixture.Result, _ label: String
) -> [String] {
  let layout: ParagraphLayout
  do {
    layout = try breakLines(prepared, widths: widths, options: options)
  } catch {
    return expected.error == nil ? ["\(label): threw \(error)"] : []
  }
  if let error = expected.error { return ["\(label): expected error \(error)"] }
  let lines = expected.lines!
  guard lines.count == layout.lines.count else {
    return [
      "\(label): \(layout.lines.count) lines, expected \(lines.count)\n  got: \(layout.lines.map { prepared.text(of: $0) })\n  expected: \(expected.texts!)"
    ]
  }
  var failures: [String] = []
  for (index, (line, values)) in zip(layout.lines, lines).enumerated() {
    let actual: [Double] = [
      Double(line.start), Double(line.end), Double(line.startOffset ?? -1),
      Double(line.endOffset ?? -1), line.isHyphenated ? 1 : 0, line.wordSpacing,
      line.letterSpacing, line.startHang, line.endHang, line.residual, Double(line.fitness),
      line.demerits,
    ]
    for (field, (a, e)) in zip(actual, values).enumerated() {
      let e = e ?? .infinity
      if !(a == e || abs(a - e) <= 1e-9 * max(1, abs(e))) {
        failures.append("\(label) line \(index) field \(field): \(a) != \(e)")
      }
    }
    if prepared.text(of: line) != expected.texts![index] {
      failures.append("\(label) line \(index) text: \(prepared.text(of: line)) != \(expected.texts![index])")
    }
  }
  if let demerits = expected.demerits, abs(layout.demerits - demerits) > 1e-9 * max(1, demerits) {
    failures.append("\(label): demerits \(layout.demerits) != \(demerits)")
  }
  return failures
}

@Suite struct ParityTests {
  let fixture = ParityFixture.shared

  @Test func paragraphsMatchFastJustify() throws {
    var prepared: [String: Prepared<NoStyle>] = [:]
    var failures: [String] = []
    for testCase in fixture.cases {
      let key = "\(testCase.text)-\(testCase.variant)"
      if prepared[key] == nil {
        let base = try prepare(fixture.paragraphs[testCase.text], measure: measurePlain)
        let hyph = try base.addingHyphenation(Hyphenator.english.hyphenate, measure: measurePlain)
        prepared["\(testCase.text)-base"] = base
        prepared["\(testCase.text)-hyph"] = hyph
        prepared["\(testCase.text)-kern"] = try hyph.addingKerning(measure: measurePlain)
      }
      failures += compare(
        prepared[key]!, testCase.widths, fixture.options[testCase.options].resolved,
        testCase.result, "text \(testCase.text) \(testCase.variant) \(testCase.widths) options \(testCase.options)")
    }
    #expect(failures.isEmpty, "\(failures.count) mismatches:\n\(failures.prefix(30).joined(separator: "\n"))")
  }

  @Test func styledRunsMatchFastJustify() throws {
    var failures: [String] = []
    for testCase in fixture.runCases {
      let runs = fixture.runs[testCase.runs].map { input in
        Run<String>(
          input.text, style: input.style, kind: input.kind == "unbreakable" ? .unbreakable : .text,
          startEdge: input.startEdge, endEdge: input.endEdge)
      }
      var prepared = try prepare(runs, measure: measureStyled)
      if testCase.variant == "kern" {
        prepared = try prepared.addingHyphenation({ word, _ in Hyphenator.english.hyphenate(word) }, measure: measureStyled)
          .addingKerning(measure: measureStyled)
      }
      failures += compare(prepared, testCase.widths, .default, testCase.result, "runs \(testCase.runs) \(testCase.variant) \(testCase.widths)")
    }
    #expect(failures.isEmpty, "\(failures.count) mismatches:\n\(failures.prefix(30).joined(separator: "\n"))")
  }

  @Test func hyphenationMatchesFastJustify() {
    let hyphenation = fixture.hyphenation
    var failures: [String] = []
    for (word, expected) in zip(hyphenation.englishWords, hyphenation.english) {
      let actual = Hyphenator.english.hyphenate(word)
      if actual != expected { failures.append("english \(word): \(actual) != \(expected)") }
    }
    for (word, expected) in zip(hyphenation.spanishWords, hyphenation.spanish) {
      let actual = Hyphenator.spanish.hyphenate(word)
      if actual != expected { failures.append("spanish \(word): \(actual) != \(expected)") }
    }
    for (word, expected) in zip(hyphenation.spanishWords, hyphenation.galician) {
      let actual = Hyphenator.galician.hyphenate(word)
      if actual != expected { failures.append("galician \(word): \(actual) != \(expected)") }
    }
    #expect(failures.isEmpty, "\(failures.count) mismatches:\n\(failures.prefix(30).joined(separator: "\n"))")
  }
}
