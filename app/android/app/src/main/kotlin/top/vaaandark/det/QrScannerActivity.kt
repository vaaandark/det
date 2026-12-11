package top.vaaandark.det

import android.app.Activity
import android.content.Intent
import android.graphics.Color
import android.os.Bundle
import android.view.Gravity
import android.view.ViewGroup
import android.widget.FrameLayout
import android.widget.ImageButton
import android.widget.TextView
import com.google.zxing.BarcodeFormat
import com.google.zxing.DecodeHintType
import com.google.zxing.ResultMetadataType
import com.journeyapps.barcodescanner.BarcodeCallback
import com.journeyapps.barcodescanner.BarcodeResult
import com.journeyapps.barcodescanner.BarcodeView
import com.journeyapps.barcodescanner.DefaultDecoderFactory
import java.io.ByteArrayOutputStream

/**
 * Lightweight, 100% FOSS (no Google Play Services) QR scanner activity built on
 * ZXing. Preserves raw binary BYTE_SEGMENTS so Matrix's binary verification QR
 * payloads (`MATRIX\x02...`) are returned verbatim without UTF-8 corruption.
 */
class QrScannerActivity : Activity() {
    companion object {
        const val EXTRA_QR_TEXT = "qr_text"
        const val EXTRA_QR_RAW_BYTES = "qr_raw_bytes"
    }

    private lateinit var barcodeView: BarcodeView
    private var delivered = false

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)

        val root = FrameLayout(this).apply {
            setBackgroundColor(Color.BLACK)
        }

        barcodeView = BarcodeView(this).apply {
            decoderFactory = DefaultDecoderFactory(
                listOf(BarcodeFormat.QR_CODE),
                mapOf(DecodeHintType.TRY_HARDER to true),
                null,
                0,
            )
        }
        root.addView(
            barcodeView,
            FrameLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT,
                ViewGroup.LayoutParams.MATCH_PARENT,
            ),
        )

        val dp = resources.displayMetrics.density
        val closeBtn = ImageButton(this).apply {
            setImageResource(android.R.drawable.ic_menu_close_clear_cancel)
            setColorFilter(Color.WHITE)
            setBackgroundColor(Color.parseColor("#66000000"))
            val pad = (12 * dp).toInt()
            setPadding(pad, pad, pad, pad)
            setOnClickListener {
                setResult(RESULT_CANCELED)
                finish()
            }
        }
        root.addView(
            closeBtn,
            FrameLayout.LayoutParams(
                (48 * dp).toInt(),
                (48 * dp).toInt(),
                Gravity.TOP or Gravity.START,
            ).apply {
                topMargin = (44 * dp).toInt()
                marginStart = (16 * dp).toInt()
            },
        )

        val hint = TextView(this).apply {
            text = "QR"
            setTextColor(Color.WHITE)
            textSize = 14f
            setBackgroundColor(Color.parseColor("#66000000"))
            val hPad = (16 * dp).toInt()
            val vPad = (8 * dp).toInt()
            setPadding(hPad, vPad, hPad, vPad)
        }
        root.addView(
            hint,
            FrameLayout.LayoutParams(
                ViewGroup.LayoutParams.WRAP_CONTENT,
                ViewGroup.LayoutParams.WRAP_CONTENT,
                Gravity.BOTTOM or Gravity.CENTER_HORIZONTAL,
            ).apply {
                bottomMargin = (48 * dp).toInt()
            },
        )

        setContentView(root)

        barcodeView.decodeContinuous(
            object : BarcodeCallback {
                override fun barcodeResult(result: BarcodeResult?) {
                    if (delivered || result == null) return
                    delivered = true
                    val rawBytes = extractBinaryPayload(result)
                    val data = Intent().apply {
                        putExtra(EXTRA_QR_TEXT, result.text)
                        if (rawBytes != null) {
                            putExtra(EXTRA_QR_RAW_BYTES, rawBytes)
                        }
                    }
                    setResult(RESULT_OK, data)
                    finish()
                }
            },
        )
    }

    private fun extractBinaryPayload(result: BarcodeResult): ByteArray? {
        val metadata = result.resultMetadata ?: return null
        @Suppress("UNCHECKED_CAST")
        val segments = metadata[ResultMetadataType.BYTE_SEGMENTS] as? List<ByteArray>
        if (!segments.isNullOrEmpty()) {
            val out = ByteArrayOutputStream()
            for (segment in segments) {
                out.write(segment)
            }
            val combined = out.toByteArray()
            if (combined.isNotEmpty()) return combined
        }
        return result.text?.toByteArray(Charsets.ISO_8859_1)
    }

    override fun onResume() {
        super.onResume()
        barcodeView.resume()
    }

    override fun onPause() {
        barcodeView.pause()
        super.onPause()
    }
}
