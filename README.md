# swift-typography

Justified text for SwiftUI and UIKit that balances a whole paragraph instead of stretching one line at a time.

`Text` and `UILabel` set one line at a time, so justified text gets some gaps far wider than others. `JustifiedText` chooses every break in a paragraph together, with Knuth and Plass's algorithm from TeX, and spreads the slack over word spacing and a little letter spacing. It's a Swift port of [fast-justify](https://github.com/aidenybai/fast-justify) and gives the same line breaks and spacing, checked against the JavaScript library on more than a thousand paragraphs.

## Install

Add the package in Xcode (**File › Add Package Dependencies…**, then **Add Local…** for a checkout), or in `Package.swift`:

```swift
.package(url: "https://github.com/<you>/swift-typography", branch: "main"),
// or, for a local checkout:
.package(path: "../swift-typography"),
```

Then depend on the `Typography` product:

```swift
.product(name: "Typography", package: "swift-typography")
```

`Typography` has the SwiftUI view and the UIKit label. `TypographyCore` is the line-breaking algorithm alone, with no UI.

## SwiftUI

Swap `Text` for `JustifiedText`. The usual modifiers still work:

```swift
import Typography

struct RowTextView: View {
  let title: String?
  let text: String?

  var body: some View {
    RowView(title: title) {
      if let text {
        JustifiedText(text)
          .font(Serif.font(size: 18))
          .foregroundStyle(Color.textPrimary)
          .lineHeight(.multiple(factor: 1.25))
          .fixedSize(horizontal: false, vertical: true)
      }
    }
  }
}
```

It works like `Text`:

- It reads `font`, `lineHeight`, `lineSpacing`, `locale` and Dynamic Type from the environment, so they work set on the view or on any parent. `Font.custom(_:size:relativeTo:)` scales with the user's text size.
- It draws in the foreground style, so `.foregroundStyle(...)` works with colors, hierarchical styles like `.secondary`, and gradients. Emoji keep their own colors.
- It wraps to the width it's offered and is as tall as its lines. A short text that fits on one line is only as wide as that line.
- It sits on the same baselines as `Text` and has first and last text baselines, so `HStack(alignment: .firstTextBaseline)` lines it up with a label.
- VoiceOver reads it as text.
- A newline starts a new paragraph. The last line of each paragraph isn't stretched.

As with `Text`, put these modifiers on the `JustifiedText` itself, since each one returns a `JustifiedText`:

| Modifier                     | Effect                                   |
| ---------------------------- | ---------------------------------------- |
| `.font(_:)`                  | The font                                 |
| `.fontWeight(_:)`            | The weight                               |
| `.fontWidth(_:)`             | The width                                |
| `.bold()`, `.italic()`       | Bold or italic                           |
| `.monospacedDigit()`         | Digits of equal width                    |
| `.smallCaps()`               | Small capitals                           |
| `.kerning(_:)`, `.tracking(_:)` | Extra space after every character, in points |

`.kerning` and `.tracking` must go on the `JustifiedText` directly. SwiftUI keeps the values the general `View` versions set private, so `JustifiedText` can't read them from the environment.

`JustifiedText` needs iOS 26, macOS 26 or a matching OS, because it resolves the font and line height the way `Text` does with APIs added in those versions.

### Hyphenation

Hyphenation is off by default, as in fast-justify. Lines still break after hyphens and at soft hyphens (`\u{00AD}`). In a narrow column, hyphenation evens the spacing out a lot:

```swift
JustifiedText(note)
  .hyphenation(.english)

// Or for everything inside a view, in the locale's language:
ContentView()
  .hyphenation(.automatic)
```

It uses Liang's algorithm with TeX's patterns for `.english` (US), `.spanish`, `.galician`, `.dutch`, `.german` (1996 spelling) and `.french`. `.automatic` picks one from the environment's locale and doesn't hyphenate when there is none for that language.

### Options

`.justificationOptions(_:)` sets how the paragraph trades spacing for fit, on a `JustifiedText` or on any parent view:

```swift
JustifiedText(note)
  .justificationOptions(JustificationOptions(mode: .strict, letterSpacing: 0))
```

| Option            | Default     | Description                                                      |
| ----------------- | ----------- | ---------------------------------------------------------------- |
| `mode`            | `.balanced` | `.strict` never stretches spaces past `stretch`                  |
| `stretch`         | `0.6`       | How far a space may stretch, as a fraction of its width          |
| `shrink`          | `0.25`      | How far a space may shrink, as a fraction of its width           |
| `letterSpacing`   | `0.3`       | The largest letter spacing, in points                            |
| `hangPunctuation` | `1`         | The fraction of trailing punctuation that may hang past the edge |
| `hangQuotes`      | `0.3`       | The fraction of an opening quote that may hang past the edge     |
| `lastLineFill`    | `0.33`      | The fraction of the width the last line should fill              |
| `lineCount`       | `nil`       | `.exactly(n)` lines, or `.ragged` for as many as ragged text has |

Punctuation at the end of a line hangs past the right edge, as in fast-justify, so the letters line up rather than the commas. Set `hangPunctuation: 0, hangQuotes: 0` to keep everything inside.

## UIKit

`JustifiedLabel` is a `UIView` you use like a multiline `UILabel`:

```swift
let label = JustifiedLabel()
label.text = note
label.font = UIFont(name: "Sentient-Regular", size: 18)!
label.adjustsFontForContentSizeCategory = true  // scale `font` like `textStyle`
label.textColor = .label
label.lineHeight = .multiple(1.25)
label.hyphenator = .english
```

It sizes itself from its width in Auto Layout, or from `preferredMaxLayoutWidth` when you set that. It needs iOS 17.

## The algorithm on its own

`TypographyCore` is the fast-justify API in Swift, with a measuring function you supply:

```swift
import TypographyCore

let prepared = try prepare(text) { word in measure(word) }
  .addingHyphenation(Hyphenator.english.hyphenate, measure: measure)
  .addingKerning(measure: measure)

for line in try breakLines(prepared, width: 320).lines {
  print(prepared.text(of: line), line.wordSpacing, line.letterSpacing)
}
```

`prepare` also takes styled `Run`s, including unbreakable runs such as inline code, and `breakLines(_:widths:)` takes one width per line. `JustifiedTextEngine` in `Typography` does the CoreText measuring and glyph layout for you, if you want to draw the text yourself.

## Limits

- Text runs left to right with spaces between words. There is no bidirectional text or CJK line breaking, as in fast-justify.
- Arabic and other cursive scripts get no letter spacing, so their letters stay joined.
- There is no `lineLimit` truncation and no text selection.
- `JustifiedText` takes a plain or localized string. Styled runs within a paragraph, such as one italic word, are in `TypographyCore` but not yet in the view.

## Development

```sh
swift test
```

`ParityTests` checks the port against fast-justify's own output, for every corpus, width, mode, hyphenation and styled run in `Tests/TypographyCoreTests/Fixtures/parity.json`. To record that again from a fast-justify checkout (needs Node):

```sh
git clone https://github.com/aidenybai/fast-justify /tmp/fast-justify
Scripts/parity/generate.sh /tmp/fast-justify
```

`node Scripts/generate-patterns.mjs` downloads the hyphenation patterns from [hyph-utf8](https://github.com/hyphenation/tex-hyphen) again.

## Acknowledgments

The line-breaking algorithm is a port of Aiden Bai's [fast-justify](https://github.com/aidenybai/fast-justify) (MIT), itself a fork of Kit Langton's [Justice](https://github.com/kitlangton/justice) and Cheng Lou's [Pretext](https://github.com/chenglou/pretext). The hyphenation patterns come from the hyph-utf8 project under the licenses at the top of each `*Patterns.swift` file.

## License

MIT
