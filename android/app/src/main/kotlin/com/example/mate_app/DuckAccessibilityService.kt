package com.example.mate_app

import android.accessibilityservice.AccessibilityService
import android.content.Context
import android.graphics.Rect
import android.os.SystemClock
import android.provider.Settings
import android.view.accessibility.AccessibilityEvent
import android.view.accessibility.AccessibilityNodeInfo
import android.view.accessibility.AccessibilityWindowInfo
import org.json.JSONArray
import org.json.JSONObject
import java.io.File
import kotlin.math.abs

/**
 * Reads visible UI bounds and the on-screen keyboard from external apps and
 * writes normalized center-origin dp ledges to cache/duck_ui_ledges.json so
 * MicroDuck can jump onto and walk along real app UI elements.
 */
class DuckAccessibilityService : AccessibilityService() {

    private data class Ledge(
        val left: Float,
        val right: Float,
        val y: Float,
        val kind: String
    )

    private var lastScanElapsedMs: Long = 0L

    override fun onServiceConnected() {
        super.onServiceConnected()
        isRunning = true
        scanAndPublishLedges(force = true)
    }

    override fun onAccessibilityEvent(event: AccessibilityEvent?) {
        scanAndPublishLedges(force = false)
    }

    override fun onInterrupt() {
        isRunning = false
        clearLedgesFile()
    }

    override fun onDestroy() {
        isRunning = false
        clearLedgesFile()
        super.onDestroy()
    }

    private fun scanAndPublishLedges(force: Boolean) {
        val now = SystemClock.elapsedRealtime()
        if (!force && now - lastScanElapsedMs < MIN_SCAN_INTERVAL_MS) return
        lastScanElapsedMs = now

        val dm = resources.displayMetrics
        val density = if (dm.density > 0f) dm.density else 1f
        val screenWDp = dm.widthPixels / density
        val screenHDp = dm.heightPixels / density
        val halfW = screenWDp / 2f
        val halfH = screenHDp / 2f

        val collected = mutableListOf<Ledge>()
        var activePkg = ""

        // 1. Detect on-screen soft keyboard window (highest priority)
        try {
            val winList = windows
            if (winList != null) {
                val rect = Rect()
                for (win in winList) {
                    if (win.type == AccessibilityWindowInfo.TYPE_INPUT_METHOD) {
                        win.getBoundsInScreen(rect)
                        val topDp = rect.top / density
                        if (topDp in 130f..(screenHDp - 110f)) {
                            collected.add(
                                Ledge(
                                    left = -(halfW - 10f),
                                    right = halfW - 10f,
                                    y = topDp - halfH,
                                    kind = "keyboard"
                                )
                            )
                        }
                    }
                }
            }
        } catch (_: Throwable) {
        }

        // 2. Scan active external app UI tree (skip our own app)
        try {
            val root = rootInActiveWindow
            if (root != null) {
                activePkg = root.packageName?.toString() ?: ""
                if (activePkg.isNotEmpty() && activePkg != packageName) {
                    val queue = ArrayDeque<Pair<AccessibilityNodeInfo, Int>>()
                    queue.add(root to 0)
                    var visited = 0
                    val rect = Rect()

                    while (queue.isNotEmpty() && visited < MAX_NODES) {
                        val (node, depth) = queue.removeFirst()
                        visited++

                        if (depth > 0 && node.isVisibleToUser) {
                            node.getBoundsInScreen(rect)
                            val wDp = rect.width() / density
                            val hDp = rect.height() / density
                            val topDp = rect.top / density
                            val leftDp = rect.left / density
                            val rightDp = rect.right / density
                            val cls = node.className?.toString() ?: ""

                            val isScrollContainer = !node.isClickable && (
                                cls.contains("ScrollView", ignoreCase = true) ||
                                    cls.contains("RecyclerView", ignoreCase = true) ||
                                    cls.contains("ListView", ignoreCase = true) ||
                                    cls.contains("WebView", ignoreCase = true) ||
                                    cls.contains("ViewPager", ignoreCase = true)
                                )

                            val isSurfaceWidget = node.isClickable ||
                                cls.contains("Button", ignoreCase = true) ||
                                cls.contains("EditText", ignoreCase = true) ||
                                cls.contains("CardView", ignoreCase = true) ||
                                cls.contains("Toolbar", ignoreCase = true) ||
                                cls.contains("AppBar", ignoreCase = true) ||
                                cls.contains("TabLayout", ignoreCase = true) ||
                                cls.contains("ImageView", ignoreCase = true) ||
                                cls.contains("TextView", ignoreCase = true) ||
                                cls.contains("ViewGroup", ignoreCase = true)

                            if (!isScrollContainer &&
                                isSurfaceWidget &&
                                wDp >= 95f &&
                                hDp in 32f..(screenHDp * 0.45f) &&
                                hDp <= screenHDp * 0.58f &&
                                topDp in 90f..(screenHDp - 120f)
                            ) {
                                val candidateY = topDp - halfH
                                val duplicate = collected.any {
                                    abs(it.y - candidateY) < 56f
                                }
                                if (!duplicate) {
                                    collected.add(
                                        Ledge(
                                            left = (leftDp - halfW).coerceIn(-halfW + 8f, halfW - 60f),
                                            right = (rightDp - halfW).coerceIn(-halfW + 60f, halfW - 8f),
                                            y = candidateY,
                                            kind = "ui"
                                        )
                                    )
                                }
                            }
                        }

                        if (depth < MAX_DEPTH && collected.size < MAX_LEDGES + 4) {
                            val count = node.childCount
                            for (i in 0 until count) {
                                val child = node.getChild(i) ?: continue
                                queue.add(child to (depth + 1))
                            }
                        }

                        if (node !== root) {
                            try {
                                @Suppress("DEPRECATION")
                                node.recycle()
                            } catch (_: Throwable) {
                            }
                        }
                    }

                    // Recycle any remaining queued children
                    while (queue.isNotEmpty()) {
                        val (n, _) = queue.removeFirst()
                        if (n !== root) {
                            try {
                                @Suppress("DEPRECATION")
                                n.recycle()
                            } catch (_: Throwable) {
                            }
                        }
                    }
                }
                try {
                    @Suppress("DEPRECATION")
                    root.recycle()
                } catch (_: Throwable) {
                }
            }
        } catch (_: Throwable) {
        }

        val finalLedges = collected.sortedBy { it.y }.take(MAX_LEDGES)
        writeLedgesJson(activePkg, screenWDp, screenHDp, finalLedges)
    }

    private fun writeLedgesJson(
        pkg: String,
        screenWDp: Float,
        screenHDp: Float,
        ledges: List<Ledge>
    ) {
        try {
            val arr = JSONArray()
            for (l in ledges) {
                arr.put(
                    JSONObject().apply {
                        put("l", l.left.toDouble())
                        put("r", l.right.toDouble())
                        put("y", l.y.toDouble())
                        put("k", l.kind)
                    }
                )
            }
            val rootObj = JSONObject().apply {
                put("ts", System.currentTimeMillis())
                put("pkg", pkg)
                put("sw", screenWDp.toDouble())
                put("sh", screenHDp.toDouble())
                put("ledges", arr)
            }

            val cacheFile = File(applicationContext.cacheDir, LEDGES_FILE_NAME)
            val tmpFile = File(applicationContext.cacheDir, "$LEDGES_FILE_NAME.tmp")
            tmpFile.writeText(rootObj.toString(), Charsets.UTF_8)
            tmpFile.renameTo(cacheFile)
        } catch (_: Throwable) {
        }
    }

    private fun clearLedgesFile() {
        val dm = resources.displayMetrics
        val density = if (dm.density > 0f) dm.density else 1f
        writeLedgesJson("", dm.widthPixels / density, dm.heightPixels / density, emptyList())
    }

    companion object {
        const val LEDGES_FILE_NAME = "duck_ui_ledges.json"
        private const val MIN_SCAN_INTERVAL_MS = 320L
        private const val MAX_DEPTH = 10
        private const val MAX_NODES = 90
        private const val MAX_LEDGES = 4

        @Volatile
        var isRunning: Boolean = false

        fun isServiceEnabled(context: Context): Boolean {
            if (isRunning) return true
            return try {
                val enabled = Settings.Secure.getString(
                    context.contentResolver,
                    Settings.Secure.ENABLED_ACCESSIBILITY_SERVICES
                ) ?: return false
                enabled.contains(DuckAccessibilityService::class.java.simpleName)
            } catch (_: Throwable) {
                false
            }
        }
    }
}
