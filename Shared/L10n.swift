import Foundation

/// Shared localization helper used across both Nigel's Toolbox and its Share Extension.
/// Automatically resolves strings from the bundle's `.lproj/Localizable.strings` matching the user's iOS device language.
public enum L10n {
    public static func tr(_ key: String) -> String {
        NSLocalizedString(key, tableName: "Localizable", bundle: .main, value: key, comment: "")
    }

    public static func format(_ key: String, _ args: CVarArg...) -> String {
        let formatString = tr(key)
        return String(format: formatString, locale: .current, arguments: args)
    }
}
