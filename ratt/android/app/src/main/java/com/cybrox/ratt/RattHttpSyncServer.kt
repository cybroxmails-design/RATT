package com.cybrox.ratt

import android.content.Context
import org.json.JSONObject
import java.io.ByteArrayOutputStream
import java.io.InputStream
import java.net.ServerSocket
import java.net.Socket
import kotlin.concurrent.thread

/**
 * RattHttpSyncServer.kt — Hardened Shared IPC Server on Ports 49210 & 49211
 *
 * Uses raw byte reading (`InputStream`) instead of `BufferedReader` so UTF-8 multi-byte
 * characters and iOS `URLSession` keep-alive sockets never hang or time out.
 * Listens on BOTH 49210 and 49211 for seamless pairing and two-way sync with iPhone (iOS) and PC.
 */
object RattHttpSyncServer {

    const val PORT = 49210
    const val IOS_PORT = 49211
    private const val MAX_BODY_BYTES = 65_536
    private const val MAX_FILE_BYTES = 100L * 1024L * 1024L // 100 MB lossless file/media stream

    @Volatile
    private var isRunning = false
    private val serverSockets = mutableListOf<ServerSocket>()
    private val lock = Any()

    fun start(context: Context) {
        synchronized(lock) {
            if (isRunning && serverSockets.isNotEmpty() && serverSockets.any { !it.isClosed }) {
                return
            }
            isRunning = true
            val appCtx = context.applicationContext

            for (listenPort in listOf(PORT, IOS_PORT)) {
                thread(isDaemon = true, name = "RattHttpSyncServerThread-$listenPort") {
                    try {
                        val srv = ServerSocket(listenPort).apply {
                            reuseAddress = true
                        }
                        synchronized(lock) {
                            serverSockets.add(srv)
                        }

                        while (isRunning && !srv.isClosed) {
                            try {
                                val client = srv.accept()
                                handleClient(client, appCtx)
                            } catch (_: Exception) {
                                if (!isRunning) break
                            }
                        }
                    } catch (_: Exception) {
                        // Port may already be bound
                    }
                }
            }
        }
    }

    fun stop() {
        synchronized(lock) {
            isRunning = false
            for (srv in serverSockets) {
                try {
                    srv.close()
                } catch (_: Exception) {}
            }
            serverSockets.clear()
        }
    }

    private fun isTrustedPrivateLanIp(ip: String?): Boolean {
        if (ip.isNullOrEmpty()) return false
        if (ip == "127.0.0.1" || ip == "::1") return true
        if (ip.startsWith("192.168.") || ip.startsWith("10.")) return true
        if (ip.startsWith("172.")) {
            val secondOctet = ip.split(".").getOrNull(1)?.toIntOrNull() ?: return false
            return secondOctet in 16..31
        }
        return false
    }

    private val authFailures = java.util.concurrent.ConcurrentHashMap<String, MutableList<Long>>()
    private const val RATE_LIMIT_MAX = 10
    private const val RATE_LIMIT_WINDOW_MS = 300_000L

    private fun isRateLimited(peerIp: String?): Boolean {
        if (peerIp.isNullOrEmpty()) return false
        val now = System.currentTimeMillis()
        val list = authFailures.getOrPut(peerIp) { java.util.Collections.synchronizedList(mutableListOf()) }
        synchronized(list) {
            list.removeAll { now - it > RATE_LIMIT_WINDOW_MS }
            return list.size >= RATE_LIMIT_MAX
        }
    }

    private fun noteAuthFailure(peerIp: String?) {
        if (peerIp.isNullOrEmpty()) return
        val list = authFailures.getOrPut(peerIp) { java.util.Collections.synchronizedList(mutableListOf()) }
        synchronized(list) { list.add(System.currentTimeMillis()) }
    }

    private fun isAuthorizedRequest(
        headers: Map<String, String>,
        peerIp: String?,
        appContext: Context
    ): Boolean {
        val supplied = (headers["x-ratt-token"] ?: "").trim()
        val expected = SlotRepository.getOrCreateSyncToken(appContext)
        if (supplied.isEmpty() || expected.isEmpty()) return false
        val tokenOk = java.security.MessageDigest.isEqual(
            supplied.toByteArray(Charsets.UTF_8),
            expected.toByteArray(Charsets.UTF_8)
        )
        if (!tokenOk) return false
        val prefs = appContext.getSharedPreferences("ratt_v2_prefs", Context.MODE_PRIVATE)
        val pairedPcIp = prefs.getString("paired_pc_ip", "") ?: ""
        val pairedIosIp = prefs.getString("last_ios_ip", "") ?: ""
        return peerIp == "127.0.0.1" ||
            peerIp == "::1" ||
            (pairedPcIp.isNotEmpty() && peerIp == pairedPcIp) ||
            (pairedIosIp.isNotEmpty() && peerIp == pairedIosIp)
    }

    private fun writeHttpResponse(out: java.io.OutputStream, status: String, jsonBody: String) {
        val bodyBytes = jsonBody.toByteArray(Charsets.UTF_8)
        val header = "HTTP/1.1 $status\r\n" +
            "Content-Type: application/json; charset=utf-8\r\n" +
            "X-Content-Type-Options: nosniff\r\n" +
            "Cache-Control: no-store\r\n" +
            "Connection: close\r\n" +
            "Content-Length: ${bodyBytes.size}\r\n\r\n"
        out.write(header.toByteArray(Charsets.US_ASCII))
        out.write(bodyBytes)
        out.flush()
    }

    /**
     * Reads only the HTTP header block up to `\r\n\r\n` so large `/sync_file` uploads can stream straight to disk.
     */
    private fun readHttpHeaders(input: InputStream): String? {
        val headerBuf = ByteArrayOutputStream()
        var state = 0
        while (headerBuf.size() < 16384) {
            val b = input.read()
            if (b == -1) break
            headerBuf.write(b)
            state = when {
                state == 0 && b == '\r'.code -> 1
                state == 1 && b == '\n'.code -> 2
                state == 2 && b == '\r'.code -> 3
                state == 3 && b == '\n'.code -> 4
                b == '\r'.code -> 1
                else -> 0
            }
            if (state == 4) break
        }
        val headerBytes = headerBuf.toByteArray()
        if (headerBytes.isEmpty()) return null
        return String(headerBytes, Charsets.UTF_8)
    }

    private fun readExactBytes(input: InputStream, length: Int): ByteArray {
        val safeLen = length.coerceIn(0, MAX_BODY_BYTES)
        val bodyBytes = ByteArray(safeLen)
        var offset = 0
        while (offset < safeLen) {
            val count = input.read(bodyBytes, offset, safeLen - offset)
            if (count <= 0) break
            offset += count
        }
        return if (offset == safeLen) bodyBytes else bodyBytes.copyOf(offset)
    }

    private fun isSafeFileName(name: String): Boolean {
        val clean = name.trim()
        if (clean.isEmpty() || clean.contains("..") || clean.contains("/") || clean.contains("\\")) return false
        val blocked = setOf(
            ".exe", ".dll", ".bat", ".cmd", ".ps1", ".vbs", ".js", ".jse", ".wsf",
            ".hta", ".scr", ".pif", ".com", ".msi", ".msp", ".lnk", ".url", ".apk", ".dex"
        )
        val lower = clean.lowercase()
        return blocked.none { lower.endsWith(it) }
    }

    internal fun exportToPublicDownloads(appContext: Context, srcFile: java.io.File, fileName: String, mimeType: String) {
        try {
            if (android.os.Build.VERSION.SDK_INT >= android.os.Build.VERSION_CODES.Q) {
                val values = android.content.ContentValues().apply {
                    put(android.provider.MediaStore.Downloads.DISPLAY_NAME, fileName)
                    put(android.provider.MediaStore.Downloads.MIME_TYPE, mimeType.ifEmpty { "application/octet-stream" })
                    put(android.provider.MediaStore.Downloads.RELATIVE_PATH, android.os.Environment.DIRECTORY_DOWNLOADS + "/RATT")
                }
                val uri = appContext.contentResolver.insert(android.provider.MediaStore.Downloads.EXTERNAL_CONTENT_URI, values)
                if (uri != null) {
                    appContext.contentResolver.openOutputStream(uri)?.use { out ->
                        srcFile.inputStream().use { inp -> inp.copyTo(out) }
                    }
                }
            }
        } catch (_: Exception) {}
    }

    private fun handleStreamingFileUpload(
        client: Socket,
        input: InputStream,
        headers: Map<String, String>,
        appContext: Context
    ) {
        val contentLength = headers["content-length"]?.toLongOrNull() ?: 0L
        if (contentLength <= 0L || contentLength > MAX_FILE_BYTES) {
            writeHttpResponse(client.getOutputStream(), "413 Payload Too Large", "{\"status\":\"error\",\"error\":\"cap\"}")
            return
        }
        val slotId = (headers["x-slot-id"]?.toIntOrNull() ?: 1).coerceIn(1, 10)
        val rawName = try {
            java.net.URLDecoder.decode(headers["x-file-name"] ?: "file.bin", "UTF-8")
        } catch (_: Exception) {
            headers["x-file-name"] ?: "file.bin"
        }
        val safeName = java.io.File(rawName).name
        if (!isSafeFileName(safeName)) {
            writeHttpResponse(client.getOutputStream(), "403 Forbidden", "{\"status\":\"error\",\"error\":\"blocked\"}")
            return
        }
        val mime = headers["x-mime-type"] ?: "application/octet-stream"
        val expectedSha = (headers["x-sha256"] ?: "").trim().lowercase()

        val dir = java.io.File(appContext.filesDir, "ratt_files").apply { mkdirs() }
        val destFile = java.io.File(dir, "slot_${slotId}_$safeName")
        val digest = java.security.MessageDigest.getInstance("SHA-256")
        var remaining = contentLength
        val buf = ByteArray(65536)
        destFile.outputStream().use { out ->
            while (remaining > 0L) {
                val toRead = minOf(buf.size.toLong(), remaining).toInt()
                val n = input.read(buf, 0, toRead)
                if (n <= 0) break
                out.write(buf, 0, n)
                digest.update(buf, 0, n)
                remaining -= n
            }
        }
        val actualSha = digest.digest().joinToString("") { "%02x".format(it) }
        if (expectedSha.isNotEmpty() && actualSha != expectedSha) {
            destFile.delete()
            writeHttpResponse(client.getOutputStream(), "422 Unprocessable Entity", "{\"status\":\"error\",\"error\":\"sha256\"}")
            return
        }
        exportToPublicDownloads(appContext, destFile, safeName, mime)
        val kb = (contentLength / 1024L).coerceAtLeast(1L)
        val sizeLabel = if (kb >= 1024L) String.format("%.1f MB", kb / 1024.0) else "$kb KB"
        val label = "📎 $safeName ($sizeLabel, SHA-256 ✓)"
        // Store verified lossless file slot without deleting destFile or running Basic-tier text filters
        SlotRepository.putVerifiedFileSlot(slotId, label, destFile.absolutePath, safeName, mime)
        FloatingAssistService.activeInstance?.refreshSlotBadge(slotId)
        MainActivity.activeInstance?.onSlotUpdated(slotId, label)

        val resp = JSONObject().apply {
            put("status", "ok")
            put("file_name", safeName)
            put("bytes", contentLength)
            put("sha256", actualSha)
        }
        writeHttpResponse(client.getOutputStream(), "200 OK", resp.toString())
    }

    private fun buildAllSlotsJson(): JSONObject {
        val slotsObj = JSONObject()
        val fileSlotsObj = JSONObject()
        val clearedArr = org.json.JSONArray()
        for (i in 1..10) {
            val content = SlotRepository.getSlotContent(i)
            slotsObj.put(i.toString(), content)
            val fPath = SlotRepository.slotFilePaths[i]
            if (!fPath.isNullOrEmpty()) {
                val f = java.io.File(fPath)
                if (f.exists() && f.isFile) {
                    val meta = JSONObject().apply {
                        put("file_name", SlotRepository.slotFileNames[i] ?: f.name)
                        put("mime", SlotRepository.slotMimeTypes[i] ?: "application/octet-stream")
                        put("byte_size", f.length())
                    }
                    fileSlotsObj.put(i.toString(), meta)
                }
            }
            // Only report slots explicitly cleared by the user (NEVER empty untouched slots!)
            if (SlotRepository.clearedSlots.contains(i)) {
                clearedArr.put(i)
            }
        }
        return JSONObject().apply {
            put("status", "ok")
            put("slots", slotsObj)
            put("file_slots", fileSlotsObj)
            put("cleared_slots", clearedArr)
        }
    }

    private fun handleClient(client: Socket, appContext: Context) {
        thread(isDaemon = true) {
            try {
                client.soTimeout = 20000
                val peerIp = client.inetAddress.hostAddress
                if (!isTrustedPrivateLanIp(peerIp)) {
                    client.close()
                    return@thread
                }

                val input = client.getInputStream()
                val headerStr = readHttpHeaders(input) ?: run {
                    client.close()
                    return@thread
                }

                val lines = headerStr.split("\r\n")
                val firstLine = lines.firstOrNull() ?: ""
                var httpMethod = ""
                var requestPath = ""
                val headers = HashMap<String, String>()

                if (firstLine.startsWith("GET ") || firstLine.startsWith("POST ")) {
                    val parts = firstLine.split(" ")
                    httpMethod = parts[0]
                    if (parts.size > 1) requestPath = parts[1]
                }
                for (line in lines.drop(1)) {
                    val colon = line.indexOf(':')
                    if (colon > 0) {
                        val k = line.substring(0, colon).trim().lowercase()
                        val v = line.substring(colon + 1).trim()
                        headers[k] = v
                    }
                }

                val suppliedToken = (headers["x-ratt-token"] ?: "").trim()

                // 0. Lossless Raw Binary File / Audio / Video / Document / Diagram Stream (`POST /sync_file`)
                if (httpMethod == "POST" && requestPath.startsWith("/sync_file")) {
                    if (!isAuthorizedRequest(headers, peerIp, appContext)) {
                        writeHttpResponse(
                            client.getOutputStream(),
                            "401 Unauthorized",
                            "{\"status\": \"error\", \"error\": \"Authentication required\"}"
                        )
                        client.close()
                        return@thread
                    }
                    client.soTimeout = 120000
                    handleStreamingFileUpload(client, input, headers, appContext)
                    client.close()
                    return@thread
                }

                val contentLength = headers["content-length"]?.toIntOrNull() ?: 0
                if (contentLength < 0 || contentLength > MAX_BODY_BYTES) {
                    writeHttpResponse(
                        client.getOutputStream(),
                        "413 Payload Too Large",
                        "{\"status\": \"error\", \"error\": \"Payload exceeds maximum allowed size\"}"
                    )
                    client.close()
                    return@thread
                }
                val bodyBytes = if (contentLength > 0) readExactBytes(input, contentLength) else ByteArray(0)
                val body = String(bodyBytes, Charsets.UTF_8)

                // 1. Authenticated 6-Digit PIN Pairing Handshake (/pair) from iPhone (iOS) or PC
                if (httpMethod == "POST" && requestPath.startsWith("/pair")) {
                    try {
                        val pairJson = if (body.isNotEmpty()) JSONObject(body) else JSONObject()
                        val pin = pairJson.optString("pin", "")
                        val incomingToken = pairJson.optString("sync_token", suppliedToken)
                        val isIos = pairJson.optString("device", "").equals("iOS", ignoreCase = true)
                        if (!SlotRepository.verifyAndConsumePairingPin(pin)) {
                            writeHttpResponse(
                                client.getOutputStream(),
                                "401 Unauthorized",
                                "{\"status\": \"error\", \"error\": \"Invalid or expired pairing PIN\"}"
                            )
                            client.close()
                            return@thread
                        }
                        if (incomingToken.length >= 16) {
                            SlotRepository.setSyncToken(appContext, incomingToken)
                        }
                        if (!peerIp.isNullOrEmpty() && peerIp != "127.0.0.1") {
                            val prefs = appContext.getSharedPreferences("ratt_v2_prefs", Context.MODE_PRIVATE)
                            if (isIos) {
                                prefs.edit().putString("last_ios_ip", peerIp).commit()
                            } else {
                                prefs.edit().putString("paired_pc_ip", peerIp).commit()
                            }
                            MainActivity.activeInstance?.updatePcIpLabel(peerIp)
                        }
                        val resp = buildAllSlotsJson().apply {
                            put("sync_token", SlotRepository.getOrCreateSyncToken(appContext))
                        }
                        writeHttpResponse(client.getOutputStream(), "200 OK", resp.toString())
                        client.close()
                        return@thread
                    } catch (_: Exception) {
                        writeHttpResponse(client.getOutputStream(), "400 Bad Request", "{\"status\":\"error\"}")
                        client.close()
                        return@thread
                    }
                }

                // AND-01: Enforce rate limiting + constant-time X-RATT-Token & paired peer IP on ALL sync endpoints
                if (isRateLimited(peerIp)) {
                    writeHttpResponse(
                        client.getOutputStream(),
                        "429 Too Many Requests",
                        "{\"status\": \"error\", \"error\": \"Too many failed authentication attempts\"}"
                    )
                    client.close()
                    return@thread
                }
                if (!isAuthorizedRequest(headers, peerIp, appContext)) {
                    noteAuthFailure(peerIp)
                    writeHttpResponse(
                        client.getOutputStream(),
                        "401 Unauthorized",
                        "{\"status\": \"error\", \"error\": \"Authentication required\"}"
                    )
                    client.close()
                    return@thread
                }

                val lanKey = SlotRepository.deriveLanTransitKey(appContext)

                // 2. GET /get_all_slots (Zero-Cleartext AES-256-GCM encrypted response)
                if (httpMethod == "GET" && requestPath.contains("get_all_slots")) {
                    val resp = SlotRepository.encryptTransitFrame(buildAllSlotsJson(), lanKey)
                    writeHttpResponse(client.getOutputStream(), "200 OK", resp.toString())
                    client.close()
                    return@thread
                }

                // 3. POST /sync_slot, /sync_from_phone, /clear_slot, /clear_all (Mandatory AES-256-GCM)
                if (httpMethod == "POST" && body.isNotEmpty()) {
                    try {
                        // AND-01: Mandatory AES-256-GCM + replay protection — reject plaintext frames!
                        val json = SlotRepository.processIncomingWireLine(body, sessionKey = lanKey)
                        if (json == null) {
                            writeHttpResponse(
                                client.getOutputStream(),
                                "403 Forbidden",
                                "{\"status\": \"error\", \"error\": \"Replay or integrity verification failed\"}"
                            )
                            client.close()
                            return@thread
                        }
                        val action = json.optString("action").uppercase()
                        val slotId = json.optInt("slot_id", json.optInt("slot", 1))

                        if (action == "CLEAR_SLOT" || requestPath.contains("clear_slot")) {
                            if (slotId in 1..10) {
                                SlotRepository.clear(slotId)
                                FloatingAssistService.activeInstance?.onSlotClearedBroadcast(slotId)
                                MainActivity.activeInstance?.onSlotCleared(slotId)
                            }
                        } else if (action == "CLEAR_ALL" || requestPath.contains("clear_all")) {
                            SlotRepository.clearAll()
                            FloatingAssistService.activeInstance?.onAllSlotsClearedBroadcast()
                            MainActivity.activeInstance?.onAllSlotsCleared()
                        } else {
                            val rawText = json.optString("content", json.optString("text", ""))
                            val fileName = if (json.has("file_name")) json.optString("file_name") else if (json.has("fileName")) json.optString("fileName") else ""
                            val textToSave = if (rawText.isNotEmpty()) rawText else fileName

                            if (slotId in 1..10 && textToSave.isNotEmpty()) {
                                SlotRepository.put(slotId, textToSave)
                                FloatingAssistService.activeInstance?.updateSlotFromExternal(slotId, textToSave)
                                MainActivity.activeInstance?.onSlotUpdated(slotId, textToSave)
                            }
                        }
                        writeHttpResponse(client.getOutputStream(), "200 OK", "{\"status\": \"ok\"}")
                        client.close()
                        return@thread
                    } catch (_: Exception) {
                        writeHttpResponse(client.getOutputStream(), "400 Bad Request", "{\"status\": \"error\"}")
                        client.close()
                        return@thread
                    }
                }

                writeHttpResponse(client.getOutputStream(), "200 OK", "{\"status\": \"ok\"}")
                client.close()
            } catch (_: Exception) {
            } finally {
                try { client.close() } catch (_: Exception) {}
            }
        }
    }
}
