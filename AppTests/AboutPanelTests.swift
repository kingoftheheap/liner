import AppKit
import Testing
@testable import Liner

// Liner ▸ About Liner names the licence, links the source and credits TagLib (GPL-3.0).

@MainActor
@Test func aboutCreditsNameTheLicenceAndLinkTheSource() throws {
    let credits = AboutPanel.credits()
    #expect(credits.string.contains("GNU General Public License version 3"))
    #expect(credits.string.contains("TagLib (GNU LGPL 2.1)"))
    #expect(credits.string.contains("UTF8-CPP (Boost Software License 1.0)"))
    var links: [URL] = []
    credits.enumerateAttribute(.link, in: NSRange(
        location: 0,
        length: credits.length
    )) { value, _, _ in
        if let url = value as? URL { links.append(url) }
    }
    #expect(try links == [
        #require(URL(string: "https://github.com/kingoftheheap/liner")),
        #require(URL(string: "https://github.com/kingoftheheap/liner/blob/main/LICENSE")),
    ])
}

@Test func appCarriesItsCopyright() {
    let copyright = Bundle.main.object(forInfoDictionaryKey: "NSHumanReadableCopyright") as? String
    #expect(copyright == "Copyright © 2026 kingoftheheap. Free software under the GPL-3.0.")
}
