import Foundation
import LoomCore
import PlatformServices

public enum ChatScrambleText {
    public static let duration: TimeInterval = 0.3
    public static let allSymbols: [String] = ["ᔑ", "ʖ", "ᓵ", "↸", "ᒷ", "⎓", "⊣", "⍑", "╎", "⋮", "ꖌ", "ꖎ", "ᒲ", "リ", "ᑑ", "∷", "ᓭ", "ℸ", "⚍", "⍊", "∴", "⨅", "⟟", "⟒", "⏃", "⋏", "⍜", "⌇", "⊑", "⍀", "⟊", "☊"]

    public static let symbols: [String] = {
        let available = allSymbols.filter(Platform.current.fonts.typeface(named: nil, size: LoomFont.systemFontSize).renders)
        return available.isEmpty ? ["∴", "⋮", "∷"] : available
    }()
}
