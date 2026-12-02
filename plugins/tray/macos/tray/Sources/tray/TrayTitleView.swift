import AppKit

final class TrayTitleView: NSView {
    static let width: CGFloat = 42

    private static let font = NSFont.systemFont(ofSize: 8.75)
    private static let lineHeight: CGFloat = 9

    private struct MeasuredLine {
        let text: NSAttributedString
        let width: CGFloat

        init(_ string: String, attributes: [NSAttributedString.Key: Any]) {
            let text = NSAttributedString(string: string, attributes: attributes)
            self.text = text
            width = text.size().width
        }
    }

    private var lines: [MeasuredLine] = [] {
        didSet { needsDisplay = true }
    }

    private var titleWidth: CGFloat = TrayTitleView.width

    private let attributes: [NSAttributedString.Key: Any] = [
        .font: TrayTitleView.font,
        .foregroundColor: NSColor.labelColor,
    ]

    override var isFlipped: Bool {
        true
    }

    override var intrinsicContentSize: NSSize {
        NSSize(width: titleWidth, height: NSView.noIntrinsicMetric)
    }

    func setTitle(_ title: String) -> Bool {
        let wasHidden = isHidden
        let previousWidth = titleWidth

        lines = title.isEmpty
            ? []
            : title.components(separatedBy: "\n").enumerated().map { index, string in
                if lines.indices.contains(index), lines[index].text.string == string {
                    return lines[index]
                }
                return MeasuredLine(string, attributes: attributes)
            }
        let textWidth = ceil(lines.map(\.width).max() ?? 0)
        titleWidth = max(TrayTitleView.width, textWidth)
        isHidden = title.isEmpty

        let widthChanged = titleWidth != previousWidth
        if widthChanged {
            invalidateIntrinsicContentSize()
        }
        return wasHidden != isHidden || widthChanged
    }

    // Line boxes carry descender space, so centring them leaves the digits high.
    override func draw(_ dirtyRect: NSRect) {
        guard !lines.isEmpty else {
            return
        }
        let capHeight = TrayTitleView.font.capHeight
        let lineHeight = TrayTitleView.lineHeight
        let blockHeight = capHeight + lineHeight * CGFloat(lines.count - 1)
        let scale = window?.backingScaleFactor ?? 2
        var baseline = ((bounds.height - blockHeight) / 2 + capHeight) * scale
        baseline = baseline.rounded() / scale
        for line in lines {
            let width = line.width
            line.text.draw(
                with: NSRect(x: bounds.width - width, y: baseline, width: width, height: 0),
                options: []
            )
            baseline += lineHeight
        }
    }
}
