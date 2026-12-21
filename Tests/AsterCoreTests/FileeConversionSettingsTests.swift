import Foundation
import XCTest
@testable import AsterCore

final class FileeConversionSettingsTests: XCTestCase {
    private var suiteName: String!
    private var defaults: UserDefaults!

    override func setUp() {
        super.setUp()
        suiteName = "aster.tests.conversion.\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suiteName)
        defaults.removePersistentDomain(forName: suiteName)
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suiteName)
        defaults = nil
        suiteName = nil
        super.tearDown()
    }

    func testCatalogueHas85UniqueToggles() {
        let toggles = ConversionSettingsKeys.allToggles
        XCTAssertEqual(toggles.count, 85)
        XCTAssertEqual(Set(toggles.map(\.key)).count, 85)
        XCTAssertEqual(toggles.first?.key, "enabled")
        for toggle in toggles {
            XCTAssertFalse(toggle.title.isEmpty, toggle.key)
            XCTAssertFalse(toggle.summary.isEmpty, toggle.key)
            XCTAssertTrue(toggle.defaultsKey.hasPrefix("aster.conversion."), toggle.key)
            XCTAssertFalse(toggle.summary.contains("\n"), "\(toggle.key) summary must be one line")
        }
    }

    func testEveryGroupHasTogglesAndCoversTheCatalogue() {
        var seen: [String] = []
        for group in ConversionToggleGroup.allCases {
            let toggles = ConversionSettingsKeys.toggles(in: group)
            XCTAssertFalse(toggles.isEmpty, "\(group.rawValue) has no toggles")
            XCTAssertFalse(group.title.isEmpty)
            seen.append(contentsOf: toggles.map(\.key))
        }
        XCTAssertEqual(seen, ConversionSettingsKeys.allToggles.map(\.key))
    }

    func testEveryToggleDefaultsOn() {
        let store = ConversionSettingsStore(defaults: defaults)
        for toggle in ConversionSettingsKeys.allToggles {
            XCTAssertTrue(store.isOn(toggle), "\(toggle.key) must default to on")
        }
        XCTAssertTrue(store.isMasterEnabled)
        XCTAssertEqual(store.allValues.count, 85)
        XCTAssertTrue(store.allValues.values.allSatisfy { $0 })
    }

    func testAbsentKeyReadsOnAndStoredFalseReadsOff() {
        let store = ConversionSettingsStore(defaults: defaults)
        XCTAssertNil(defaults.object(forKey: "aster.conversion.output.naming"))
        XCTAssertTrue(store.isOn(key: "output.naming"))

        store.set(false, forKey: "output.naming")
        XCTAssertFalse(store.isOn(key: "output.naming"))
        XCTAssertEqual(defaults.object(forKey: "aster.conversion.output.naming") as? Bool, false)

        store.set(true, forKey: "output.naming")
        XCTAssertTrue(store.isOn(key: "output.naming"))
    }

    func testSavedValuesLoadInANewStore() {
        let first = ConversionSettingsStore(defaults: defaults)
        guard let master = ConversionSettingsKeys.allToggles.first(where: { $0.key == "enabled" }),
              let ai = ConversionSettingsKeys.allToggles.first(where: { $0.key == "ai.upscale" }),
              let drag = ConversionSettingsKeys.allToggles.first(where: { $0.key == "entry.dragGesture" }) else {
            return XCTFail("expected toggles are missing")
        }

        first.set(false, for: ai)
        first.set(false, for: drag)

        let second = ConversionSettingsStore(defaults: defaults)
        XCTAssertFalse(second.isOn(ai))
        XCTAssertFalse(second.isOn(drag))
        XCTAssertTrue(second.isOn(master))
        XCTAssertTrue(second.isMasterEnabled)
        XCTAssertEqual(second.allValues.filter { !$0.value }.keys.sorted(), ["ai.upscale", "entry.dragGesture"])
    }

    func testResetToDefaultsTurnsEverythingOn() {
        let store = ConversionSettingsStore(defaults: defaults)
        store.turnOffAll()
        XCTAssertTrue(store.allValues.values.allSatisfy { !$0 })

        store.resetToDefaults()
        XCTAssertTrue(store.allValues.values.allSatisfy { $0 })
        XCTAssertTrue(store.isMasterEnabled)
        for toggle in ConversionSettingsKeys.allToggles {
            XCTAssertNil(defaults.object(forKey: toggle.defaultsKey), toggle.key)
        }
    }

    func testTurnOffAllClearsMasterAndChildren() {
        let store = ConversionSettingsStore(defaults: defaults)
        store.turnOffAll()
        XCTAssertFalse(store.isMasterEnabled)
        for toggle in ConversionSettingsKeys.allToggles {
            XCTAssertFalse(store.isOn(toggle), toggle.key)
        }
    }

    func testTurnOffMasterOnlyKeepsChildChoices() {
        let store = ConversionSettingsStore(defaults: defaults)
        guard let ai = ConversionSettingsKeys.allToggles.first(where: { $0.key == "ai.translate" }),
              let naming = ConversionSettingsKeys.allToggles.first(where: { $0.key == "output.naming" }) else {
            return XCTFail("expected toggles are missing")
        }
        store.set(false, for: ai)
        store.set(true, for: naming)

        store.turnOffMasterOnly()
        XCTAssertFalse(store.isMasterEnabled)
        XCTAssertFalse(store.isOn(ai))
        XCTAssertTrue(store.isOn(naming))
    }

    func testStoreUsesTheSameDomainAsAsterSettings() {
        XCTAssertEqual(ConversionSettingsKeys.defaultsKey(for: "enabled"), "aster.conversion.enabled")
        XCTAssertEqual(ConversionSettingsKeys.defaultsKey(for: "ui.field.model3D"), "aster.conversion.ui.field.model3D")
        let defaultStore = ConversionSettingsStore()
        XCTAssertTrue(defaultStore.isOn(key: "family.pdf"))
    }
}
