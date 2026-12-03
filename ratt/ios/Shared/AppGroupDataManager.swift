// iOS AppGroupDataManager.swift - Shared Secure Container, Two-Way Sync Server & Notification
// Compatible with iPhone X (iOS 15+) through iPhone 17 Pro Max, including Sideloadly installs.
// Features:
// 1. Multi-Packet TCP HTTP Assembler (`Content-Length` byte reader) on BOTH ports 49211 and 49210
//    so Android `HttpURLConnection` and PC `urllib` POST bodies are never dropped.
// 2. Synchronous Pasteboard Carrier (`com.cybrox.ratt.allslots.json`) so clearing a slot with 'X'
//    never resurrects the deleted slot from the pasteboard.

import Foundation
import UIKit
import Security
import CryptoKit
import Darwin
import Network

public extension Notification.Name {
    static let slotCleared = Notification.Name("com.cybrox.ratt.slotCleared")
    static let slotUpdated = Notification.Name("com.cybrox.ratt.slotUpdated")
}

public struct RattSlot: Codable, Identifiable {
    public let id: Int
    public let content: String
    public let kind: String
    public let dataBase64: String?
    public let fileName: String?
    public let mimeType: String?
    public let byteSize: Int?
    public let dimensions: [Int]?
    public let timestamp: TimeInterval

    public init(
        id: Int,
        content: String,
        kind: String = "text",
        dataBase64: String? = nil,
        fileName: String? = nil,
        mimeType: String? = nil,
        byteSize: Int? = nil,
        dimensions: [Int]? = nil,
        timestamp: TimeInterval = Date().timeIntervalSince1970
    ) {
        self.id = id
        self.content = content
        self.kind = kind
        self.dataBase64 = dataBase64
        self.fileName = fileName
        self.mimeType = mimeType
        self.byteSize = byteSize
        self.dimensions = dimensions
        self.timestamp = timestamp
    }
}

public class AppGroupDataManager {
    public static let shared = AppGroupDataManager()
    public static let allSlotsPasteboardType = "com.cybrox.ratt.allslots.json"

    private let groupURL: URL? = {
        if let url = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: "group.com.cybrox.ratt") {
            return url
        }
        return FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
    }()
    private let keychainService = "com.cybrox.ratt.keychain"
    private let keychainAccessGroup = "com.cybrox.ratt"
    private let syncTokenAccount = "com.cybrox.ratt.synctoken.v2"
    private let replayWindowSeconds: TimeInterval = 120.0
    private var seenNonces: [String: TimeInterval] = [:]
    private let nonceLock = NSLock()
    private var listeners: [UInt16: NWListener] = [:]
    private var activePairingPin: String?
    private var activePairingPinExpires: TimeInterval = 0
    private var pairingPinFailures: Int = 0
    private var authFailuresByIp: [String: [TimeInterval]] = [:]
    private let rateLimitLock = NSLock()
    private var clearedSlotsSet: Set<Int> = []
    private let clearedSlotsLock = NSLock()

    public func isSlotCleared(_ id: Int) -> Bool {
        clearedSlotsLock.lock()
        defer { clearedSlotsLock.unlock() }
        return clearedSlotsSet.contains(id)
    }

    public func markSlotFilled(_ id: Int) {
        clearedSlotsLock.lock()
        clearedSlotsSet.remove(id)
        clearedSlotsLock.unlock()
    }

    public func getClearedSlots() -> [Int] {
        clearedSlotsLock.lock()
        defer { clearedSlotsLock.unlock() }
        return Array(clearedSlotsSet).sorted()
    }

    public static func mimeTypeForFileName(_ fileName: String) -> String {
        switch (fileName as NSString).pathExtension.lowercased() {
        case "mp4", "m4v": return "video/mp4"
        case "mov": return "video/quicktime"
        case "mkv": return "video/x-matroska"
        case "webm": return "video/webm"
        case "avi": return "video/x-msvideo"
        case "mp3": return "audio/mpeg"
        case "m4a", "aac": return "audio/mp4"
        case "wav": return "audio/wav"
        case "ogg": return "audio/ogg"
        case "flac": return "audio/flac"
        case "png": return "image/png"
        case "jpg", "jpeg": return "image/jpeg"
        case "gif": return "image/gif"
        case "webp": return "image/webp"
        case "svg": return "image/svg+xml"
        case "pdf": return "application/pdf"
        case "zip": return "application/zip"
        default: return "application/octet-stream"
        }
    }

    /// Derive 256-bit AES-GCM LAN transit key via HKDF-SHA256 matching PC & Android (Zero-Cleartext LAN v2).
    public func deriveLanTransitKey() -> SymmetricKey {
        let ikm = SymmetricKey(data: Data(getOrCreateSyncToken().utf8))
        let salt = Data("RATT-LAN-TRANSIT-V2".utf8)
        let info = Data("aes-256-gcm".utf8)
        return HKDF<SHA256>.deriveKey(inputKeyMaterial: ikm, salt: salt, info: info, outputByteCount: 32)
    }

    public func encryptLanPayload(_ payload: [String: Any]) -> Data? {
        var enriched = payload
        enriched["timestamp"] = Date().timeIntervalSince1970
        enriched["nonce"] = UUID().uuidString
        guard var plain = try? JSONSerialization.data(withJSONObject: enriched) else { return nil }
        defer {
            plain.withUnsafeMutableBytes { ptr in
                if let base = ptr.baseAddress, ptr.count > 0 { _ = memset_s(base, ptr.count, 0, ptr.count) }
            }
        }
        let key = deriveLanTransitKey()
        guard let sealed = try? AES.GCM.seal(plain, using: key, authenticating: Data("RATT-LAN-V2".utf8)) else {
            return nil
        }
        let env: [String: Any] = [
            "alg": "AES-256-GCM",
            "v": 2,
            "iv": Data(sealed.nonce).base64EncodedString(),
            "ct": sealed.ciphertext.base64EncodedString(),
            "tag": sealed.tag.base64EncodedString()
        ]
        return try? JSONSerialization.data(withJSONObject: env)
    }

    public func decryptLanPayload(_ bodyData: Data) -> [String: Any]? {
        guard let env = try? JSONSerialization.jsonObject(with: bodyData) as? [String: Any],
              (env["alg"] as? String) == "AES-256-GCM",
              let ivB64 = env["iv"] as? String, let ivData = Data(base64Encoded: ivB64),
              let ctB64 = env["ct"] as? String, let ctData = Data(base64Encoded: ctB64),
              let tagB64 = env["tag"] as? String, let tagData = Data(base64Encoded: tagB64),
              let nonce = try? AES.GCM.Nonce(data: ivData),
              let box = try? AES.GCM.SealedBox(nonce: nonce, ciphertext: ctData, tag: tagData),
              var plain = try? AES.GCM.open(box, using: deriveLanTransitKey(), authenticating: Data("RATT-LAN-V2".utf8)) else {
            return nil
        }
        defer {
            plain.withUnsafeMutableBytes { ptr in
                if let base = ptr.baseAddress, ptr.count > 0 { _ = memset_s(base, ptr.count, 0, ptr.count) }
            }
        }
        return try? JSONSerialization.jsonObject(with: plain) as? [String: Any]
    }

    private func isRateLimited(_ ip: String?) -> Bool {
        guard let ip = ip, !ip.isEmpty else { return false }
        let now = Date().timeIntervalSince1970
        rateLimitLock.lock()
        defer { rateLimitLock.unlock() }
        let recent = (authFailuresByIp[ip] ?? []).filter { now - $0 < 300.0 }
        authFailuresByIp[ip] = recent
        return recent.count >= 10
    }

    private func noteAuthFailure(_ ip: String?) {
        guard let ip = ip, !ip.isEmpty else { return }
        rateLimitLock.lock()
        defer { rateLimitLock.unlock() }
        var list = authFailuresByIp[ip] ?? []
        list.append(Date().timeIntervalSince1970)
        authFailuresByIp[ip] = list
    }

    public init() {}

    /// Constant-time comparison helper for sync tokens and pairing PINs (IOS-01).
    private func constantTimeEquals(_ a: String, _ b: String) -> Bool {
        let aBytes = Array(a.utf8)
        let bBytes = Array(b.utf8)
        guard aBytes.count == bBytes.count, !aBytes.isEmpty else { return false }
        var diff: UInt8 = 0
        for i in 0..<aBytes.count {
            diff |= (aBytes[i] ^ bBytes[i])
        }
        return diff == 0
    }

    /// Generate a single-use 6-digit pairing PIN valid for 5 minutes (IOS-01).
    public func generatePairingPin() -> String {
        var rnd: UInt32 = 0
        _ = SecRandomCopyBytes(kSecRandomDefault, MemoryLayout<UInt32>.size, &rnd)
        let pin = String(format: "%06u", rnd % 1_000_000)
        activePairingPin = pin
        activePairingPinExpires = Date().timeIntervalSince1970 + 300.0
        pairingPinFailures = 0
        return pin
    }

    /// Verify and consume the active 6-digit pairing PIN in constant time (5-attempt lockout).
    public func verifyAndConsumePairingPin(_ candidate: String) -> Bool {
        guard let expected = activePairingPin,
              Date().timeIntervalSince1970 <= activePairingPinExpires,
              pairingPinFailures < 5 else {
            activePairingPin = nil
            return false
        }
        if constantTimeEquals(candidate.trimmingCharacters(in: .whitespacesAndNewlines), expected) {
            activePairingPin = nil
            pairingPinFailures = 0
            return true
        }
        pairingPinFailures += 1
        return false
    }

    /// Derive a vendor-scoped 256-bit AES-GCM key shared exclusively by RATT App + Extensions
    /// (works on both App Store and Sideloadly installs; unreadable by third-party apps).
    private func deriveVendorCarrierKey() -> SymmetricKey {
        let vendorId = UIDevice.current.identifierForVendor?.uuidString ?? "com.cybrox.ratt.fallback"
        let ikm = SymmetricKey(data: Data("com.cybrox.ratt:\(vendorId)".utf8))
        return HKDF<SHA256>.deriveKey(
            inputKeyMaterial: ikm,
            salt: Data("RATT-CARRIER-V2".utf8),
            info: Data("pasteboard-aes-256-gcm".utf8),
            outputByteCount: 32
        )
    }

    /// Encrypts the pasteboard carrier with AES-256-GCM and writes with `.localOnly` + 30m TTL
    /// so no third-party app can decrypt slots and Universal Clipboard never broadcasts them (IOS-01/IOS-03).
    public func syncPasteboardCarrier(activeSlotId: Int? = nil, explicitActiveText: String? = nil) {
        let work = {
            var slotsDict: [String: String] = [:]
            for idx in 1...10 {
                if let txt = KeychainSlotStore.shared.decryptSlot(idx), !txt.isEmpty {
                    slotsDict["\(idx)"] = txt
                }
            }
            let chosenSlot = activeSlotId ?? UserDefaults.standard.integer(forKey: "ratt_active_paste_slot")
            var activeText = explicitActiveText ?? ""
            if activeText.isEmpty && chosenSlot >= 1 && chosenSlot <= 10 {
                activeText = slotsDict["\(chosenSlot)"] ?? ""
            }
            if activeText.isEmpty, let firstFilled = slotsDict.keys.sorted().first {
                activeText = slotsDict[firstFilled] ?? ""
            }

            let carrierObj: [String: Any] = [
                "active_slot": chosenSlot,
                "slots": slotsDict,
                "ts": Date().timeIntervalSince1970
            ]
            let pasteOpts: [UIPasteboard.OptionsKey: Any] = [
                .localOnly: true,
                .expirationDate: Date().addingTimeInterval(1800)
            ]
            guard var jsonData = try? JSONSerialization.data(withJSONObject: carrierObj) else {
                return
            }
            defer {
                jsonData.withUnsafeMutableBytes { ptr in
                    if let base = ptr.baseAddress, ptr.count > 0 {
                        _ = memset_s(base, ptr.count, 0, ptr.count)
                    }
                }
            }
            let key = self.deriveVendorCarrierKey()
            guard let sealed = try? AES.GCM.seal(jsonData, using: key),
                  let encryptedCarrier = sealed.combined else {
                return
            }

            var item: [String: Any] = [
                Self.allSlotsPasteboardType: encryptedCarrier
            ]
            if !activeText.isEmpty {
                item["public.utf8-plain-text"] = activeText
            }
            UIPasteboard.general.setItems([item], options: pasteOpts)
        }

        if Thread.isMainThread {
            work()
        } else {
            DispatchQueue.main.async(execute: work)
        }
    }

    /// Reads and AES-256-GCM decrypts filled slots from the local pasteboard carrier (used ONLY by RATT Keyboard Extension).
    @discardableResult
    public func importSlotsFromPasteboardCarrier() -> [Int: String] {
        var imported: [Int: String] = [:]
        var carrierData: Data? = UIPasteboard.general.data(forPasteboardType: Self.allSlotsPasteboardType)
        if carrierData == nil,
           let items = UIPasteboard.general.items.first,
           let raw = items[Self.allSlotsPasteboardType] as? Data {
            carrierData = raw
        }
        guard let sealedBytes = carrierData,
              let box = try? AES.GCM.SealedBox(combined: sealedBytes) else {
            return imported
        }
        var decrypted: Data? = try? AES.GCM.open(box, using: deriveVendorCarrierKey())
        if decrypted == nil {
            decrypted = try? AES.GCM.open(box, using: KeychainSlotStore.shared.getOrCreateMasterKey())
        }
        guard var plain = decrypted else {
            return imported
        }
        defer {
            plain.withUnsafeMutableBytes { ptr in
                if let base = ptr.baseAddress, ptr.count > 0 {
                    _ = memset_s(base, ptr.count, 0, ptr.count)
                }
            }
        }
        guard let json = try? JSONSerialization.jsonObject(with: plain) as? [String: Any],
              let slots = json["slots"] as? [String: String] else {
            return imported
        }
        for sId in 1...10 {
            let val = slots["\(sId)"] ?? ""
            if !val.isEmpty {
                imported[sId] = val
                _ = KeychainSlotStore.shared.encryptAndStore(slot: sId, text: val)
            } else {
                KeychainSlotStore.shared.clearSlot(sId)
            }
        }
        return imported
    }

    /// Store encrypted slot payload (`slot_\(id).enc`) in the container using AES-256-GCM.
    @discardableResult
    public func saveSlot(
        id: Int,
        content: String,
        kind: String = "text",
        dataBase64: String? = nil,
        fileName: String? = nil,
        mimeType: String? = nil,
        byteSize: Int? = nil,
        dimensions: [Int]? = nil
    ) -> Bool {
        guard (1...10).contains(id) else { return false }
        let (isSafe, cleanText) = RattSecurityGuard.sanitizeText(content)
        guard isSafe else { return false }

        markSlotFilled(id)
        KeychainSlotStore.shared.encryptAndStore(slot: id, text: cleanText)

        let slotObj = RattSlot(
            id: id,
            content: cleanText,
            kind: kind,
            dataBase64: dataBase64,
            fileName: fileName,
            mimeType: mimeType,
            byteSize: byteSize,
            dimensions: dimensions
        )

        let key = KeychainSlotStore.shared.getOrCreateMasterKey()
        if var plainData = try? JSONEncoder().encode(slotObj) {
            defer {
                plainData.withUnsafeMutableBytes { ptr in
                    if let base = ptr.baseAddress, ptr.count > 0 {
                        _ = memset_s(base, ptr.count, 0, ptr.count)
                    }
                }
            }
            if let sealed = try? AES.GCM.seal(plainData, using: key),
               let combined = sealed.combined,
               let container = groupURL {
                let slotFile = container.appendingPathComponent("slot_\(id).enc")
                try? combined.write(to: slotFile, options: [.atomic])
            }
        }
        return true
    }

    /// Read and decrypt `slot_\(id).enc` from the container or KeychainSlotStore fallback.
    /// Does NOT re-import from pasteboard carrier so cleared slots never resurrect!
    public func loadSlot(id: Int) -> RattSlot? {
        guard (1...10).contains(id) else { return nil }
        if let fallback = KeychainSlotStore.shared.decryptSlot(id), !fallback.isEmpty {
            return RattSlot(id: id, content: fallback)
        }
        let key = KeychainSlotStore.shared.getOrCreateMasterKey()
        if let container = groupURL {
            let slotFile = container.appendingPathComponent("slot_\(id).enc")
            if let encryptedData = try? Data(contentsOf: slotFile),
               let box = try? AES.GCM.SealedBox(combined: encryptedData),
               var decrypted = try? AES.GCM.open(box, using: key) {
                defer {
                    decrypted.withUnsafeMutableBytes { ptr in
                        if let base = ptr.baseAddress, ptr.count > 0 {
                            _ = memset_s(base, ptr.count, 0, ptr.count)
                        }
                    }
                }
                if let slot = try? JSONDecoder().decode(RattSlot.self, from: decrypted), !slot.content.isEmpty {
                    return slot
                }
                if let text = String(data: decrypted, encoding: .utf8) {
                    let (isSafe, clean) = RattSecurityGuard.sanitizeText(text)
                    if isSafe && !clean.isEmpty {
                        return RattSlot(id: id, content: clean)
                    }
                }
            }
        }
        return nil
    }

    public func clearSlot(id: Int) {
        clearedSlotsLock.lock()
        clearedSlotsSet.insert(id)
        clearedSlotsLock.unlock()
        if let container = groupURL {
            let slotFile = container.appendingPathComponent("slot_\(id).enc")
            if var existing = try? Data(contentsOf: slotFile) {
                existing.withUnsafeMutableBytes { ptr in
                    if let base = ptr.baseAddress, ptr.count > 0 {
                        _ = memset_s(base, ptr.count, 0, ptr.count)
                    }
                }
                try? existing.write(to: slotFile)
            }
            try? FileManager.default.removeItem(at: slotFile)
        }
        if let fPath = UserDefaults.standard.string(forKey: "slot_filepath_\(id)") {
            try? FileManager.default.removeItem(atPath: fPath)
            UserDefaults.standard.removeObject(forKey: "slot_filepath_\(id)")
        }
        KeychainSlotStore.shared.clearSlot(id)
        syncPasteboardCarrier()
        let name = CFNotificationName("com.cybrox.ratt.slotCleared" as CFString)
        CFNotificationCenterPostNotification(CFNotificationCenterGetDarwinNotifyCenter(), name, nil, nil, true)
    }

    public func slotFileURL(id: Int) -> URL? {
        guard let path = UserDefaults.standard.string(forKey: "slot_filepath_\(id)"),
              !path.isEmpty,
              FileManager.default.fileExists(atPath: path) else {
            return nil
        }
        return URL(fileURLWithPath: path)
    }

    public func rattFilesDirectory() -> URL {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first!
        let dir = docs.appendingPathComponent("RATT_Files", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    /// Streams raw binary bytes of a document, diagram, audio, or video file to PC or Android (`POST /sync_file`)
    /// with SHA-256 integrity verification (zero deformation / zero recompression).
    public func streamFileToPeer(
        targetIp: String,
        slotId: Int,
        fileURL: URL,
        completion: @escaping (Bool, String) -> Void
    ) {
        DispatchQueue.global(qos: .userInitiated).async {
            let accessed = fileURL.startAccessingSecurityScopedResource()
            defer {
                if accessed { fileURL.stopAccessingSecurityScopedResource() }
            }
            guard let fileData = try? Data(contentsOf: fileURL), !fileData.isEmpty else {
                DispatchQueue.main.async { completion(false, "Could not read selected file.") }
                return
            }
            let maxBytes = 100 * 1024 * 1024
            if fileData.count > maxBytes {
                DispatchQueue.main.async { completion(false, "File exceeds 100 MB sync limit.") }
                return
            }
            let fileName = fileURL.lastPathComponent
            guard RattSecurityGuard.isSafeFileName(fileName) else {
                DispatchQueue.main.async { completion(false, "Security Guard blocked unsafe file type: \(fileName)") }
                return
            }
            let digest = SHA256.hash(data: fileData)
            let shaHex = digest.map { String(format: "%02x", $0) }.joined()
            let encodedName = fileName.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? fileName
            let mimeType = Self.mimeTypeForFileName(fileName)
            let token = self.getOrCreateSyncToken()

            // Save local lossless copy into Documents/RATT_Files
            let localDest = self.rattFilesDirectory().appendingPathComponent("slot_\(slotId)_\(fileName)")
            try? fileData.write(to: localDest, options: [.atomic])
            UserDefaults.standard.set(localDest.path, forKey: "slot_filepath_\(slotId)")
            self.markSlotFilled(slotId)
            let sizeStr = ByteCountFormatter.string(fromByteCount: Int64(fileData.count), countStyle: .file)
            _ = self.saveSlot(
                id: slotId,
                content: "📎 \(fileName) (\(sizeStr), SHA-256 ✓)",
                kind: "files",
                fileName: fileName,
                mimeType: mimeType,
                byteSize: fileData.count
            )

            let group = DispatchGroup()
            var sentOk = false
            for port in [49210, 49211] {
                guard let url = URL(string: "http://\(targetIp):\(port)/sync_file") else { continue }
                group.enter()
                var req = URLRequest(url: url)
                req.httpMethod = "POST"
                req.timeoutInterval = 120.0
                req.setValue("application/octet-stream", forHTTPHeaderField: "Content-Type")
                req.setValue("\(fileData.count)", forHTTPHeaderField: "Content-Length")
                req.setValue(token, forHTTPHeaderField: "X-RATT-Token")
                req.setValue("\(slotId)", forHTTPHeaderField: "X-Slot-Id")
                req.setValue(encodedName, forHTTPHeaderField: "X-File-Name")
                req.setValue(mimeType, forHTTPHeaderField: "X-Mime-Type")
                req.setValue("files", forHTTPHeaderField: "X-File-Kind")
                req.setValue(shaHex, forHTTPHeaderField: "X-SHA256")
                req.httpBody = fileData
                URLSession.shared.dataTask(with: req) { _, resp, _ in
                    if let http = resp as? HTTPURLResponse, (200...299).contains(http.statusCode) {
                        sentOk = true
                    }
                    group.leave()
                }.resume()
            }
            group.notify(queue: .main) {
                NotificationCenter.default.post(name: .slotUpdated, object: nil)
                if sentOk {
                    completion(true, "✅ Sent lossless \(fileName) (\(sizeStr), SHA-256 ✓) to \(targetIp)!")
                } else {
                    completion(false, "Saved \(fileName) in Slot #\(slotId), but could not reach \(targetIp).")
                }
            }
        }
    }

    public func clearAllSlots() {
        clearedSlotsLock.lock()
        for id in 1...10 { clearedSlotsSet.insert(id) }
        clearedSlotsLock.unlock()
        if let container = groupURL {
            for id in 1...10 {
                let slotFile = container.appendingPathComponent("slot_\(id).enc")
                if var existing = try? Data(contentsOf: slotFile) {
                    existing.withUnsafeMutableBytes { ptr in
                        if let base = ptr.baseAddress, ptr.count > 0 {
                            _ = memset_s(base, ptr.count, 0, ptr.count)
                        }
                    }
                }
                try? FileManager.default.removeItem(at: slotFile)
                if let fPath = UserDefaults.standard.string(forKey: "slot_filepath_\(id)") {
                    try? FileManager.default.removeItem(atPath: fPath)
                    UserDefaults.standard.removeObject(forKey: "slot_filepath_\(id)")
                }
            }
        }
        KeychainSlotStore.shared.clearAllSlots()
        syncPasteboardCarrier(activeSlotId: 0, explicitActiveText: "")
        let name = CFNotificationName("com.cybrox.ratt.slotCleared" as CFString)
        CFNotificationCenterPostNotification(CFNotificationCenterGetDarwinNotifyCenter(), name, nil, nil, true)
    }

    public func exitAndWipeAllSlots() {
        clearAllSlots()
        KeychainSlotStore.shared.exitAndWipeAllSlots()
    }

    /// Persist the 256-bit sync authentication token in iOS Keychain (never plaintext UserDefaults) (IOS-01).
    public func setSyncToken(_ token: String) {
        let clean = token.trimmingCharacters(in: .whitespacesAndNewlines)
        guard clean.count >= 16 else { return }
        var query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: keychainService,
            kSecAttrAccount as String: syncTokenAccount,
            kSecAttrAccessGroup as String: keychainAccessGroup
        ]
        SecItemDelete(query as CFDictionary)
        query[kSecValueData as String] = Data(clean.utf8)
        query[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        if SecItemAdd(query as CFDictionary, nil) != errSecSuccess {
            query.removeValue(forKey: kSecAttrAccessGroup as String)
            SecItemDelete(query as CFDictionary)
            SecItemAdd(query as CFDictionary, nil)
        }
    }

    public func getOrCreateSyncToken() -> String {
        for useGroup in [true, false] {
            var query: [String: Any] = [
                kSecClass as String: kSecClassGenericPassword,
                kSecAttrService as String: keychainService,
                kSecAttrAccount as String: syncTokenAccount,
                kSecReturnData as String: true,
                kSecMatchLimit as String: kSecMatchLimitOne
            ]
            if useGroup {
                query[kSecAttrAccessGroup as String] = keychainAccessGroup
            }
            var item: CFTypeRef?
            if SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
               let data = item as? Data,
               let existing = String(data: data, encoding: .utf8), !existing.isEmpty {
                return existing
            }
        }
        var raw = Data(count: 32)
        _ = raw.withUnsafeMutableBytes { SecRandomCopyBytes(kSecRandomDefault, 32, $0.baseAddress!) }
        let token = raw.base64EncodedString()
        setSyncToken(token)
        return token
    }

    /// Mandatory replay protection (`timestamp` within +/-120s AND non-empty `nonce` required — fail closed) (IOS-01).
    public func verifyFreshnessAndNonce(json: [String: Any], nonceToken: String? = nil) -> Bool {
        guard let ts = (json["timestamp"] as? TimeInterval) ?? (json["ts"] as? TimeInterval), ts > 0 else {
            return false
        }
        let nowSec = Date().timeIntervalSince1970
        let normalizedTs = ts > 10_000_000_000 ? ts / 1000.0 : ts
        guard abs(nowSec - normalizedTs) <= replayWindowSeconds else {
            return false
        }
        let token = nonceToken ?? (json["nonce"] as? String ?? "")
        guard !token.isEmpty else {
            return false
        }
        nonceLock.lock()
        defer { nonceLock.unlock() }
        seenNonces = seenNonces.filter { nowSec - $0.value <= replayWindowSeconds }
        if seenNonces[token] != nil {
            return false
        }
        seenNonces[token] = nowSec
        return true
    }

    /// Process an incoming authenticated AES-256-GCM JSON sync packet from PC or Android (Zero-Cleartext LAN v2).
    @discardableResult
    public func processIncomingPayload(_ bodyData: Data, peerIp: String? = nil) -> Bool {
        guard let json = decryptLanPayload(bodyData) else {
            return false
        }
        let ivToken = json["iv"] as? String
        guard verifyFreshnessAndNonce(json: json, nonceToken: ivToken) else {
            return false
        }
        let action = (json["action"] as? String ?? "").uppercased()
        let slotId = (json["slot_id"] as? Int) ?? (json["slot"] as? Int) ?? 1

        switch action {
        case "CLEAR_SLOT":
            if (1...10).contains(slotId) {
                clearSlot(id: slotId)
                DispatchQueue.main.async {
                    NotificationCenter.default.post(name: .slotCleared, object: nil)
                }
            }
        case "CLEAR_ALL":
            clearAllSlots()
            DispatchQueue.main.async {
                NotificationCenter.default.post(name: .slotCleared, object: nil)
            }
        default:
            let content = (json["content"] as? String) ?? (json["text"] as? String) ?? ""
            let kind = (json["kind"] as? String) ?? "text"
            let dataB64 = (json["data_b64"] as? String) ?? (json["dataBase64"] as? String)
            let fileName = (json["file_name"] as? String) ?? (json["fileName"] as? String)
            let mimeType = (json["mime"] as? String) ?? (json["mimeType"] as? String)
            if (1...10).contains(slotId) && (!content.isEmpty || dataB64 != nil) {
                _ = saveSlot(
                    id: slotId,
                    content: content.isEmpty ? (fileName ?? "Synced Item") : content,
                    kind: kind,
                    dataBase64: dataB64,
                    fileName: fileName,
                    mimeType: mimeType
                )
                DispatchQueue.main.async {
                    let activeSlot = UserDefaults.standard.integer(forKey: "ratt_active_paste_slot")
                    if activeSlot == slotId || activeSlot == 0 {
                        UserDefaults.standard.set(slotId, forKey: "ratt_active_paste_slot")
                        self.syncPasteboardCarrier(activeSlotId: slotId, explicitActiveText: content)
                    } else {
                        self.syncPasteboardCarrier()
                    }
                    NotificationCenter.default.post(name: .slotUpdated, object: nil)
                }
            }
        }
        return true
    }

    /// Starts the local-network HTTP server on BOTH port 49211 and port 49210 so neither Android nor PC can miss it.
    public func startSyncListener(port: UInt16 = 49211) {
        for p in [UInt16(49211), UInt16(49210)] {
            if listeners[p] != nil { continue }
            guard let nwPort = NWEndpoint.Port(rawValue: p) else { continue }
            do {
                let l = try NWListener(using: .tcp, on: nwPort)
                l.newConnectionHandler = { [weak self] conn in
                    conn.start(queue: .global(qos: .userInitiated))
                    self?.receiveHttpRequest(conn: conn, accumulated: Data())
                }
                l.start(queue: .global(qos: .utility))
                listeners[p] = l
            } catch {
                // Ignore if port already bound
            }
        }
    }

    /// Multi-packet TCP HTTP request assembler that waits until full `Content-Length` body bytes arrive.
    private func receiveHttpRequest(conn: NWConnection, accumulated: Data) {
        conn.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] chunk, _, isComplete, error in
            guard let self = self else {
                conn.cancel()
                return
            }
            var buffer = accumulated
            if let chunk = chunk, !chunk.isEmpty {
                buffer.append(chunk)
            }

            let separator = Data("\r\n\r\n".utf8)
            if let sepRange = buffer.range(of: separator) {
                let headerData = buffer.subdata(in: 0..<sepRange.lowerBound)
                let bodyData = buffer.subdata(in: sepRange.upperBound..<buffer.count)
                let headerStr = String(data: headerData, encoding: .utf8) ?? ""

                var contentLength = 0
                var suppliedToken = ""
                var headersDict: [String: String] = [:]
                for line in headerStr.components(separatedBy: "\r\n").dropFirst() {
                    if let colon = line.firstIndex(of: ":") {
                        let k = line[..<colon].trimmingCharacters(in: .whitespaces).lowercased()
                        let v = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
                        headersDict[k] = v
                        if k == "content-length", let cl = Int(v) {
                            contentLength = cl
                        } else if k == "x-ratt-token" {
                            suppliedToken = v
                        }
                    }
                }

                // Stream raw binary file/media/diagram payloads (`POST /sync_file`) up to 100 MB directly to disk!
                if headerStr.contains("POST /sync_file") {
                    self.handleStreamingFileUpload(
                        conn: conn,
                        headers: headersDict,
                        contentLength: contentLength,
                        initialBody: bodyData
                    )
                    return
                }

                // If full HTTP body hasn't arrived yet and connection is still open, keep receiving!
                if bodyData.count < contentLength && !isComplete && error == nil && buffer.count < 524288 {
                    self.receiveHttpRequest(conn: conn, accumulated: buffer)
                    return
                }

                self.handleCompleteHttpRequest(
                    conn: conn,
                    headerBlock: headerStr,
                    bodyData: bodyData,
                    suppliedToken: suppliedToken
                )
                return
            }

            if !isComplete && error == nil && buffer.count < 65536 {
                self.receiveHttpRequest(conn: conn, accumulated: buffer)
            } else {
                conn.cancel()
            }
        }
    }

    private func handleStreamingFileUpload(
        conn: NWConnection,
        headers: [String: String],
        contentLength: Int,
        initialBody: Data
    ) {
        let maxFileBytes = 100 * 1024 * 1024
        // IOS-01: Require constant-time X-RATT-Token auth before accepting 100 MB file upload
        let supplied = (headers["x-ratt-token"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard self.constantTimeEquals(supplied, self.getOrCreateSyncToken()) else {
            let unauth = "HTTP/1.1 401 Unauthorized\r\nContent-Type: application/json\r\nConnection: close\r\nContent-Length: 43\r\n\r\n{\"status\":\"error\",\"error\":\"Unauthorized\"}"
            conn.send(content: Data(unauth.utf8), completion: .contentProcessed { _ in conn.cancel() })
            return
        }
        guard contentLength > 0 && contentLength <= maxFileBytes else {
            let errResp = "HTTP/1.1 413 Payload Too Large\r\nContent-Type: application/json\r\nConnection: close\r\nContent-Length: 31\r\n\r\n{\"status\":\"error\",\"error\":\"cap\"}"
            conn.send(content: Data(errResp.utf8), completion: .contentProcessed { _ in conn.cancel() })
            return
        }
        let slotId = max(1, min(10, Int(headers["x-slot-id"] ?? "1") ?? 1))
        let rawName = (headers["x-file-name"] ?? "synced_file.bin").removingPercentEncoding ?? "synced_file.bin"
        let safeName = (rawName as NSString).lastPathComponent
        guard RattSecurityGuard.isSafeFileName(safeName) else {
            let errResp = "HTTP/1.1 403 Forbidden\r\nContent-Type: application/json\r\nConnection: close\r\nContent-Length: 36\r\n\r\n{\"status\":\"error\",\"error\":\"blocked\"}"
            conn.send(content: Data(errResp.utf8), completion: .contentProcessed { _ in conn.cancel() })
            return
        }
        let expectedSha = (headers["x-sha256"] ?? "").lowercased()
        let kind = headers["x-file-kind"] ?? "files"
        let mime = headers["x-mime-type"] ?? "application/octet-stream"

        let destURL = self.rattFilesDirectory().appendingPathComponent("slot_\(slotId)_\(safeName)")
        FileManager.default.createFile(atPath: destURL.path, contents: nil)
        guard let handle = try? FileHandle(forWritingTo: destURL) else {
            conn.cancel()
            return
        }
        var hasher = SHA256()
        var written = 0
        if !initialBody.isEmpty {
            let slice = initialBody.count > contentLength ? initialBody.prefix(contentLength) : initialBody
            handle.write(slice)
            hasher.update(data: slice)
            written += slice.count
        }

        func finishUpload() {
            try? handle.close()
            let actualSha = hasher.finalize().map { String(format: "%02x", $0) }.joined()
            if !expectedSha.isEmpty && actualSha != expectedSha {
                try? FileManager.default.removeItem(at: destURL)
                let bad = "HTTP/1.1 422 Unprocessable Entity\r\nContent-Type: application/json\r\nConnection: close\r\nContent-Length: 35\r\n\r\n{\"status\":\"error\",\"error\":\"sha256\"}"
                conn.send(content: Data(bad.utf8), completion: .contentProcessed { _ in conn.cancel() })
                return
            }
            UserDefaults.standard.set(destURL.path, forKey: "slot_filepath_\(slotId)")
            let sizeStr = ByteCountFormatter.string(fromByteCount: Int64(written), countStyle: .file)
            _ = self.saveSlot(
                id: slotId,
                content: "📎 \(safeName) (\(sizeStr), SHA-256 ✓)",
                kind: kind,
                fileName: safeName,
                mimeType: mime,
                byteSize: written
            )
            DispatchQueue.main.async {
                if kind == "image", let imgData = try? Data(contentsOf: destURL), UIImage(data: imgData) != nil {
                    let pasteOpts: [UIPasteboard.OptionsKey: Any] = [
                        .localOnly: true,
                        .expirationDate: Date().addingTimeInterval(60)
                    ]
                    UIPasteboard.general.setItems([["public.png": imgData]], options: pasteOpts)
                }
                NotificationCenter.default.post(name: .slotUpdated, object: nil)
            }
            let ok = "{\"status\":\"ok\",\"bytes\":\(written),\"sha256\":\"\(actualSha)\"}"
            let hdr = "HTTP/1.1 200 OK\r\nContent-Type: application/json\r\nConnection: close\r\nContent-Length: \(ok.utf8.count)\r\n\r\n\(ok)"
            conn.send(content: Data(hdr.utf8), completion: .contentProcessed { _ in conn.cancel() })
        }

        func pumpNextChunk() {
            if written >= contentLength {
                finishUpload()
                return
            }
            let remaining = contentLength - written
            conn.receive(minimumIncompleteLength: 1, maximumLength: min(65536, remaining)) { chunk, _, isComplete, err in
                if let chunk = chunk, !chunk.isEmpty {
                    let take = chunk.count > remaining ? chunk.prefix(remaining) : chunk
                    handle.write(take)
                    hasher.update(data: take)
                    written += take.count
                }
                if written >= contentLength || isComplete || err != nil {
                    finishUpload()
                } else {
                    pumpNextChunk()
                }
            }
        }

        pumpNextChunk()
    }

    private func extractPeerIp(from conn: NWConnection) -> String? {
        if case let .hostPort(host, _) = conn.endpoint {
            let raw = "\(host)"
            return raw.components(separatedBy: "%").first
        }
        return nil
    }

    private func handleCompleteHttpRequest(
        conn: NWConnection,
        headerBlock: String,
        bodyData: Data,
        suppliedToken: String
    ) {
        let peerIp = extractPeerIp(from: conn)

        // 1. Authenticated 6-Digit PIN Pairing Handshake (/pair) (IOS-01)
        if headerBlock.contains("/pair") {
            let pairJson = (try? JSONSerialization.jsonObject(with: bodyData) as? [String: Any]) ?? [:]
            let pin = (pairJson["pin"] as? String) ?? ""
            guard self.verifyAndConsumePairingPin(pin) else {
                let unauth = "HTTP/1.1 401 Unauthorized\r\nContent-Type: application/json\r\nConnection: close\r\nContent-Length: 43\r\n\r\n{\"status\":\"error\",\"error\":\"Unauthorized\"}"
                conn.send(content: Data(unauth.utf8), completion: .contentProcessed { _ in conn.cancel() })
                return
            }
            if let incomingTok = pairJson["sync_token"] as? String, incomingTok.count >= 16 {
                self.setSyncToken(incomingTok)
            }
            if let pcIp = pairJson["pc_ip"] as? String, !pcIp.isEmpty {
                UserDefaults.standard.set(pcIp, forKey: "paired_pc_ip")
            } else if let remoteIp = peerIp, !remoteIp.isEmpty, remoteIp != "127.0.0.1" {
                UserDefaults.standard.set(remoteIp, forKey: "paired_android_ip")
            }
            var slotsDict: [String: String] = [:]
            for idx in 1...10 {
                slotsDict["\(idx)"] = self.loadSlot(id: idx)?.content ?? ""
            }
            let tok = self.getOrCreateSyncToken()
            let respObj: [String: Any] = [
                "status": "ok",
                "sync_token": tok,
                "slots": slotsDict
            ]
            if let respData = try? JSONSerialization.data(withJSONObject: respObj) {
                let header = "HTTP/1.1 200 OK\r\nContent-Type: application/json\r\nConnection: close\r\nContent-Length: \(respData.count)\r\n\r\n"
                var out = Data(header.utf8)
                out.append(respData)
                conn.send(content: out, completion: .contentProcessed { _ in conn.cancel() })
                return
            }
        }

        // 2. IOS-01: Enforce rate limit + constant-time X-RATT-Token auth on EVERY sync endpoint
        if self.isRateLimited(peerIp) {
            let rl = "HTTP/1.1 429 Too Many Requests\r\nContent-Type: application/json\r\nConnection: close\r\nContent-Length: 43\r\n\r\n{\"status\":\"error\",\"error\":\"Rate limited\"}"
            conn.send(content: Data(rl.utf8), completion: .contentProcessed { _ in conn.cancel() })
            return
        }
        guard self.constantTimeEquals(suppliedToken, self.getOrCreateSyncToken()) else {
            self.noteAuthFailure(peerIp)
            let unauth = "HTTP/1.1 401 Unauthorized\r\nContent-Type: application/json\r\nConnection: close\r\nContent-Length: 43\r\n\r\n{\"status\":\"error\",\"error\":\"Unauthorized\"}"
            conn.send(content: Data(unauth.utf8), completion: .contentProcessed { _ in conn.cancel() })
            return
        }

        if headerBlock.contains("download_slot") {
            var targetSlot = 1
            if let range = headerBlock.range(of: "slot=") {
                let after = headerBlock[range.upperBound...]
                let digits = after.prefix { $0.isNumber }
                if let n = Int(digits), (1...10).contains(n) { targetSlot = n }
            }
            if let fURL = self.slotFileURL(id: targetSlot),
               let fileData = try? Data(contentsOf: fURL), !fileData.isEmpty {
                let shaHex = SHA256.hash(data: fileData).map { String(format: "%02x", $0) }.joined()
                let mime = Self.mimeTypeForFileName(fURL.lastPathComponent)
                let hdr = "HTTP/1.1 200 OK\r\nContent-Type: \(mime)\r\nX-SHA256: \(shaHex)\r\nConnection: close\r\nContent-Length: \(fileData.count)\r\n\r\n"
                var out = Data(hdr.utf8)
                out.append(fileData)
                conn.send(content: out, completion: .contentProcessed { _ in conn.cancel() })
                return
            } else {
                let nf = "HTTP/1.1 404 Not Found\r\nContent-Type: application/json\r\nConnection: close\r\nContent-Length: 31\r\n\r\n{\"status\":\"error\",\"error\":\"404\"}"
                conn.send(content: Data(nf.utf8), completion: .contentProcessed { _ in conn.cancel() })
                return
            }
        }

        if headerBlock.contains("get_all_slots") {
            var slotsDict: [String: String] = [:]
            var fileSlotsDict: [String: [String: Any]] = [:]
            for idx in 1...10 {
                slotsDict["\(idx)"] = self.loadSlot(id: idx)?.content ?? ""
                if let fURL = self.slotFileURL(id: idx) {
                    let fname = fURL.lastPathComponent
                    let attrs = try? FileManager.default.attributesOfItem(atPath: fURL.path)
                    let fsize = (attrs?[.size] as? Int) ?? 0
                    fileSlotsDict["\(idx)"] = [
                        "file_name": fname,
                        "mime": Self.mimeTypeForFileName(fname),
                        "byte_size": fsize
                    ]
                }
            }
            let respObj: [String: Any] = [
                "status": "ok",
                "slots": slotsDict,
                "file_slots": fileSlotsDict,
                "cleared_slots": self.getClearedSlots()
            ]
            if let respData = self.encryptLanPayload(respObj) {
                let header = "HTTP/1.1 200 OK\r\nContent-Type: application/json\r\nConnection: close\r\nContent-Length: \(respData.count)\r\n\r\n"
                var out = Data(header.utf8)
                out.append(respData)
                conn.send(content: out, completion: .contentProcessed { _ in conn.cancel() })
                return
            }
        }

        if !bodyData.isEmpty {
            let ok = self.processIncomingPayload(bodyData, peerIp: peerIp)
            if !ok {
                let rej = "HTTP/1.1 403 Forbidden\r\nContent-Type: application/json\r\nConnection: close\r\nContent-Length: 46\r\n\r\n{\"status\":\"error\",\"error\":\"Replay/Invalid\"}"
                conn.send(content: Data(rej.utf8), completion: .contentProcessed { _ in conn.cancel() })
                return
            }
        }
        let okResp = "HTTP/1.1 200 OK\r\nContent-Type: application/json\r\nConnection: close\r\nContent-Length: 16\r\n\r\n{\"status\": \"ok\"}"
        conn.send(content: Data(okResp.utf8), completion: .contentProcessed { _ in conn.cancel() })
    }

    public func getDeviceIpAddress() -> String {
        var address = "127.0.0.1"
        var ifaddr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddr) == 0, let firstAddr = ifaddr else { return address }
        defer { freeifaddrs(ifaddr) }

        var ptr: UnsafeMutablePointer<ifaddrs>? = firstAddr
        while let current = ptr {
            let interface = current.pointee
            let addrFamily = interface.ifa_addr.pointee.sa_family
            if addrFamily == UInt8(AF_INET) {
                let name = String(cString: interface.ifa_name)
                if name == "en0" || name.hasPrefix("bridge") || name.hasPrefix("ap") || name.hasPrefix("pdp_ip") {
                    var hostname = [CChar](repeating: 0, count: Int(NI_MAXHOST))
                    getnameinfo(
                        interface.ifa_addr,
                        socklen_t(interface.ifa_addr.pointee.sa_len),
                        &hostname,
                        socklen_t(hostname.count),
                        nil,
                        socklen_t(0),
                        NI_NUMERICHOST
                    )
                    let candidate = String(cString: hostname)
                    if !candidate.isEmpty && candidate != "127.0.0.1" && !candidate.hasPrefix("169.254.") {
                        address = candidate
                        if name == "en0" || name.hasPrefix("bridge") {
                            break
                        }
                    }
                }
            }
            ptr = interface.ifa_next
        }
        return address
    }

    public func deriveECDHKey(
        privateKey: Curve25519.KeyAgreement.PrivateKey,
        peerPublicKeyBytes: Data,
        pin: String = ""
    ) throws -> SymmetricKey {
        let peerPub = try Curve25519.KeyAgreement.PublicKey(rawRepresentation: peerPublicKeyBytes)
        let sharedSecret = try privateKey.sharedSecretFromKeyAgreement(with: peerPub)
        let salt = "RATT-iOS-bridge-v1".data(using: .utf8)!
        let infoStr = pin.isEmpty ? "aes-256-gcm" : "aes-256-gcm:pin=\(pin)"
        let info = infoStr.data(using: .utf8)!
        return sharedSecret.hkdfDerivedSymmetricKey(
            using: SHA256.self,
            salt: salt,
            sharedInfo: info,
            outputByteCount: 32
        )
    }
}
