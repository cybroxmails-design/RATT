// RattSlotIntents.swift — Native iOS Translucent Pop-up Slot Chooser (AppIntents, iOS 16+)
// Triggered from ANY app via iPhone Back Tap, Action Button, Control Center, or Siri/Shortcuts.
// Replaces the legacy custom keyboard extension with an Apple-native overlay slot picker.

import Foundation
import UIKit

#if canImport(AppIntents)
import AppIntents

@available(iOS 16.0, *)
struct RattSlotEntity: AppEntity {
    static var typeDisplayRepresentation: TypeDisplayRepresentation = "RATT Slot"
    static var defaultQuery = RattSlotEntityQuery()

    let id: Int
    let preview: String

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(
            title: "Slot #\(id)",
            subtitle: "\(preview)"
        )
    }
}

@available(iOS 16.0, *)
struct RattSlotEntityQuery: EntityQuery {
    static func loadFilledSlots() -> [RattSlotEntity] {
        let store = KeychainSlotStore.shared
        let manager = AppGroupDataManager.shared
        var results: [RattSlotEntity] = []
        for slotId in 1...10 {
            let raw = store.decryptSlot(slotId) ?? manager.loadSlot(id: slotId)?.content ?? ""
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }
            let singleLine = trimmed.replacingOccurrences(of: "\n", with: " ")
            let preview = singleLine.count > 64 ? String(singleLine.prefix(61)) + "..." : singleLine
            results.append(RattSlotEntity(id: slotId, preview: preview))
        }
        return results
    }

    func entities(for identifiers: [Int]) async throws -> [RattSlotEntity] {
        let all = Self.loadFilledSlots()
        return all.filter { identifiers.contains($0.id) }
    }

    func suggestedEntities() async throws -> [RattSlotEntity] {
        return Self.loadFilledSlots()
    }
}

@available(iOS 16.0, *)
struct PasteFromRattIntent: AppIntent {
    static var title: LocalizedStringResource = "Paste from RATT"
    static var description = IntentDescription(
        "Opens a translucent pop-up of your saved RATT slots over any app and copies the selected slot to your clipboard."
    )
    static var openAppWhenRun: Bool = false

    @Parameter(title: "RATT Slot")
    var slot: RattSlotEntity?

    func perform() async throws -> some IntentResult & ProvidesDialog {
        guard let chosen = slot else {
            let filled = RattSlotEntityQuery.loadFilledSlots()
            guard !filled.isEmpty else {
                return .result(
                    dialog: IntentDialog("No RATT slots contain data yet. Open RATT to save text into a slot.")
                )
            }
            throw $slot.needsDisambiguationError(
                among: filled,
                dialog: IntentDialog("Choose a RATT slot to paste:")
            )
        }

        let store = KeychainSlotStore.shared
        let manager = AppGroupDataManager.shared
        let rawText = store.decryptSlot(chosen.id) ?? manager.loadSlot(id: chosen.id)?.content ?? ""
        let (isSafe, cleanText) = RattSecurityGuard.sanitizeText(rawText)

        guard isSafe, !cleanText.isEmpty else {
            return .result(
                dialog: IntentDialog("Slot #\(chosen.id) is empty or blocked by RATT Security Guard.")
            )
        }

        await MainActor.run {
            let opts: [UIPasteboard.OptionsKey: Any] = [
                .localOnly: true,
                .expirationDate: Date().addingTimeInterval(600)
            ]
            UIPasteboard.general.setItems([["public.utf8-plain-text": cleanText]], options: opts)
            UserDefaults.standard.set(chosen.id, forKey: "ratt_active_paste_slot")
            UINotificationFeedbackGenerator().notificationOccurred(.success)
        }

        return .result(
            dialog: IntentDialog("Copied Slot #\(chosen.id) — tap Paste!")
        )
    }
}

@available(iOS 16.0, *)
struct CopyToRattSlotIntent: AppIntent {
    static var title: LocalizedStringResource = "Save Clipboard to RATT Slot"
    static var description = IntentDescription(
        "Saves your current iPhone clipboard text into a chosen RATT slot (1–10)."
    )
    static var openAppWhenRun: Bool = false

    @Parameter(title: "Slot Number (1–10)", default: 1)
    var slotNumber: Int

    func perform() async throws -> some IntentResult & ProvidesDialog {
        let clampedSlot = min(max(slotNumber, 1), 10)
        let clipText: String = await MainActor.run {
            UIPasteboard.general.string ?? ""
        }
        let trimmed = clipText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return .result(dialog: IntentDialog("Your clipboard is empty. Copy text first, then run this shortcut."))
        }

        let (isSafe, cleanText) = RattSecurityGuard.sanitizeText(trimmed)
        guard isSafe, !cleanText.isEmpty else {
            return .result(dialog: IntentDialog("RATT Security Guard blocked unsafe content."))
        }

        let okStore = KeychainSlotStore.shared.encryptAndStore(slot: clampedSlot, text: cleanText)
        let okGroup = AppGroupDataManager.shared.saveSlot(id: clampedSlot, content: cleanText)

        if okStore || okGroup {
            return .result(dialog: IntentDialog("Saved clipboard to RATT Slot #\(clampedSlot)."))
        } else {
            return .result(dialog: IntentDialog("Could not save to Slot #\(clampedSlot)."))
        }
    }
}

@available(iOS 16.0, *)
struct RattShortcutsProvider: AppShortcutsProvider {
    @AppShortcutsBuilder
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: PasteFromRattIntent(),
            phrases: [
                "Paste from \(.applicationName)",
                "Show \(.applicationName) slots"
            ],
            shortTitle: "Paste from RATT",
            systemImageName: "doc.on.clipboard"
        )
        AppShortcut(
            intent: CopyToRattSlotIntent(),
            phrases: [
                "Save clipboard to \(.applicationName)"
            ],
            shortTitle: "Save to RATT",
            systemImageName: "square.and.arrow.down"
        )
    }
}
#endif
