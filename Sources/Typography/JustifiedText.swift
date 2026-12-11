#if canImport(SwiftUI)
  import CoreText
  import SwiftUI
  import TypographyCore

  /// Where `JustifiedText` may break inside words.
  public enum Hyphenation: Hashable, Sendable {
    /// Break only at spaces, hyphens and soft hyphens.
    case none
    /// Hyphenate in the language of the environment's locale, when there are patterns for it.
    case automatic
    /// Hyphenate in this language.
    case language(Hyphenator.Language)
    /// Hyphenate with this hyphenator.
    case hyphenator(Hyphenator)

    public static let english = Hyphenation.language(.english)
    public static let spanish = Hyphenation.language(.spanish)
    public static let galician = Hyphenation.language(.galician)
    public static let dutch = Hyphenation.language(.dutch)
    public static let german = Hyphenation.language(.german)
    public static let french = Hyphenation.language(.french)

    func resolve(in locale: Locale) -> Hyphenator? {
      switch self {
      case .none: return nil
      case .hyphenator(let hyphenator): return hyphenator
      case .language(let language): return Hyphenator(language)
      case .automatic:
        switch locale.language.languageCode?.identifier {
        case "en": return .english
        case "es": return .spanish
        case "gl": return .galician
        case "nl": return .dutch
        case "de": return .german
        case "fr": return .french
        default: return nil
        }
      }
    }
  }

  extension Hyphenator: Hashable {
    public func hash(into hasher: inout Hasher) {
      hasher.combine(language)
      hasher.combine(minWordLength)
      hasher.combine(minLeft)
      hasher.combine(minRight)
    }
  }

  extension EnvironmentValues {
    /// How `JustifiedText` trades spacing for fit.
    @Entry public var justificationOptions: JustificationOptions = .default
    /// Where `JustifiedText` may break inside words.
    @Entry public var hyphenation: Hyphenation = .none
  }

  extension View {
    /// Set how `JustifiedText` in this view trades spacing for fit.
    public func justificationOptions(_ options: JustificationOptions) -> some View {
      environment(\.justificationOptions, options)
    }

    /// Set where `JustifiedText` in this view may break inside words.
    public func hyphenation(_ hyphenation: Hyphenation) -> some View {
      environment(\.hyphenation, hyphenation)
    }
  }

  /// A view that shows justified text, with every line break in a paragraph chosen together
  /// as TeX does, so its spaces stay even.
  ///
  /// Use it as you would `Text`. It reads the font, line height and line spacing from the
  /// environment, and draws in the foreground style:
  ///
  /// ```swift
  /// JustifiedText(note)
  ///   .font(.custom("Sentient-Regular", size: 18, relativeTo: .body))
  ///   .foregroundStyle(.primary)
  ///   .lineHeight(.multiple(factor: 1.25))
  ///   .fixedSize(horizontal: false, vertical: true)
  /// ```
  ///
  /// Apply `font`, `fontWeight`, `bold`, `italic`, `kerning` and `tracking` to the
  /// `JustifiedText` itself, as with `Text`, so that they return a `JustifiedText`. A newline
  /// starts a new paragraph, whose last line isn't stretched.
  @available(iOS 26.0, macOS 26.0, tvOS 26.0, watchOS 26.0, visionOS 26.0, *)
  public struct JustifiedText: View {
    private enum FontChange: Hashable {
      case weight(Font.Weight)
      case width(Font.Width)
      case bold(Bool)
      case italic(Bool)
      case monospacedDigit
      case smallCaps
    }

    private let content: String
    private var font: Font?
    private var fontChanges: [FontChange] = []
    private var kerning: CGFloat = 0
    private var tracking: CGFloat = 0
    private var options: JustificationOptions?
    private var hyphenation: Hyphenation?

    @Environment(\.font) private var environmentFont
    @Environment(\.fontResolutionContext) private var fontResolutionContext
    @Environment(\.lineHeight) private var lineHeight
    @Environment(\.lineSpacing) private var lineSpacing
    @Environment(\.justificationOptions) private var environmentOptions
    @Environment(\.hyphenation) private var environmentHyphenation
    @Environment(\.locale) private var locale
    @State private var engine = JustifiedTextEngine()

    /// Show a string without localizing it.
    public init(_ content: some StringProtocol) {
      self.content = String(content)
    }

    /// Show a string without localizing it.
    public init(verbatim content: String) {
      self.content = content
    }

    /// Show a localized string.
    public init(_ resource: LocalizedStringResource) {
      self.content = String(localized: resource)
    }

    public var body: some View {
      let style = resolvedStyle
      let pointSize = CTFontGetSize(style.font)
      let padding = CGSize(width: pointSize * 1.5, height: pointSize)
      engine.update(text: content, style: style)
      return JustifiedTextContainer(engine: engine, padding: padding) {
        Canvas { [engine] context, size in
          let width = size.width - padding.width * 2
          let layout = engine.layout(width: width)
          context.translateBy(x: padding.width, y: padding.height)
          context.fill(Path(engine.glyphPath(width: width)), with: .foreground)
          if layout.hasColorGlyphs {
            context.withCGContext { cgContext in
              layout.draw(in: cgContext, onlyColorGlyphs: true)
            }
          }
        }
      }
      .accessibilityRepresentation { Text(verbatim: content) }
    }

    private var resolvedStyle: JustifiedTextStyle {
      var font = self.font ?? environmentFont ?? .body
      for change in fontChanges {
        switch change {
        case .weight(let weight): font = font.weight(weight)
        case .width(let width): font = font.width(width)
        case .bold(let isActive): font = isActive ? font.bold() : font
        case .italic(let isActive): font = isActive ? font.italic() : font
        case .monospacedDigit: font = font.monospacedDigit()
        case .smallCaps: font = font.smallCaps()
        }
      }
      return JustifiedTextStyle(
        font: font.resolve(in: fontResolutionContext).ctFont,
        tracking: kerning + tracking,
        lineHeight: LineHeightRule(lineHeight),
        lineSpacing: lineSpacing,
        options: options ?? environmentOptions,
        hyphenator: (hyphenation ?? environmentHyphenation).resolve(in: locale)
      )
    }

    private func with(_ change: (inout JustifiedText) -> Void) -> JustifiedText {
      var copy = self
      change(&copy)
      return copy
    }

    /// Set the font, as `Text.font(_:)` does.
    public func font(_ font: Font?) -> JustifiedText { with { $0.font = font } }

    /// Set the font weight, as `Text.fontWeight(_:)` does.
    public func fontWeight(_ weight: Font.Weight?) -> JustifiedText {
      with { if let weight { $0.fontChanges.append(.weight(weight)) } }
    }

    /// Set the font width, as `Text.fontWidth(_:)` does.
    public func fontWidth(_ width: Font.Width?) -> JustifiedText {
      with { if let width { $0.fontChanges.append(.width(width)) } }
    }

    /// Set the text in bold, as `Text.bold(_:)` does.
    public func bold(_ isActive: Bool = true) -> JustifiedText {
      with { $0.fontChanges.append(.bold(isActive)) }
    }

    /// Set the text in italics, as `Text.italic(_:)` does.
    public func italic(_ isActive: Bool = true) -> JustifiedText {
      with { $0.fontChanges.append(.italic(isActive)) }
    }

    /// Set digits at one width, as `Text.monospacedDigit()` does.
    public func monospacedDigit() -> JustifiedText {
      with { $0.fontChanges.append(.monospacedDigit) }
    }

    /// Set lowercase letters as small capitals, as `Font.smallCaps()` does.
    public func smallCaps() -> JustifiedText { with { $0.fontChanges.append(.smallCaps) } }

    /// Add space after every character, in points, as `Text.kerning(_:)` does.
    public func kerning(_ kerning: CGFloat) -> JustifiedText { with { $0.kerning = kerning } }

    /// Add space after every character, in points, as `Text.tracking(_:)` does.
    public func tracking(_ tracking: CGFloat) -> JustifiedText { with { $0.tracking = tracking } }

    /// Set how this text trades spacing for fit.
    public func justificationOptions(_ options: JustificationOptions) -> JustifiedText {
      with { $0.options = options }
    }

    /// Set where this text may break inside words.
    public func hyphenation(_ hyphenation: Hyphenation) -> JustifiedText {
      with { $0.hyphenation = hyphenation }
    }
  }

  /// Sizes a `JustifiedText` like `Text`: as wide as it's offered when it wraps, and as tall as
  /// its lines. Its one subview, the canvas, reaches past its edges for hanging punctuation.
  private struct JustifiedTextContainer: Layout {
    let engine: JustifiedTextEngine
    let padding: CGSize

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
      engine.layout(width: proposal.width).size
    }

    func placeSubviews(
      in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()
    ) {
      subviews.first?.place(
        at: CGPoint(x: bounds.minX - padding.width, y: bounds.minY - padding.height),
        anchor: .topLeading,
        proposal: ProposedViewSize(
          width: bounds.width + padding.width * 2, height: bounds.height + padding.height * 2))
    }

    func explicitAlignment(
      of guide: VerticalAlignment, in bounds: CGRect, proposal: ProposedViewSize,
      subviews: Subviews, cache: inout ()
    ) -> CGFloat? {
      let layout = engine.layout(width: bounds.width)
      switch guide {
      case .firstTextBaseline: return bounds.minY + layout.firstBaseline
      case .lastTextBaseline: return bounds.minY + layout.lastBaseline
      default: return nil
      }
    }
  }

  @available(iOS 26.0, macOS 26.0, tvOS 26.0, watchOS 26.0, visionOS 26.0, *)
  extension LineHeightRule {
    // `AttributedString.LineHeight` doesn't expose its value, but encodes it.
    private struct Coded: Decodable {
      struct Interval: Decodable {
        struct Factor: Decodable { var factor: CGFloat }
        struct Points: Decodable { var points: CGFloat }
        struct Increase: Decodable { var increase: CGFloat }
        var multiple: Factor?
        var exact: Points?
        var leading: Increase?
      }
      var baselineInterval: Interval
    }

    /// The rule SwiftUI's `Text` follows for a `lineHeight`.
    public init(_ lineHeight: AttributedString.LineHeight?) {
      guard let lineHeight,
        let data = try? JSONEncoder().encode(lineHeight),
        let interval = try? JSONDecoder().decode(Coded.self, from: data).baselineInterval
      else {
        self = .natural
        return
      }
      if let multiple = interval.multiple {
        self = .multiple(multiple.factor)
      } else if let exact = interval.exact {
        self = .exact(exact.points)
      } else if let leading = interval.leading {
        self = .leading(leading.increase)
      } else {
        self = .natural
      }
    }
  }
#endif
