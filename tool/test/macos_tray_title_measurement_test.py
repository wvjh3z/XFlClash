"""Check the v0.9.5 tray title cache; exercise the real NSView on macOS."""
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
import tomllib
import unittest


CRATE = Path(__file__).resolve().parents[2] / 'plugins/rust_api/rust'
SOURCE = CRATE / 'src/tray/macos/status.rs'


def write_probe(root):
    source = SOURCE.read_text(encoding='utf-8')
    # Scope instrumentation to the production title view. No metrics in the app.
    title = source[source.index('#[derive(Clone)]\nstruct MeasuredLine'):]
    title = title.replace('let width = text.size().width;',
                          'MEASUREMENTS.fetch_add(1, SeqCst); let width = text.size().width;')
    title = title.replace('self.setNeedsDisplay(true);',
                          'INVALIDATIONS.fetch_add(1, SeqCst); self.setNeedsDisplay(true);')
    imports = source[source.index('use objc2::rc::Retained;'):source.index('pub(super) fn image')]
    probe = r'''
use std::sync::atomic::{AtomicUsize, Ordering::SeqCst};
static MEASUREMENTS: AtomicUsize = AtomicUsize::new(0);
static INVALIDATIONS: AtomicUsize = AtomicUsize::new(0);
pub fn run() {
    let mtm = MainThreadMarker::new().unwrap();
    let _app = objc2_app_kit::NSApplication::sharedApplication(mtm);
    let view = TitleView::new(mtm);
    view.setFrameSize(NSSize::new(160.0, 22.0));
    assert!(view.set_title("") && view.isHidden());
    let second = "↓ 999999999999 MB/s";
    let expected = unsafe { NSAttributedString::initWithString_attributes(
        NSAttributedString::alloc(), &NSString::from_str(second), Some(&title_attributes())
    ) }.size().width.ceil().max(TITLE_MIN_WIDTH);
    let title = format!("↑ 1 KB/s\n{second}");
    assert!(view.set_title(&title));
    assert_eq!(view.intrinsicContentSize().width, expected);
    assert_eq!(MEASUREMENTS.load(SeqCst), 2);
    view.setNeedsDisplay(false);
    assert!(!view.set_title(&title));
    assert!(!view.needsDisplay());
    let image = NSImage::initWithSize(NSImage::alloc(), view.bounds().size);
    #[allow(deprecated)]
    unsafe {
        image.lockFocus();
        for _ in 0..10 { view.drawRect(view.bounds()); }
        image.unlockFocus();
    }
    assert_eq!(MEASUREMENTS.load(SeqCst), 2);
    view.set_title(&format!("↑ 2 KB/s\n{second}"));
    assert_eq!(MEASUREMENTS.load(SeqCst), 3);
    view.setNeedsDisplay(false);
    INVALIDATIONS.store(0, SeqCst);
    view.setNeedsDisplayInRect(NSRect::new(NSPoint::new(0.0, 0.0), NSSize::new(1.0, 1.0)));
    view.set_title(&format!("↑ 3 KB/s\n{second}"));
    view.set_title(&format!("↑ 4 KB/s\n{second}"));
    assert_eq!(INVALIDATIONS.load(SeqCst), 1);
    assert_eq!(MEASUREMENTS.load(SeqCst), 5);
    assert!(view.set_title(""));
    assert!(view.isHidden());
    assert_eq!(view.intrinsicContentSize().width, TITLE_MIN_WIDTH);
    assert!(view.set_title("↑ 1 KB/s"));
    assert_eq!(MEASUREMENTS.load(SeqCst), 6);
}
'''
    packages = tomllib.loads((CRATE / 'Cargo.lock').read_text())['package']
    deps = '\n'.join(f'{p["name"]} = "={p["version"]}"' for p in packages
                     if p['name'] in {'objc2', 'objc2-app-kit', 'objc2-foundation'})
    (root / 'Cargo.toml').write_text('[package]\nname="tray_title_probe"\nversion="0.1.0"\nedition="2021"\n[dependencies]\n' + deps + '\n')
    shutil.copyfile(CRATE / 'Cargo.lock', root / 'Cargo.lock')
    (root / 'src').mkdir()
    (root / 'src/main.rs').write_text('mod title {\n' + imports + title + probe + '}\nfn main() { title::run(); }\n', encoding='utf-8')


class TrayTitleMeasurementTest(unittest.TestCase):
    def test_drawing_does_not_measure_text(self):
        source = SOURCE.read_text(encoding='utf-8')
        draw = source.split('fn draw_rect(', 1)[1].split('impl TitleView {', 1)[0]
        self.assertNotIn('.size()', draw)
        self.assertIn('let width = line.width;', draw)
        setter = source.split('fn set_title(&self, title: &str) -> bool', 1)[1]
        self.assertLess(setter.index('== Some(title)'), setter.index('title_attributes()'))
        self.assertIn('return measured.clone()', setter)
        self.assertIn('!ivars.title_redraw_pending.get() || !self.needsDisplay()', setter)

    @unittest.skipUnless(sys.platform == 'darwin', 'requires AppKit')
    def test_measurements_and_layout(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            write_probe(root)
            subprocess.run(['cargo', 'run', '--quiet'], cwd=root, check=True)


if __name__ == '__main__':
    unittest.main()
