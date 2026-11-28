import Foundation

public extension String {
    /// Authoritative number of Backspace presses needed to erase this string.
    ///
    /// One Backspace press deletes one grapheme cluster, not one UTF-16 code
    /// unit: Cocoa text views delete the whole emoji/ZWJ/combining sequence on
    /// a single `deleteBackward`. Counting `utf16` here over-deleted the text
    /// before an emoji (a family emoji is one grapheme but eight UTF-16 units).
    /// Identical to `utf16.count` for ASCII/BMP text.
    var erasePressCount: Int { count }
}
