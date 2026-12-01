package com.cybrox.ratt

import android.graphics.Bitmap
import android.graphics.Color
import com.google.zxing.BarcodeFormat
import com.google.zxing.qrcode.QRCodeWriter
import org.json.JSONObject

object QRCodeHelper {

    fun buildPairingPayload(ip: String, token: String, port: Int = 49210): String {
        return JSONObject().apply {
            put("app", "RATT")
            put("v", 2)
            put("device", "Android")
            put("ip", ip)
            put("port", port)
            put("token", token)
        }.toString()
    }

    fun generateQrBitmap(content: String, sizePx: Int = 560): Bitmap? {
        return try {
            val bitMatrix = QRCodeWriter().encode(content, BarcodeFormat.QR_CODE, sizePx, sizePx)
            val width = bitMatrix.width
            val height = bitMatrix.height
            val pixels = IntArray(width * height)
            for (y in 0 until height) {
                val offset = y * width
                for (x in 0 until width) {
                    pixels[offset + x] = if (bitMatrix[x, y]) Color.BLACK else Color.WHITE
                }
            }
            Bitmap.createBitmap(width, height, Bitmap.Config.ARGB_8888).apply {
                setPixels(pixels, 0, width, 0, 0, width, height)
            }
        } catch (_: Exception) {
            null
        }
    }
}
