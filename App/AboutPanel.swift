import AppKit

/// Liner ▸ About Liner: the standard About panel (name, icon, version, and the copyright
/// from `NSHumanReadableCopyright`) with credits that name the licence, link the source
/// and credit TagLib and UTF8-CPP (GPL-3.0; their notices are in Contents/Resources).
enum AboutPanel {
    static let sourceURL = URL(string: "https://github.com/kingoftheheap/liner")
    static let licenseURL = URL(string: "https://github.com/kingoftheheap/liner/blob/main/LICENSE")

    static func credits() -> NSAttributedString {
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = .center
        let plain: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: NSFont.smallSystemFontSize),
            .foregroundColor: NSColor.labelColor,
            .paragraphStyle: paragraph,
        ]
        let text = NSMutableAttributedString()
        func add(_ string: String, link: URL? = nil) {
            var attributes = plain
            attributes[.link] = link
            text.append(NSAttributedString(string: string, attributes: attributes))
        }
        add(
            String(
                localized: "Liner is free software under the GNU General Public License version 3. It comes with no warranty."
            )
        )
        add("\n\n")
        add(String(localized: "Source Code"), link: sourceURL)
        add("  ·  ")
        add(String(localized: "License"), link: licenseURL)
        add("\n\n")
        add(
            String(
                localized: "Liner includes TagLib (GNU LGPL 2.1) and UTF8-CPP (Boost Software License 1.0). The license texts are inside the app, in Contents/Resources."
            )
        )
        return text
    }

    @MainActor static func show() {
        NSApp.orderFrontStandardAboutPanel(options: [.credits: credits()])
        NSApp.activate()
    }
}
