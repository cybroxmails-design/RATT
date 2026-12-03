// RattKeyboardViewController.swift — Option 2: Fast Square-Tile "Slot Picker Only" Extension
// Zero QWERTY keys. Smooth, zero-lag square slot tiles (#1–#10) with async background loading.
// 1 tap on any square slot tile pastes directly at your cursor and auto-returns to Apple Keyboard.

import UIKit

class RattKeyboardViewController: UIInputViewController {
    private let dataManager = AppGroupDataManager.shared
    private let slotStore = KeychainSlotStore.shared

    private var statusPillLabel: UILabel!
    private var gridContainer: UIStackView!
    private var heightConstraint: NSLayoutConstraint?
    private var currentSlots: [(Int, RattSlot)] = []
    private var isLoadingSlots: Bool = false

    private let pcSlotHexColors = [
        "#00BFFF", "#10B981", "#F59E0B", "#8B5CF6", "#EC4899",
        "#3B82F6", "#14B8A6", "#EF4444", "#EAB308", "#06B6D4"
    ]

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = UIColor(red: 0.05, green: 0.07, blue: 0.09, alpha: 1.0) // #0D1117

        let hc = view.heightAnchor.constraint(equalToConstant: 256)
        hc.priority = UILayoutPriority(999)
        hc.isActive = true
        self.heightConstraint = hc

        setupTopAccentAndHeader()
        setupSquareGridContainer()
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
        reloadSlotsAsync(alsoPollLocalhost: true)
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

    // MARK: - 1. Lightweight Top Accent + Header Bar

    private func setupTopAccentAndHeader() {
        let topAccent = UIView()
        topAccent.translatesAutoresizingMaskIntoConstraints = false
        topAccent.backgroundColor = colorFromHex("#00BFFF")
        view.addSubview(topAccent)

        let header = UIView()
        header.translatesAutoresizingMaskIntoConstraints = false
        header.backgroundColor = UIColor(red: 0.08, green: 0.10, blue: 0.14, alpha: 1.0)
        view.addSubview(header)

        let badge = UILabel()
        badge.translatesAutoresizingMaskIntoConstraints = false
        badge.text = "R"
        badge.textAlignment = .center
        badge.font = UIFont.systemFont(ofSize: 13, weight: .heavy)
        badge.textColor = .black
        badge.backgroundColor = colorFromHex("#00BFFF")
        badge.layer.cornerRadius = 6
        badge.clipsToBounds = true
        header.addSubview(badge)

        let titleLbl = UILabel()
        titleLbl.translatesAutoresizingMaskIntoConstraints = false
        titleLbl.text = "Paste from RATT"
        titleLbl.font = UIFont.systemFont(ofSize: 13.5, weight: .bold)
        titleLbl.textColor = .white
        header.addSubview(titleLbl)

        let pill = UILabel()
        pill.translatesAutoresizingMaskIntoConstraints = false
        pill.text = " Tap a square to paste "
        pill.font = UIFont.systemFont(ofSize: 9.5, weight: .bold)
        pill.textColor = colorFromHex("#39FF14")
        pill.backgroundColor = colorFromHex("#10B981").withAlphaComponent(0.16)
        pill.layer.cornerRadius = 4
        pill.clipsToBounds = true
        header.addSubview(pill)
        self.statusPillLabel = pill

        let refreshBtn = UIButton(type: .custom)
        refreshBtn.translatesAutoresizingMaskIntoConstraints = false
        refreshBtn.setTitle("↻", for: .normal)
        refreshBtn.titleLabel?.font = UIFont.systemFont(ofSize: 16, weight: .bold)
        refreshBtn.setTitleColor(colorFromHex("#00BFFF"), for: .normal)
        refreshBtn.backgroundColor = UIColor(white: 1.0, alpha: 0.09)
        refreshBtn.layer.cornerRadius = 7
        refreshBtn.addTarget(self, action: #selector(onRefreshTapped), for: .touchUpInside)
        header.addSubview(refreshBtn)

        let appleKbBtn = UIButton(type: .custom)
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
            topAccent.topAnchor.constraint(equalTo: view.topAnchor),
            topAccent.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            topAccent.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            topAccent.heightAnchor.constraint(equalToConstant: 2),

            header.topAnchor.constraint(equalTo: topAccent.bottomAnchor),
            header.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            header.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            header.heightAnchor.constraint(equalToConstant: 42),

            badge.leadingAnchor.constraint(equalTo: header.leadingAnchor, constant: 10),
            badge.centerYAnchor.constraint(equalTo: header.centerYAnchor),
            badge.widthAnchor.constraint(equalToConstant: 22),
            badge.heightAnchor.constraint(equalToConstant: 22),

            titleLbl.leadingAnchor.constraint(equalTo: badge.trailingAnchor, constant: 7),
            titleLbl.topAnchor.constraint(equalTo: header.topAnchor, constant: 5),

            pill.leadingAnchor.constraint(equalTo: badge.trailingAnchor, constant: 7),
            pill.topAnchor.constraint(equalTo: titleLbl.bottomAnchor, constant: 1),
            pill.heightAnchor.constraint(equalToConstant: 14),

            appleKbBtn.trailingAnchor.constraint(equalTo: header.trailingAnchor, constant: -10),
            appleKbBtn.centerYAnchor.constraint(equalTo: header.centerYAnchor),
            appleKbBtn.widthAnchor.constraint(equalToConstant: 88),
            appleKbBtn.heightAnchor.constraint(equalToConstant: 28),

            refreshBtn.trailingAnchor.constraint(equalTo: appleKbBtn.leadingAnchor, constant: -6),
            refreshBtn.centerYAnchor.constraint(equalTo: header.centerYAnchor),
            refreshBtn.widthAnchor.constraint(equalToConstant: 28),
            refreshBtn.heightAnchor.constraint(equalToConstant: 28)
        ])
    }

    // MARK: - 2. Instant-Response Square Tile Grid (Zero Scroll Lag)

    private func setupSquareGridContainer() {
        let grid = UIStackView()
        grid.translatesAutoresizingMaskIntoConstraints = false
        grid.axis = .vertical
        grid.spacing = 8
        grid.distribution = .fillEqually
        view.addSubview(grid)
        self.gridContainer = grid

        NSLayoutConstraint.activate([
            grid.topAnchor.constraint(equalTo: view.topAnchor, constant: 52),
            grid.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 10),
            grid.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -10),
            grid.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: -10)
        ])
    }

    private func reloadSlotsAsync(alsoPollLocalhost: Bool) {
        if isLoadingSlots { return }
        isLoadingSlots = true
        let fullAccess = self.hasFullAccess

        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self = self else { return }
            _ = self.dataManager.importSlotsFromPasteboardCarrier()
            var loaded: [(Int, RattSlot)] = []
            for s in 1...10 {
                if let dec = self.slotStore.decryptSlot(s), !dec.isEmpty {
                    loaded.append((s, RattSlot(id: s, content: dec)))
                } else if let slot = self.dataManager.loadSlot(id: s), !slot.content.isEmpty {
                    loaded.append((s, slot))
                }
            }
            DispatchQueue.main.async {
                self.isLoadingSlots = false
                self.currentSlots = loaded
                self.renderSquareGrid(filled: loaded, hasFullAccess: fullAccess)
                if alsoPollLocalhost && fullAccess {
                    self.pullSlotsFromLocalhostIfAvailable()
                }
            }
        }
    }

    private func renderSquareGrid(filled: [(Int, RattSlot)], hasFullAccess: Bool) {
        for sub in gridContainer.arrangedSubviews {
            gridContainer.removeArrangedSubview(sub)
            sub.removeFromSuperview()
        }

        if !hasFullAccess && filled.isEmpty {
            addInfoCard(
                text: "Enable 'Allow Full Access' in:\nSettings → General → Keyboard → Keyboards → RATT Slot Picker",
                textColor: UIColor(red: 1.0, green: 0.80, blue: 0.25, alpha: 1.0)
            )
            return
        }

        if filled.isEmpty {
            addInfoCard(
                text: "No saved RATT slots yet.\nOpen RATT to save or sync text into Slots #1–#10.",
                textColor: UIColor(white: 0.82, alpha: 1.0)
            )
            return
        }

        // Dynamic square tile grid:
        // 1–6 slots -> 3 columns × 2 rows (big comfortable squares)
        // 7–8 slots -> 4 columns × 2 rows
        // 9–10 slots -> 5 columns × 2 rows
        let cols: Int
        if filled.count <= 6 {
            cols = 3
        } else if filled.count <= 8 {
            cols = 4
        } else {
            cols = 5
        }
        let rows = 2

        for r in 0..<rows {
            let rowStack = UIStackView()
            rowStack.axis = .horizontal
            rowStack.spacing = 8
            rowStack.distribution = .fillEqually

            for c in 0..<cols {
                let idx = r * cols + c
                if idx < filled.count {
                    let (slotId, slot) = filled[idx]
                    rowStack.addArrangedSubview(makeSquareSlotTile(slotId: slotId, slot: slot))
                } else {
                    let spacer = UIView()
                    spacer.backgroundColor = .clear
                    spacer.isUserInteractionEnabled = false
                    rowStack.addArrangedSubview(spacer)
                }
            }
            gridContainer.addArrangedSubview(rowStack)
        }
    }

    private func addInfoCard(text: String, textColor: UIColor) {
        let card = UIView()
        card.backgroundColor = UIColor(red: 0.09, green: 0.11, blue: 0.15, alpha: 1.0)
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

        let backBtn = UIButton(type: .custom)
        backBtn.translatesAutoresizingMaskIntoConstraints = false
        backBtn.setTitle("🌐 Return to Apple Keyboard", for: .normal)
        backBtn.titleLabel?.font = UIFont.systemFont(ofSize: 12.5, weight: .bold)
        backBtn.setTitleColor(.black, for: .normal)
        backBtn.backgroundColor = colorFromHex("#00BFFF")
        backBtn.layer.cornerRadius = 8
        backBtn.addTarget(self, action: #selector(onReturnToAppleKeyboard), for: .touchUpInside)
        card.addSubview(backBtn)

        NSLayoutConstraint.activate([
            lbl.centerYAnchor.constraint(equalTo: card.centerYAnchor, constant: -20),
            lbl.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 16),
            lbl.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -16),

            backBtn.topAnchor.constraint(equalTo: lbl.bottomAnchor, constant: 14),
            backBtn.centerXAnchor.constraint(equalTo: card.centerXAnchor),
            backBtn.widthAnchor.constraint(equalToConstant: 210),
            backBtn.heightAnchor.constraint(equalToConstant: 36)
        ])

        gridContainer.addArrangedSubview(card)
    }

    private func makeSquareSlotTile(slotId: Int, slot: RattSlot) -> UIButton {
        let accent = colorFromHex(pcSlotHexColors[(slotId - 1) % pcSlotHexColors.count])

        let tile = UIButton(type: .custom)
        tile.backgroundColor = UIColor(red: 0.09, green: 0.11, blue: 0.15, alpha: 1.0)
        tile.layer.cornerRadius = 11
        tile.layer.borderWidth = 1.6
        tile.layer.borderColor = accent.cgColor

        // Top row inside square: colored #N badge + green dot
        let numBadge = UILabel()
        numBadge.translatesAutoresizingMaskIntoConstraints = false
        numBadge.text = "#\(slotId)"
        numBadge.textAlignment = .center
        numBadge.font = UIFont.systemFont(ofSize: 11, weight: .heavy)
        numBadge.textColor = .white
        numBadge.backgroundColor = accent
        numBadge.layer.cornerRadius = 5
        numBadge.clipsToBounds = true
        numBadge.isUserInteractionEnabled = false
        tile.addSubview(numBadge)

        let pasteDot = UILabel()
        pasteDot.translatesAutoresizingMaskIntoConstraints = false
        pasteDot.text = "PASTE"
        pasteDot.textAlignment = .center
        pasteDot.font = UIFont.systemFont(ofSize: 8.5, weight: .heavy)
        pasteDot.textColor = .black
        pasteDot.backgroundColor = colorFromHex("#39FF14")
        pasteDot.layer.cornerRadius = 4
        pasteDot.clipsToBounds = true
        pasteDot.isUserInteractionEnabled = false
        tile.addSubview(pasteDot)

        // Multi-line preview text filling the square tile
        let preview = slot.content
            .replacingOccurrences(of: "\n", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let previewLbl = UILabel()
        previewLbl.translatesAutoresizingMaskIntoConstraints = false
        previewLbl.text = preview
        previewLbl.font = UIFont.systemFont(ofSize: 12, weight: .semibold)
        previewLbl.textColor = .white
        previewLbl.numberOfLines = 3
        previewLbl.lineBreakMode = .byTruncatingTail
        previewLbl.isUserInteractionEnabled = false
        tile.addSubview(previewLbl)

        NSLayoutConstraint.activate([
            numBadge.topAnchor.constraint(equalTo: tile.topAnchor, constant: 7),
            numBadge.leadingAnchor.constraint(equalTo: tile.leadingAnchor, constant: 7),
            numBadge.widthAnchor.constraint(equalToConstant: 26),
            numBadge.heightAnchor.constraint(equalToConstant: 20),

            pasteDot.topAnchor.constraint(equalTo: tile.topAnchor, constant: 8),
            pasteDot.trailingAnchor.constraint(equalTo: tile.trailingAnchor, constant: -7),
            pasteDot.widthAnchor.constraint(equalToConstant: 36),
            pasteDot.heightAnchor.constraint(equalToConstant: 17),

            previewLbl.topAnchor.constraint(equalTo: numBadge.bottomAnchor, constant: 6),
            previewLbl.leadingAnchor.constraint(equalTo: tile.leadingAnchor, constant: 7),
            previewLbl.trailingAnchor.constraint(equalTo: tile.trailingAnchor, constant: -7),
            previewLbl.bottomAnchor.constraint(lessThanOrEqualTo: tile.bottomAnchor, constant: -6)
        ])

        // Instant tactile feedback on touch-down
        tile.addAction(UIAction { _ in
            tile.alpha = 0.65
            tile.transform = CGAffineTransform(scaleX: 0.95, y: 0.95)
        }, for: .touchDown)

        let restore = UIAction { _ in
            tile.alpha = 1.0
            tile.transform = .identity
        }
        tile.addAction(restore, for: .touchCancel)
        tile.addAction(restore, for: .touchDragExit)

        tile.addAction(UIAction { [weak self] _ in
            tile.alpha = 1.0
            tile.transform = .identity
            self?.didSelectSlot(slot)
        }, for: .touchUpInside)

        return tile
    }

    // MARK: - 3. Instant 1-Tap Paste + Auto-Return to Apple Keyboard

    func didSelectSlot(_ slot: RattSlot) {
        if self.textDocumentProxy.isSecureTextEntry == true {
            statusPillLabel.text = " Blocked in password field "
            statusPillLabel.textColor = UIColor(red: 1.0, green: 0.45, blue: 0.45, alpha: 1.0)
            return
        }
        if slot.kind == "files", let fname = slot.fileName, !RattSecurityGuard.isSafeFileName(fname) {
            return
        }
        let (isSafe, clean) = RattSecurityGuard.sanitizeText(slot.content)
        guard isSafe, !clean.isEmpty else { return }

        self.textDocumentProxy.insertText(clean)
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        statusPillLabel.text = " Pasted #\(slot.id) ✓ "

        // Immediately switch back to the Apple keyboard
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.06) { [weak self] in
            self?.advanceToNextInputMode()
        }
    }

    @objc private func onReturnToAppleKeyboard() {
        self.advanceToNextInputMode()
    }

    @objc private func onRefreshTapped() {
        reloadSlotsAsync(alsoPollLocalhost: true)
    }

    // MARK: - 4. Localhost Loopback Sync (Background Thread)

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
                    let existing = self.slotStore.decryptSlot(sId) ?? ""
                    if existing != v {
                        _ = self.slotStore.encryptAndStore(slot: sId, text: v)
                        _ = self.dataManager.saveSlot(id: sId, content: v)
                        updated = true
                    }
                }
            }
            if updated {
                DispatchQueue.main.async {
                    self.reloadSlotsAsync(alsoPollLocalhost: false)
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
            self?.reloadSlotsAsync(alsoPollLocalhost: false)
        }
    }
}
