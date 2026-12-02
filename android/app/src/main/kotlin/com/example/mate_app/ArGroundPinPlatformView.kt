package com.example.mate_app

import android.content.Context
import android.opengl.Matrix
import android.view.View
import android.widget.FrameLayout
import androidx.lifecycle.LifecycleOwner
import androidx.lifecycle.setViewTreeLifecycleOwner
import com.google.ar.core.Anchor
import com.google.ar.core.Config
import com.google.ar.core.DepthPoint
import com.google.ar.core.Frame
import com.google.ar.core.HitResult
import com.google.ar.core.Plane
import com.google.ar.core.Point
import com.google.ar.core.Pose
import com.google.ar.core.TrackingState
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.StandardMessageCodec
import io.flutter.plugin.platform.PlatformView
import io.flutter.plugin.platform.PlatformViewFactory
import io.github.sceneview.ar.ARSceneView
import io.github.sceneview.ar.node.AnchorNode
import io.github.sceneview.math.Color
import io.github.sceneview.math.Position
import io.github.sceneview.math.Size
import io.github.sceneview.node.CubeNode
import io.github.sceneview.node.CylinderNode
import io.github.sceneview.node.Node
import io.github.sceneview.node.SphereNode
import java.util.concurrent.ConcurrentLinkedQueue
import kotlin.math.hypot

class ArGroundPinViewFactory(
    private val messenger: BinaryMessenger,
    private val lifecycleOwner: LifecycleOwner
) : PlatformViewFactory(StandardMessageCodec.INSTANCE) {
    override fun create(context: Context, viewId: Int, args: Any?): PlatformView {
        return ArGroundPinPlatformView(context, messenger, lifecycleOwner)
    }
}

class ArGroundPinPlatformView(
    context: Context,
    messenger: BinaryMessenger,
    lifecycleOwner: LifecycleOwner
) : PlatformView, MethodChannel.MethodCallHandler {

    private data class GroundPin(
        val id: String,
        var anchor: Anchor?,
        val node: Node,
        var x: Float,
        var y: Float,
        var z: Float
    )

    private val container = FrameLayout(context)
    private val arSceneView = ARSceneView(context)
    private val channel = MethodChannel(messenger, "com.example.mate_app/ar_ground_pin")

    private val pins = mutableListOf<GroundPin>()
    private val pendingPins = ConcurrentLinkedQueue<Pair<Float, Float>>()
    private val scanTileAnchors = mutableMapOf<Plane, AnchorNode>()

    private val projMatrix = FloatArray(16)
    private val viewMatrix = FloatArray(16)
    private val vpMatrix = FloatArray(16)

    private var scanVisualsEnabled = true
    private var lastFrameSendMs = 0L
    private var lastFloorY: Float? = null
    private var nextPinSeq = 1
    private var arErrorReported = false

    @Volatile
    private var isDisposed = false

    // Cached MaterialInstances to avoid leaking Filament materials across frames
    private val scanTileMat by lazy {
        arSceneView.materialLoader.createColorInstance(Color(0.0f, 0.92f, 1.0f, 0.22f))
    }
    private val scanMarkerMat by lazy {
        arSceneView.materialLoader.createColorInstance(Color(1.0f, 0.48f, 0.12f, 0.90f))
    }
    private val pinBaseMat by lazy {
        arSceneView.materialLoader.createColorInstance(Color(0.0f, 0.85f, 1.0f, 0.92f))
    }
    private val pinStemMat by lazy {
        arSceneView.materialLoader.createColorInstance(Color(0.95f, 0.98f, 1.0f, 0.95f))
    }
    private val pinTopMat by lazy {
        arSceneView.materialLoader.createColorInstance(Color(1.0f, 0.48f, 0.12f, 0.98f))
    }

    init {
        channel.setMethodCallHandler(this)
        container.setViewTreeLifecycleOwner(lifecycleOwner)
        arSceneView.setViewTreeLifecycleOwner(lifecycleOwner)
        container.addView(
            arSceneView,
            FrameLayout.LayoutParams(
                FrameLayout.LayoutParams.MATCH_PARENT,
                FrameLayout.LayoutParams.MATCH_PARENT
            )
        )

        try {
            arSceneView.planeRenderer.isEnabled = true
            arSceneView.planeRenderer.isVisible = true

            arSceneView.onSessionFailed = { exception ->
                reportArError(exception.message ?: "Không khởi tạo được phiên ARCore")
            }

            arSceneView.configureSession { _, config ->
                config.depthMode = Config.DepthMode.AUTOMATIC
                config.lightEstimationMode = Config.LightEstimationMode.ENVIRONMENTAL_HDR
                config.planeFindingMode = Config.PlaneFindingMode.HORIZONTAL_AND_VERTICAL
            }

            arSceneView.onSessionUpdated = { _, frame ->
                if (!isDisposed) {
                    onArFrame(frame)
                }
            }
        } catch (e: Exception) {
            reportArError(e.message ?: "ARCore không khả dụng trên thiết bị này")
        }
    }

    private fun reportArError(message: String) {
        if (isDisposed || arErrorReported) return
        arErrorReported = true
        try {
            channel.invokeMethod("onArError", mapOf("message" to message))
        } catch (_: Exception) {
        }
    }

    private fun onArFrame(frame: Frame) {
        try {
            val session = arSceneView.session
            val trackedPlanes = session?.getAllTrackables(Plane::class.java)
                ?.filter { it.trackingState == TrackingState.TRACKING }
                ?: emptyList()

            if (scanVisualsEnabled) {
                updateScanVisualizerTiles(trackedPlanes)
            }

            var addedPinThisFrame = false
            while (pendingPins.isNotEmpty()) {
                val req = pendingPins.poll() ?: break
                if (pinAtNormalizedInternal(frame, req.first, req.second)) {
                    addedPinThisFrame = true
                }
            }

            // Sync drift-corrected ARCore anchor poses
            for (pin in pins) {
                val anchor = pin.anchor
                if (anchor != null && anchor.trackingState == TrackingState.TRACKING) {
                    val pose = anchor.pose
                    pin.x = pose.tx()
                    pin.y = pose.ty()
                    pin.z = pose.tz()
                }
            }

            val now = System.currentTimeMillis()
            if (addedPinThisFrame || now - lastFrameSendMs >= 16L) {
                lastFrameSendMs = now
                sendFrameToFlutter(frame, trackedPlanes)
            }
        } catch (_: Exception) {
        }
    }

    private fun updateScanVisualizerTiles(trackedPlanes: List<Plane>) {
        // Remove subsumed or stopped plane tiles
        val toRemove = scanTileAnchors.keys.filter {
            it.subsumedBy != null || it.trackingState == TrackingState.STOPPED
        }
        for (plane in toRemove) {
            scanTileAnchors.remove(plane)?.let { node ->
                try {
                    arSceneView.removeChildNode(node)
                    node.destroy()
                } catch (_: Exception) {
                }
            }
        }

        val engine = arSceneView.engine
        val sortedPlanes = trackedPlanes
            .filter { it.subsumedBy == null }
            .sortedBy { if (it.type == Plane.Type.HORIZONTAL_UPWARD_FACING) 0 else 1 }

        for (plane in sortedPlanes) {
            if (scanTileAnchors[plane] == null && scanTileAnchors.size < 14) {
                try {
                    val anchor = plane.createAnchor(plane.centerPose)
                    val anchorNode = AnchorNode(engine, anchor).apply {
                        isVisible = scanVisualsEnabled
                    }
                    val w = plane.extentX.coerceIn(0.3f, 2.4f)
                    val d = plane.extentZ.coerceIn(0.3f, 2.4f)

                    anchorNode.addChildNode(
                        CubeNode(
                            engine = engine,
                            size = Size(w, 0.006f, d),
                            center = Position(0f, 0.004f, 0f),
                            materialInstance = scanTileMat
                        )
                    )
                    anchorNode.addChildNode(
                        CylinderNode(
                            engine = engine,
                            radius = 0.04f,
                            height = 0.01f,
                            center = Position(0f, 0.01f, 0f),
                            materialInstance = scanMarkerMat
                        )
                    )
                    arSceneView.addChildNode(anchorNode)
                    scanTileAnchors[plane] = anchorNode
                } catch (_: Exception) {
                }
            }
        }
    }

    private fun pickBestHit(hits: List<HitResult>): HitResult? {
        val horizontalPlaneHit = hits.firstOrNull { hit ->
            val t = hit.trackable
            t is Plane &&
                t.type == Plane.Type.HORIZONTAL_UPWARD_FACING &&
                t.isPoseInPolygon(hit.hitPose)
        }
        if (horizontalPlaneHit != null) return horizontalPlaneHit

        val anyPlaneHit = hits.firstOrNull { hit ->
            val t = hit.trackable
            t is Plane && t.isPoseInPolygon(hit.hitPose)
        }
        if (anyPlaneHit != null) return anyPlaneHit

        return hits.firstOrNull { hit ->
            val t = hit.trackable
            t is DepthPoint || t is Point
        }
    }

    private fun pinAtNormalizedInternal(frame: Frame, normX: Float, normY: Float): Boolean {
        return try {
            val session = arSceneView.session
            val isTracking = frame.camera.trackingState == TrackingState.TRACKING
            val camPose = frame.camera.displayOrientedPose

            var validHit: HitResult? = null
            if (isTracking && arSceneView.width > 0 && arSceneView.height > 0) {
                try {
                    val px = (normX * arSceneView.width).coerceIn(0f, arSceneView.width.toFloat())
                    val py = (normY * arSceneView.height).coerceIn(0f, arSceneView.height.toFloat())
                    val hits = frame.hitTest(px, py)
                    validHit = pickBestHit(hits)
                } catch (_: Exception) {
                }
            }

            val nearestPlane = if (validHit == null && isTracking && session != null) {
                session.getAllTrackables(Plane::class.java)
                    .filter {
                        it.trackingState == TrackingState.TRACKING &&
                            it.subsumedBy == null &&
                            it.type == Plane.Type.HORIZONTAL_UPWARD_FACING
                    }
                    .minByOrNull { p ->
                        val pp = p.centerPose
                        hypot((pp.tx() - camPose.tx()).toDouble(), (pp.tz() - camPose.tz()).toDouble())
                    }
            } else {
                null
            }

            var anchor: Anchor? = null
            val wx: Float
            val wy: Float
            val wz: Float

            if (validHit != null) {
                anchor = try {
                    validHit.createAnchor()
                } catch (_: Exception) {
                    null
                }
                val hp = anchor?.pose ?: validHit.hitPose
                wx = hp.tx()
                wy = hp.ty()
                wz = hp.tz()
                lastFloorY = wy
            } else if (nearestPlane != null) {
                val pp = nearestPlane.centerPose
                anchor = try {
                    nearestPlane.createAnchor(pp)
                } catch (_: Exception) {
                    null
                }
                wx = pp.tx()
                wy = pp.ty()
                wz = pp.tz()
                lastFloorY = wy
            } else {
                val zAxis = camPose.zAxis
                val forwardX = -zAxis[0]
                val forwardZ = -zAxis[2]
                val len = hypot(forwardX.toDouble(), forwardZ.toDouble()).toFloat().coerceAtLeast(0.01f)
                wx = camPose.tx() + (forwardX / len) * 1.35f
                wy = lastFloorY ?: (camPose.ty() - 0.85f)
                wz = camPose.tz() + (forwardZ / len) * 1.35f
                if (isTracking && session != null) {
                    anchor = try {
                        session.createAnchor(Pose.makeTranslation(wx, wy, wz))
                    } catch (_: Exception) {
                        null
                    }
                }
            }

            val engine = arSceneView.engine
            val pinNode: Node = if (anchor != null) {
                AnchorNode(engine, anchor)
            } else {
                Node(engine).apply {
                    position = Position(wx, wy, wz)
                }
            }.apply {
                addChildNode(
                    CylinderNode(
                        engine = engine,
                        radius = 0.055f,
                        height = 0.006f,
                        center = Position(0f, 0.003f, 0f),
                        materialInstance = pinBaseMat
                    )
                )
                addChildNode(
                    CubeNode(
                        engine = engine,
                        size = Size(0.006f, 0.16f, 0.006f),
                        center = Position(0f, 0.08f, 0f),
                        materialInstance = pinStemMat
                    )
                )
                addChildNode(
                    SphereNode(
                        engine = engine,
                        radius = 0.018f,
                        center = Position(0f, 0.17f, 0f),
                        materialInstance = pinTopMat
                    )
                )
            }

            arSceneView.addChildNode(pinNode)
            val pinId = "pin_${nextPinSeq++}"
            val pin = GroundPin(pinId, anchor, pinNode, wx, wy, wz)
            pins.add(pin)

            try {
                channel.invokeMethod(
                    "onPinAdded",
                    mapOf(
                        "id" to pinId,
                        "x" to wx.toDouble(),
                        "y" to wy.toDouble(),
                        "z" to wz.toDouble(),
                        "count" to pins.size
                    )
                )
            } catch (_: Exception) {
            }
            true
        } catch (_: Exception) {
            false
        }
    }

    private fun sendFrameToFlutter(frame: Frame, trackedPlanes: List<Plane>) {
        val camera = frame.camera
        val isTracking = camera.trackingState == TrackingState.TRACKING
        camera.getProjectionMatrix(projMatrix, 0, 0.05f, 100f)
        camera.getViewMatrix(viewMatrix, 0)
        Matrix.multiplyMM(vpMatrix, 0, projMatrix, 0, viewMatrix, 0)

        val camPose = camera.displayOrientedPose

        var reticleValid = false
        var reticleOnPlane = false
        var reticleX = 0f
        var reticleY = 0f
        var reticleZ = 0f

        if (isTracking && arSceneView.width > 0 && arSceneView.height > 0) {
            try {
                val cx = arSceneView.width * 0.5f
                val cy = arSceneView.height * 0.56f
                val hits = frame.hitTest(cx, cy)
                val bestHit = pickBestHit(hits)
                if (bestHit != null) {
                    val hp = bestHit.hitPose
                    reticleValid = true
                    reticleOnPlane = bestHit.trackable is Plane
                    reticleX = hp.tx()
                    reticleY = hp.ty()
                    reticleZ = hp.tz()
                    if (reticleOnPlane) {
                        lastFloorY = reticleY
                    }
                }
            } catch (_: Exception) {
            }
        }

        if (!reticleValid && isTracking) {
            val zAxis = camPose.zAxis
            val fwdX = -zAxis[0]
            val fwdY = -zAxis[1]
            val fwdZ = -zAxis[2]
            val targetFloorY = lastFloorY ?: trackedPlanes
                .firstOrNull { it.type == Plane.Type.HORIZONTAL_UPWARD_FACING }
                ?.centerPose?.ty()
                ?: (camPose.ty() - 0.85f)

            if (fwdY < -0.05f) {
                val t = ((targetFloorY - camPose.ty()) / fwdY).coerceIn(0.45f, 4.5f)
                reticleX = camPose.tx() + fwdX * t
                reticleY = targetFloorY
                reticleZ = camPose.tz() + fwdZ * t
            } else {
                val len = hypot(fwdX.toDouble(), fwdZ.toDouble()).toFloat().coerceAtLeast(0.01f)
                reticleX = camPose.tx() + (fwdX / len) * 1.35f
                reticleY = targetFloorY
                reticleZ = camPose.tz() + (fwdZ / len) * 1.35f
            }
            reticleValid = true
            reticleOnPlane = false
        }

        val pointsCount = try {
            frame.acquirePointCloud().use { it.points.remaining() / 4 }
        } catch (_: Exception) {
            0
        }

        val trackingQuality = when {
            !isTracking -> "INITIALIZING"
            trackedPlanes.isNotEmpty() -> "LOCKED"
            else -> "SCANNING"
        }

        val pinPayload = pins.map { p ->
            mapOf(
                "id" to p.id,
                "x" to p.x.toDouble(),
                "y" to p.y.toDouble(),
                "z" to p.z.toDouble()
            )
        }

        try {
            channel.invokeMethod(
                "onArFrame",
                mapOf(
                    "tracking" to isTracking,
                    "trackingQuality" to trackingQuality,
                    "planes" to trackedPlanes.size,
                    "points" to pointsCount,
                    "vp" to vpMatrix.map { it.toDouble() },
                    "projY" to projMatrix[5].toDouble(),
                    "camX" to camPose.tx().toDouble(),
                    "camY" to camPose.ty().toDouble(),
                    "camZ" to camPose.tz().toDouble(),
                    "reticleValid" to reticleValid,
                    "reticleOnPlane" to reticleOnPlane,
                    "reticleX" to reticleX.toDouble(),
                    "reticleY" to reticleY.toDouble(),
                    "reticleZ" to reticleZ.toDouble(),
                    "pins" to pinPayload
                )
            )
        } catch (_: Exception) {
        }
    }

    override fun getView(): View = container

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        if (isDisposed) {
            result.success(false)
            return
        }
        when (call.method) {
            "pinAtNormalized" -> {
                val normX = (call.argument<Double>("normX") ?: 0.5).toFloat()
                val normY = (call.argument<Double>("normY") ?: 0.56).toFloat()
                pendingPins.offer(Pair(normX, normY))
                result.success(true)
            }
            "undoPin" -> {
                if (pins.isNotEmpty()) {
                    val last = pins.removeAt(pins.lastIndex)
                    try {
                        last.anchor?.detach()
                        arSceneView.removeChildNode(last.node)
                        last.node.destroy()
                    } catch (_: Exception) {
                    }
                }
                result.success(pins.size)
            }
            "clearPins" -> {
                clearAllPins()
                result.success(true)
            }
            "setScanVisuals" -> {
                val visible = call.argument<Boolean>("visible") ?: true
                scanVisualsEnabled = visible
                arSceneView.planeRenderer.isVisible = visible
                for (node in scanTileAnchors.values) {
                    node.isVisible = visible
                }
                result.success(true)
            }
            else -> result.notImplemented()
        }
    }

    private fun clearAllPins() {
        for (pin in pins) {
            try {
                pin.anchor?.detach()
                arSceneView.removeChildNode(pin.node)
                pin.node.destroy()
            } catch (_: Exception) {
            }
        }
        pins.clear()
    }

    private fun clearScanTiles() {
        for (node in scanTileAnchors.values) {
            try {
                arSceneView.removeChildNode(node)
                node.destroy()
            } catch (_: Exception) {
            }
        }
        scanTileAnchors.clear()
    }

    override fun dispose() {
        isDisposed = true
        arSceneView.onSessionUpdated = null
        channel.setMethodCallHandler(null)
        pendingPins.clear()
        clearAllPins()
        clearScanTiles()
        try {
            arSceneView.session?.pause()
        } catch (_: Exception) {
        }
        container.removeAllViews()
    }
}
