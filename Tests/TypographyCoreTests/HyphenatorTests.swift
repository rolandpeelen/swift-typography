import Testing

@testable import TypographyCore

/// The Dutch, German and French patterns aren't in fast-justify, so these check them by hand.
/// `ParityTests` checks English, Spanish and Galician against fast-justify.
@Suite struct HyphenatorTests {
  @Test(arguments: [
    ("wijnproeverij", ["wijn", "proe", "ve", "rij"]),
    ("Bourgondische", ["Bour", "gon", "di", "sche"]),
    ("tanninerijk.", ["tan", "ni", "ne", "rijk."]),
    ("fruitig", ["frui", "tig"]),
  ])
  func dutch(word: String, pieces: [String]) {
    #expect(Hyphenator.dutch.hyphenate(word) == pieces)
  }

  @Test(arguments: [
    ("Weinbergslage", ["Wein", "bergs", "la", "ge"]),
    ("Spätburgunder,", ["Spät", "bur", "gun", "der,"]),
    ("Säurestruktur", ["Säu", "re", "struk", "tur"]),
  ])
  func german(word: String, pieces: [String]) {
    #expect(Hyphenator.german.hyphenate(word) == pieces)
  }

  @Test(arguments: [
    ("dégustation", ["dé", "gus", "ta", "tion"]),
    ("Châteauneuf-du-Pape", ["Châ", "teau", "neuf-", "du-", "Pape"]),
    ("minéralité", ["mi", "né", "ra", "lité"]),
  ])
  func french(word: String, pieces: [String]) {
    #expect(Hyphenator.french.hyphenate(word) == pieces)
  }

  @Test func shortWordsStayWhole() {
    #expect(Hyphenator.english.hyphenate("wine") == ["wine"])
    #expect(Hyphenator(.english, minWordLength: 3).hyphenate("tobacco") == ["to", "bacco"])
  }
}
