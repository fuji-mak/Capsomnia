import AppKit
import XCTest
@testable import Capsomnia

@MainActor
final class SettingsWindowControllerTests: XCTestCase {
    func testHeaderRetainsPreviousStatusUntilAChangeFinishes() {
        XCTAssertEqual(SettingsHeaderStatus.resolve(confirmed: false, hasError: false, changing: true, previous: .on), .on)
        XCTAssertEqual(SettingsHeaderStatus.resolve(confirmed: true, hasError: false, changing: true, previous: .off), .off)
        XCTAssertEqual(SettingsHeaderStatus.resolve(confirmed: nil, hasError: true, changing: true, previous: .on), .on)
        XCTAssertEqual(SettingsHeaderStatus.resolve(confirmed: true, hasError: false, changing: false, previous: .off), .on)
        XCTAssertEqual(SettingsHeaderStatus.resolve(confirmed: false, hasError: false, changing: false, previous: .on), .off)
        XCTAssertEqual(SettingsHeaderStatus.resolve(confirmed: true, hasError: true, changing: false, previous: .on), .error)
        XCTAssertEqual(SettingsHeaderStatus.resolve(confirmed: nil, hasError: false, changing: false, previous: .off), .error)
    }

    func testHeaderChangesColorWithoutChangingLayoutAndOnlyOnGlows() throws {
        _ = NSApplication.shared
        let controller = makeController()
        defer { controller.close() }
        controller.show(page: .settings)
        let content = try XCTUnwrap(controller.window?.contentView)
        let header = try XCTUnwrap((descendants(of: content) as [NSImageView]).first {
            $0.image?.size == NSSize(width: 60, height: 60)
        })
        let originalSize = content.bounds.size
        for status in [SettingsHeaderStatus.on, .off, .error] {
            controller.updateHeaderStatus(status)
            content.layoutSubtreeIfNeeded()
            XCTAssertEqual(content.bounds.size, originalSize)
            let image = try XCTUnwrap(header.image)
            let pixels = try XCTUnwrap(NSBitmapImageRep(data: try XCTUnwrap(image.tiffRepresentation)))
            let center = try XCTUnwrap(pixels.colorAt(x: pixels.pixelsWide / 2, y: pixels.pixelsHigh / 2)?.usingColorSpace(.deviceRGB))
            let halo = try XCTUnwrap(pixels.colorAt(x: pixels.pixelsWide / 2, y: pixels.pixelsHigh / 6))
            switch status {
            case .on:
                XCTAssertGreaterThan(center.greenComponent, center.redComponent)
                XCTAssertGreaterThan(halo.alphaComponent, 0)
                XCTAssertEqual(header.toolTip, AppStrings.current().tooltipOn)
            case .off:
                XCTAssertEqual(center.redComponent, center.greenComponent, accuracy: 0.01)
                XCTAssertEqual(halo.alphaComponent, 0, accuracy: 0.01)
                XCTAssertEqual(header.toolTip, AppStrings.current().tooltipOff)
            case .error:
                XCTAssertGreaterThan(center.redComponent, center.greenComponent)
                XCTAssertEqual(halo.alphaComponent, 0, accuracy: 0.01)
                XCTAssertEqual(header.toolTip, AppStrings.current().tooltipError)
            }
            controller.updateHeaderStatus(status)
            XCTAssertTrue(header.image === image, "Polling the same state must not redraw the icon")
            if let path = ProcessInfo.processInfo.environment["CAPSOMNIA_UI_CAPTURE_DIR"] {
                let bitmap = try XCTUnwrap(content.bitmapImageRepForCachingDisplay(in: content.bounds))
                content.cacheDisplay(in: content.bounds, to: bitmap)
                try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
                    .write(to: URL(fileURLWithPath: path).appendingPathComponent("header-\(status).png"))
            }
        }
    }

    func testJapaneseInitialSetupHidesDefaultOnSettings() throws {
        let previousLanguage = Preferences.language
        let previousShortcut = Preferences.keyboardShortcut
        Preferences.language = .japanese
        Preferences.keyboardShortcut = nil
        defer {
            Preferences.language = previousLanguage
            Preferences.keyboardShortcut = previousShortcut
        }
        let strings = AppStrings.localized(for: .japanese)

        _ = NSApplication.shared
        let controller = makeController()
        defer { controller.close() }

        controller.show(page: .initialPreferences)
        let contentView = try XCTUnwrap(controller.window?.contentView)
        contentView.layoutSubtreeIfNeeded()

        var renderedText = Set(
            (visibleDescendants(of: contentView) as [NSTextField]).map(\.stringValue)
        )
        XCTAssertTrue(renderedText.contains(strings.initialPreferencesHeading))
        XCTAssertTrue(renderedText.contains(strings.dedicatedCapsLockMode))
        XCTAssertFalse(renderedText.contains(strings.preferencesHeading))
        XCTAssertFalse(renderedText.contains(strings.openAtLogin))
        var visibleButtons: [DisclosureButton] = visibleDescendants(of: contentView)
        XCTAssertFalse(
            visibleButtons.contains {
                $0.accessibilityLabel() == strings.advancedSettings
            }
        )

        controller.show(page: .settings)
        contentView.layoutSubtreeIfNeeded()

        renderedText = Set(
            (visibleDescendants(of: contentView) as [NSTextField]).map(\.stringValue)
        )
        XCTAssertTrue(renderedText.contains(strings.keepDisplayAwake))
        XCTAssertFalse(renderedText.contains(strings.openAtLogin))
        XCTAssertFalse(renderedText.contains(strings.dedicatedCapsLockMode))
        visibleButtons = visibleDescendants(of: contentView)
        XCTAssertTrue(
            visibleButtons.contains {
                $0.accessibilityLabel() == strings.advancedSettings
            }
        )
        let advancedSettingsButton = try XCTUnwrap(visibleButtons.first)
        XCTAssertTrue(advancedSettingsButton.accessibilityPerformPress())
        XCTAssertEqual(controller.window?.title, strings.advancedSettings)
    }

    func testKoreanSettingsRenderWithinTheWindow() throws {
        let previousLanguage = Preferences.language
        Preferences.language = .korean
        defer { Preferences.language = previousLanguage }
        let strings = AppStrings.localized(for: .korean)

        _ = NSApplication.shared
        let controller = makeController()
        let contentView = try XCTUnwrap(controller.window?.contentView)
        contentView.layoutSubtreeIfNeeded()

        let labels: [NSTextField] = descendants(of: contentView)
        let renderedText = Set(labels.map(\.stringValue))

        for expected in [
            strings.keepDisplayAwake,
            strings.advancedSettings,
            strings.done
        ] {
            XCTAssertTrue(renderedText.contains(expected), "Missing rendered text: \(expected)")
        }
        XCTAssertFalse(renderedText.contains(strings.openAtLogin))
        XCTAssertFalse(renderedText.contains(strings.dedicatedCapsLockMode))

        let buttons: [DisclosureButton] = descendants(of: contentView)
        XCTAssertTrue(
            buttons.contains {
                $0.accessibilityLabel() == strings.advancedSettings
            }
        )

        for label in labels where !label.stringValue.isEmpty {
            let frame = label.convert(label.bounds, to: contentView)
            XCTAssertGreaterThanOrEqual(frame.minX, -1, "\(label.stringValue) starts outside the window")
            XCTAssertLessThanOrEqual(
                frame.maxX,
                contentView.bounds.maxX + 1,
                "\(label.stringValue) extends outside the window"
            )
        }

    }

    func testLanguagePopUpReflectsSavedLanguageAndTracksSelection() throws {
        let previousLanguage = Preferences.language
        defer { Preferences.language = previousLanguage }

        _ = NSApplication.shared
        for initialLanguage in [AppLanguage.english, .japanese, .french] {
            Preferences.language = initialLanguage
            let controller = makeController()
            defer { controller.close() }
            controller.show(page: .initialPreferences)
            let contentView = try XCTUnwrap(controller.window?.contentView)
            let languagePopUp: LanguagePopUpButton = try XCTUnwrap(descendants(of: contentView).first)

            XCTAssertEqual(languagePopUp.itemTitles, ["English", "日本語", "简体中文", "한국어", "Français"])
            XCTAssertEqual(languagePopUp.selectedValue, initialLanguage.rawValue)

            languagePopUp.setSelected(AppLanguage.french.rawValue)

            XCTAssertEqual(languagePopUp.selectedValue, AppLanguage.french.rawValue)
            XCTAssertEqual(languagePopUp.titleOfSelectedItem, AppLanguage.french.displayName)
        }
    }

    func testAdvancedSettingsReplacesContentInTheSameLargerWindow() throws {
        let previousLanguage = Preferences.language
        let previousShortcut = Preferences.keyboardShortcut
        Preferences.language = .japanese
        Preferences.keyboardShortcut = nil
        defer {
            Preferences.language = previousLanguage
            Preferences.keyboardShortcut = previousShortcut
        }
        let strings = AppStrings.localized(for: .japanese)

        _ = NSApplication.shared
        let controller = makeController()
        defer { controller.close() }

        controller.show(page: .settings)
        let originalWindow = try XCTUnwrap(controller.window)
        let basicWidth = originalWindow.contentView?.bounds.width ?? 0

        controller.show(page: .advancedSettings)
        let advancedWindow = try XCTUnwrap(controller.window)
        let contentView = try XCTUnwrap(advancedWindow.contentView)
        contentView.layoutSubtreeIfNeeded()

        XCTAssertTrue(originalWindow === advancedWindow)
        XCTAssertGreaterThan(contentView.bounds.width, basicWidth)
        XCTAssertEqual(advancedWindow.title, strings.advancedSettings)

        let visibleLabels: [NSTextField] = visibleDescendants(of: contentView)
        let renderedText = Set(visibleLabels.map { $0.stringValue })
        for expected in [
            strings.advancedSettings,
            strings.preferencesHeading.uppercased(),
            strings.showMenuBarIcon,
            strings.dedicatedCapsLockMode,
            strings.language,
            strings.systemBehavior.uppercased(),
            strings.openAtLogin,
            strings.keyboardShortcut.uppercased(),
            strings.keyboardShortcut,
            strings.keyboardShortcutDesc
        ] {
            XCTAssertTrue(renderedText.contains(expected), "Missing rendered text: \(expected)")
        }

        let preferencesHeading = try XCTUnwrap(
            visibleLabels.first { $0.stringValue == strings.preferencesHeading.uppercased() }
        )
        let shortcutHeading = try XCTUnwrap(
            visibleLabels.first { $0.stringValue == strings.keyboardShortcut.uppercased() }
        )
        let preferencesFrame = preferencesHeading.convert(preferencesHeading.bounds, to: contentView)
        let shortcutFrame = shortcutHeading.convert(shortcutHeading.bounds, to: contentView)
        XCTAssertGreaterThan(
            shortcutFrame.minX,
            preferencesFrame.maxX,
            "The shortcut column should be to the right of the general settings column"
        )

        let recorder: ShortcutRecorderButton = try XCTUnwrap(
            visibleDescendants(of: contentView).first
        )
        XCTAssertEqual(recorder.title, strings.shortcutRecorderPlaceholder)
        XCTAssertEqual(recorder.accessibilityLabel(), strings.keyboardShortcut)
        XCTAssertEqual(recorder.accessibilityHelp(), strings.keyboardShortcutDesc)

        let backButtons: [NSButton] = visibleDescendants(of: contentView)
        XCTAssertTrue(
            backButtons.contains {
                $0.accessibilityLabel() == strings.settingsTitle
            }
        )
    }

    func testClosingWindowCancelsShortcutRecording() throws {
        _ = NSApplication.shared
        var recordingStates: [Bool] = []
        let controller = makeController(
            onKeyboardShortcutRecordingChange: {
                recordingStates.append($0)
            }
        )

        controller.show(page: .advancedSettings)
        let contentView = try XCTUnwrap(controller.window?.contentView)
        let recorder: ShortcutRecorderButton = try XCTUnwrap(
            visibleDescendants(of: contentView).first
        )
        XCTAssertTrue(recorder.accessibilityPerformPress())

        controller.close()

        XCTAssertEqual(recordingStates, [true, false])
    }

    func testAutoOffCustomEditorDoesNotResizeOrShiftTheSettingsWindow() throws {
        let previousLanguage = Preferences.language
        let previousMinutes = Preferences.autoOffMinutes
        Preferences.language = .english
        Preferences.autoOffMinutes = 60
        defer {
            Preferences.language = previousLanguage
            Preferences.autoOffMinutes = previousMinutes
        }
        let strings = AppStrings.localized(for: .english)

        _ = NSApplication.shared
        let controller = makeController(
            autoOffDisplayProvider: { .counting(remaining: 45 * 60) }
        )
        defer { controller.close() }

        controller.show(page: .settings)
        let contentView = try XCTUnwrap(controller.window?.contentView)
        contentView.layoutSubtreeIfNeeded()

        let timerControl: AutoOffTimerControl = try XCTUnwrap(descendants(of: contentView).first)
        let customChip = try XCTUnwrap(
            view(in: contentView, accessibilityLabel: strings.autoOffCustom)
        )
        let displaySettingTitle = try XCTUnwrap(
            visibleDescendants(of: contentView).first {
                $0.stringValue == strings.keepDisplayAwake
            } as NSTextField?
        )
        let originalContentSize = contentView.bounds.size
        let originalDisplaySettingFrame = displaySettingTitle.convert(
            displaySettingTitle.bounds,
            to: contentView
        )

        XCTAssertTrue(customChip.accessibilityPerformPress())
        contentView.layoutSubtreeIfNeeded()

        XCTAssertTrue(timerControl.isCustomEditorVisible)
        XCTAssertEqual(contentView.bounds.size, originalContentSize)
        XCTAssertEqual(
            displaySettingTitle.convert(displaySettingTitle.bounds, to: contentView),
            originalDisplaySettingFrame
        )

        let labels: [NSTextField] = descendants(of: contentView)
        let renderedText = Set(labels.map(\.stringValue))

        // Custom controls live in a separate popover, so the main window does not move.
        XCTAssertTrue(renderedText.contains(strings.autoOffOff))
        XCTAssertTrue(renderedText.contains(strings.autoOffCustom))
        XCTAssertFalse(renderedText.contains(strings.autoOffHours))
        XCTAssertFalse(renderedText.contains(strings.autoOffMinutesUnit))
        XCTAssertTrue(renderedText.contains("1h"))
        XCTAssertTrue(renderedText.contains("8h"))
        XCTAssertTrue(renderedText.contains("00:45:00"))

        for label in labels where !label.stringValue.isEmpty {
            let frame = label.convert(label.bounds, to: contentView)
            XCTAssertGreaterThanOrEqual(frame.minX, -1, "\(label.stringValue) starts outside the window")
            XCTAssertLessThanOrEqual(
                frame.maxX,
                contentView.bounds.maxX + 1,
                "\(label.stringValue) extends outside the window"
            )
        }
    }

    func testReselectingCurrentAutoOffDurationDoesNotReportAChange() throws {
        let previousLanguage = Preferences.language
        let previousMinutes = Preferences.autoOffMinutes
        Preferences.language = .english
        Preferences.autoOffMinutes = 60
        defer {
            Preferences.language = previousLanguage
            Preferences.autoOffMinutes = previousMinutes
        }

        var reportedMinutes: [Int] = []
        _ = NSApplication.shared
        let controller = makeController(
            onAutoOffMinutesChange: { reportedMinutes.append($0) }
        )
        defer { controller.close() }

        controller.show(page: .settings)
        let contentView = try XCTUnwrap(controller.window?.contentView)
        contentView.layoutSubtreeIfNeeded()
        let selectedPreset = try XCTUnwrap(
            view(
                in: contentView,
                accessibilityLabel: AutoOffFormatter.durationLabel(minutes: 60)
            )
        )

        XCTAssertTrue(selectedPreset.accessibilityPerformPress())
        XCTAssertTrue(reportedMinutes.isEmpty)
    }

    func testTogglingCurrentCustomAutoOffEditorDoesNotReportAChange() throws {
        let previousLanguage = Preferences.language
        let previousMinutes = Preferences.autoOffMinutes
        Preferences.language = .english
        Preferences.autoOffMinutes = 45
        defer {
            Preferences.language = previousLanguage
            Preferences.autoOffMinutes = previousMinutes
        }

        var reportedMinutes: [Int] = []
        _ = NSApplication.shared
        let controller = makeController(
            onAutoOffMinutesChange: { reportedMinutes.append($0) }
        )
        defer { controller.close() }

        controller.show(page: .settings)
        let contentView = try XCTUnwrap(controller.window?.contentView)
        contentView.layoutSubtreeIfNeeded()
        let customChip = try XCTUnwrap(
            view(
                in: contentView,
                accessibilityLabel: AppStrings.localized(for: .english).autoOffCustom
            )
        )

        XCTAssertTrue(customChip.accessibilityPerformPress())
        XCTAssertTrue(customChip.accessibilityPerformPress())
        XCTAssertTrue(reportedMinutes.isEmpty)
    }

    func testHideIndicatorToggleReflectsStateAndRestartNoteVisibility() throws {
        let previousLanguage = Preferences.language
        Preferences.language = .english
        defer { Preferences.language = previousLanguage }
        let strings = AppStrings.localized(for: .english)
        _ = NSApplication.shared

        var reportedChanges: [Bool] = []
        var state = CapsLockIndicatorDisplayState(hidden: false, restartPending: false)
        let controller = makeController(
            onHideCapsLockIndicatorChange: { hidden in
                reportedChanges.append(hidden)
                state = CapsLockIndicatorDisplayState(hidden: hidden, restartPending: true)
            },
            capsLockIndicatorStateProvider: { state }
        )
        defer { controller.close() }

        controller.show(page: .advancedSettings)
        let contentView = try XCTUnwrap(controller.window?.contentView)
        contentView.layoutSubtreeIfNeeded()

        var renderedText = Set(
            (visibleDescendants(of: contentView) as [NSTextField]).map(\.stringValue)
        )
        XCTAssertTrue(renderedText.contains(strings.hideCapsLockIndicator))
        XCTAssertFalse(renderedText.contains(strings.hideCapsLockIndicatorRestartNote))

        let toggle = try XCTUnwrap(
            view(in: contentView, accessibilityLabel: strings.hideCapsLockIndicator)
                as? LEDToggle
        )
        XCTAssertFalse(toggle.isOn)
        XCTAssertTrue(toggle.accessibilityPerformPress())
        contentView.layoutSubtreeIfNeeded()

        XCTAssertEqual(reportedChanges, [true])
        XCTAssertTrue(toggle.isOn)
        renderedText = Set(
            (visibleDescendants(of: contentView) as [NSTextField]).map(\.stringValue)
        )
        XCTAssertTrue(renderedText.contains(strings.hideCapsLockIndicatorRestartNote))
    }

    func testRestartButtonShownWhenTimerIsSetAndHiddenWhenOff() throws {
        let previousLanguage = Preferences.language
        let previousMinutes = Preferences.autoOffMinutes
        Preferences.language = .english
        defer {
            Preferences.language = previousLanguage
            Preferences.autoOffMinutes = previousMinutes
        }
        let restartLabel = AppStrings.localized(for: .english).autoOffRestart
        _ = NSApplication.shared

        // A finite timer -> the restart icon is available.
        Preferences.autoOffMinutes = 45
        let onController = makeController()
        defer { onController.close() }
        onController.show(page: .settings)
        let onContent = try XCTUnwrap(onController.window?.contentView)
        onContent.layoutSubtreeIfNeeded()
        let shown = try XCTUnwrap(view(in: onContent, accessibilityLabel: restartLabel))
        XCTAssertFalse(shown.isHidden, "Restart icon should be available when a timer is set")

        // No timer (Off) -> the restart icon is hidden.
        Preferences.autoOffMinutes = 0
        let offController = makeController()
        defer { offController.close() }
        offController.show(page: .settings)
        let offContent = try XCTUnwrap(offController.window?.contentView)
        offContent.layoutSubtreeIfNeeded()
        let hidden = try XCTUnwrap(view(in: offContent, accessibilityLabel: restartLabel))
        XCTAssertTrue(hidden.isHidden, "Restart icon should be hidden when the timer is Off")
    }

    private func view(in view: NSView, accessibilityLabel: String) -> NSView? {
        let all: [NSView] = descendants(of: view)
        return all.first { $0.accessibilityLabel() == accessibilityLabel }
    }

    func testAdvancedSettingsShowsAutomaticUpdateChecksToggle() throws {
        let previousLanguage = Preferences.language
        Preferences.language = .english
        defer { Preferences.language = previousLanguage }
        let strings = AppStrings.localized(for: .english)

        _ = NSApplication.shared
        var toggledValues: [Bool] = []
        let controller = makeController(
            onAutomaticUpdateChecksChange: { toggledValues.append($0) }
        )
        defer { controller.close() }

        controller.show(page: .advancedSettings)
        let contentView = try XCTUnwrap(controller.window?.contentView)
        contentView.layoutSubtreeIfNeeded()

        let renderedText = Set(
            (visibleDescendants(of: contentView) as [NSTextField]).map(\.stringValue)
        )
        XCTAssertTrue(renderedText.contains(strings.automaticUpdateChecks))
        XCTAssertTrue(renderedText.contains(strings.automaticUpdateChecksDesc))

        let toggle = try XCTUnwrap(
            view(in: contentView, accessibilityLabel: strings.automaticUpdateChecks)
        )
        XCTAssertTrue(toggle.accessibilityPerformPress())

        XCTAssertEqual(toggledValues.count, 1)
    }

    func testCLIEntryAndOneShotTimerWithSavedTimerOff() throws {
        let previousLanguage = Preferences.language
        let previousMinutes = Preferences.autoOffMinutes
        Preferences.language = .japanese
        Preferences.autoOffMinutes = 0
        defer {
            Preferences.language = previousLanguage
            Preferences.autoOffMinutes = previousMinutes
        }
        _ = NSApplication.shared
        var opened = false
        var supportOpened = false
        let controller = makeController(
            autoOffDisplayProvider: { .counting(remaining: 7200) },
            onToolsDownload: { opened = true },
            onSupport: { supportOpened = true }
        )
        defer { controller.close() }
        controller.show(page: .settings)
        let content = try XCTUnwrap(controller.window?.contentView)
        content.layoutSubtreeIfNeeded()
        XCTAssertNil(view(in: content, accessibilityLabel: ToolsDownloadText.current.entryTitle))
        XCTAssertNil(view(in: content, accessibilityLabel: AppStrings.current().supportCapsomnia))
        let restart = try XCTUnwrap(view(in: content, accessibilityLabel: AppStrings.current().autoOffRestart))
        XCTAssertFalse(restart.isHidden)
        controller.show(page: .advancedSettings)
        content.layoutSubtreeIfNeeded()
        let link = try XCTUnwrap(view(in: content, accessibilityLabel: ToolsDownloadText.current.entryTitle) as? DisclosureButton)
        XCTAssertTrue(link.accessibilityPerformPress())
        XCTAssertTrue(opened)
        controller.updateToolsDownloading(true)
        XCTAssertFalse(link.isEnabled)
        XCTAssertFalse(link.accessibilityPerformPress())
        controller.updateToolsDownloading(false)
        XCTAssertTrue(link.isEnabled)
        let frame = link.convert(link.bounds, to: content)
        XCTAssertTrue(content.bounds.contains(frame))
        let support = try XCTUnwrap(view(in: content, accessibilityLabel: AppStrings.current().supportCapsomnia) as? NSButton)
        support.performClick(nil)
        XCTAssertTrue(supportOpened)
        let window = try XCTUnwrap(controller.window)
        // An update can arrive while Settings is open without moving the window or its footer.
        for language in AppLanguage.allCases {
            Preferences.language = language
            controller.show(page: .advancedSettings)
            content.layoutSubtreeIfNeeded()
            let windowFrame = window.frame
            let originalToolsFrame = link.convert(link.bounds, to: content)
            let originalSupportFrame = support.convert(support.bounds, to: content)
            let strings = AppStrings.current()
            let networkEntry = try XCTUnwrap(view(in: content, accessibilityLabel: HotspotStrings.current().title))
            let networkEntryFrame = networkEntry.convert(networkEntry.bounds, to: content)
            XCTAssertTrue(content.bounds.contains(networkEntryFrame))
            for availableVersion in [nil, "4.1.0", nil] as [String?] {
                controller.updateAvailableVersion(availableVersion)
                content.layoutSubtreeIfNeeded()
                XCTAssertEqual(window.frame, windowFrame)
                let toolsFrame = link.convert(link.bounds, to: content)
                XCTAssertEqual(toolsFrame, originalToolsFrame)
                XCTAssertTrue(content.bounds.contains(toolsFrame))
                XCTAssertEqual(support.accessibilityLabel(), AppStrings.current().supportCapsomnia)
                let supportFrame = support.convert(support.bounds, to: content)
                XCTAssertEqual(supportFrame, originalSupportFrame)
                XCTAssertTrue(content.bounds.contains(supportFrame))
                XCTAssertGreaterThanOrEqual(supportFrame.minY, toolsFrame.maxY)
                XCTAssertLessThanOrEqual(supportFrame.maxY, networkEntryFrame.minY)
                XCTAssertEqual(networkEntry.convert(networkEntry.bounds, to: content), networkEntryFrame)
                XCTAssertGreaterThanOrEqual(support.bounds.width + 1, support.intrinsicContentSize.width)
                let toggles: [LEDToggle] = visibleDescendants(of: content)
                let autoChecks = toggles.first { $0.accessibilityLabel() == strings.automaticUpdateChecks }
                XCTAssertEqual(
                    autoChecks != nil,
                    availableVersion == nil
                )
                if let autoChecks {
                    XCTAssertLessThanOrEqual(networkEntryFrame.maxY, autoChecks.convert(autoChecks.bounds, to: content).minY)
                }
                let updateControl: LEDButton? = visibleDescendants(of: content).first { $0.title == strings.updateAction }
                XCTAssertEqual(updateControl != nil, availableVersion != nil)
                guard let update = updateControl else { continue }
                let updateFrame = update.convert(update.bounds, to: content)
                XCTAssertTrue(content.bounds.contains(updateFrame))
                XCTAssertLessThanOrEqual(networkEntryFrame.maxY, updateFrame.minY)
                let version = try XCTUnwrap(
                    visibleDescendants(of: content).first { (label: NSTextField) in
                        label.stringValue == String(format: AppStrings.current().updateAvailableVersionFormat, "4.1.0")
                    }
                )
                let versionFrame = version.convert(version.bounds, to: content)
                XCTAssertTrue(content.bounds.contains(versionFrame))
                XCTAssertFalse(versionFrame.intersects(updateFrame))
                XCTAssertGreaterThanOrEqual(version.bounds.width + 1, version.intrinsicContentSize.width)
                XCTAssertFalse(toolsFrame.intersects(updateFrame))
                XCTAssertFalse(supportFrame.intersects(updateFrame))
                let title = try XCTUnwrap(
                    visibleDescendants(of: link).first { (label: NSTextField) in
                        label.stringValue == ToolsDownloadText.current.entryTitle
                    }
                )
                XCTAssertGreaterThanOrEqual(title.bounds.width + 1, title.intrinsicContentSize.width)
            }
        }
        Preferences.language = .japanese
        controller.reloadText()
        if let path = ProcessInfo.processInfo.environment["CAPSOMNIA_UI_CAPTURE_DIR"] {
            for (page, name, version) in [
                (SettingsPage.settings, "settings", nil),
                (.advancedSettings, "advanced", "4.1.0"),
                (.advancedSettings, "advanced-no-update", nil)
            ] as [(SettingsPage, String, String?)] {
                controller.updateAvailableVersion(version)
                controller.show(page: page)
                content.layoutSubtreeIfNeeded()
                let bitmap = try XCTUnwrap(content.bitmapImageRepForCachingDisplay(in: content.bounds))
                content.cacheDisplay(in: content.bounds, to: bitmap)
                let data = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
                try data.write(to: URL(fileURLWithPath: path).appendingPathComponent("\(name).png"))
            }
        }
    }

    func testHotspotWindowFitsScreenAndUsesScrollableLocalizedControls() throws {
        let previousLanguage = Preferences.language
        let previousSSID = Preferences.hotspotSSID
        defer {
            Preferences.language = previousLanguage
            Preferences.hotspotSSID = previousSSID
        }
        _ = NSApplication.shared
        for language in AppLanguage.allCases {
            Preferences.language = language
            Preferences.hotspotSSID = "Fixture"
            let controller = makeController()
            controller.show(page: .advancedSettings)
            let mainWindow = try XCTUnwrap(controller.window)
            let originalFrame = mainWindow.frame
            let advancedContent = try XCTUnwrap(mainWindow.contentView)
            let hotspotStrings = HotspotStrings.current()
            let keepAliveTitle = AppStrings.current().keepHotspotAlive
            let advancedToggles: [LEDToggle] = visibleDescendants(of: advancedContent)
            XCTAssertFalse(advancedToggles.contains { $0.accessibilityLabel() == keepAliveTitle })
            let entries: [DisclosureButton] = visibleDescendants(of: advancedContent)
            let entry = try XCTUnwrap(entries.first { $0.accessibilityLabel() == hotspotStrings.title })
            XCTAssertTrue(entry.accessibilityPerformPress())
            let panel = try XCTUnwrap(NSApplication.shared.windows.first {
                $0.isVisible && $0 !== mainWindow && $0.title == HotspotStrings.current().title
            })
            defer { panel.close(); controller.close() }
            let content = try XCTUnwrap(panel.contentView)
            content.layoutSubtreeIfNeeded()
            let scroll: NSScrollView = try XCTUnwrap(descendants(of: content).first)
            let document = try XCTUnwrap(scroll.documentView)
            document.layoutSubtreeIfNeeded()
            XCTAssertTrue(scroll.hasVerticalScroller)
            XCTAssertEqual(mainWindow.frame, originalFrame)
            XCTAssertLessThanOrEqual(panel.frame.height, (panel.screen?.visibleFrame.height ?? 720) - 40)
            let hotspotToggles: [LEDToggle] = visibleDescendants(of: document)
            XCTAssertEqual(hotspotToggles.compactMap { $0.accessibilityLabel() }, [
                keepAliveTitle, hotspotStrings.autoConnectTitle
            ])
            let fields: [NSTextField] = descendants(of: document)
            XCTAssertTrue(fields.contains { $0.accessibilityLabel() == hotspotStrings.retryInterval && $0.isEditable })
            let ssid = try XCTUnwrap(fields.first { $0.accessibilityLabel() == hotspotStrings.ssid && $0.isEditable })
            XCTAssertEqual(ssid.stringValue, "Fixture")
            XCTAssertTrue(fields.contains { !$0.isEditable && $0.stringValue == hotspotStrings.ssid })
            XCTAssertTrue(fields.contains { !$0.isEditable && $0.stringValue == hotspotStrings.password })
            XCTAssertTrue(fields.contains { $0 is NSSecureTextField })
            let native = try XCTUnwrap(fields.first { $0.stringValue == HotspotStrings.current().instantHotspot })
            XCTAssertGreaterThan(native.frame.height, 0)
            let locationHint = try XCTUnwrap(fields.first { $0.stringValue == hotspotStrings.locationRequirement })
            let privacyNote = try XCTUnwrap(fields.first { $0.stringValue == hotspotStrings.locationPrivacy })
            let buttons: [NSButton] = visibleDescendants(of: document)
            let allowLocation = try XCTUnwrap(buttons.first { $0.title == hotspotStrings.requestLocation })
            XCTAssertLessThanOrEqual(
                locationHint.convert(locationHint.bounds, to: document).maxY,
                privacyNote.convert(privacyNote.bounds, to: document).minY
            )
            XCTAssertLessThanOrEqual(
                privacyNote.convert(privacyNote.bounds, to: document).maxY,
                allowLocation.convert(allowLocation.bounds, to: document).minY
            )
            controller.updateHotspotReconnectStatus(.needsLocation)
            let activeFields: [NSTextField] = visibleDescendants(of: document)
            XCTAssertEqual(activeFields.filter { $0.stringValue == hotspotStrings.locationRequirement }.count, 1)
            XCTAssertEqual(locationHint.textColor, Brand.led)
            XCTAssertEqual(privacyNote.textColor, Brand.textDim)
            controller.updateHotspotReconnectStatus(.ready)
            XCTAssertFalse(locationHint.isHidden)
            XCTAssertEqual(locationHint.textColor, Brand.textDim)
            document.layoutSubtreeIfNeeded()
            for field in fields where !field.isHidden {
                let frame = field.convert(field.bounds, to: document)
                XCTAssertGreaterThanOrEqual(frame.minX, 0)
                XCTAssertLessThanOrEqual(frame.maxX, document.bounds.width + 1)
            }
            panel.makeFirstResponder(nil)
            Preferences.hotspotSSID = "Changed outside editor"
            controller.reloadText()
            XCTAssertEqual(ssid.stringValue, "Changed outside editor")
        }
    }

    func testHotspotRetryIntervalCanBeEditedBeforeAutoConnectIsEnabled() throws {
        let previousAutoConnect = Preferences.autoConnectHotspot
        let previousInterval = Preferences.hotspotRetryIntervalSeconds
        defer {
            Preferences.autoConnectHotspot = previousAutoConnect
            Preferences.hotspotRetryIntervalSeconds = previousInterval
        }
        Preferences.autoConnectHotspot = false
        Preferences.hotspotRetryIntervalSeconds = 60
        _ = NSApplication.shared
        let controller = makeController(onHotspotRetryIntervalChange: { Preferences.hotspotRetryIntervalSeconds = $0 })
        controller.show(page: .advancedSettings)
        controller.showHotspotSettings()
        let strings = HotspotStrings.current()
        let panel = try XCTUnwrap(NSApplication.shared.windows.first { $0.isVisible && $0.title == strings.title })
        defer { panel.close(); controller.close() }
        let content = try XCTUnwrap(panel.contentView)
        content.layoutSubtreeIfNeeded()
        let fields: [NSTextField] = visibleDescendants(of: content)
        let field = try XCTUnwrap(fields.first { $0.accessibilityLabel() == strings.retryInterval })
        let intervalFrame = field.convert(field.bounds, to: content)
        XCTAssertEqual(field.stringValue, "60")
        XCTAssertTrue(panel.makeFirstResponder(field))
        try XCTUnwrap(field.currentEditor()).string = "3"
        XCTAssertTrue(panel.makeFirstResponder(nil))
        XCTAssertEqual(Preferences.hotspotReconnectConfiguration.retryIntervalSeconds, 3)
        XCTAssertFalse(Preferences.hotspotReconnectConfiguration.enabled)

        Preferences.autoConnectHotspot = true
        controller.reloadText()
        content.layoutSubtreeIfNeeded()
        let enabledFields: [NSTextField] = visibleDescendants(of: content)
        XCTAssertTrue(enabledFields.contains { $0 === field })
        XCTAssertEqual(field.convert(field.bounds, to: content), intervalFrame)
        XCTAssertEqual(field.stringValue, "3")

        XCTAssertTrue(panel.makeFirstResponder(field))
        try XCTUnwrap(field.currentEditor()).string = "0"
        XCTAssertTrue(panel.makeFirstResponder(nil))
        XCTAssertEqual(field.stringValue, "3")
        XCTAssertEqual(Preferences.hotspotRetryIntervalSeconds, 3)
        let invalidFields: [NSTextField] = visibleDescendants(of: content)
        XCTAssertTrue(invalidFields.contains { $0.stringValue == strings.invalidRetryInterval })

        XCTAssertTrue(panel.makeFirstResponder(field))
        try XCTUnwrap(field.currentEditor()).string = "１"
        panel.close()
        XCTAssertEqual(Preferences.hotspotRetryIntervalSeconds, 1)
    }

    func testHotspotPasswordIsTransientAndSaveFailureVisible() throws {
        let previousLanguage = Preferences.language
        let previousSSID = Preferences.hotspotSSID
        Preferences.language = .english
        Preferences.hotspotSSID = "Fixture"
        defer { Preferences.language = previousLanguage; Preferences.hotspotSSID = previousSSID }
        _ = NSApplication.shared
        var savedPassword: String?
        var finish: ((Bool) -> Void)?
        let controller = makeController(onHotspotPasswordSave: { password, ssid, completion in
            XCTAssertEqual(ssid, "Fixture")
            savedPassword = password
            finish = completion
        })
        controller.show(page: .advancedSettings)
        controller.showHotspotSettings()
        let panel = try XCTUnwrap(NSApplication.shared.windows.first {
            $0.isVisible && $0.title == HotspotStrings.current().title
        })
        defer { panel.close(); controller.close() }
        let content = try XCTUnwrap(panel.contentView)
        let secure: NSSecureTextField = try XCTUnwrap(descendants(of: content).first)
        let buttons: [NSButton] = descendants(of: content)
        let save = try XCTUnwrap(buttons.first { $0.title == HotspotStrings.current().save })
        secure.stringValue = "fixture"
        save.performClick(nil)
        XCTAssertEqual(savedPassword, "fixture")
        XCTAssertEqual(secure.stringValue, "")
        XCTAssertFalse(save.isEnabled)
        finish?(false)
        XCTAssertTrue(save.isEnabled)
        let fields: [NSTextField] = visibleDescendants(of: content)
        XCTAssertTrue(fields.contains { $0.stringValue == HotspotStrings.current().editFailed })
        secure.stringValue = "unsaved"
        panel.close()
        XCTAssertEqual(secure.stringValue, "")
    }

    private func makeController(
        onKeyboardShortcutRecordingChange: @escaping (Bool) -> Void = { _ in },
        onAutoOffMinutesChange: @escaping (Int) -> Void = { _ in },
        autoOffDisplayProvider: @escaping () -> AutoOffDisplayState = { .idle(minutes: 0) },
        onHideCapsLockIndicatorChange: @escaping (Bool) -> Void = { _ in },
        capsLockIndicatorStateProvider: @escaping () -> CapsLockIndicatorDisplayState = {
            CapsLockIndicatorDisplayState(hidden: false, restartPending: false)
        },
        onAutomaticUpdateChecksChange: @escaping (Bool) -> Void = { _ in },
        onToolsDownload: @escaping () -> Void = {},
        onSupport: @escaping () -> Void = {},
        onHotspotRetryIntervalChange: @escaping (Int) -> Void = { _ in },
        onHotspotPasswordSave: @escaping (String, String, @escaping (Bool) -> Void) -> Void = { _, _, done in done(false) }
    ) -> SettingsWindowController {
        SettingsWindowController(
            onDedicatedCapsLockModeChange: { _ in },
            onShowMenuBarIconChange: { _ in },
            onLanguageChange: { _ in },
            onLaunchAtLoginChange: { _ in },
            onKeepDisplayAwakeChange: { _ in },
            onKeepHotspotAliveChange: { _ in },
            onIgnoreExternalCapsLockOffWhileLidClosedChange: { _ in },
            onHideCapsLockIndicatorChange: onHideCapsLockIndicatorChange,
            capsLockIndicatorStateProvider: capsLockIndicatorStateProvider,
            onAutoOffMinutesChange: onAutoOffMinutesChange,
            onAutoOffRestart: {},
            autoOffDisplayProvider: autoOffDisplayProvider,
            onKeyboardShortcutChange: { _ in true },
            onKeyboardShortcutRecordingChange: onKeyboardShortcutRecordingChange,
            onAutomaticUpdateChecksChange: onAutomaticUpdateChecksChange,
            onFinishInitialSetup: {},
            currentVersion: "4.0.0",
            onToolsDownload: onToolsDownload,
            onSupport: onSupport,
            onHotspotRetryIntervalChange: onHotspotRetryIntervalChange,
            onHotspotPasswordSave: onHotspotPasswordSave
        )
    }

    private func descendants<T: NSView>(of view: NSView) -> [T] {
        view.subviews.flatMap { child -> [T] in
            let current = (child as? T).map { [$0] } ?? []
            return current + descendants(of: child)
        }
    }

    private func visibleDescendants<T: NSView>(of view: NSView) -> [T] {
        view.subviews.flatMap { child -> [T] in
            guard !child.isHidden else { return [] }
            let current = (child as? T).map { [$0] } ?? []
            return current + visibleDescendants(of: child)
        }
    }
}
