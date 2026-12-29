/// Portable, framework-free core: domain models, the pattern engine, and field
/// transforms shared by renaming (REN), filename import (IMP), tag→tag copy (CPY),
/// numbering (NUM), quick actions (QA), and action groups (AG). Everything here is
/// pure value-type logic with no Apple-framework dependency, so it is the largest
/// unit-testable surface in the project.
public enum MetaCore {
    /// Liner's version, sent in the online sources' `User-Agent`. Keep it equal to the
    /// app's version (`CFBundleShortVersionString`); an app test checks this.
    public static let version = "1.1.2"
}
