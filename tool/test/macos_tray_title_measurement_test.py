"""Tray title redraw regression. On macOS also count real AppKit text measurements."""

from pathlib import Path
import subprocess
import sys
import tempfile
import unittest


SOURCE = (Path(__file__).resolve().parents[2] /
          "plugins/tray/macos/tray/Sources/tray/TrayTitleView.swift")


class TrayTitleMeasurementTest(unittest.TestCase):
    def test_drawing_does_not_measure_text(self):
        source = SOURCE.read_text()
        draw = source.split("override func draw(", 1)[1]
        self.assertNotIn(".size()", draw)
        self.assertEqual(source.count(".size()"), 1)
        self.assertIn("return lines[index]", source)
        setter = source.split("func setTitle(", 1)[1]
        self.assertLess(setter.index("guard title != appliedTitle"), setter.index("lines ="))
        self.assertIn("if !titleRedrawPending || !needsDisplay", source)
        self.assertIn("titleRedrawPending = false", draw)

    @unittest.skipUnless(sys.platform == "darwin", "requires AppKit")
    def test_measurements_and_layout(self):
        # Count NSAttributedString.size() calls without a hook in the product.
        instrumented = SOURCE.read_text().replace(".size()", ".countedSize()").replace(
            "needsDisplay = true", "invalidations += 1; needsDisplay = true"
        )
        with tempfile.TemporaryDirectory() as temp:
            root = Path(temp)
            source = root / "main.swift"
            source.write_text(instrumented + r'''

private var measurements = 0
private var invalidations = 0
extension NSAttributedString {
    func countedSize() -> NSSize {
        measurements += 1
        return size()
    }
}
let _ = NSApplication.shared
let view = TrayTitleView(frame: NSRect(x: 0, y: 0, width: 160, height: 22))
precondition(view.setTitle("") && view.isHidden)
let first = "↑ 1 KB/s"
let second = "↓ 999999999999 MB/s"
let expected = ceil(NSAttributedString(string: second, attributes: [
    .font: NSFont.systemFont(ofSize: 8.75)
]).size().width)
_ = view.setTitle(first + "\n" + second)
precondition(view.intrinsicContentSize.width == max(42, expected))
precondition(measurements == 2)
view.needsDisplay = false
precondition(!view.setTitle(first + "\n" + second))
precondition(!view.needsDisplay && measurements == 2)
let image = NSImage(size: view.bounds.size)
image.lockFocus()
for _ in 0..<10 { view.draw(view.bounds) }
image.unlockFocus()
precondition(measurements == 2)
_ = view.setTitle("↑ 2 KB/s\n" + second)
precondition(measurements == 3)
view.needsDisplay = false
invalidations = 0
view.setNeedsDisplay(NSRect(x: 0, y: 0, width: 1, height: 1))
precondition(view.needsDisplay)
_ = view.setTitle("↑ 3 KB/s\n" + second)
_ = view.setTitle("↑ 4 KB/s\n" + second)
precondition(view.needsDisplay && invalidations == 1 && measurements == 5)
precondition(view.setTitle(""))
precondition(view.isHidden && view.intrinsicContentSize.width == 42)
precondition(view.setTitle(first))
precondition(!view.isHidden && measurements == 6)
''')
            binary = root / "tray-title-test"
            subprocess.run(["xcrun", "swiftc", source, "-o", binary], check=True)
            subprocess.run([binary], check=True)


if __name__ == "__main__":
    unittest.main()
