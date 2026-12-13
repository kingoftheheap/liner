/// Portable, framework-free core: domain models, the pattern engine, and field
/// transforms shared by renaming (REN), filename import (IMP), tag→tag copy (CPY),
/// numbering (NUM), quick actions (QA), and action groups (AG). Everything here is
/// pure value-type logic with no Apple-framework dependency, so it is the largest
/// unit-testable surface in the project.
public enum MetaCore {
    /// Library version marker; bumped as the engine grows.
    public static let version = "0.0.1-m0"
}
