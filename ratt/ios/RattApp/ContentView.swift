// ContentView.swift — RATT v2 for iOS
// Features:
// 1. Settings Menu (⚙️) and Help Menu (?) in header (iOS 15+ compatibility listed in Help only)
// 2. Transparent black slot chooser directly on top of the keyboard on "Paste from Slot"
// 3. QR Code Pairing (Show My QR Code + Scan QR Code) across PC, Android, and iOS
// 4. Direct Two-Way Wi-Fi Sync with RATT Android and RATT PC + Red 'X' Slot Clearing

import SwiftUI
import UIKit

extension Color {
    init(hex: String) {
        let hex = hex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        var int: UInt64 = 0
        Scanner(string: hex).scanHexInt64(&int)
        let a, r, g, b: UInt64
        switch hex.count {
        case 3:
            (a, r, g, b) = (255, (int >> 8) * 17, (int >> 4 & 0xF) * 17, (int & 0xF) * 17)
        case 6:
            (a, r, g, b) = (255, int >> 16, int >> 8 & 0xFF, int & 0xFF)
        case 8:
            (a, r, g, b) = (int >> 24, int >> 16 & 0xFF, int >> 8 & 0xFF, int & 0xFF)
        default:
            (a, r, g, b) = (1, 1, 1, 0)
        }
        self.init(
            .sRGB,
            red: Double(r) / 255,
            green: Double(g) / 255,
            blue: Double(b) / 255,
            opacity: Double(a) / 255
        )
    }
}

public struct ContentView: View {
    private let PC_SLOT_COLORS: [Color] = [
        Color(hex: "#00BFFF"), // Slot 1: Deep Cyan
        Color(hex: "#10B981"), // Slot 2: Emerald Green
        Color(hex: "#F59E0B"), // Slot 3: Amber / Orange
        Color(hex: "#8B5CF6"), // Slot 4: Purple
        Color(hex: "#EC4899"), // Slot 5: Pink
        Color(hex: "#3B82F6"), // Slot 6: Royal Blue
        Color(hex: "#14B8A6"), // Slot 7: Teal
        Color(hex: "#EF4444"), // Slot 8: Coral Red
        Color(hex: "#EAB308"), // Slot 9: Yellow Gold
        Color(hex: "#06B6D4")  // Slot 10: Neon Cyan
    ]

    @State private var userTier: RattUserTier = .basic
    @State private var slotPreviews: [Int: String] = [:]
    @State private var activePasteSlot: Int = 0
    @State private var directInputText: String = ""
    @State private var statusMessage: String = "RATT v2 Ready • Click 'Paste from Slot' or Scan QR to Pair"
    @State private var statusIsSuccess: Bool = true
    @State private var showUpgradeAlert: Bool = false
    @State private var upgradeReason: String = ""
    @State private var showSettingsSheet: Bool = false
    @State private var showHelpSheet: Bool = false
    @State private var showMyQRSheet: Bool = false
    @State private var showQRScannerSheet: Bool = false
    @State private var showFilePickerSheet: Bool = false
    @State private var shareFileURL: URL? = nil
    @State private var showShareFileSheet: Bool = false
    @State private var showPairDialog: Bool = false
    @State private var pairIpDraft: String = ""
    @State private var androidIpDraft: String = ""
    @State private var androidIpAddress: String = ""
    @State private var showPasteOverlayAboveKeyboard: Bool = false
    @State private var showInlineSaveSlotsInput: Bool = false
    @State private var pcIpAddress: String = ""
    @State private var iphoneIpAddress: String = ""

    private let store = KeychainSlotStore.shared
    private let dataManager = AppGroupDataManager.shared
    private let autoSyncTimer = Timer.publish(every: 2.5, on: .main, in: .common).autoconnect()

    public init() {}

    private func dismissKeyboard() {
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
    }

    private var filledSlotsList: [(Int, String)] {
        var list: [(Int, String)] = []
        for s in 1...10 {
            if let txt = slotPreviews[s], !txt.isEmpty {
                list.append((s, txt))
            }
        }
        return list
    }

    public var body: some View {
        NavigationView {
            ZStack(alignment: .bottom) {
                Color(hex: "#0A0D12")
                    .ignoresSafeArea()
                    .contentShape(Rectangle())
                    .onTapGesture {
                        dismissKeyboard()
                    }

                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        // ================= 1. HEADER ROW WITH SETTINGS & HELP =================
                        HStack(alignment: .center, spacing: 8) {
                            HStack(spacing: 8) {
                                Image(systemName: "r.square.fill")
                                    .resizable()
                                    .frame(width: 32, height: 32)
                                    .foregroundColor(Color(hex: "#00BFFF"))
                                VStack(alignment: .leading, spacing: 1) {
                                    Text("RATT v2")
                                        .font(.title3)
                                        .fontWeight(.heavy)
                                        .foregroundColor(Color(hex: "#00BFFF"))
                                    Text("Two-Way Clipboard Sync • Cybrox")
                                        .font(.caption2)
                                        .foregroundColor(Color(hex: "#8B949E"))
                                }
                            }

                            Spacer()

                            // Settings Button
                            Button(action: {
                                dismissKeyboard()
                                showSettingsSheet = true
                            }) {
                                Image(systemName: "gearshape.fill")
                                    .font(.system(size: 14, weight: .bold))
                                    .foregroundColor(.white)
                                    .frame(width: 32, height: 30)
                                    .background(Color(hex: "#21262D"))
                                    .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color(hex: "#30363D"), lineWidth: 1))
                                    .cornerRadius(6)
                            }

                            // Help Button
                            Button(action: {
                                dismissKeyboard()
                                showHelpSheet = true
                            }) {
                                Image(systemName: "questionmark.circle.fill")
                                    .font(.system(size: 14, weight: .bold))
                                    .foregroundColor(Color(hex: "#00BFFF"))
                                    .frame(width: 32, height: 30)
                                    .background(Color(hex: "#21262D"))
                                    .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color(hex: "#30363D"), lineWidth: 1))
                                    .cornerRadius(6)
                            }

                            // Tier Badge
                            Button(action: {
                                dismissKeyboard()
                                upgradeReason = "Manage your RATT Commercial Subscription"
                                showUpgradeAlert = true
                            }) {
                                Text(userTier.rawValue.uppercased())
                                    .font(.system(size: 10, weight: .bold))
                                    .padding(.horizontal, 8)
                                    .frame(height: 30)
                                    .background(userTier.isPaidEntitlement ? Color(hex: "#10B981").opacity(0.2) : Color(hex: "#21262D"))
                                    .foregroundColor(userTier.isPaidEntitlement ? Color(hex: "#39FF14") : Color(hex: "#8B949E"))
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 6)
                                            .stroke(userTier.isPaidEntitlement ? Color(hex: "#10B981") : Color(hex: "#30363D"), lineWidth: 1)
                                    )
                                    .cornerRadius(6)
                            }
                        }
                        .padding(.horizontal)
                        .padding(.top, 8)
                        .contentShape(Rectangle())
                        .onTapGesture {
                            dismissKeyboard()
                        }

                        // ================= LIVE STATUS BANNER =================
                        VStack(alignment: .leading, spacing: 4) {
                            HStack(spacing: 8) {
                                Image(systemName: statusIsSuccess ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                                    .foregroundColor(statusIsSuccess ? Color(hex: "#39FF14") : Color(hex: "#F59E0B"))
                                    .font(.system(size: 13))
                                Text(statusMessage)
                                    .font(.system(size: 11.5, weight: .semibold))
                                    .foregroundColor(.white)
                                    .lineLimit(3)
                                Spacer()
                            }
                            if activePasteSlot > 0, let activeTxt = slotPreviews[activePasteSlot], !activeTxt.isEmpty {
                                Text("📌 Active Paste Slot: Slot #\(activePasteSlot) (\"\(activeTxt)\")")
                                    .font(.system(size: 11, weight: .bold))
                                    .foregroundColor(Color(hex: "#39FF14"))
                                    .lineLimit(1)
                            }
                        }
                        .padding(10)
                        .background(Color(hex: "#10241B"))
                        .overlay(
                            RoundedRectangle(cornerRadius: 8)
                                .stroke(statusIsSuccess ? Color(hex: "#10B981") : Color(hex: "#F59E0B"), lineWidth: 1)
                        )
                        .cornerRadius(8)
                        .padding(.horizontal)
                        .onTapGesture {
                            dismissKeyboard()
                        }

                        // ================= 2. QR CODE PAIRING BAR (PC / ANDROID / iOS) =================
                        VStack(alignment: .leading, spacing: 8) {
                            Text("INSTANT QR CODE CONNECTION (PC • ANDROID • iOS)")
                                .font(.system(size: 10.5, weight: .bold))
                                .foregroundColor(Color(hex: "#39FF14"))

                            HStack(spacing: 8) {
                                Button(action: {
                                    dismissKeyboard()
                                    showQRScannerSheet = true
                                }) {
                                    HStack(spacing: 5) {
                                        Image(systemName: "qrcode.viewfinder")
                                        Text("Scan QR Code")
                                    }
                                    .font(.system(size: 12.5, weight: .bold))
                                    .foregroundColor(.black)
                                    .frame(maxWidth: .infinity)
                                    .frame(height: 40)
                                    .background(Color(hex: "#39FF14"))
                                    .cornerRadius(6)
                                }

                                Button(action: {
                                    dismissKeyboard()
                                    iphoneIpAddress = dataManager.getDeviceIpAddress()
                                    showMyQRSheet = true
                                }) {
                                    HStack(spacing: 5) {
                                        Image(systemName: "qrcode")
                                        Text("Show My QR")
                                    }
                                    .font(.system(size: 12.5, weight: .bold))
                                    .foregroundColor(.white)
                                    .frame(maxWidth: .infinity)
                                    .frame(height: 40)
                                    .background(Color(hex: "#2563EB"))
                                    .cornerRadius(6)
                                }
                            }
                        }
                        .padding(12)
                        .background(Color(hex: "#161B22"))
                        .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color(hex: "#10B981"), lineWidth: 1))
                        .cornerRadius(10)
                        .padding(.horizontal)

                        // ================= 3. SAVE TO SLOT OR PASTE FROM SLOT =================
                        VStack(alignment: .leading, spacing: 8) {
                            HStack {
                                Text("SAVE TO SLOT OR PASTE FROM SLOT")
                                    .font(.system(size: 11, weight: .bold))
                                    .foregroundColor(Color(hex: "#00BFFF"))
                                Spacer()
                                Button("Hide Keyboard ⌨️↓") {
                                    dismissKeyboard()
                                }
                                .font(.system(size: 10.5, weight: .bold))
                                .foregroundColor(Color(hex: "#00BFFF"))
                            }

                            HStack(spacing: 6) {
                                TextField("Type text here or click Paste from Slot...", text: $directInputText)
                                    .font(.system(size: 13))
                                    .foregroundColor(.white)
                                    .padding(10)
                                    .background(Color(hex: "#0D1117"))
                                    .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color(hex: "#30363D"), lineWidth: 1))
                                    .cornerRadius(6)

                                if !directInputText.isEmpty {
                                    Button(action: {
                                        directInputText = ""
                                    }) {
                                        Image(systemName: "xmark.circle.fill")
                                            .foregroundColor(Color(hex: "#8B949E"))
                                            .font(.system(size: 18))
                                    }
                                }
                            }

                            HStack(spacing: 8) {
                                Button(action: {
                                    showPasteOverlayAboveKeyboard = false
                                    showInlineSaveSlotsInput.toggle()
                                }) {
                                    HStack(spacing: 4) {
                                        Image(systemName: "square.and.arrow.down.fill")
                                        Text("Save to Slot")
                                    }
                                    .font(.system(size: 12.5, weight: .bold))
                                    .foregroundColor(.white)
                                    .frame(maxWidth: .infinity)
                                    .frame(height: 42)
                                    .background(Color(hex: "#00BFFF"))
                                    .cornerRadius(6)
                                }

                                Button(action: {
                                    showInlineSaveSlotsInput = false
                                    showPasteOverlayAboveKeyboard.toggle()
                                }) {
                                    HStack(spacing: 4) {
                                        Image(systemName: "doc.on.clipboard.fill")
                                        Text("Paste from Slot")
                                    }
                                    .font(.system(size: 12.5, weight: .bold))
                                    .foregroundColor(.black)
                                    .frame(maxWidth: .infinity)
                                    .frame(height: 42)
                                    .background(Color(hex: "#39FF14"))
                                    .cornerRadius(6)
                                }
                            }

                            Button(action: {
                                dismissKeyboard()
                                showFilePickerSheet = true
                            }) {
                                HStack(spacing: 6) {
                                    Image(systemName: "paperclip")
                                    Text("📎 Send Lossless File / Audio / Video / PDF / Diagram")
                                }
                                .font(.system(size: 12, weight: .bold))
                                .foregroundColor(.white)
                                .frame(maxWidth: .infinity)
                                .frame(height: 38)
                                .background(Color(hex: "#7C3AED"))
                                .cornerRadius(6)
                            }

                            if showInlineSaveSlotsInput {
                                VStack(alignment: .leading, spacing: 6) {
                                    HStack {
                                        Text("Tap which slot (1–10) to save into:")
                                            .font(.system(size: 11.5, weight: .bold))
                                            .foregroundColor(Color(hex: "#00BFFF"))
                                        Spacer()
                                        Button("Close ✕") {
                                            showInlineSaveSlotsInput = false
                                        }
                                        .font(.system(size: 11, weight: .bold))
                                        .foregroundColor(Color(hex: "#8B949E"))
                                    }
                                    HStack(spacing: 5) {
                                        ForEach(1...5, id: \.self) { s in
                                            Button("Slot #\(s)") {
                                                saveClipboardToSlot(slotId: s)
                                                showInlineSaveSlotsInput = false
                                            }
                                            .font(.system(size: 11, weight: .bold))
                                            .foregroundColor(.white)
                                            .frame(maxWidth: .infinity)
                                            .frame(height: 34)
                                            .background(PC_SLOT_COLORS[s - 1])
                                            .cornerRadius(6)
                                        }
                                    }
                                    HStack(spacing: 5) {
                                        ForEach(6...10, id: \.self) { s in
                                            Button("Slot #\(s)") {
                                                saveClipboardToSlot(slotId: s)
                                                showInlineSaveSlotsInput = false
                                            }
                                            .font(.system(size: 11, weight: .bold))
                                            .foregroundColor(.white)
                                            .frame(maxWidth: .infinity)
                                            .frame(height: 34)
                                            .background(PC_SLOT_COLORS[s - 1])
                                            .cornerRadius(6)
                                        }
                                    }
                                }
                                .padding(10)
                                .background(Color.black.opacity(0.85))
                                .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color(hex: "#00BFFF"), lineWidth: 1.5))
                                .cornerRadius(8)
                            }
                        }
                        .padding(14)
                        .background(Color(hex: "#161B22"))
                        .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color(hex: "#30363D"), lineWidth: 1))
                        .cornerRadius(10)
                        .padding(.horizontal)

                        // ================= 4. LIVE 10-SLOT PREVIEW =================
                        VStack(alignment: .leading, spacing: 6) {
                            Text("LIVE 10-SLOT PREVIEW (TAP 'PASTE' OR RED 'X' TO CLEAR)")
                                .font(.system(size: 10, weight: .bold))
                                .foregroundColor(Color(hex: "#8B949E"))
                                .padding(.horizontal)

                            VStack(spacing: 6) {
                                ForEach(1...10, id: \.self) { slotId in
                                    slotRowCard(slotId: slotId)
                                }
                            }
                            .padding(.horizontal)

                            Button(action: {
                                dismissKeyboard()
                                clearAllSlots()
                            }) {
                                HStack {
                                    Image(systemName: "trash")
                                    Text("🗑️ Clear All Slots")
                                }
                                .font(.system(size: 12, weight: .bold))
                                .foregroundColor(Color(hex: "#EF4444"))
                                .frame(maxWidth: .infinity)
                                .frame(height: 38)
                                .background(Color(hex: "#161B22"))
                                .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color(hex: "#EF4444"), lineWidth: 1))
                                .cornerRadius(6)
                            }
                            .padding(.horizontal)
                            .padding(.top, 4)
                        }

                        // ================= 5. MANUAL IP PAIRING (ANDROID & PC) =================
                        VStack(alignment: .leading, spacing: 8) {
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("THIS IPHONE IP ADDRESS:")
                                        .font(.system(size: 10, weight: .bold))
                                        .foregroundColor(Color(hex: "#8B949E"))
                                    Text(iphoneIpAddress)
                                        .font(.system(size: 18, weight: .bold, design: .monospaced))
                                        .foregroundColor(Color(hex: "#39FF14"))
                                }
                                Spacer()
                                Button(action: {
                                    dismissKeyboard()
                                    UIPasteboard.general.string = iphoneIpAddress
                                    setStatus("📋 Copied iPhone IP (\(iphoneIpAddress))", ok: true)
                                }) {
                                    Text("Copy IP")
                                        .font(.system(size: 11, weight: .bold))
                                        .foregroundColor(Color(hex: "#00BFFF"))
                                        .padding(.horizontal, 10)
                                        .padding(.vertical, 6)
                                        .background(Color(hex: "#0D1117"))
                                        .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color(hex: "#00BFFF"), lineWidth: 1))
                                        .cornerRadius(6)
                                }
                            }

                            HStack(spacing: 8) {
                                TextField("Android or PC IP (e.g. 192.168.x.x)", text: $androidIpDraft)
                                    .keyboardType(.numbersAndPunctuation)
                                    .autocapitalization(.none)
                                    .disableAutocorrection(true)
                                    .font(.system(size: 13.5, weight: .bold, design: .monospaced))
                                    .foregroundColor(Color(hex: "#39FF14"))
                                    .padding(10)
                                    .background(Color(hex: "#0D1117"))
                                    .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color(hex: "#2563EB"), lineWidth: 1))
                                    .cornerRadius(6)

                                Button(action: {
                                    dismissKeyboard()
                                    let cleanIp = (androidIpDraft.isEmpty ? (androidIpAddress.isEmpty ? pcIpAddress : androidIpAddress) : androidIpDraft)
                                        .trimmingCharacters(in: .whitespacesAndNewlines)
                                    guard !cleanIp.isEmpty else {
                                        setStatus("Enter an IP address or tap 'Scan QR Code' above.", ok: false)
                                        return
                                    }
                                    androidIpAddress = cleanIp
                                    androidIpDraft = cleanIp
                                    UserDefaults.standard.set(cleanIp, forKey: "paired_android_ip")
                                    syncWithRemoteDevice(targetIp: cleanIp, platformLabel: "Device")
                                }) {
                                    Text("Connect")
                                        .font(.system(size: 12.5, weight: .bold))
                                        .foregroundColor(.white)
                                        .padding(.horizontal, 14)
                                        .frame(height: 38)
                                        .background(Color(hex: "#2563EB"))
                                        .cornerRadius(6)
                                }
                            }

                            if !pcIpAddress.isEmpty || !androidIpAddress.isEmpty {
                                Text("Paired: \(allPairedIps.joined(separator: " • "))")
                                    .font(.system(size: 11, design: .monospaced))
                                    .foregroundColor(Color(hex: "#00BFFF"))
                            }
                        }
                        .padding(14)
                        .background(Color(hex: "#161B22"))
                        .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color(hex: "#30363D"), lineWidth: 1))
                        .cornerRadius(10)
                        .padding(.horizontal)

                        // ================= 6. EXIT & WIPE SLOTS =================
                        Button(action: {
                            dismissKeyboard()
                            emptySlotsAndExit()
                        }) {
                            HStack {
                                Image(systemName: "door.right.hand.open")
                                Text("🚪 Exit RATT (Wipe All Slots on Exit)")
                            }
                            .font(.system(size: 12, weight: .bold))
                            .foregroundColor(Color(hex: "#9CA3AF"))
                            .frame(maxWidth: .infinity)
                            .frame(height: 38)
                            .background(Color(hex: "#161B22"))
                            .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color(hex: "#30363D"), lineWidth: 1))
                            .cornerRadius(6)
                        }
                        .padding(.horizontal)
                        .padding(.bottom, 90)
                    }
                }

                // ================= TRANSPARENT BLACK OVERLAY ON TOP OF KEYBOARD =================
                if showPasteOverlayAboveKeyboard {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text("📋 Choose Slot to Paste:")
                                .font(.system(size: 13, weight: .heavy))
                                .foregroundColor(Color(hex: "#39FF14"))
                            Spacer()
                            Button(action: {
                                showPasteOverlayAboveKeyboard = false
                            }) {
                                Text("Close ✕")
                                    .font(.system(size: 11.5, weight: .bold))
                                    .foregroundColor(.white)
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 4)
                                    .background(Color.white.opacity(0.18))
                                    .cornerRadius(6)
                            }
                        }

                        if filledSlotsList.isEmpty {
                            Text("No slots contain data yet. Save text into a slot first.")
                                .font(.system(size: 12.5, weight: .medium))
                                .foregroundColor(.white)
                                .padding(.vertical, 8)
                        } else {
                            ScrollView(.vertical, showsIndicators: true) {
                                VStack(spacing: 6) {
                                    ForEach(filledSlotsList, id: \.0) { (sId, sText) in
                                        let sColor = PC_SLOT_COLORS[sId - 1]
                                        let isSelected = (activePasteSlot == sId)
                                        Button(action: {
                                            copySlotToIphoneClipboard(slotId: sId, alsoInsertInInputBox: true)
                                            showPasteOverlayAboveKeyboard = false
                                        }) {
                                            HStack(spacing: 8) {
                                                Text("#\(sId)")
                                                    .font(.system(size: 12, weight: .bold))
                                                    .foregroundColor(.white)
                                                    .frame(width: 34, height: 28)
                                                    .background(sColor)
                                                    .cornerRadius(5)

                                                Text(sText)
                                                    .font(.system(size: 13.5, weight: .bold))
                                                    .foregroundColor(.white)
                                                    .lineLimit(1)
                                                    .frame(maxWidth: .infinity, alignment: .leading)

                                                Text(isSelected ? "✓ ACTIVE" : "PASTE")
                                                    .font(.system(size: 10.5, weight: .heavy))
                                                    .foregroundColor(.black)
                                                    .padding(.horizontal, 9)
                                                    .padding(.vertical, 5)
                                                    .background(Color(hex: "#39FF14"))
                                                    .cornerRadius(5)
                                            }
                                            .padding(8)
                                            .background(Color.black.opacity(0.65))
                                            .overlay(RoundedRectangle(cornerRadius: 7).stroke(sColor, lineWidth: 1.5))
                                            .cornerRadius(7)
                                        }
                                        .buttonStyle(PlainButtonStyle())
                                    }
                                }
                            }
                            .frame(maxHeight: 190)
                        }
                    }
                    .padding(12)
                    .background(Color.black.opacity(0.84))
                    .overlay(
                        RoundedRectangle(cornerRadius: 12)
                            .stroke(Color(hex: "#39FF14"), lineWidth: 1.5)
                    )
                    .cornerRadius(12)
                    .padding(.horizontal, 10)
                    .padding(.bottom, 6)
                    .shadow(color: Color.black.opacity(0.6), radius: 10, x: 0, y: -3)
                }
            }
            .navigationBarHidden(true)
            .onAppear {
                _ = SecurityHardening.enforceRuntimeDefense()
                dataManager.startSyncListener(port: 49211)
                loadPreferences()
                refreshSlots()
            }
            .onReceive(autoSyncTimer) { _ in
                backgroundPollPairedPeers()
            }
            .onReceive(NotificationCenter.default.publisher(for: .slotUpdated)) { _ in
                loadPreferences()
                refreshSlots()
            }
            .onReceive(NotificationCenter.default.publisher(for: .slotCleared)) { _ in
                refreshSlots()
            }
            .onReceive(NotificationCenter.default.publisher(for: UIApplication.willTerminateNotification)) { _ in
                emptySlotsOnExit()
            }
            // ================= SETTINGS SHEET =================
            .sheet(isPresented: $showSettingsSheet) {
                NavigationView {
                    ZStack {
                        Color(hex: "#0A0D12").ignoresSafeArea()
                        ScrollView {
                            VStack(alignment: .leading, spacing: 14) {
                                // RATT Slot Picker (Auto-Returns to Apple Keyboard)
                                VStack(alignment: .leading, spacing: 8) {
                                    Text("RATT SLOT PICKER (AUTO-RETURNS TO APPLE KB)")
                                        .font(.system(size: 11, weight: .bold))
                                        .foregroundColor(Color(hex: "#39FF14"))
                                    Text("Paste from RATT slots inside WhatsApp, Messages, Notes, or Safari with 1 tap — no QWERTY keys, automatically switches back to your Apple keyboard:\n1. Tap 'Open iOS Settings' below → Keyboards → Add 'RATT Slot Picker'\n2. Enable 'Allow Full Access'\n3. In any app, tap 🌐 → tap any filled slot → text pastes & returns to Apple Keyboard!")
                                        .font(.system(size: 12))
                                        .foregroundColor(Color(hex: "#C9D1D9"))
                                    Button(action: {
                                        if let url = URL(string: UIApplication.openSettingsURLString) {
                                            UIApplication.shared.open(url)
                                        }
                                    }) {
                                        HStack {
                                            Image(systemName: "gearshape.fill")
                                            Text("Open iOS Settings (Enable RATT Slot Picker)")
                                        }
                                        .font(.system(size: 13, weight: .bold))
                                        .foregroundColor(.white)
                                        .frame(maxWidth: .infinity)
                                        .frame(height: 40)
                                        .background(Color(hex: "#238636"))
                                        .cornerRadius(8)
                                    }
                                }
                                .padding(14)
                                .background(Color(hex: "#161B22"))
                                .cornerRadius(10)

                                // Subscription Settings
                                VStack(alignment: .leading, spacing: 8) {
                                    Text("SUBSCRIPTION & PLAN")
                                        .font(.system(size: 11, weight: .bold))
                                        .foregroundColor(Color(hex: "#00BFFF"))
                                    Text("Active Plan: \(userTier.rawValue.uppercased())")
                                        .font(.system(size: 13, weight: .bold))
                                        .foregroundColor(.white)
                                    Button(action: {
                                        showSettingsSheet = false
                                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                                            showUpgradeAlert = true
                                        }
                                    }) {
                                        Text("Manage / Upgrade Plan")
                                            .font(.system(size: 13, weight: .bold))
                                            .foregroundColor(.white)
                                            .frame(maxWidth: .infinity)
                                            .frame(height: 38)
                                            .background(Color(hex: "#00BFFF"))
                                            .cornerRadius(8)
                                    }
                                }
                                .padding(14)
                                .background(Color(hex: "#161B22"))
                                .cornerRadius(10)

                                // Paired Devices Settings
                                VStack(alignment: .leading, spacing: 8) {
                                    Text("PAIRED DEVICES")
                                        .font(.system(size: 11, weight: .bold))
                                        .foregroundColor(Color(hex: "#00BFFF"))
                                    Text("This iPhone IP: \(iphoneIpAddress)")
                                        .font(.system(size: 12, design: .monospaced))
                                        .foregroundColor(Color(hex: "#39FF14"))
                                    Text("Paired PC IP: \(pcIpAddress.isEmpty ? "None" : pcIpAddress)")
                                        .font(.system(size: 12, design: .monospaced))
                                        .foregroundColor(.white)
                                    Text("Paired Android IP: \(androidIpAddress.isEmpty ? "None" : androidIpAddress)")
                                        .font(.system(size: 12, design: .monospaced))
                                        .foregroundColor(.white)
                                    Button(action: {
                                        pcIpAddress = ""
                                        androidIpAddress = ""
                                        androidIpDraft = ""
                                        UserDefaults.standard.removeObject(forKey: "paired_pc_ip")
                                        UserDefaults.standard.removeObject(forKey: "paired_android_ip")
                                        setStatus("Reset paired devices.", ok: true)
                                    }) {
                                        Text("Reset Paired Devices")
                                            .font(.system(size: 12.5, weight: .bold))
                                            .foregroundColor(Color(hex: "#EF4444"))
                                            .frame(maxWidth: .infinity)
                                            .frame(height: 36)
                                            .background(Color(hex: "#21262D"))
                                            .cornerRadius(8)
                                    }
                                }
                                .padding(14)
                                .background(Color(hex: "#161B22"))
                                .cornerRadius(10)
                            }
                            .padding()
                        }
                    }
                    .navigationTitle("RATT Settings")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .navigationBarTrailing) {
                            Button("Done") { showSettingsSheet = false }
                        }
                    }
                }
            }
            // ================= HELP SHEET (INCLUDES iOS 15+ COMPATIBILITY INFO ONLY HERE) =================
            .sheet(isPresented: $showHelpSheet) {
                NavigationView {
                    ZStack {
                        Color(hex: "#0A0D12").ignoresSafeArea()
                        ScrollView {
                            VStack(alignment: .leading, spacing: 14) {
                                VStack(alignment: .leading, spacing: 6) {
                                    Text("COMPATIBILITY")
                                        .font(.system(size: 11, weight: .bold))
                                        .foregroundColor(Color(hex: "#39FF14"))
                                    Text("RATT v2 for iOS is compatible with iOS 15 and newer across all supported iPhone and iPad models.")
                                        .font(.system(size: 13))
                                        .foregroundColor(.white)
                                }
                                .padding(14)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(Color(hex: "#161B22"))
                                .cornerRadius(10)

                                VStack(alignment: .leading, spacing: 6) {
                                    Text("HOW TO PAIR WITH QR CODE (PC, ANDROID & iOS)")
                                        .font(.system(size: 11, weight: .bold))
                                        .foregroundColor(Color(hex: "#00BFFF"))
                                    Text("1. Make sure both devices are on the same Wi-Fi network (or Personal Hotspot).\n2. On the other device (RATT PC or RATT Android), open its QR Code.\n3. On RATT iOS, tap 'Scan QR Code' and point your camera at the QR Code.\n4. Or tap 'Show My QR' on iPhone and scan it from RATT Android.")
                                        .font(.system(size: 12.5))
                                        .foregroundColor(Color(hex: "#C9D1D9"))
                                }
                                .padding(14)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(Color(hex: "#161B22"))
                                .cornerRadius(10)

                                VStack(alignment: .leading, spacing: 6) {
                                    Text("HOW TO PASTE FROM ANY SLOT")
                                        .font(.system(size: 11, weight: .bold))
                                        .foregroundColor(Color(hex: "#00BFFF"))
                                    Text("• In Any App (RATT Slot Picker): Enable 'RATT Slot Picker' in iOS Keyboards with Allow Full Access. Tap 🌐, tap any slot to paste immediately — it auto-returns to your Apple Keyboard!\n• Or via Back Tap / Shortcuts: Add 'Paste from RATT' in the Shortcuts app and assign it to Back Tap.")
                                        .font(.system(size: 12.5))
                                        .foregroundColor(Color(hex: "#C9D1D9"))
                                }
                                .padding(14)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(Color(hex: "#161B22"))
                                .cornerRadius(10)

                                VStack(alignment: .leading, spacing: 6) {
                                    Text("ZERO-KNOWLEDGE SECURITY")
                                        .font(.system(size: 11, weight: .bold))
                                        .foregroundColor(Color(hex: "#39FF14"))
                                    Text("All slots are encrypted locally using AES-256-GCM. Zero cloud tracking — synchronization happens strictly over your local Wi-Fi network.")
                                        .font(.system(size: 12.5))
                                        .foregroundColor(Color(hex: "#C9D1D9"))
                                }
                                .padding(14)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(Color(hex: "#161B22"))
                                .cornerRadius(10)
                            }
                            .padding()
                        }
                    }
                    .navigationTitle("RATT Help")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .navigationBarTrailing) {
                            Button("Done") { showHelpSheet = false }
                        }
                    }
                }
            }
            // ================= SHOW MY QR CODE SHEET =================
            .sheet(isPresented: $showMyQRSheet) {
                let payload = RattQRCodeHelper.buildPairingPayload(
                    ip: iphoneIpAddress,
                    token: dataManager.getOrCreateSyncToken(),
                    port: 49211
                )
                NavigationView {
                    ZStack {
                        Color(hex: "#0A0D12").ignoresSafeArea()
                        VStack(spacing: 16) {
                            Text("Scan this QR code from RATT Android or RATT PC")
                                .font(.system(size: 14, weight: .bold))
                                .foregroundColor(.white)
                                .multilineTextAlignment(.center)

                            if let qrImg = RattQRCodeHelper.generateQRImage(from: payload) {
                                Image(uiImage: qrImg)
                                    .interpolation(.none)
                                    .resizable()
                                    .scaledToFit()
                                    .frame(width: 240, height: 240)
                                    .padding(16)
                                    .background(Color.white)
                                    .cornerRadius(14)
                            }

                            Text("iPhone IP: \(iphoneIpAddress)  •  Port: 49211")
                                .font(.system(size: 13, weight: .bold, design: .monospaced))
                                .foregroundColor(Color(hex: "#39FF14"))

                            Text("Ensure both devices are connected to the same Wi-Fi or Personal Hotspot.")
                                .font(.system(size: 11.5))
                                .foregroundColor(Color(hex: "#8B949E"))
                                .multilineTextAlignment(.center)
                                .padding(.horizontal)
                        }
                        .padding()
                    }
                    .navigationTitle("My RATT QR Code")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .navigationBarTrailing) {
                            Button("Done") { showMyQRSheet = false }
                        }
                    }
                }
            }
            // ================= SCAN QR CODE SHEET =================
            .sheet(isPresented: $showQRScannerSheet) {
                QRScannerSheet(
                    onCodeScanned: { scanned in
                        showQRScannerSheet = false
                        handleScannedQRCode(scanned)
                    },
                    onCancel: {
                        showQRScannerSheet = false
                    }
                )
            }
            // ================= LOSSLESS FILE / MEDIA PICKER SHEET =================
            .sheet(isPresented: $showFilePickerSheet) {
                DocumentFilePicker(
                    onPicked: { url in
                        showFilePickerSheet = false
                        sendPickedFileLosslessly(url: url)
                    },
                    onCancel: {
                        showFilePickerSheet = false
                    }
                )
            }
            // ================= SHARE / OPEN LOSSLESS FILE SHEET =================
            .sheet(isPresented: $showShareFileSheet) {
                if let url = shareFileURL {
                    FileShareSheet(fileURL: url)
                }
            }
            .alert("⭐ RATT Subscription & Licensing", isPresented: $showUpgradeAlert) {
                Button("Basic (Free) - 10 Slots (Text/Links/Images/SVG)") {
                    userTier = .basic
                    store.setUserTier("basic")
                    refreshSlots()
                }
                Button("Upgrade to Premium ($0.99/mo)") {
                    userTier = .premium
                    store.setUserTier("premium")
                    refreshSlots()
                }
                Button("Upgrade to Enterprise ($2.99/mo)") {
                    userTier = .enterprise
                    store.setUserTier("enterprise")
                    refreshSlots()
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text(upgradeReason.isEmpty ? "Current Plan: \(userTier.rawValue.uppercased())" : upgradeReason)
            }
        }
        .navigationViewStyle(StackNavigationViewStyle())
    }

    // ================= SUB-VIEWS =================

    @ViewBuilder
    private func slotRowCard(slotId: Int) -> some View {
        let content = slotPreviews[slotId]
        let hasData = content != nil && !content!.isEmpty
        let isSelectedForPaste = (activePasteSlot == slotId) && hasData
        let slotColor = PC_SLOT_COLORS[slotId - 1]

        HStack(spacing: 6) {
            RoundedRectangle(cornerRadius: 2)
                .fill(hasData ? slotColor : Color(hex: "#21262D"))
                .frame(width: 4, height: 28)

            Text("#\(slotId)")
                .font(.system(size: 11.5, weight: .bold))
                .foregroundColor(hasData ? .white : slotColor)
                .frame(width: 30, height: 24)
                .background(hasData ? slotColor : Color(hex: "#161B22"))
                .overlay(RoundedRectangle(cornerRadius: 4).stroke(slotColor, lineWidth: 1))
                .cornerRadius(4)

            if hasData {
                Text(content!)
                    .font(.system(size: 12.5, weight: .bold))
                    .foregroundColor(.white)
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                    .onTapGesture {
                        copySlotToIphoneClipboard(slotId: slotId, alsoInsertInInputBox: true)
                    }
            } else {
                Text("Slot \(slotId): [Empty]")
                    .font(.system(size: 12.5))
                    .foregroundColor(Color(hex: "#6E7681"))
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }

            if hasData {
                if let fUrl = dataManager.slotFileURL(id: slotId) {
                    Button(action: {
                        shareFileURL = fUrl
                        showShareFileSheet = true
                    }) {
                        Text("Open")
                            .font(.system(size: 10.5, weight: .bold))
                            .foregroundColor(.white)
                            .padding(.horizontal, 8)
                            .frame(height: 30)
                            .background(Color(hex: "#7C3AED"))
                            .cornerRadius(4)
                    }
                    .buttonStyle(PlainButtonStyle())
                }
                Button(action: {
                    copySlotToIphoneClipboard(slotId: slotId, alsoInsertInInputBox: true)
                }) {
                    Text(isSelectedForPaste ? "✓ Active" : "Paste")
                        .font(.system(size: 10.5, weight: .bold))
                        .foregroundColor(isSelectedForPaste ? .black : .white)
                        .padding(.horizontal, 8)
                        .frame(height: 30)
                        .background(isSelectedForPaste ? Color(hex: "#39FF14") : Color(hex: "#00BFFF"))
                        .cornerRadius(4)
                }
                .buttonStyle(PlainButtonStyle())
            }

            Button(action: {
                saveClipboardToSlot(slotId: slotId)
            }) {
                Text("Save")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundColor(Color(hex: "#C9D1D9"))
                    .padding(.horizontal, 8)
                    .frame(height: 30)
                    .background(Color(hex: "#21262D"))
                    .cornerRadius(4)
            }
            .buttonStyle(PlainButtonStyle())

            Button(action: {
                clearSlot(slotId: slotId)
            }) {
                Text("X")
                    .font(.system(size: 11.5, weight: .heavy))
                    .foregroundColor(.white)
                    .frame(width: 30, height: 30)
                    .background(hasData ? Color(hex: "#EF4444") : Color(hex: "#21262D"))
                    .cornerRadius(4)
            }
            .buttonStyle(PlainButtonStyle())
        }
        .padding(8)
        .background(isSelectedForPaste ? Color(hex: "#143828") : (hasData ? Color(hex: "#10241B") : Color(hex: "#12161C")))
        .overlay(
            RoundedRectangle(cornerRadius: 8)
                .stroke(isSelectedForPaste ? Color(hex: "#39FF14") : (hasData ? slotColor : Color(hex: "#21262D")), lineWidth: (isSelectedForPaste || hasData) ? 2 : 1)
        )
        .cornerRadius(8)
    }

    // ================= ACTIONS =================

    private func setStatus(_ msg: String, ok: Bool) {
        statusMessage = msg
        statusIsSuccess = ok
    }

    private func sendPickedFileLosslessly(url: URL) {
        let targetSlot = (1...10).first(where: { slotPreviews[$0] == nil }) ?? 1
        let peers = allPairedIps
        guard !peers.isEmpty else {
            let accessed = url.startAccessingSecurityScopedResource()
            defer { if accessed { url.stopAccessingSecurityScopedResource() } }
            let localDest = dataManager.rattFilesDirectory().appendingPathComponent("slot_\(targetSlot)_\(url.lastPathComponent)")
            try? FileManager.default.removeItem(at: localDest)
            try? FileManager.default.copyItem(at: url, to: localDest)
            UserDefaults.standard.set(localDest.path, forKey: "slot_filepath_\(targetSlot)")
            dataManager.markSlotFilled(targetSlot)
            _ = dataManager.saveSlot(id: targetSlot, content: "📎 \(url.lastPathComponent) (Saved Locally)", kind: "files", fileName: url.lastPathComponent)
            refreshSlots()
            setStatus("📎 Saved \(url.lastPathComponent) in Slot #\(targetSlot). Pair with PC or Android to sync!", ok: true)
            return
        }
        setStatus("📤 Streaming lossless \(url.lastPathComponent) to \(peers.joined(separator: ", "))...", ok: true)
        for targetIp in peers {
            dataManager.streamFileToPeer(targetIp: targetIp, slotId: targetSlot, fileURL: url) { ok, msg in
                self.refreshSlots()
                self.setStatus(msg, ok: ok)
            }
        }
    }

    private func handleScannedQRCode(_ rawCode: String) {
        let trimmed = rawCode.trimmingCharacters(in: .whitespacesAndNewlines)
        if let data = trimmed.data(using: .utf8),
           let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let ip = (json["ip"] as? String) ?? (json["host"] as? String), !ip.isEmpty {
            if let tok = (json["token"] as? String) ?? (json["sync_token"] as? String), !tok.isEmpty {
                dataManager.setSyncToken(tok)
            }
            let dev = (json["device"] as? String ?? "Device")
            if dev.uppercased() == "PC" {
                pcIpAddress = ip
                UserDefaults.standard.set(ip, forKey: "paired_pc_ip")
            } else {
                androidIpAddress = ip
                androidIpDraft = ip
                UserDefaults.standard.set(ip, forKey: "paired_android_ip")
            }
            syncWithRemoteDevice(targetIp: ip, platformLabel: dev)
            return
        }
        // Fallback if QR only contains an IP string
        if trimmed.contains(".") && trimmed.count <= 20 {
            androidIpAddress = trimmed
            androidIpDraft = trimmed
            UserDefaults.standard.set(trimmed, forKey: "paired_android_ip")
            syncWithRemoteDevice(targetIp: trimmed, platformLabel: "Device")
        } else {
            setStatus("⚠️ Unrecognized QR code. Scan a RATT QR code from PC or Android.", ok: false)
        }
    }

    private func loadPreferences() {
        self.pcIpAddress = UserDefaults.standard.string(forKey: "paired_pc_ip") ?? ""
        self.androidIpAddress = UserDefaults.standard.string(forKey: "paired_android_ip") ?? ""
        if self.androidIpDraft.isEmpty && !self.androidIpAddress.isEmpty {
            self.androidIpDraft = self.androidIpAddress
        }
        self.iphoneIpAddress = dataManager.getDeviceIpAddress()
        self.userTier = RattUserTier(rawValue: store.getUserTier()) ?? .basic
        self.activePasteSlot = UserDefaults.standard.integer(forKey: "ratt_active_paste_slot")
    }

    private func refreshSlots() {
        var loaded: [Int: String] = [:]
        for s in 1...10 {
            if let txt = store.decryptSlot(s), !txt.isEmpty {
                loaded[s] = txt
            } else if let groupTxt = dataManager.loadSlot(id: s)?.content, !groupTxt.isEmpty {
                loaded[s] = groupTxt
            }
        }
        slotPreviews = loaded
        if activePasteSlot > 0 && loaded[activePasteSlot] == nil {
            activePasteSlot = 0
            UserDefaults.standard.set(0, forKey: "ratt_active_paste_slot")
        }
        let activeTxt = (activePasteSlot > 0) ? (loaded[activePasteSlot] ?? "") : ""
        dataManager.syncPasteboardCarrier(activeSlotId: activePasteSlot, explicitActiveText: activeTxt)
    }

    private func saveTextToSlot(slotId: Int, text: String) {
        let okStore = store.encryptAndStore(slot: slotId, text: text)
        let okGroup = dataManager.saveSlot(id: slotId, content: text)
        UINotificationFeedbackGenerator().notificationOccurred(.success)

        if activePasteSlot == 0 {
            activePasteSlot = slotId
            UserDefaults.standard.set(slotId, forKey: "ratt_active_paste_slot")
        }
        sendSlotToAllPairedPeers(slotId: slotId, text: text)
        refreshSlots()
        if okStore || okGroup {
            setStatus("✅ Saved to Slot #\(slotId)!", ok: true)
        } else {
            setStatus("⚠️ Security Guard blocked unsafe link or script in Slot #\(slotId).", ok: false)
        }
    }

    private func copySlotToIphoneClipboard(slotId: Int, alsoInsertInInputBox: Bool = false) {
        let txt = slotPreviews[slotId] ?? store.decryptSlot(slotId) ?? dataManager.loadSlot(id: slotId)?.content ?? ""
        guard !txt.isEmpty else {
            setStatus("Slot #\(slotId) is empty. Save text into Slot #\(slotId) first.", ok: false)
            return
        }
        activePasteSlot = slotId
        UserDefaults.standard.set(slotId, forKey: "ratt_active_paste_slot")
        if alsoInsertInInputBox {
            directInputText = txt
        }
        dataManager.syncPasteboardCarrier(activeSlotId: slotId, explicitActiveText: txt)
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        setStatus("📋 Selected Slot #\(slotId) (\"\(txt.prefix(24))\") for Paste!", ok: true)
    }

    private func saveClipboardToSlot(slotId: Int) {
        let typed = directInputText.trimmingCharacters(in: .whitespacesAndNewlines)
        if !typed.isEmpty {
            saveTextToSlot(slotId: slotId, text: typed)
            directInputText = ""
            return
        }
        if let clip = UIPasteboard.general.string, !clip.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            saveTextToSlot(slotId: slotId, text: clip)
        } else {
            setStatus("Type text in the box first, then tap Save to Slot.", ok: false)
        }
    }

    private func clearSlot(slotId: Int) {
        slotPreviews.removeValue(forKey: slotId)
        if activePasteSlot == slotId {
            activePasteSlot = 0
            UserDefaults.standard.set(0, forKey: "ratt_active_paste_slot")
        }
        store.clearSlot(slotId)
        dataManager.clearSlot(id: slotId)
        UINotificationFeedbackGenerator().notificationOccurred(.warning)
        sendClearSlotToAllPairedPeers(slotId: slotId)
        refreshSlots()
        setStatus("🗑️ Cleared Slot #\(slotId)", ok: true)
    }

    private func clearAllSlots() {
        slotPreviews.removeAll()
        activePasteSlot = 0
        UserDefaults.standard.set(0, forKey: "ratt_active_paste_slot")
        store.clearAllSlots()
        dataManager.clearAllSlots()
        sendClearAllToAllPairedPeers()
        refreshSlots()
        setStatus("🗑️ Cleared all 10 slots", ok: true)
    }

    private func emptySlotsOnExit() {
        slotPreviews.removeAll()
        activePasteSlot = 0
        dataManager.exitAndWipeAllSlots()
        store.exitAndWipeAllSlots()
    }

    private func emptySlotsAndExit() {
        sendClearAllToAllPairedPeers()
        emptySlotsOnExit()
        setStatus("🔒 All 10 slots securely wiped.", ok: true)
    }

    // ================= UNIFIED WI-FI PAIRING & SYNC (ANDROID PORT 49210 & PC PORT 49211) =================

    private var allPairedIps: [String] {
        var ips: [String] = []
        if !pcIpAddress.isEmpty { ips.append(pcIpAddress) }
        if !androidIpAddress.isEmpty && !ips.contains(androidIpAddress) { ips.append(androidIpAddress) }
        return ips
    }

    private func sendSlotToAllPairedPeers(slotId: Int, text: String) {
        let token = dataManager.getOrCreateSyncToken()
        for ip in allPairedIps {
            for port in [49210, 49211] {
                guard let url = URL(string: "http://\(ip):\(port)/sync_slot") else { continue }
                var req = URLRequest(url: url)
                req.httpMethod = "POST"
                req.timeoutInterval = 2.5
                req.setValue("application/json", forHTTPHeaderField: "Content-Type")
                req.setValue(token, forHTTPHeaderField: "X-RATT-Token")
                let payload: [String: Any] = [
                    "action": text.isEmpty ? "CLEAR_SLOT" : "SYNC_FROM_IOS",
                    "slot_id": slotId,
                    "content": text,
                    "timestamp": Int(Date().timeIntervalSince1970),
                    "nonce": UUID().uuidString
                ]
                req.httpBody = dataManager.encryptLanPayload(payload)
                URLSession.shared.dataTask(with: req).resume()
            }
        }
    }

    private func sendClearSlotToAllPairedPeers(slotId: Int) {
        let token = dataManager.getOrCreateSyncToken()
        for ip in allPairedIps {
            for port in [49210, 49211] {
                guard let url = URL(string: "http://\(ip):\(port)/sync_slot") else { continue }
                var req = URLRequest(url: url)
                req.httpMethod = "POST"
                req.timeoutInterval = 2.0
                req.setValue("application/json", forHTTPHeaderField: "Content-Type")
                req.setValue(token, forHTTPHeaderField: "X-RATT-Token")
                let payload: [String: Any] = [
                    "action": "CLEAR_SLOT",
                    "slot_id": slotId,
                    "content": "",
                    "timestamp": Int(Date().timeIntervalSince1970),
                    "nonce": UUID().uuidString
                ]
                req.httpBody = dataManager.encryptLanPayload(payload)
                URLSession.shared.dataTask(with: req).resume()
            }
        }
    }

    private func sendClearAllToAllPairedPeers() {
        let token = dataManager.getOrCreateSyncToken()
        for ip in allPairedIps {
            for port in [49210, 49211] {
                guard let url = URL(string: "http://\(ip):\(port)/sync_slot") else { continue }
                var req = URLRequest(url: url)
                req.httpMethod = "POST"
                req.timeoutInterval = 2.0
                req.setValue("application/json", forHTTPHeaderField: "Content-Type")
                req.setValue(token, forHTTPHeaderField: "X-RATT-Token")
                let payload: [String: Any] = [
                    "action": "CLEAR_ALL",
                    "content": "",
                    "timestamp": Int(Date().timeIntervalSince1970),
                    "nonce": UUID().uuidString
                ]
                req.httpBody = dataManager.encryptLanPayload(payload)
                URLSession.shared.dataTask(with: req).resume()
            }
        }
    }

    private func syncWithRemoteDevice(targetIp: String, platformLabel: String) {
        setStatus("🔄 Connecting to \(platformLabel) (\(targetIp))...", ok: true)
        let myIp = dataManager.getDeviceIpAddress()
        let token = dataManager.getOrCreateSyncToken()
        let group = DispatchGroup()
        var succeeded = false
        var pulledCount = 0
        var lastErrorMsg = ""

        // 1. /pair handshake + pull on both 49210 and 49211
        for port in [49210, 49211] {
            guard let pairUrl = URL(string: "http://\(targetIp):\(port)/pair") else { continue }
            group.enter()
            var req = URLRequest(url: pairUrl)
            req.httpMethod = "POST"
            req.timeoutInterval = 3.5
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.setValue(token, forHTTPHeaderField: "X-RATT-Token")
            let payload: [String: Any] = [
                "action": "PAIR",
                "device": "iOS",
                "phone_ip": myIp,
                "sync_token": token,
                "timestamp": Int(Date().timeIntervalSince1970),
                "nonce": UUID().uuidString
            ]
            req.httpBody = try? JSONSerialization.data(withJSONObject: payload)
            URLSession.shared.dataTask(with: req) { data, resp, err in
                defer { group.leave() }
                if let err = err {
                    lastErrorMsg = err.localizedDescription
                    return
                }
                guard let httpResp = resp as? HTTPURLResponse, (200...299).contains(httpResp.statusCode) else {
                    return
                }
                succeeded = true
                if let data = data,
                   let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                    if let remoteTok = json["sync_token"] as? String, !remoteTok.isEmpty {
                        self.dataManager.setSyncToken(remoteTok)
                    }
                    if let slots = json["slots"] as? [String: String] {
                        for (k, v) in slots {
                            if let sId = Int(k), (1...10).contains(sId), !v.isEmpty {
                                _ = self.store.encryptAndStore(slot: sId, text: v)
                                _ = self.dataManager.saveSlot(id: sId, content: v)
                                pulledCount += 1
                            }
                        }
                    }
                }
            }.resume()
        }

        // 2. Push all filled iPhone slots (stream real binary files/videos via /sync_file, E2EE text via /sync_slot)
        var pushedCount = 0
        for s in 1...10 {
            if let fileURL = dataManager.slotFileURL(id: s) {
                pushedCount += 1
                dataManager.streamFileToPeer(targetIp: targetIp, slotId: s, fileURL: fileURL) { _, _ in }
                continue
            }
            if let text = slotPreviews[s] ?? store.decryptSlot(s), !text.isEmpty {
                pushedCount += 1
                for port in [49210, 49211] {
                    if let url = URL(string: "http://\(targetIp):\(port)/sync_slot") {
                        var req = URLRequest(url: url)
                        req.httpMethod = "POST"
                        req.timeoutInterval = 3.0
                        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
                        req.setValue(token, forHTTPHeaderField: "X-RATT-Token")
                        let payload: [String: Any] = [
                            "action": "SYNC_FROM_IOS",
                            "slot_id": s,
                            "content": text,
                            "timestamp": Int(Date().timeIntervalSince1970),
                            "nonce": UUID().uuidString
                        ]
                        req.httpBody = dataManager.encryptLanPayload(payload)
                        URLSession.shared.dataTask(with: req).resume()
                    }
                }
            }
        }

        group.notify(queue: .main) {
            self.refreshSlots()
            if succeeded {
                self.setStatus("✅ Connected & Synced with \(platformLabel) (\(targetIp)): Pushed \(pushedCount), Pulled \(pulledCount) slot(s)!", ok: true)
            } else {
                let detail = lastErrorMsg.isEmpty ? "No response on port 49210/49211" : lastErrorMsg
                self.setStatus("⚠️ Could not reach \(platformLabel) at \(targetIp) (\(detail)). Check same Wi-Fi/Hotspot & Local Network permission.", ok: false)
            }
        }
    }

    private func backgroundPollPairedPeers() {
        let ips = allPairedIps
        guard !ips.isEmpty else { return }
        let token = dataManager.getOrCreateSyncToken()
        for ip in ips {
            for port in [49210, 49211] {
                guard let url = URL(string: "http://\(ip):\(port)/get_all_slots") else { continue }
                var req = URLRequest(url: url)
                req.httpMethod = "GET"
                req.timeoutInterval = 1.5
                req.setValue(token, forHTTPHeaderField: "X-RATT-Token")
                URLSession.shared.dataTask(with: req) { data, resp, _ in
                    guard let httpResp = resp as? HTTPURLResponse, httpResp.statusCode == 200,
                          let data = data else {
                        return
                    }
                    let json: [String: Any]
                    if let decrypted = self.dataManager.decryptLanPayload(data) {
                        json = decrypted
                    } else if let plain = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                              (plain["alg"] as? String) != "AES-256-GCM" {
                        json = plain
                    } else {
                        return
                    }
                    guard let slots = json["slots"] as? [String: String] else {
                        return
                    }
                    var changed = false
                    var remoteCleared = Set<Int>()
                    if let clearedArr = json["cleared_slots"] as? [Int] {
                        for cId in clearedArr where (1...10).contains(cId) {
                            remoteCleared.insert(cId)
                            let existing = self.store.decryptSlot(cId) ?? self.dataManager.loadSlot(id: cId)?.content ?? ""
                            if !existing.isEmpty {
                                self.store.clearSlot(cId)
                                self.dataManager.clearSlot(id: cId)
                                changed = true
                            }
                        }
                    }
                    for (k, v) in slots {
                        if let sId = Int(k), (1...10).contains(sId), !v.isEmpty,
                           !remoteCleared.contains(sId), !self.dataManager.isSlotCleared(sId) {
                            let existing = self.store.decryptSlot(sId) ?? self.dataManager.loadSlot(id: sId)?.content ?? ""
                            if existing != v {
                                _ = self.store.encryptAndStore(slot: sId, text: v)
                                _ = self.dataManager.saveSlot(id: sId, content: v)
                                changed = true
                            }
                        }
                    }
                    if changed {
                        DispatchQueue.main.async {
                            self.refreshSlots()
                        }
                    }
                }.resume()
            }
        }
    }
}
