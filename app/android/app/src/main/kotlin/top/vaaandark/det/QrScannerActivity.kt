package top.vaaandark.det

import android.app.Activity
import android.content.Intent
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import android.graphics.Path
import android.graphics.PorterDuff
import android.graphics.PorterDuffXfermode
import android.graphics.RectF
import android.graphics.drawable.GradientDrawable
import android.os.Bundle
import android.view.Gravity
import android.view.View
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
import java.util.Locale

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
        root.addView(
            QrViewfinderOverlay(this, dp),
            FrameLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT,
                ViewGroup.LayoutParams.MATCH_PARENT,
            ),
        )

        val closeBtn = ImageButton(this).apply {
            setImageResource(android.R.drawable.ic_menu_close_clear_cancel)
            setColorFilter(Color.WHITE)
            background = GradientDrawable().apply {
                shape = GradientDrawable.OVAL
                setColor(Color.parseColor("#88000000"))
            }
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
                (44 * dp).toInt(),
                (44 * dp).toInt(),
                Gravity.TOP or Gravity.START,
            ).apply {
                topMargin = (44 * dp).toInt()
                marginStart = (16 * dp).toInt()
            },
        )

        val isZh = Locale.getDefault().language.startsWith("zh", ignoreCase = true)
        val hint = TextView(this).apply {
            text = if (isZh) "将二维码放入框内即可自动扫描" else "Align QR code inside the frame"
            setTextColor(Color.WHITE)
            textSize = 14f
            background = GradientDrawable().apply {
                shape = GradientDrawable.RECTANGLE
                cornerRadius = 20 * dp
                setColor(Color.parseColor("#88000000"))
            }
            val hPad = (18 * dp).toInt()
            val vPad = (9 * dp).toInt()
            setPadding(hPad, vPad, hPad, vPad)
        }
        root.addView(
            hint,
            FrameLayout.LayoutParams(
                ViewGroup.LayoutParams.WRAP_CONTENT,
                ViewGroup.LayoutParams.WRAP_CONTENT,
                Gravity.BOTTOM or Gravity.CENTER_HORIZONTAL,
            ).apply {
                bottomMargin = (56 * dp).toInt()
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

private class QrViewfinderOverlay(
    context: android.content.Context,
    private val dp: Float,
) : View(context) {
    private val scrimPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
        color = Color.parseColor("#8C000000")
        style = Paint.Style.FILL
    }
    private val clearPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
        xfermode = PorterDuffXfermode(PorterDuff.Mode.CLEAR)
    }
    private val cornerPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
        color = Color.parseColor("#93C22B")
        style = Paint.Style.STROKE
        strokeWidth = 3.5f * dp
        strokeCap = Paint.Cap.ROUND
    }
    private val frameRect = RectF()
    private val cornerPath = Path()

    init {
        setLayerType(LAYER_TYPE_SOFTWARE, null)
    }

    override fun onDraw(canvas: Canvas) {
        super.onDraw(canvas)
        val side = (minOf(width, height) * 0.68f).coerceAtMost(280f * dp)
        val left = (width - side) / 2f
        val top = (height - side) / 2f
        frameRect.set(left, top, left + side, top + side)

        canvas.drawRect(0f, 0f, width.toFloat(), height.toFloat(), scrimPaint)
        val radius = 16f * dp
        canvas.drawRoundRect(frameRect, radius, radius, clearPaint)

        val arm = 24f * dp
        cornerPath.reset()
        // Top-left
        cornerPath.moveTo(frameRect.left, frameRect.top + arm)
        cornerPath.lineTo(frameRect.left, frameRect.top + radius)
        cornerPath.quadTo(frameRect.left, frameRect.top, frameRect.left + radius, frameRect.top)
        cornerPath.lineTo(frameRect.left + arm, frameRect.top)
        // Top-right
        cornerPath.moveTo(frameRect.right - arm, frameRect.top)
        cornerPath.lineTo(frameRect.right - radius, frameRect.top)
        cornerPath.quadTo(frameRect.right, frameRect.top, frameRect.right, frameRect.top + radius)
        cornerPath.lineTo(frameRect.right, frameRect.top + arm)
        // Bottom-right
        cornerPath.moveTo(frameRect.right, frameRect.bottom - arm)
        cornerPath.lineTo(frameRect.right, frameRect.bottom - radius)
        cornerPath.quadTo(frameRect.right, frameRect.bottom, frameRect.right - radius, frameRect.bottom)
        cornerPath.lineTo(frameRect.right - arm, frameRect.bottom)
        // Bottom-left
        cornerPath.moveTo(frameRect.left + arm, frameRect.bottom)
        cornerPath.lineTo(frameRect.left + radius, frameRect.bottom)
        cornerPath.quadTo(frameRect.left, frameRect.bottom, frameRect.left, frameRect.bottom - radius)
        cornerPath.lineTo(frameRect.left, frameRect.bottom - arm)
        canvas.drawPath(cornerPath, cornerPaint)
    }
}
