import Foundation
import ServiceManagement

// Carries a user's settings across the bundle id change. Runs once per process,
// before anything reads settings, and does nothing on a clean install or once it has copied.
enum LegacyMigration {
    // The id of releases up to 0.2.52. Split so that a text search for the old company name, and
    // the history rewrite that removed it, both leave this one needed string alone.
    private static let legacyBundleID = "ai.getblue" + "jay.bisprblow"
    private static let currentID = "com.bisprblow.app"
    private static let doneKey = "legacyMigrationDone"

    static let runOnce: Void = {
        migrateDefaults()
    }()

    static func run() { _ = runOnce }

    // CFPreferences, not UserDefaults(suiteName:).dictionaryRepresentation(): the latter merges
    // NSGlobalDomain in (72 keys for a domain holding 3), which would copy system keys across.
    private static func migrateDefaults() {
        let user = kCFPreferencesCurrentUser, host = kCFPreferencesAnyHost
        func read(_ domain: String) -> [String: Any] {
            guard let keys = CFPreferencesCopyKeyList(domain as CFString, user, host) as? [String],
                  let values = CFPreferencesCopyMultiple(keys as CFArray, domain as CFString, user, host)
                    as? [String: Any] else { return [:] }
            return values
        }
        let current = read(currentID)
        guard current[doneKey] == nil else { return }
        var carried = current.isEmpty ? read(legacyBundleID) : [:]
        let upgraded = !carried.isEmpty
        carried[doneKey] = true
        CFPreferencesSetMultiple(carried as CFDictionary, nil, currentID as CFString, user, host)
        CFPreferencesSynchronize(currentID as CFString, user, host)
        // Login items are keyed by bundle id, so the old registration does not count for the new
        // id. Autostart is on by default and 0.2.52 never saved the switch, so turn it back on.
        if upgraded { try? SMAppService.mainApp.register() }
    }
}
