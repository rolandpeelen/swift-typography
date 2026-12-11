#if canImport(UIKit) && !os(watchOS)
  import TypographyCore
  import UIKit

  /// A UIKit view that shows justified text, with every line break in a paragraph chosen
  /// together as TeX does, so its spaces stay even.
  ///
  /// Use it like a multiline `UILabel`. In Auto Layout it takes its height from its width, or
  /// from `preferredMaxLayoutWidth` when that is set.
  open class JustifiedLabel: UIView {
    private let engine = JustifiedTextEngine()
    private let canvas = Canvas()
    private var laidOutWidth: CGFloat = 0

    /// Draws the text in a frame wider than the label, for punctuation that hangs past its edges.
    private final class Canvas: UIView {
      var engine: JustifiedTextEngine?
      var width: CGFloat = 0
      var padding: CGSize = .zero
      var textColor: UIColor = .label

      override func draw(_ rect: CGRect) {
        guard let engine, let context = UIGraphicsGetCurrentContext() else { return }
        context.setFillColor(textColor.resolvedColor(with: traitCollection).cgColor)
        engine.layout(width: width).draw(
          in: context, at: CGPoint(x: padding.width, y: padding.height))
      }
    }

    /// The text to show. A newline starts a new paragraph, whose last line isn't stretched.
    open var text: String = "" {
      didSet { if text != oldValue { setNeedsTextLayout() } }
    }

    /// The font. With `adjustsFontForContentSizeCategory`, use a font from `UIFontMetrics`.
    open var font: UIFont = .preferredFont(forTextStyle: .body) {
      didSet { if font != oldValue { setNeedsTextLayout() } }
    }

    open var textColor: UIColor = .label {
      didSet {
        canvas.textColor = textColor
        canvas.setNeedsDisplay()
      }
    }

    /// Extra space after every character, in points.
    open var kerning: CGFloat = 0 {
      didSet { if kerning != oldValue { setNeedsTextLayout() } }
    }

    /// The distance between baselines.
    open var lineHeight: LineHeightRule = .natural {
      didSet { if lineHeight != oldValue { setNeedsTextLayout() } }
    }

    /// Extra space between lines, in points.
    open var lineSpacing: CGFloat = 0 {
      didSet { if lineSpacing != oldValue { setNeedsTextLayout() } }
    }

    /// How the text trades spacing for fit.
    open var justificationOptions: JustificationOptions = .default {
      didSet { if justificationOptions != oldValue { setNeedsTextLayout() } }
    }

    /// Breaks inside words, or `nil` to break only at spaces, hyphens and soft hyphens.
    open var hyphenator: Hyphenator? {
      didSet { if hyphenator != oldValue { setNeedsTextLayout() } }
    }

    /// Scale `font` with the user's text size, as `Font.custom(_:size:relativeTo:)` does. `font`
    /// is then the font at the default text size, and it scales like `textStyle`.
    open var adjustsFontForContentSizeCategory = false {
      didSet { if adjustsFontForContentSizeCategory != oldValue { setNeedsTextLayout() } }
    }

    /// The text style `font` scales like, with `adjustsFontForContentSizeCategory`.
    open var textStyle: UIFont.TextStyle = .body {
      didSet { if textStyle != oldValue { setNeedsTextLayout() } }
    }

    /// The width to size the text for in Auto Layout, or 0 to use the view's width.
    open var preferredMaxLayoutWidth: CGFloat = 0 {
      didSet { if preferredMaxLayoutWidth != oldValue { invalidateIntrinsicContentSize() } }
    }

    public override init(frame: CGRect) {
      super.init(frame: frame)
      configure()
    }

    public required init?(coder: NSCoder) {
      super.init(coder: coder)
      configure()
    }

    public convenience init(text: String, font: UIFont = .preferredFont(forTextStyle: .body)) {
      self.init(frame: .zero)
      self.text = text
      self.font = font
      setNeedsTextLayout()
    }

    private func configure() {
      isOpaque = false
      canvas.isOpaque = false
      canvas.contentMode = .redraw
      canvas.isUserInteractionEnabled = false
      canvas.engine = engine
      canvas.textColor = textColor
      addSubview(canvas)
      isAccessibilityElement = true
      accessibilityTraits = .staticText
      registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) {
        (label: JustifiedLabel, _: UITraitCollection) in
        if label.adjustsFontForContentSizeCategory { label.setNeedsTextLayout() }
      }
      setNeedsTextLayout()
    }

    private var resolvedFont: UIFont {
      guard adjustsFontForContentSizeCategory else { return font }
      return UIFontMetrics(forTextStyle: textStyle).scaledFont(
        for: font, compatibleWith: traitCollection)
    }

    private func setNeedsTextLayout() {
      engine.update(
        text: text,
        style: JustifiedTextStyle(
          font: resolvedFont as CTFont,
          tracking: kerning,
          lineHeight: lineHeight,
          lineSpacing: lineSpacing,
          options: justificationOptions,
          hyphenator: hyphenator
        ))
      accessibilityLabel = text
      invalidateIntrinsicContentSize()
      setNeedsLayout()
      canvas.setNeedsDisplay()
    }

    open override func sizeThatFits(_ size: CGSize) -> CGSize {
      let width = size.width > 0 && size.width < .greatestFiniteMagnitude ? size.width : nil
      return engine.layout(width: width).size
    }

    open override var intrinsicContentSize: CGSize {
      let width =
        preferredMaxLayoutWidth > 0
        ? preferredMaxLayoutWidth : bounds.width > 0 ? bounds.width : nil
      let size = engine.layout(width: width).size
      return CGSize(
        width: width == nil ? size.width : UIView.noIntrinsicMetric, height: size.height.rounded(.up))
    }

    open override func layoutSubviews() {
      super.layoutSubviews()
      let pointSize = resolvedFont.pointSize
      let padding = CGSize(width: pointSize * 1.5, height: pointSize)
      canvas.frame = bounds.insetBy(dx: -padding.width, dy: -padding.height)
      canvas.padding = padding
      canvas.width = bounds.width
      canvas.setNeedsDisplay()
      if bounds.width != laidOutWidth {
        laidOutWidth = bounds.width
        if preferredMaxLayoutWidth == 0 { invalidateIntrinsicContentSize() }
      }
    }
  }
#endif
