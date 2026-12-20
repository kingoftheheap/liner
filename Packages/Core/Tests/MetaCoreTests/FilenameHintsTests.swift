import Foundation
import Testing
@testable import MetaCore

struct FilenameHintsTests {
    @Test func uniqueTrailingNumbersRequiresAllPresentAndDistinct() {
        func urls(_ paths: [String]) -> [URL] { paths.map { URL(fileURLWithPath: $0) } }
        #expect(FilenameHints.uniqueTrailingNumbers(urls(["/a/b-1.mp3", "/a/b-2.mp3"]))?.count == 2)
        #expect(FilenameHints.uniqueTrailingNumbers(urls(["/a/D1/Track 01.mp3", "/a/D2/Track 01.mp3"])) == nil)
        #expect(FilenameHints.uniqueTrailingNumbers(urls(["/a/b-1.mp3", "/a/intro.mp3"])) == nil)
    }

    @Test func trailingNumberFromStem() {
        #expect(FilenameHints.trailingNumber(URL(fileURLWithPath: "/a/sample-title-27.mp3")) == 27)
        #expect(FilenameHints.trailingNumber(URL(fileURLWithPath: "/a/book_03.m4a")) == 3)
        #expect(FilenameHints.trailingNumber(URL(fileURLWithPath: "/a/book 7.mp3")) == 7)
        #expect(FilenameHints.trailingNumber(URL(fileURLWithPath: "/a/book.mp3")) == nil)
        #expect(FilenameHints.trailingNumber(URL(fileURLWithPath: "/a/2001.mp3")) == nil) // no separator → not a count
    }

    @Test func trailingNumberDirectlyAfterLetter() {
        #expect(FilenameHints.trailingNumber(URL(fileURLWithPath: "/a/Chapter12.mp3")) == 12)
        #expect(FilenameHints.trailingNumber(URL(fileURLWithPath: "/a/Track01.m4a")) == 1)
        #expect(FilenameHints.searchQuery(from: [URL(fileURLWithPath: "/a/Chapter12.mp3")]) == "Chapter12")
    }

    @Test func letterGluedDigitsAreNotStrippedFromSearchQuery() {
        func q(_ n: String) -> String? { FilenameHints.searchQuery(from: [URL(fileURLWithPath: "/a/\(n)")]) }
        #expect(q("Catch22.mp3") == "Catch22")
        #expect(q("Book Title MP3.mp3") == "Book Title MP3")
        #expect(q("book-07.mp3") == "book")
    }

    @Test func letterGluedNumberNeedsMultipleFiles() {
        #expect(FilenameHints.uniqueTrailingNumbers([URL(fileURLWithPath: "/a/Catch22.mp3")]) == nil)
        #expect(FilenameHints.uniqueTrailingNumbers([URL(fileURLWithPath: "/a/book-07.mp3")])?.values.first == 7)
        let urls = (1 ... 12).map { URL(fileURLWithPath: "/a/Chapter\($0).mp3") }
        let numbers = FilenameHints.uniqueTrailingNumbers(urls)
        #expect(urls.compactMap { numbers?[$0] } == Array(1 ... 12))
    }

    @Test func yearOnSingleFileIsNotATrackNumber() {
        #expect(FilenameHints.uniqueTrailingNumbers([URL(fileURLWithPath: "/a/Dune - 1965.mp3")]) == nil)
        #expect(FilenameHints.uniqueTrailingNumbers([URL(fileURLWithPath: "/a/Dune1965.mp3")]) == nil)
        // Not year-like: still a count.
        #expect(FilenameHints.uniqueTrailingNumbers([URL(fileURLWithPath: "/a/book-07.mp3")])?.count == 1)
        // Every number year-like (#36): none is a track number, even with several files.
        let pair = [URL(fileURLWithPath: "/a/b-1999.mp3"), URL(fileURLWithPath: "/a/b-2000.mp3")]
        #expect(FilenameHints.uniqueTrailingNumbers(pair) == nil)
    }

    @Test func searchQueryFromSlugFilenames() {
        let urls = (1 ... 3).map { URL(fileURLWithPath: String(format:
            "/d/sample-title-a-sample-subtitle-%02d.mp3", $0)) }
        #expect(FilenameHints.searchQuery(from: urls) ==
            "sample title a sample subtitle")
    }

    @Test func searchQueryEdgeCases() {
        #expect(FilenameHints.searchQuery(from: []) == nil)
        #expect(FilenameHints.searchQuery(from: [URL(fileURLWithPath: "/d/Some_Book.mp3")]) == "Some Book")
        #expect(FilenameHints.searchQuery(from: [URL(fileURLWithPath: "/d/-01.mp3")]) == nil) // nothing left
    }

    @Test func searchQueryShortensToTheShorterStem() {
        func q(_ names: [String]) -> String? {
            FilenameHints.searchQuery(from: names.map { URL(fileURLWithPath: "/a/\($0)") })
        }
        #expect(q(["my-book-01-prologue.mp3", "my-book.mp3"]) == "my book")
        #expect(q(["my-book.mp3", "my-book-01-prologue.mp3"]) == "my book")
    }

    @Test func searchQueryBacksUpFromMidWordCuts() {
        func q(_ names: [String]) -> String? {
            FilenameHints.searchQuery(from: names.map { URL(fileURLWithPath: "/a/\($0)") })
        }
        // Cut falls inside "Hobbit"/"Hunger": back up to the last separator.
        #expect(q(["The Hobbit-01.mp3", "The Hunger Games-01.mp3"]) == "The")
        #expect(q(["The Hunger Games-01.mp3", "The Hobbit-01.mp3"]) == "The")
        // No separator before the mid-word cut: nothing common, first stem is used.
        #expect(q(["Hobbit01.mp3", "Hunger01.mp3"]) == "Hobbit01")
        // A cut between a letter and a digit is not mid-word.
        #expect(q(["Chapter1.mp3", "Chapter2.mp3"]) == "Chapter")
        #expect(q(["Chapter2.mp3", "Chapter1.mp3"]) == "Chapter")
    }

    @Test func searchQueryUsesCommonStem() {
        func q(_ names: [String]) -> String? {
            FilenameHints.searchQuery(from: names.map { URL(fileURLWithPath: "/a/\($0)") })
        }
        #expect(q(["my-book-01-prologue.mp3", "my-book-02-the-storm.mp3"]) == "my book")
        #expect(q(["book-01-of-27.mp3", "book-02-of-27.mp3"]) == "book")
        #expect(q(["my-book-01.mp3", "my-book-02.mp3", "my-book-03.mp3"]) == "my book")
        // Common part shorter than 3 characters: first file's stem.
        #expect(q(["Intro.mp3", "my-book-01.mp3", "my-book-02.mp3"]) == "Intro")
        #expect(q(["book-07.mp3"]) == "book")
    }

    @Test func allYearLikeNumbersAreNotCounts() {
        func urls(_ paths: [String]) -> [URL] { paths.map { URL(fileURLWithPath: $0) } }
        #expect(FilenameHints.uniqueTrailingNumbers(urls(["/a/Orwell-1949.mp3", "/a/Orwell-1984.mp3"])) == nil)
        // One non-year number keeps the numbers usable.
        #expect(FilenameHints.uniqueTrailingNumbers(urls(["/a/b-1949.mp3", "/a/b-2.mp3"]))?.count == 2)
    }

    @Test func namesCountUpOnlyWhenNumberedInOrder() {
        func up(_ paths: [String]) -> Bool {
            FilenameHints.namesCountUp(paths.map { URL(fileURLWithPath: $0) })
        }
        #expect(up(["/b/book-01.mp3", "/b/book-02.mp3", "/b/book-03.mp3"]))
        #expect(up(["/b/01. Opening.mp3", "/b/02. One.mp3"]))
        #expect(up(["/b/1984 part 1 of 2.mp3", "/b/1984 part 2 of 2.mp3"]))
        #expect(up(["/b/CD1/Track 01.mp3", "/b/CD1/Track 02.mp3", "/b/CD2/Track 01.mp3"]))
        #expect(up(["/b/only.mp3"])) // one file has no order to get wrong

        #expect(!up(["/b/ceqlsmek.mp3", "/b/kuoemkqv.mp3"]))
        #expect(!up(["/b/29175530.mp3", "/b/66340218.mp3"])) // sorted, but not counting
        #expect(!up(["/b/a7f.mp3", "/b/k2x.mp3"]))
        #expect(!up(["/b/book-02.mp3", "/b/book-01.mp3"]))
        #expect(!up(["/b/book-01.mp3", "/b/extra.mp3"]))
        #expect(!up(["/b/book-01.mp3", "/b/copy-01.mp3"]))
        #expect(!up(["/b/99999999999999999999.mp3", "/b/99999999999999999999 b.mp3"]))
    }

    @Test func namesMostlyCountUpAllowsMissingAndExtraFiles() {
        func up(_ names: [String]) -> Bool {
            FilenameHints.namesMostlyCountUp(names.map { URL(fileURLWithPath: "/b/\($0).mp3") })
        }
        #expect(up(["book-01", "book-02", "book-05", "book-05a", "book-06"]))
        #expect(up(["01. A", "04. B"]))
        #expect(!up(["ceqlsmek", "fouqabkh", "kuoemkqv"]))
        #expect(!up(["17553029", "29175530", "66340218"]))
        #expect(!up(["abc-40", "qzx-90"]))
    }

    // MARK: Folder-name fallback

    private func query(_ paths: [String]) -> String? {
        FilenameHints.searchQuery(from: paths.map { URL(fileURLWithPath: $0) })
    }

    @Test func genericFilenamesUseTheFolderName() {
        #expect(query(["/Books/Project Hail Mary/track 01.mp3", "/Books/Project Hail Mary/track 02.mp3"])
            == "Project Hail Mary")
        #expect(query(["/Books/Project Hail Mary/01.mp3", "/Books/Project Hail Mary/02.mp3"])
            == "Project Hail Mary")
        #expect(query(["/Books/Project Hail Mary/Chapter12.mp3"]) == "Project Hail Mary")
    }

    @Test func folderNameDropsBracketsAndSeparators() {
        #expect(query(["/b/The Martian (Unabridged) [MP3]/01.mp3", "/b/The Martian (Unabridged) [MP3]/02.mp3"])
            == "The Martian")
        #expect(query(["/b/Project_Hail-Mary/01.mp3"]) == "Project Hail Mary")
        #expect(query(["/b/Book 2/track 1.mp3"]) == "Book 2") // the folder's own number stays
    }

    @Test func discFoldersUseTheBookFolder() {
        #expect(query(["/Books/Dune/CD1/Track 01.mp3", "/Books/Dune/CD2/Track 01.mp3"]) == "Dune")
        #expect(query(["/Books/Dune/Disc 2/track 3.mp3"]) == "Dune")
    }

    @Test func unrelatedFilenamesUseTheFolderName() {
        #expect(query(["/Books/sample-title/kuoemkqv.mp3", "/Books/sample-title/ceqlsmek.mp3"])
            == "sample title")
        // One shared letter is not a shared title.
        #expect(query(["/Books/sample-title/kuoemkqv.mp3", "/Books/sample-title/kxbtrewq.mp3"])
            == "sample title")
        // A folder name that says nothing: the first file's name, as before.
        #expect(query(["/Users/x/Downloads/kuoemkqv.mp3", "/Users/x/Downloads/ceqlsmek.mp3"]) == "kuoemkqv")
    }

    @Test func aSingleFileKeepsItsOwnName() {
        #expect(query(["/Books/sample-title/kuoemkqv.mp3"]) == "kuoemkqv")
    }

    @Test func titleLikeFilenamesWinOverTheFolder() {
        #expect(query(["/Books/Some Folder/my-book-01.mp3", "/Books/Some Folder/my-book-02.mp3"]) == "my book")
    }

    @Test func genericFolderKeepsTheFilenameText() {
        #expect(query(["/Users/x/Downloads/track 01.mp3", "/Users/x/Downloads/track 02.mp3"]) == "track")
        #expect(query(["/a/Chapter1.mp3", "/a/Chapter2.mp3"]) == "Chapter") // folder name too short
    }
}
