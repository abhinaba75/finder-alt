import XCTest
@testable import AsterCore

final class DonutCustomizationTests: XCTestCase {
    private func makeFile(_ name: String, in dir: URL) throws -> URL {
        let url = dir.appendingPathComponent(name)
        try Data("fixture".utf8).write(to: url)
        return url
    }

    private func makeDir() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("aster-donut-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private func plan(_ urls: [URL], presets: [ConversionPreset] = [], isSwitchOn: @escaping (String) -> Bool = { _ in true }) -> ConversionMenuPlan? {
        ConversionMenuBuilder.donutPlan(for: urls, presets: presets, isSwitchOn: isSwitchOn)
    }

    // MARK: Built-in profiles

    func testBuiltInProfilesCoverTheFourNamesAndValidCounts() {
        let profiles = DonutProfile.builtIns
        XCTAssertEqual(profiles.map(\.name), ["Photo", "Documents", "Media", "Everything"])
        XCTAssertEqual(profiles.map(\.id), DonutProfile.builtInIDs)
        XCTAssertEqual(ConversionSettingsKeys.allToggles.first(where: { $0.key == "ui.customProfiles" })?.summary.contains("donut profiles"), true)
        for profile in profiles {
            XCTAssertTrue(profile.isBuiltIn)
            XCTAssertTrue(profile.isEnabled)
            XCTAssertTrue(profile.validationErrors.isEmpty, "\(profile.name): \(profile.validationErrors)")
            XCTAssertLessThanOrEqual(profile.slots.count, DonutProfile.maxSlots)
            XCTAssertLessThanOrEqual(profile.slots.count, DonutProfile.maxSlots)
            for slot in profile.slots {
                XCTAssertLessThanOrEqual(slot.members.count, DonutProfile.maxGroupMembers)
                XCTAssertFalse(slot.isGroup && slot.members.isEmpty)
            }
        }
    }

    func testDefaultEverythingProfileMatchesTheDefaultDonutForPNG() throws {
        let dir = try makeDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let png = try makeFile("photo.png", in: dir)
        guard let plan = plan([png]) else { return XCTFail("no plan") }
        let plain = DonutBuilder.slots(for: plan)
        let profiled = DonutBuilder.profileSlots(for: plan, profile: .everything)
        XCTAssertEqual(profiled.map(\.title), plain.map(\.title))
        XCTAssertEqual(profiled.map(\.title), ["Images", "PDF", "Text"])
        XCTAssertEqual(profiled[0].members.map(\.title), plain[0].members.map(\.title))
        XCTAssertEqual(profiled[0].members.map(\.title), ["JPEG", "HEIC", "WebP", "TIFF", "BMP"])
        XCTAssertEqual(profiled[1].title, "PDF")
        XCTAssertEqual(profiled[2].members.map(\.formatID), ["text"])
    }

    // MARK: Validation and editor helpers

    func testValidationRejectsEmptyDuplicateOversizedAndUnknownProfiles() {
        XCTAssertFalse(DonutProfile(id: "x", name: "Empty", slots: []).isValid)
        XCTAssertFalse(DonutProfile(id: "x", name: "", slots: [.single(formatID: "pdf")]).isValid)

        let thirteen = DonutProfile(id: "x", name: "Big", slots: (0..<13).map { slot in
            .single(formatID: "pdf", label: "PDF \(slot)")
        })
        // Distinct format ids are not required for this check; the slot count fails first.
        XCTAssertTrue(thirteen.validationErrors.contains(where: { $0.contains("at most 12 slots") }))

        let sevenMembers = DonutProfile(id: "x", name: "Wide", slots: [
            .group(id: "g", label: "Group", icon: "folder", members: [
                DonutProfileMember(formatID: "png"), DonutProfileMember(formatID: "jpeg"),
                DonutProfileMember(formatID: "heic"), DonutProfileMember(formatID: "webp"),
                DonutProfileMember(formatID: "tiff"), DonutProfileMember(formatID: "bmp"),
                DonutProfileMember(formatID: "pdf")
            ])
        ])
        XCTAssertTrue(sevenMembers.validationErrors.contains(where: { $0.contains("more than 6 formats") }))

        let emptyGroup = DonutProfile(id: "x", name: "Bad", slots: [.group(id: "g", label: "Group", icon: "folder", members: [])])
        XCTAssertTrue(emptyGroup.validationErrors.contains(where: { $0.contains("at least one format") }))

        let duplicate = DonutProfile(id: "x", name: "Dup", slots: [
            .single(formatID: "pdf"),
            .group(id: "g", label: "Group", icon: "folder", members: [DonutProfileMember(formatID: "pdf"), DonutProfileMember(formatID: "jpeg")])
        ])
        XCTAssertTrue(duplicate.validationErrors.contains(where: { $0.contains("Duplicate format slot pdf") }))

        let unknown = DonutProfile(id: "x", name: "Unknown", slots: [.single(formatID: "notaformat")])
        XCTAssertTrue(unknown.validationErrors.contains(where: { $0.contains("unknown format notaformat") }))

        let badIcon = DonutProfile(id: "x", name: "Icon", slots: [.single(formatID: "pdf", icon: "star.fill")])
        XCTAssertTrue(badIcon.validationErrors.contains(where: { $0.contains("icon") }))

        let duplicateIDs = DonutProfile(id: "x", name: "IDs", slots: [
            DonutProfileSlot(id: "same", label: "A", icon: "tag", formatID: "pdf"),
            DonutProfileSlot(id: "same", label: "B", icon: "tag", formatID: "jpeg")
        ])
        XCTAssertTrue(duplicateIDs.validationErrors.contains(where: { $0.contains("Duplicate slot id") }))

        XCTAssertTrue(DonutProfile.everything.isValid)
    }

    func testEditorAddsRemovesAndMovesWithoutDuplicates() {
        var profile = DonutProfile(
            id: "custom.test",
            name: "Custom",
            slots: [
                .group(id: "group.images", label: "Images", icon: "circle.fill", members: [
                    DonutProfileMember(formatID: "jpeg"), DonutProfileMember(formatID: "heic")
                ]),
                .single(formatID: "pdf")
            ]
        )
        XCTAssertTrue(profile.isValid)
        XCTAssertTrue(DonutProfileEditing.addFormat("jpeg", to: &profile).contains(where: { $0.contains("already") }))
        XCTAssertTrue(DonutProfileEditing.addFormat("notaformat", to: &profile).contains(where: { $0.contains("Unknown") }))
        XCTAssertTrue(DonutProfileEditing.addFormat("markdown", to: &profile).isEmpty)
        XCTAssertEqual(profile.allFormatIDs, ["jpeg", "heic", "pdf", "markdown"])

        XCTAssertTrue(DonutProfileEditing.addMember("webp", toGroupWithID: "group.images", in: &profile).isEmpty)
        XCTAssertEqual(profile.slots[0].members.map(\.formatID), ["jpeg", "heic", "webp"])
        XCTAssertTrue(DonutProfileEditing.moveMember(formatID: "webp", inGroupWithID: "group.images", toIndex: 0, in: &profile).isEmpty)
        XCTAssertEqual(profile.slots[0].members.map(\.formatID), ["webp", "jpeg", "heic"])
        XCTAssertTrue(DonutProfileEditing.removeMember(formatID: "jpeg", fromGroupWithID: "group.images", in: &profile).isEmpty)
        XCTAssertEqual(profile.slots[0].members.map(\.formatID), ["webp", "heic"])

        XCTAssertTrue(DonutProfileEditing.moveSlot(id: "slot.pdf", toIndex: 0, in: &profile).isEmpty)
        XCTAssertEqual(profile.slots.map(\.id), ["slot.pdf", "group.images", "slot.markdown"])
        XCTAssertTrue(DonutProfileEditing.removeSlot(id: "slot.markdown", from: &profile).isEmpty)
        XCTAssertEqual(profile.slots.map(\.id), ["slot.pdf", "group.images"])

        XCTAssertTrue(DonutProfileEditing.addGroup(to: &profile).isEmpty)
        XCTAssertFalse(profile.isValid)
        XCTAssertTrue(profile.validationErrors.contains(where: { $0.contains("at least one format") }))
        XCTAssertTrue(DonutProfileEditing.addMember("html", toGroupWithID: profile.slots.last!.id, in: &profile).isEmpty)
        XCTAssertTrue(profile.isValid)
    }

    func testProfileLimitReturnsErrorWhenFull() {
        var profile = DonutProfile(id: "custom.full", name: "Full", slots: (0..<12).map { index in
            DonutProfileSlot(id: "slot.\(index)", label: "S\(index)", icon: "circle.fill", formatID: index < 6 ? "pdf" : "jpeg")
        })
        // Duplicates below make it invalid, but the slot count check still refuses.
        XCTAssertTrue(DonutProfileEditing.addFormat("markdown", to: &profile).contains(where: { $0.contains("at most 12 slots") }))
        XCTAssertTrue(profile.slots.count == 12)
    }

    // MARK: Order, matching and groups

    func testCustomProfileOrderLabelsIconsAndPresets() throws {
        let dir = try makeDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let png = try makeFile("photo.png", in: dir)
        let png2 = try makeFile("second.png", in: dir)
        var profile = DonutProfile(id: "custom.order", name: "Order", slots: [
            .single(formatID: "pdf", label: "Document", icon: "tag"),
            .group(id: "group.images", label: "Pictures", icon: "folder", members: [
                DonutProfileMember(formatID: "jpeg", label: "JPG", icon: "clock"),
                DonutProfileMember(formatID: "heic", label: "HEIF", icon: "pencil.line")
            ])
        ])
        XCTAssertTrue(profile.isValid)
        var preset = ConversionPreset(
            id: "audit.preset",
            name: "Tiny JPEG",
            sourceFamily: ConversionPreset.anySourceFamily,
            targetFormatID: "jpeg",
            outputRule: ConversionOutputRule()
        )
        preset.quality = 0.4
        guard let plan = plan([png], presets: [preset]) else { return XCTFail("no plan") }
        let slots = DonutBuilder.profileSlots(for: plan, profile: profile)
        XCTAssertEqual(slots.map(\.title), ["Document", "Pictures", "Tiny JPEG"])
        XCTAssertEqual(slots[0].icon, "tag")
        XCTAssertEqual(slots[1].icon, "folder")
        XCTAssertEqual(slots[1].members.map(\.title), ["JPG", "HEIF"])
        XCTAssertEqual(slots[1].members.map(\.icon), ["clock", "pencil.line"])
        XCTAssertFalse(slots[2].isGroup)
        XCTAssertEqual(slots[2].id, "preset:audit.preset")

        // Formats not in the profile are hidden.
        let flattened = DonutBuilder.profileSlots(for: plan, profile: profile, groupsEnabled: false)
        XCTAssertEqual(flattened.map(\.title), ["Document", "JPG", "HEIF", "Tiny JPEG"])
        XCTAssertTrue(flattened.allSatisfy { !$0.isGroup })

        // A second PNG also joins; join target titles still show through single labels.
        let slots2 = DonutBuilder.profileSlots(for: self.plan([png, png2])!, profile: profile)
        XCTAssertEqual(slots2.first?.title, "Document")
        XCTAssertEqual(slots2.first?.icon, "tag")

        // Moving the group ahead of the PDF changes the order.
        _ = DonutProfileEditing.moveSlot(id: "slot.pdf", toIndex: 1, in: &profile)
        XCTAssertEqual(DonutBuilder.profileSlots(for: plan, profile: profile).map(\.title), ["Pictures", "Document", "Tiny JPEG"])
    }

    func testPreviewSlotsReflectOrderLabelIconAndGroupsSwitch() {
        var profile = DonutProfile(id: "custom.preview", name: "Preview", slots: [
            .group(id: "group.images", label: "Images", icon: "circle.fill", members: [
                DonutProfileMember(formatID: "jpeg"), DonutProfileMember(formatID: "heic"), DonutProfileMember(formatID: "webp")
            ]),
            .single(formatID: "pdf")
        ])
        let before = DonutBuilder.previewSlots(for: profile)
        XCTAssertEqual(before.map(\.title), ["Images", "PDF"])
        XCTAssertEqual(before[0].members.map(\.title), ["JPEG", "HEIC", "WebP"])

        _ = DonutProfileEditing.moveSlot(id: "slot.pdf", toIndex: 0, in: &profile)
        profile.slots[0].label = "Read"
        profile.slots[0].icon = "tag"
        profile.slots[1].members[1].label = "HEIF"
        profile.slots[1].members[1].icon = "clock"
        let after = DonutBuilder.previewSlots(for: profile)
        XCTAssertEqual(after.map(\.title), ["Read", "Images"])
        XCTAssertEqual(after[0].icon, "tag")
        XCTAssertEqual(after[1].members.map(\.title), ["JPEG", "HEIF", "WebP"])
        XCTAssertEqual(after[1].members[1].icon, "clock")

        let flat = DonutBuilder.previewSlots(for: profile, groupsEnabled: false)
        XCTAssertEqual(flat.map(\.title), ["Read", "JPEG", "HEIF", "WebP"])
        XCTAssertTrue(flat.allSatisfy { !$0.isGroup })

        // Invalid additions stay out of the preview and are capped.
        var wide = DonutProfile(id: "custom.wide", name: "Wide", slots: [])
        for format in ["png", "jpeg", "heic", "webp", "tiff", "bmp", "pdf", "text", "markdown", "html"] {
            _ = DonutProfileEditing.addFormat(format, to: &wide)
        }
        XCTAssertEqual(DonutBuilder.previewSlots(for: wide).count, 10)
    }

    // MARK: Store and switches

    func testProfileStorePersistsSwitchesAndRestoresBuiltIns() throws {
        let suite = "aster.tests.profiles.\(UUID().uuidString)"
        guard let defaults = UserDefaults(suiteName: suite) else { return XCTFail("no defaults") }
        defer { defaults.removePersistentDomain(forName: suite) }

        let store = DonutProfileStore(defaults: defaults)
        XCTAssertEqual(store.effectiveActiveProfileID(customProfilesEnabled: true), DonutProfile.builtinEverythingID)
        XCTAssertEqual(store.effectiveProfiles(customProfilesEnabled: false).map(\.id), DonutProfile.builtInIDs)

        var custom = DonutProfile(id: "custom.one", name: "Mine", slots: [.single(formatID: "pdf")])
        XCTAssertTrue(store.add(custom).isEmpty)
        XCTAssertEqual(store.setActive("custom.one"), [])
        XCTAssertEqual(store.activeProfile(customProfilesEnabled: true)?.id, "custom.one")
        // With custom profiles off, custom profiles are inactive and built-ins are used read-only.
        XCTAssertEqual(store.activeProfile(customProfilesEnabled: false)?.id, DonutProfile.builtinEverythingID)
        XCTAssertEqual(store.effectiveActiveProfileID(customProfilesEnabled: false), DonutProfile.builtinEverythingID)

        custom.name = "Mine Edited"
        XCTAssertTrue(store.save(custom).isEmpty)
        XCTAssertEqual(store.activeProfile(customProfilesEnabled: true)?.name, "Mine Edited")

        // Switching the active profile off selects a fallback.
        XCTAssertTrue(store.setEnabled(false, forProfileID: "custom.one").isEmpty)
        XCTAssertNotEqual(store.effectiveActiveProfileID(customProfilesEnabled: true), "custom.one")
        XCTAssertTrue(store.setActive("custom.one").contains(where: { $0.contains("Turn the profile on") }))

        // Built-in edits are kept when custom profiles are on, ignored when off.
        var edited = DonutProfile.everything
        edited.name = "Edited Everything"
        XCTAssertTrue(store.save(edited).isEmpty)
        XCTAssertEqual(store.activeProfile(customProfilesEnabled: true)?.name, "Edited Everything")
        XCTAssertEqual(store.activeProfile(customProfilesEnabled: false)?.name, "Everything")

        // Reload from disk keeps the profile and its enabled state.
        let second = DonutProfileStore(defaults: defaults)
        XCTAssertEqual(second.profile(id: "custom.one")?.name, "Mine Edited")
        XCTAssertEqual(second.profile(id: "custom.one")?.isEnabled, false)

        XCTAssertTrue(store.remove(id: DonutProfile.builtinEverythingID).contains(where: { $0.contains("Built-in") }))
        XCTAssertTrue(store.remove(id: "custom.one").isEmpty)
        XCTAssertNil(store.profile(id: "custom.one"))

        XCTAssertTrue(store.add(custom).isEmpty)
        store.resetToDefaults()
        XCTAssertEqual(store.profiles.map(\.id), DonutProfile.builtInIDs)
        XCTAssertEqual(store.activeProfileID, DonutProfile.builtinEverythingID)

        // Every profile off -> nil, so the donut uses its default builder.
        for profile in store.profiles {
            _ = store.setEnabled(false, forProfileID: profile.id)
        }
        XCTAssertNil(store.activeProfile(customProfilesEnabled: true))
        store.resetToDefaults()
    }

    func testUnknownOrDuplicateCustomIdsAreRefused() {
        let suite = "aster.tests.profiles.\(UUID().uuidString)"
        guard let defaults = UserDefaults(suiteName: suite) else { return XCTFail("no defaults") }
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = DonutProfileStore(defaults: defaults)
        XCTAssertTrue(store.add(DonutProfile.everything).contains(where: { $0.contains("built-in") }))
        let custom = DonutProfile(id: "custom.dup", name: "Dup", slots: [.single(formatID: "pdf")])
        XCTAssertTrue(store.add(custom).isEmpty)
        XCTAssertTrue(store.add(custom).contains(where: { $0.contains("already exists") }))
        XCTAssertTrue(store.add(DonutProfile(id: "custom.bad", name: "Bad", slots: [])).count > 0)
        XCTAssertTrue(store.setActive("missing").contains(where: { $0.contains("not found") }))
    }

    // MARK: Look controls

    func testLookClampsEveryValueAndBuildsGeometry() {
        let wild = DonutLookSettings(
            ringThickness: 999,
            slotGap: -5,
            labelSize: 100,
            centreSize: 1,
            showsLabels: false,
            theme: .dark
        )
        let clamped = wild.clamped()
        XCTAssertEqual(clamped.ringThickness, DonutLookSettings.ringThicknessRange.upperBound)
        XCTAssertEqual(clamped.slotGap, DonutLookSettings.slotGapRange.lowerBound)
        XCTAssertEqual(clamped.labelSize, DonutLookSettings.labelSizeRange.upperBound)
        XCTAssertEqual(clamped.centreSize, DonutLookSettings.centreSizeRange.lowerBound)
        XCTAssertEqual(clamped.showsLabels, false)
        XCTAssertEqual(clamped.theme, .dark)
        XCTAssertTrue(clamped.isClamped)
        XCTAssertFalse(wild.isClamped)

        let tiny = DonutLookSettings(ringThickness: -20, slotGap: 50, labelSize: -1, centreSize: 99, showsLabels: true, theme: .light)
        let clampedTiny = tiny.clamped()
        XCTAssertEqual(clampedTiny.ringThickness, DonutLookSettings.ringThicknessRange.lowerBound)
        XCTAssertEqual(clampedTiny.slotGap, DonutLookSettings.slotGapRange.upperBound)
        XCTAssertEqual(clampedTiny.labelSize, DonutLookSettings.labelSizeRange.lowerBound)
        XCTAssertEqual(clampedTiny.centreSize, DonutLookSettings.centreSizeRange.upperBound)

        let nan = DonutLookSettings(ringThickness: .nan, slotGap: .infinity, labelSize: -.infinity, centreSize: .nan)
        XCTAssertEqual(nan.clamped(), .defaultValue)

        let defaultGeometry = DonutLookSettings.defaultValue.geometry()
        XCTAssertEqual(defaultGeometry.holeRatio, 0.42, accuracy: 0.0001)
        XCTAssertEqual(defaultGeometry.innerRadius, 63, accuracy: 0.001)
        XCTAssertEqual(defaultGeometry.outerRadius, 150)
        XCTAssertEqual(defaultGeometry.maxSlices, 12)
        XCTAssertEqual(defaultGeometry.maxGroupMembers, 6)

        let thick = DonutLookSettings(ringThickness: 50).geometry()
        XCTAssertEqual(thick.innerRadius, 100, accuracy: 0.001)
        XCTAssertEqual(thick.holeRatio, 100.0 / 150.0, accuracy: 0.0001)
        let thin = DonutLookSettings(ringThickness: 110).geometry()
        XCTAssertEqual(thin.innerRadius, 40, accuracy: 0.001)

        let suite = "aster.tests.look.\(UUID().uuidString)"
        guard let defaults = UserDefaults(suiteName: suite) else { return XCTFail("no defaults") }
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = DonutLookStore(defaults: defaults)
        XCTAssertEqual(store.look, .defaultValue)
        let stored = store.save(wild)
        XCTAssertEqual(stored, clamped)
        XCTAssertEqual(store.look, clamped)
        XCTAssertEqual(store.effectiveLook(appearanceEnabled: false), .defaultValue)
        XCTAssertEqual(store.effectiveLook(appearanceEnabled: true), clamped)
        store.resetToDefaults()
        XCTAssertEqual(store.look, .defaultValue)
    }

    // MARK: RTL ring layout

    func testRightToLeftMirrorsSliceAnglesHitTestingAndMembers() {
        let slots: [DonutSlot] = [
            DonutSlot(id: "group.images", title: "Images", members: [
                DonutSubSlot(id: "jpeg", title: "JPEG", formatID: "jpeg"),
                DonutSubSlot(id: "heic", title: "HEIC", formatID: "heic")
            ]),
            DonutSlot(id: "pdf", title: "PDF")
        ]
        let ltr = DonutGeometry()
        let rtl = DonutGeometry(isRightToLeft: true)
        XCTAssertEqual(ltr.sliceAngles(count: 4).map(\.center), [0, 90, 180, 270])
        XCTAssertEqual(rtl.sliceAngles(count: 4).map(\.center), [0, 270, 180, 90])
        XCTAssertEqual(rtl.displayAngle(90), 270)
        XCTAssertEqual(rtl.logicalAngle(270), 90)
        XCTAssertEqual(rtl.displayAngle(0), 0)

        func point(angle: Double, radius: Double) -> ConversionPoint {
            let radians = angle * .pi / 180
            return ConversionPoint(x: sin(radians) * radius, y: cos(radians) * radius)
        }
        let center = ConversionPoint(x: 0, y: 0)
        // With two slots, slice 1 sits at 90 degrees clockwise in LTR and at
        // 270 degrees (mirrored to 90) in RTL.
        let pointAt90 = point(angle: 90, radius: 100)
        XCTAssertEqual(ltr.hitTest(point: pointAt90, center: center, slots: slots), .slice(index: 1))
        XCTAssertEqual(rtl.hitTest(point: pointAt90, center: center, slots: slots), .groupHeader(index: 0))
        XCTAssertEqual(rtl.hitTest(point: point(angle: 270, radius: 100), center: center, slots: slots), .slice(index: 1))

        let ltrMembers = ltr.memberAngles(groupIndex: 0, slotCount: 2, memberCount: 2)!
        let rtlMembers = rtl.memberAngles(groupIndex: 0, slotCount: 2, memberCount: 2)!
        XCTAssertEqual(ltrMembers.map(\.center), [-45, 45])
        XCTAssertEqual(rtlMembers.map(\.center), ltrMembers.map(\.center))

        // A group at logical index 1 (display 270 in RTL) mirrors its member arc.
        let ltrGroup = ltr.memberAngles(groupIndex: 1, slotCount: 4, memberCount: 2)!
        let rtlGroup = rtl.memberAngles(groupIndex: 1, slotCount: 4, memberCount: 2)!
        XCTAssertEqual(ltrGroup.map(\.center), [67.5, 112.5])
        XCTAssertEqual(rtlGroup.map(\.center), [247.5, 292.5])
        let rtlSlots: [DonutSlot] = [
            DonutSlot(id: "pdf", title: "PDF"),
            DonutSlot(id: "group.images", title: "Images", members: [
                DonutSubSlot(id: "jpeg", title: "JPEG", formatID: "jpeg"),
                DonutSubSlot(id: "heic", title: "HEIC", formatID: "heic")
            ]),
            DonutSlot(id: "slot.markdown", title: "Markdown"),
            DonutSlot(id: "slot.html", title: "HTML")
        ]
        let memberPoint = point(angle: 292.5, radius: 175)
        XCTAssertEqual(
            rtl.hitTest(point: memberPoint, center: center, slots: rtlSlots, openGroupIndex: 1),
            .subSlice(groupIndex: 1, memberIndex: 1)
        )
        XCTAssertEqual(
            ltr.hitTest(point: memberPoint, center: center, slots: rtlSlots, openGroupIndex: 1),
            .outside
        )
        XCTAssertEqual(
            ltr.hitTest(point: point(angle: 112.5, radius: 175), center: center, slots: rtlSlots, openGroupIndex: 1),
            .subSlice(groupIndex: 1, memberIndex: 1)
        )
    }

    // MARK: Localization

    func testStringCatalogHasEveryKeyAndLanguage() throws {
        XCTAssertEqual(ConversionLanguage.allCases.count, 24)
        XCTAssertEqual(ConversionLocalizationCatalog.languageCodes.count, 24)
        XCTAssertEqual(Set(ConversionLanguage.allCases.map(\.rawValue)), Set(ConversionLocalizationCatalog.languageCodes))
        guard let data = ConversionLocalization.catalogData() else {
            return XCTFail("Localizable.xcstrings resource not found")
        }
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual(json["sourceLanguage"] as? String, "en")
        let strings = try XCTUnwrap(json["strings"] as? [String: Any])
        XCTAssertEqual(Set(strings.keys), Set(ConversionString.allCases.map(\.rawValue)))
        for key in ConversionString.allCases {
            let entry = try XCTUnwrap(strings[key.rawValue] as? [String: Any], "missing \(key.rawValue)")
            let localizations = try XCTUnwrap(entry["localizations"] as? [String: Any], "no localizations for \(key.rawValue)")
            XCTAssertEqual(Set(localizations.keys), Set(ConversionLocalizationCatalog.languageCodes), "locales for \(key.rawValue)")
            for code in ConversionLocalizationCatalog.languageCodes {
                let loc = try XCTUnwrap(localizations[code] as? [String: Any])
                let unit = try XCTUnwrap(loc["stringUnit"] as? [String: Any])
                let value = try XCTUnwrap(unit["value"] as? String)
                XCTAssertFalse(value.isEmpty, "empty translation \(code) \(key.rawValue)")
            }
        }
        XCTAssertEqual(ConversionLanguage.ar.isRightToLeft, true)
        XCTAssertEqual(ConversionLanguage.he.isRightToLeft, true)
        XCTAssertEqual(ConversionLanguage.fa.isRightToLeft, true)
        XCTAssertEqual(ConversionLanguage.en.isRightToLeft, false)
        XCTAssertEqual(ConversionLanguage.ja.isRightToLeft, false)
        XCTAssertEqual(ConversionLocalizationCatalog.rightToLeftCodes, ["ar", "he", "fa"])
    }

    func testLocalizedTextAndLanguageResolution() {
        XCTAssertEqual(ConversionLocalization.text(.convert, language: .en), "Convert")
        XCTAssertEqual(ConversionLocalization.text(.convert, language: .ar), "تحويل")
        XCTAssertNotEqual(ConversionLocalization.text(.convert, language: .ar), ConversionLocalization.text(.convert, language: .en))
        XCTAssertEqual(ConversionLocalization.text(.reveal, language: .he), "הצג")
        XCTAssertEqual(ConversionLocalization.text(.convert, language: .de), "Konvertieren")
        XCTAssertEqual(ConversionLocalization.text(.cancel, language: .es), "Cancelar")
        XCTAssertEqual(ConversionLocalization.text(.history, language: .ja), "履歴")
        // Languages without a hand translation fall back to English, never empty.
        XCTAssertEqual(ConversionLocalization.text(.convert, language: .cs), "Convert")
        XCTAssertEqual(
            ConversionLocalization.text(.a11yGroup, language: .en, values: ["title": "Images", "count": "5"]),
            "Images group, 5 formats. Pause to open."
        )
        XCTAssertEqual(ConversionLocalization.direction(for: .ar), .rightToLeft)
        XCTAssertEqual(ConversionLocalization.direction(for: .fr), .leftToRight)

        XCTAssertEqual(ConversionLanguageStore.match(preferredLanguages: ["ar-EG"]), .ar)
        XCTAssertEqual(ConversionLanguageStore.match(preferredLanguages: ["zh-TW"]), .zh_Hant)
        XCTAssertEqual(ConversionLanguageStore.match(preferredLanguages: ["zh-CN"]), .zh_Hans)
        XCTAssertEqual(ConversionLanguageStore.match(preferredLanguages: ["fr-CA"]), .fr)
        XCTAssertEqual(ConversionLanguageStore.match(preferredLanguages: ["xx-YY", "de-DE"]), .de)
        XCTAssertEqual(ConversionLanguageStore.match(preferredLanguages: ["xx-YY"]), .en)

        let suite = "aster.tests.language.\(UUID().uuidString)"
        guard let defaults = UserDefaults(suiteName: suite) else { return XCTFail("no defaults") }
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = ConversionLanguageStore(defaults: defaults)
        XCTAssertNil(store.selected)
        XCTAssertEqual(store.resolved(preferredLanguages: ["ja-JP"]), .ja)
        store.selected = .ar
        XCTAssertEqual(store.selected, .ar)
        XCTAssertEqual(store.resolved(preferredLanguages: ["ja-JP"]), .ar)
        store.selected = nil
        XCTAssertNil(store.selected)
    }
}
