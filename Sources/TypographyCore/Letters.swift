import Foundation

// fast-justify counts the graphemes that take letter spacing the way Chromium applies CSS
// `letter-spacing`. Cursive scripts (Arabic, Syriac, N'Ko, Mongolian, Mandaic, Phags-pa, Hanifi
// Rohingya) take none, because spacing their letters apart would break their joins. Rather than
// track every script change, this port marks a paragraph that has a cursive grapheme, and the
// solver then sets it without letter spacing.

private let softHyphen: UInt16 = 0xAD
private let carriageReturn: UInt16 = 0x0D

@inline(__always) func isPunctuationBlock(_ code: UInt16) -> Bool {
  code >= 0x2010 && code <= 0x205E
}

@inline(__always) func isAsciiLetter(_ code: UInt16) -> Bool {
  (code >= 0x41 && code <= 0x5A) || (code >= 0x61 && code <= 0x7A)
}

/// Whether every UTF-16 unit of the text is its own grapheme that takes letter spacing.
func isPlain<C: Collection>(_ units: C) -> Bool where C.Element == UInt16 {
  for code in units {
    let isPlainCode =
      code < 0x300
      ? code != carriageReturn && code != softHyphen
      : isPunctuationBlock(code) && !(code >= 0x202A && code <= 0x202E)
    if !isPlainCode { return false }
  }
  return true
}

func isCursive(_ scalar: Unicode.Scalar) -> Bool {
  switch scalar.value {
  case 0x0600...0x06FF, 0x0750...0x077F, 0x0870...0x08FF, 0xFB50...0xFDFF, 0xFE70...0xFEFF,
    0x10EC0...0x10EFF, 0x1EE00...0x1EEFF:
    return true  // Arabic
  case 0x0700...0x074F, 0x0860...0x086F: return true  // Syriac
  case 0x07C0...0x07FF: return true  // N'Ko
  case 0x0840...0x085F: return true  // Mandaic
  case 0x1800...0x18AF, 0x11660...0x1167F: return true  // Mongolian
  case 0xA840...0xA87F: return true  // Phags-pa
  case 0x10D00...0x10D3F: return true  // Hanifi Rohingya
  default: return false
  }
}

/// Whether the grapheme renders as nothing, so takes no letter spacing.
@inline(__always)
func isIgnorable(_ character: Character) -> Bool {
  character.unicodeScalars.allSatisfy { $0.properties.isDefaultIgnorableCodePoint }
}

/// Counts the graphemes in each word that take letter spacing.
struct LetterCounter {
  private(set) var hasCursive = false

  /// The number of graphemes in `word` that take letter spacing. When `unitsAtOffsets` is given,
  /// it is filled with the count before each UTF-16 offset, and NaN inside a grapheme.
  mutating func count(_ word: String, unitsAtOffsets: inout [Double]?) -> Double {
    let units = word.utf16
    if isPlain(units) {
      if unitsAtOffsets != nil {
        for index in 0...units.count { unitsAtOffsets![index] = Double(index) }
      }
      return Double(units.count)
    }
    var count = 0.0
    var offset = 0
    for character in word {
      let length = character.utf16.count
      if unitsAtOffsets != nil {
        unitsAtOffsets![offset] = count
        if length > 1 {
          for inner in (offset + 1)..<(offset + length) { unitsAtOffsets![inner] = .nan }
        }
      }
      if character.unicodeScalars.contains(where: isCursive) { hasCursive = true }
      if !isIgnorable(character) { count += 1 }
      offset += length
    }
    if unitsAtOffsets != nil { unitsAtOffsets![units.count] = count }
    return count
  }

  mutating func count(_ word: String) -> Double {
    var none: [Double]? = nil
    return count(word, unitsAtOffsets: &none)
  }
}

/// The first and last graphemes of a word.
func getEdgeGraphemes(_ word: String) -> (first: String, last: String) {
  guard let first = word.first, let last = word.last else { return ("", "") }
  return (String(first), String(last))
}

/// The number of graphemes in a text that take letter spacing: every grapheme that draws
/// something, including spaces.
public func letterSpacedGraphemeCount(_ text: String) -> Int {
  var counter = LetterCounter()
  return Int(counter.count(text))
}

/// Whether a grapheme takes letter spacing.
public func takesLetterSpacing(_ character: Character) -> Bool {
  !isIgnorable(character)
}
