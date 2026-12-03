// RattKeyboardViewController.swift — Option 2: Minimal "Slot Picker Only" Extension
// Zero QWERTY keys. Shows a sleek dark frosted-glass panel of your filled RATT slots (#1–#10).
// 1 tap on any slot pastes the sanitized text directly at your cursor and automatically
// switches back to your Apple iOS keyboard (advanceToNextInputMode()).

import UIKit

class RattKeyboardViewController: UIInputViewController {
    private let dataManager = AppGroupDataManager.shared
    private let slotStore = KeychainSlotStore.shared

    private var statusPillLabel: UILabel!
    private var slotListScroll: UIScrollView!
    private var slotListStack: UIStackView!
    private var heightConstraint: NSLayoutConstraint?

    private let pcSlotHexColors = [
        "#00BFFF", "#10B981", "#F59E0B", "#8B5CF6", "#EC4899",
        "#3B82F6", "#14B8A6", "#EF4444", "#EAB308", "#06B6D4"
    ]

    override func viewDidLoad() {
        super.viewDidLoad()
        _ = SecurityHardening.enforceRuntimeDefense()
        view.backgroundColor = UIColor(red: 0.05, green: 0.07, blue: 0.09, alpha: 1.0) // #0D1117

        let hc = view.heightAnchor.constraint(equalToConstant: 268)
        hc.priority = UILayoutPriority(999)
        hc.isActive = true
        self.heightConstraint = hc

        setupFrostedBackground()
        setupHeaderBar()
        setupSlotScrollList()
        observeDarwinDeletionNotification()

        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleSlotClearedNotification),
            name: .slotCleared,
            object: nil
        )
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        _ = dataManager.importSlotsFromPasteboardCarrier()
        refreshSlotList()
        pullSlotsFromLocalhostIfAvailable()
    }

    private func colorFromHex(_ hex: String) -> UIColor {
        var int: UInt64 = 0
        let cleanHex = hex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        Scanner(string: cleanHex).scanHexInt64(&int)
        let r = CGFloat((int >> 16) & 0xFF) / 255.0
        let g = CGFloat((int >> 8) & 0xFF) / 255.0
        let b = CGFloat(int & 0xFF) / 255.0
        return UIColor(red: r, green: g, blue: b, alpha: 1.0)
    }

    // MARK: - 1. Frosted Dark Glass Background + Top Accent Line

    private func setupFrostedBackground() {
        let blur = UIVisualEffectView(effect: UIBlurEffect(style: .systemChromeMaterialDark))
        blur.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(blur)

        let topAccent = UIView()
        topAccent.translatesAutoresizingMaskIntoConstraints = false
        topAccent.backgroundColor = colorFromHex("#00BFFF")
        view.addSubview(topAccent)

        NSLayoutConstraint.activate([
            blur.topAnchor.constraint(equalTo: view.topAnchor),
            blur.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            blur.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            blur.bottomAnchor.constraint(equalTo: view.bottomAnchor),

            topAccent.topAnchor.constraint(equalTo: view.topAnchor),
            topAccent.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            topAccent.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            topAccent.heightAnchor.constraint(equalToConstant: 2)
        ])
    }

    // MARK: - 2. Compact Header Bar (Paste from RATT + Auto-Return Pill + Apple KB Button)

    private func setupHeaderBar() {
        let header = UIView()
        header.translatesAutoresizingMaskIntoConstraints = false
        header.backgroundColor = UIColor(red: 0.08, green: 0.10, blue: 0.14, alpha: 0.85)
        view.addSubview(header)

        let badge = UILabel()
        badge.translatesAutoresizingMaskIntoConstraints = false
        badge.text = "R"
        badge.textAlignment = .center
        badge.font = UIFont.systemFont(ofSize: 14, weight: .heavy)
        badge.textColor = .black
        badge.backgroundColor = colorFromHex("#00BFFF")
        badge.layer.cornerRadius = 6
        badge.clipsToBounds = true
        header.addSubview(badge)

        let titleLbl = UILabel()
        titleLbl.translatesAutoresizingMaskIntoConstraints = false
        titleLbl.text = "Paste from RATT"
        titleLbl.font = UIFont.systemFont(ofSize: 14, weight: .bold)
        titleLbl.textColor = .white
        header.addSubview(titleLbl)

        let pill = UILabel()
        pill.translatesAutoresizingMaskIntoConstraints = false
        pill.text = " Auto-returns to Apple KB "
        pill.font = UIFont.systemFont(ofSize: 10, weight: .bold)
        pill.textColor = colorFromHex("#39FF14")
        pill.backgroundColor = colorFromHex("#10B981").withAlphaComponent(0.18)
        pill.layer.cornerRadius = 5
        pill.layer.borderWidth = 0.8
        pill.layer.borderColor = colorFromHex("#10B981").withAlphaComponent(0.6).cgColor
        pill.clipsToBounds = true
        header.addSubview(pill)
        self.statusPillLabel = pill

        let refreshBtn = UIButton(type: .system)
        refreshBtn.translatesAutoresizingMaskIntoConstraints = false
        refreshBtn.setTitle("↻", for: .normal)
        refreshBtn.titleLabel?.font = UIFont.systemFont(ofSize: 16, weight: .bold)
        refreshBtn.setTitleColor(colorFromHex("#00BFFF"), for: .normal)
        refreshBtn.backgroundColor = UIColor(white: 1.0, alpha: 0.08)
        refreshBtn.layer.cornerRadius = 7
        refreshBtn.addTarget(self, action: #selector(onRefreshTapped), for: .touchUpInside)
        header.addSubview(refreshBtn)

        let appleKbBtn = UIButton(type: .system)
        appleKbBtn.translatesAutoresizingMaskIntoConstraints = false
        appleKbBtn.setTitle("🌐 Apple KB", for: .normal)
        appleKbBtn.titleLabel?.font = UIFont.systemFont(ofSize: 11.5, weight: .bold)
        appleKbBtn.setTitleColor(.white, for: .normal)
        appleKbBtn.backgroundColor = UIColor(white: 1.0, alpha: 0.14)
        appleKbBtn.layer.cornerRadius = 7
        appleKbBtn.layer.borderWidth = 0.8
        appleKbBtn.layer.borderColor = UIColor(white: 1.0, alpha: 0.25).cgColor
        appleKbBtn.addTarget(self, action: #selector(onReturnToAppleKeyboard), for: .touchUpInside)
        header.addSubview(appleKbBtn)

        NSLayoutConstraint.activate([
            header.topAnchor.constraint(equalTo: view.topAnchor, constant: 2),
            header.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            header.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            header.heightAnchor.constraint(equalToConstant: 46),

            badge.leadingAnchor.constraint(equalTo: header.leadingAnchor, constant: 10),
            badge.centerYAnchor.constraint(equalTo: header.centerYAnchor),
            badge.widthAnchor.constraint(equalToConstant: 24),
            badge.heightAnchor.constraint(equalToConstant: 24),

            titleLbl.leadingAnchor.constraint(equalTo: badge.trailingAnchor, constant: 7),
            titleLbl.topAnchor.constraint(equalTo: header.topAnchor, constant: 6),

            pill.leadingAnchor.constraint(equalTo: badge.trailingAnchor, constant: 7),
            pill.topAnchor.constraint(equalTo: titleLbl.bottomAnchor, constant: 2),
            pill.heightAnchor.constraint(equalToConstant: 15),

            appleKbBtn.trailingAnchor.constraint(equalTo: header.trailingAnchor, constant: -10),
            appleKbBtn.centerYAnchor.constraint(equalTo: header.centerYAnchor),
            appleKbBtn.widthAnchor.constraint(equalToConstant: 86),
            appleKbBtn.heightAnchor.constraint(equalToConstant: 30),

            refreshBtn.trailingAnchor.constraint(equalTo: appleKbBtn.leadingAnchor, constant: -6),
            refreshBtn.centerYAnchor.constraint(equalTo: header.centerYAnchor),
            refreshBtn.widthAnchor.constraint(equalToConstant: 30),
            refreshBtn.heightAnchor.constraint(equalToConstant: 30)
        ])
    }

    // MARK: - 3. Scrollable Filled Slot Cards (No QWERTY Keys)

    private func setupSlotScrollList() {
        let scroll = UIScrollView()
        scroll.translatesAutoresizingMaskIntoConstraints = false
        scroll.showsVerticalScrollIndicator = true
        scroll.alwaysBounceVertical = true
        view.addSubview(scroll)
        self.slotListScroll = scroll

        let stack = UIStackView()
        stack.translatesAutoresizingMaskIntoConstraints = false
        stack.axis = .vertical
        stack.spacing = 7
        scroll.addSubview(stack)
        self.slotListStack = stack

        NSLayoutConstraint.activate([
            scroll.topAnchor.constraint(equalTo: view.topAnchor, constant: 54),
            scroll.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 10),
            scroll.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -10),
            scroll.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: -8),

            stack.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor),
            stack.leadingAnchor.constraint(equalTo: scroll.contentLayoutGuide.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: scroll.contentLayoutGuide.trailingAnchor),
            stack.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor),
            stack.widthAnchor.constraint(equalTo: scroll.frameLayoutGuide.widthAnchor)
        ])
    }

    private func loadAllFilledSlots() -> [(Int, RattSlot)] {
        var list: [(Int, RattSlot)] = []
        for s in 1...10 {
            if let dec = slotStore.decryptSlot(s), !dec.isEmpty {
                list.append((s, RattSlot(id: s, content: dec)))
            } else if let slot = dataManager.loadSlot(id: s), !slot.content.isEmpty {
                list.append((s, slot))
            }
        }
        return list
    }

    private func refreshSlotList() {
        for sub in slotListStack.arrangedSubviews {
            slotListStack.removeArrangedSubview(sub)
            sub.removeFromSuperview()
        }

        let filled = loadAllFilledSlots()

        if !self.hasFullAccess && filled.isEmpty {
            addInfoCard(
                text: "Enable 'Allow Full Access' in:\nSettings → General → Keyboard → Keyboards → RATT Slot Picker\nso RATT can read your saved slots.",
                textColor: UIColor(red: 1.0, green: 0.80, blue: 0.25, alpha: 1.0)
            )
            return
        }

        if filled.isEmpty {
            addInfoCard(
                text: "No saved RATT slots yet.\nOpen RATT to save or sync text into Slots #1–#10, then tap 🌐 to paste here.",
                textColor: UIColor(white: 0.82, alpha: 1.0)
            )
            return
        }

        for (slotId, slot) in filled {
            slotListStack.addArrangedSubview(makeSlotCard(slotId: slotId, slot: slot))
        }
    }

    private func addInfoCard(text: String, textColor: UIColor) {
        let card = UIView()
        card.translatesAutoresizingMaskIntoConstraints = false
        card.backgroundColor = UIColor(red: 0.09, green: 0.11, blue: 0.15, alpha: 0.9)
        card.layer.cornerRadius = 10
        card.layer.borderWidth = 1
        card.layer.borderColor = UIColor(white: 1.0, alpha: 0.14).cgColor

        let lbl = UILabel()
        lbl.translatesAutoresizingMaskIntoConstraints = false
        lbl.numberOfLines = 0
        lbl.textAlignment = .center
        lbl.font = UIFont.systemFont(ofSize: 12.5, weight: .semibold)
        lbl.textColor = textColor
        lbl.text = text
        card.addSubview(lbl)

        let backBtn = UIButton(type: .system)
        backBtn.translatesAutoresizingMaskIntoConstraints = false
        backBtn.setTitle("🌐 Return to Apple Keyboard", for: .normal)
        backBtn.titleLabel?.font = UIFont.systemFont(ofSize: 12.5, weight: .bold)
        backBtn.setTitleColor(.black, for: .normal)
        backBtn.backgroundColor = colorFromHex("#00BFFF")
        backBtn.layer.cornerRadius = 7
        backBtn.addTarget(self, action: #selector(onReturnToAppleKeyboard), for: .touchUpInside)
        card.addSubview(backBtn)

        NSLayoutConstraint.activate([
            lbl.topAnchor.constraint(equalTo: card.topAnchor, constant: 16),
            lbl.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 14),
            lbl.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -14),

            backBtn.topAnchor.constraint(equalTo: lbl.bottomAnchor, constant: 14),
            backBtn.centerXAnchor.constraint(equalTo: card.centerXAnchor),
            backBtn.widthAnchor.constraint(equalToConstant: 210),
            backBtn.heightAnchor.constraint(equalToConstant: 34),
            backBtn.bottomAnchor.constraint(equalTo: card.bottomAnchor, constant: -16)
        ])

        slotListStack.addArrangedSubview(card)
    }

    private func makeSlotCard(slotId: Int, slot: RattSlot) -> UIControl {
        let accent = colorFromHex(pcSlotHexColors[(slotId - 1) % pcSlotHexColors.count])

        let card = UIControl()
        card.translatesAutoresizingMaskIntoConstraints = false
        card.backgroundColor = UIColor(red: 0.09, green: 0.11, blue: 0.15, alpha: 0.92)
        card.layer.cornerRadius = 9
        card.layer.borderWidth = 1.4
        card.layer.borderColor = accent.cgColor
        card.heightAnchor.constraint(equalToConstant: 42).isActive = true

        let numBadge = UILabel()
        numBadge.translatesAutoresizingMaskIntoConstraints = false
        numBadge.text = "#\(slotId)"
        numBadge.textAlignment = .center
        numBadge.font = UIFont.systemFont(ofSize: 12, weight: .heavy)
        numBadge.textColor = .white
        numBadge.backgroundColor = accent
        numBadge.layer.cornerRadius = 6
        numBadge.clipsToBounds = true
        numBadge.isUserInteractionEnabled = false
        card.addSubview(numBadge)

        let preview = slot.content
            .replacingOccurrences(of: "\n", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let previewLbl = UILabel()
        previewLbl.translatesAutoresizingMaskIntoConstraints = false
        previewLbl.text = preview
        previewLbl.font = UIFont.systemFont(ofSize: 13.5, weight: .semibold)
        previewLbl.textColor = .white
        previewLbl.lineBreakMode = .byTruncatingTail
        previewLbl.isUserInteractionEnabled = false
        card.addSubview(previewLbl)

        let pastePill = UILabel()
        pastePill.translatesAutoresizingMaskIntoConstraints = false
        pastePill.text = "PASTE"
        pastePill.textAlignment = .center
        pastePill.font = UIFont.systemFont(ofSize: 10.5, weight: .heavy)
        pastePill.textColor = .black
        pastePill.backgroundColor = colorFromHex("#39FF14")
        pastePill.layer.cornerRadius = 5
        pastePill.clipsToBounds = true
        pastePill.isUserInteractionEnabled = false
        card.addSubview(pastePill)

        NSLayoutConstraint.activate([
            numBadge.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 8),
            numBadge.centerYAnchor.constraint(equalTo: card.centerYAnchor),
            numBadge.widthAnchor.constraint(equalToConstant: 32),
            numBadge.heightAnchor.constraint(equalToConstant: 26),

            pastePill.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -8),
            pastePill.centerYAnchor.constraint(equalTo: card.centerYAnchor),
            pastePill.widthAnchor.constraint(equalToConstant: 52),
            pastePill.heightAnchor.constraint(equalToConstant: 24),

            previewLbl.leadingAnchor.constraint(equalTo: numBadge.trailingAnchor, constant: 8),
            previewLbl.trailingAnchor.constraint(equalTo: pastePill.leadingAnchor, constant: -8),
            previewLbl.centerYAnchor.constraint(equalTo: card.centerYAnchor)
        ])

        card.addAction(UIAction { [weak self] _ in
            self?.didSelectSlot(slot)
        }, for: .touchUpInside)

        return card
    }

    // MARK: - 4. 1-Tap Paste + Auto-Return to Apple Keyboard

    func didSelectSlot(_ slot: RattSlot) {
        if self.textDocumentProxy.isSecureTextEntry == true {
            statusPillLabel.text = " Blocked in password field "
            statusPillLabel.textColor = UIColor(red: 1.0, green: 0.45, blue: 0.45, alpha: 1.0)
            UINotificationFeedbackGenerator().notificationOccurred(.error)
            return
        }
        if slot.kind == "files", let fname = slot.fileName, !RattSecurityGuard.isSafeFileName(fname) {
            return
        }
        let (isSafe, clean) = RattSecurityGuard.sanitizeText(slot.content)
        guard isSafe, !clean.isEmpty else { return }

        self.textDocumentProxy.insertText(clean)
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        statusPillLabel.text = " Pasted Slot #\(slot.id) ✓ "

        // Automatically switch back to the user's Apple keyboard right after pasting
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) { [weak self] in
            self?.advanceToNextInputMode()
        }
    }

    @objc private func onReturnToAppleKeyboard() {
        self.advanceToNextInputMode()
    }

    @objc private func onRefreshTapped() {
        _ = dataManager.importSlotsFromPasteboardCarrier()
        refreshSlotList()
        pullSlotsFromLocalhostIfAvailable()
    }

    // MARK: - 5. Localhost Loopback Sync (Sideloadly / Free Apple ID Fallback)

    private func pullSlotsFromLocalhostIfAvailable() {
        guard self.hasFullAccess else { return }
        guard let url = URL(string: "http://127.0.0.1:49211/get_all_slots") else { return }
        var req = URLRequest(url: url)
        req.httpMethod = "GET"
        req.timeoutInterval = 0.8
        req.setValue(dataManager.getOrCreateSyncToken(), forHTTPHeaderField: "X-RATT-Token")
        URLSession.shared.dataTask(with: req) { [weak self] data, _, _ in
            guard let self = self,
                  let data = data,
                  let json = self.dataManager.decryptLanPayload(data) ?? (try? JSONSerialization.jsonObject(with: data) as? [String: Any]),
                  let slots = json["slots"] as? [String: String] else {
                return
            }
            var updated = false
            for (k, v) in slots {
                if let sId = Int(k), (1...10).contains(sId), !v.isEmpty {
                    _ = self.slotStore.encryptAndStore(slot: sId, text: v)
                    _ = self.dataManager.saveSlot(id: sId, content: v)
                    updated = true
                }
            }
            if updated {
                DispatchQueue.main.async {
                    self.refreshSlotList()
                }
            }
        }.resume()
    }

    func observeDarwinDeletionNotification() {
        CFNotificationCenterAddObserver(
            CFNotificationCenterGetDarwinNotifyCenter(),
            nil,
            { _, _, _, _, _ in NotificationCenter.default.post(name: .slotCleared, object: nil) },
            "com.cybrox.ratt.slotCleared" as CFString,
            nil,
            .deliverImmediately
        )
    }

    @objc private func handleSlotClearedNotification() {
        DispatchQueue.main.async { [weak self] in
            _ = self?.dataManager.importSlotsFromPasteboardCarrier()
            self?.refreshSlotList()
        }
    }
}
