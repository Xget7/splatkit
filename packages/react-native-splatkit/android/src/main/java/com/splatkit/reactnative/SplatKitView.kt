package com.splatkit.reactnative

import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import android.widget.FrameLayout
import com.facebook.react.bridge.Arguments
import com.facebook.react.bridge.LifecycleEventListener
import com.facebook.react.bridge.WritableMap
import com.facebook.react.common.LifecycleState
import com.facebook.react.uimanager.ThemedReactContext
import com.facebook.react.uimanager.UIManagerHelper
import com.facebook.react.uimanager.events.Event
import com.splatkit.CameraMode
import com.splatkit.CameraPose
import com.splatkit.CameraResolution
import com.splatkit.CameraState
import com.splatkit.CharacterSettings
import com.splatkit.RenderPolicy
import com.splatkit.RenderPolicyResolution
import com.splatkit.SplatSurfaceView
import com.splatkit.WorldPoint
import java.io.File

private const val MIN_RENDER_SCALE = 0.1
private const val MAX_RENDER_SCALE = 2.0
private const val MAX_SH_DEGREE = 3
private const val MAX_CULL_MARGIN_DEGREES = 80.0
private const val MILLIS_PER_SECOND = 1000.0

internal class SplatKitEvent(
    surfaceId: Int,
    tag: Int,
    private val name: String,
    private val data: WritableMap
) : Event<SplatKitEvent>(surfaceId, tag) {
    override fun getEventName() = name
    override fun getEventData() = data
    override fun canCoalesce() = false
}

class SplatKitView(private val reactContext: ThemedReactContext) :
    FrameLayout(reactContext),
    LifecycleEventListener {
    private val main = Handler(Looper.getMainLooper())
    private val session = WorldSession()
    private var request: WorldRequest? = null

    // Props arrive one setter at a time; the transaction commits them together in commitProps.
    private var pendingRequest: WorldRequest? = null
    private var worldChanged = false
    private var nativeView: SplatSurfaceView? = null
    private var hostResumed = reactContext.lifecycleState == LifecycleState.RESUMED
    private var dropped = false
    private var paused = false
    private var renderScale = 1.0
    private var shDegree = 3
    private var linearBlending = false
    private var cullMarginDegrees = 10.0

    // Zero is the display's own maximum.
    private var maxFramesPerSecond = 0.0
    private var displayChanged = false

    // The last valid host policy, applied to the current engine and every engine built after.
    private var policy: RevisionedPolicy? = null
    private var policyChanged = false
    private var cameraRevisionSeen = 0
    private var cameraPending: RevisionedCamera? = null
    private var cameraAccepted: RevisionedCamera? = null
    private var cameraChanged = false
    private var collider: ColliderRequest? = null
    private var pendingCollider: ColliderRequest? = null
    private var colliderChanged = false
    private var character: CharacterSettings? = null
    private var characterChanged = false
    private var motionEnabled = false
    private var touchLookEnabled = true
    private var lookSensitivity = 0.004
    private var cameraPoseIntervalMillis = 0L
    private var navigationChanged = false

    init {
        reactContext.addLifecycleEventListener(this)
    }

    internal fun setWorld(value: WorldRequest?) {
        if (dropped) return
        if (value != null && value != request) {
            try {
                value.validate()
            } catch (error: IllegalArgumentException) {
                emitWorld(
                    value.requestId,
                    WorldPhase.FAILED,
                    0,
                    ErrorCode.INVALID_REQUEST,
                    error.message.orEmpty()
                )
                return
            }
        }
        pendingRequest = value
        worldChanged = value != request
    }

    internal fun invalidRequest(message: String) =
        emitWorld("", WorldPhase.FAILED, 0, ErrorCode.INVALID_REQUEST, message)

    internal fun setCollider(value: ColliderRequest?) {
        if (dropped) return
        if (value != null && value != collider) {
            try {
                value.validate()
            } catch (error: IllegalArgumentException) {
                emitCollider(
                    value.requestId,
                    ColliderPhase.FAILED,
                    ErrorCode.INVALID_REQUEST,
                    error.message.orEmpty()
                )
                return
            }
        }
        pendingCollider = value
        colliderChanged = value != collider
    }

    internal fun invalidCollider(message: String) =
        emitCollider("", ColliderPhase.FAILED, ErrorCode.INVALID_REQUEST, message)

    internal fun setCharacter(value: CharacterSettings?) {
        if (dropped || value == character) return
        character = value
        characterChanged = value != null
    }

    fun setMotionEnabled(value: Boolean) {
        motionEnabled = value
        navigationChanged = true
    }
    fun setTouchLookEnabled(value: Boolean) {
        touchLookEnabled = value
        navigationChanged = true
    }
    fun setLookSensitivity(value: Double) {
        require(value.isFinite() && value > 0) { "lookSensitivity must be finite and positive" }
        lookSensitivity = value
        navigationChanged = true
    }
    fun setCameraPoseInterval(seconds: Double) {
        require(seconds.isFinite() && seconds >= 0) {
            "cameraPoseInterval must be finite and not negative"
        }
        cameraPoseIntervalMillis = (seconds * MILLIS_PER_SECOND).toLong()
        navigationChanged = true
    }

    fun walk(forward: Double, right: Double) {
        nativeView?.setWalkVelocity(forward.toFloat(), right.toFloat())
    }

    fun look(deltaYaw: Double, deltaPitch: Double) {
        nativeView?.look(deltaYaw.toFloat(), deltaPitch.toFloat())
    }

    fun teleport(x: Double, y: Double, z: Double, yaw: Double, pitch: Double) {
        nativeView?.cameraPose =
            CameraPose(x.toFloat(), y.toFloat(), z.toFloat(), yaw.toFloat(), pitch.toFloat())
    }

    private fun finite(vararg values: Double) = values.all {
        it.isFinite() &&
            it.toFloat().isFinite()
    }

    // The arguments of the Fabric lookAt command, checked as doubles before narrowing.
    @Suppress("LongParameterList")
    fun lookAt(
        x: Double,
        y: Double,
        z: Double,
        targetX: Double,
        targetY: Double,
        targetZ: Double,
        upX: Double,
        upY: Double,
        upZ: Double
    ) {
        if (!finite(x, y, z, targetX, targetY, targetZ, upX, upY, upZ)) return
        nativeView?.lookAt(
            WorldPoint(x.toFloat(), y.toFloat(), z.toFloat()),
            WorldPoint(targetX.toFloat(), targetY.toFloat(), targetZ.toFloat()),
            WorldPoint(upX.toFloat(), upY.toFloat(), upZ.toFloat())
        )
    }

    fun setAnchor(x: Double, y: Double, z: Double) {
        if (finite(
                x,
                y,
                z
            )
        ) {
            nativeView?.setAnchor(WorldPoint(x.toFloat(), y.toFloat(), z.toFloat()))
        }
    }

    fun orbit(deltaAzimuth: Double, deltaElevation: Double) {
        if (finite(deltaAzimuth, deltaElevation)) {
            nativeView?.orbit(deltaAzimuth.toFloat(), deltaElevation.toFloat())
        }
    }

    fun dolly(deltaRadius: Double) {
        if (finite(deltaRadius)) nativeView?.dolly(deltaRadius.toFloat())
    }

    fun focus(requestId: String, x: Double, y: Double) {
        val hit = finite(x, y) && (nativeView?.focus(x.toFloat(), y.toFloat()) == true)
        emit(
            EventType.FOCUS_RESULT,
            Arguments.createMap().apply {
                putString("requestId", requestId)
                putBoolean("hit", hit)
            }
        )
    }

    fun animateOrbit(degrees: Double, degreesPerSecond: Double, easeInOut: Boolean) {
        if (finite(degrees, degreesPerSecond)) {
            nativeView?.animateOrbit(degrees.toFloat(), degreesPerSecond.toFloat(), easeInOut)
        }
    }

    fun setPaused(value: Boolean) {
        paused = value
        updateRunning()
    }
    fun setRenderScale(value: Double) {
        require(value.isFinite() && value in MIN_RENDER_SCALE..MAX_RENDER_SCALE) {
            "renderScale must be in $MIN_RENDER_SCALE..${MAX_RENDER_SCALE.toInt()}"
        }
        renderScale = value
        displayChanged = true
    }
    fun setShDegree(value: Int) {
        require(value in 0..MAX_SH_DEGREE) { "shDegree must be in 0..$MAX_SH_DEGREE" }
        shDegree = value
        displayChanged = true
    }
    fun setLinearBlending(value: Boolean) {
        linearBlending = value
        displayChanged = true
    }
    fun setMaxFramesPerSecond(value: Double) {
        require(value.isFinite() && value >= 0) {
            "maxFramesPerSecond must be finite and not negative"
        }
        maxFramesPerSecond = value
        displayChanged = true
    }
    fun setCullMarginDegrees(value: Double) {
        require(value.isFinite() && value in 0.0..MAX_CULL_MARGIN_DEGREES) {
            "cullMarginDegrees must be in 0..${MAX_CULL_MARGIN_DEGREES.toInt()}"
        }
        cullMarginDegrees = value
        displayChanged = true
    }

    /**
     * Stores the host policy; [commitProps] applies it to the current engine, and every engine
     * a later world builds re-applies it. Null forgets it: the current engine keeps what it
     * has, and later engines start from the backend fallback.
     */
    internal fun setPolicy(value: RevisionedPolicy?) {
        if (dropped || value == policy) return
        policy = value
        policyChanged = value != null
    }

    /** A malformed policy prop: reported by revision, and the last valid policy stays. */
    internal fun invalidPolicy(revision: Int, message: String) {
        val current = nativeView?.renderPolicy ?: RenderPolicy()
        emitPolicy(revision, RenderPolicyResolution(current, accepted = false, error = message))
    }

    internal fun setCamera(value: RevisionedCamera) {
        if (dropped || value.revision == cameraRevisionSeen) return
        cameraRevisionSeen = value.revision
        cameraPending = value
        cameraChanged = true
    }

    /** A malformed request leaves both the active camera and the retained request intact. */
    internal fun invalidCamera(revision: Int, message: String) {
        if (dropped || (revision > 0 && revision == cameraRevisionSeen)) return
        if (revision > 0) cameraRevisionSeen = revision
        emitCamera(
            revision,
            CameraResolution(
                nativeView?.cameraState ?: defaultCameraState(),
                accepted = false,
                error = message
            )
        )
    }

    private fun defaultCameraState() = CameraState(
        CameraMode.FIRST_PERSON,
        false,
        WorldPoint(0f, 0f, 0f),
        0f,
        0f,
        0f,
        0f
    )

    /**
     * Ends one prop transaction: a new world first, since its engine takes the display settings
     * and the policy too; an engine about to be replaced is not reconfigured.
     */
    internal fun commitProps() {
        if (dropped) return
        if (worldChanged) {
            worldChanged = false
            clearNative()
            request = pendingRequest
            if (isAttachedToWindow) createNative()
        }
        if (displayChanged) {
            displayChanged = false
            nativeView?.let(::applyDisplay)
        }
        if (policyChanged) nativeView?.takeIf { it.isAvailable }?.let(::applyPolicy)
        if (cameraChanged) nativeView?.takeIf { it.isAvailable }?.let { applyCamera(it) }
        if (navigationChanged) {
            navigationChanged = false
            nativeView?.let(::applyNavigation)
        }
        if (characterChanged) {
            characterChanged = false
            character?.let { nativeView?.setCharacter(it) }
        }
        if (colliderChanged) {
            colliderChanged = false
            collider = pendingCollider
            loadCollider()
        }
    }

    private fun applyDisplay(view: SplatSurfaceView) {
        view.renderScale = renderScale.toFloat()
        view.shDegree = shDegree
        view.linearBlending = linearBlending
        view.cullMarginDegrees = cullMarginDegrees.toFloat()
        view.maxFramesPerSecond = maxFramesPerSecond.takeIf { it > 0 }?.toFloat()
    }

    private fun applyNavigation(view: SplatSurfaceView) {
        view.setMotionEnabled(motionEnabled)
        view.touchLookEnabled = touchLookEnabled
        view.lookSensitivity = lookSensitivity.toFloat()
        view.cameraPoseIntervalMillis = cameraPoseIntervalMillis
    }

    private fun loadCollider() {
        val view = nativeView ?: return
        val request = collider ?: return
        view.loadCollider(File(request.filePath))
    }

    private fun applyPolicy(view: SplatSurfaceView) {
        policyChanged = false
        val requested = policy ?: return
        val token = session.generation
        view.applyRenderPolicy(requested.policy) { resolution ->
            // A replaced or released engine's outcome no longer describes this view.
            if (!dropped && token == session.generation) emitPolicy(requested.revision, resolution)
        }
    }

    private fun applyCamera(view: SplatSurfaceView, replayAccepted: Boolean = false) {
        cameraChanged = false
        val token = session.generation
        val requests = if (replayAccepted) {
            listOfNotNull(cameraAccepted, cameraPending)
        } else {
            listOfNotNull(cameraPending ?: cameraAccepted)
        }
        requests.distinctBy { it.revision }.forEach { requested ->
            view.applyCameraRequest(requested.request) { resolution ->
                if (dropped || token != session.generation) return@applyCameraRequest
                if (resolution.accepted) {
                    cameraAccepted = requested
                    if (cameraPending?.revision == requested.revision) cameraPending = null
                } else if (cameraPending?.revision == requested.revision) {
                    cameraPending = null
                }
                emitCamera(requested.revision, resolution)
            }
        }
    }

    private fun createNative() {
        val world = request ?: return
        if (dropped || nativeView != null) return
        val token = session.generation
        val view = SplatSurfaceView(reactContext)
        nativeView = view
        applyDisplay(view)
        view.listener = object : SplatSurfaceView.Listener {
            private fun outcome(phase: String, count: Int = 0, message: String = "") {
                if (dropped || !session.accept(token, phase)) return
                val code = if (phase == WorldPhase.FAILED) ErrorCode.WORLD_LOAD_FAILED else ""
                emitWorld(world.requestId, phase, count, code, message)
            }
            override fun onGpuFailed(message: String) {
                if (!dropped && session.accept(token, WorldPhase.FAILED)) {
                    emitWorld(world.requestId, WorldPhase.FAILED, 0, ErrorCode.GPU_FAILED, message)
                }
            }
            override fun onWorldReady(splatCount: Int) = outcome(WorldPhase.UPLOADED, splatCount)
            override fun onWorldFrameReady(splatCount: Int) =
                outcome(WorldPhase.FRAME_READY, splatCount)
            override fun onWorldFailed(message: String) =
                outcome(WorldPhase.FAILED, message = message)
            override fun onColliderReady() {
                if (!dropped && token == session.generation) {
                    emitCollider(collider?.requestId.orEmpty(), ColliderPhase.READY, "", "")
                }
            }
            override fun onColliderFailed(message: String) {
                if (!dropped && token == session.generation) {
                    emitCollider(
                        collider?.requestId.orEmpty(),
                        ColliderPhase.FAILED,
                        ErrorCode.COLLIDER_LOAD_FAILED,
                        message
                    )
                }
            }
        }
        view.cameraPoseListener = { pose ->
            if (!dropped && token == session.generation) {
                emit(
                    EventType.CAMERA_POSE,
                    Arguments.createMap().apply {
                        putDouble("x", pose.x.toDouble())
                        putDouble("y", pose.y.toDouble())
                        putDouble("z", pose.z.toDouble())
                        putDouble("yaw", pose.yaw.toDouble())
                        putDouble("pitch", pose.pitch.toDouble())
                    }
                )
            }
        }
        addView(view, LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.MATCH_PARENT))
        // Fabric lays this view out, but not native children added after mount: a later world's
        // view would stay 0x0, so Android would never create its surface.
        view.measure(
            MeasureSpec.makeMeasureSpec(width, MeasureSpec.EXACTLY),
            MeasureSpec.makeMeasureSpec(height, MeasureSpec.EXACTLY)
        )
        view.layout(0, 0, width, height)
        if (!view.isAvailable) {
            if (session.accept(token, WorldPhase.FAILED)) {
                emitWorld(
                    world.requestId,
                    WorldPhase.FAILED,
                    0,
                    ErrorCode.GPU_UNAVAILABLE,
                    "Vulkan initialization failed"
                )
            }
            return
        }
        emitCapabilities(view)
        // Queued on the render thread ahead of the load, so the decode observes the policy.
        applyPolicy(view)
        applyCamera(view, replayAccepted = true)
        applyNavigation(view)
        navigationChanged = false
        character?.let(view::setCharacter)
        characterChanged = false
        if (!applyLens(view, world, token)) return
        scheduleDecode(view, world)
        // This engine is new, so walk mode has to be rebuilt on it.
        loadCollider()
        updateRunning()
    }

    /** Validated already, so a refusal means the engine and the adapter disagree on a range. */
    private fun applyLens(view: SplatSurfaceView, world: WorldRequest, token: Long): Boolean {
        if (view.setLens(world.lens)) return true
        if (session.accept(token, WorldPhase.FAILED)) {
            emitWorld(
                world.requestId,
                WorldPhase.FAILED,
                0,
                ErrorCode.INVALID_REQUEST,
                "the engine refused the lens"
            )
        }
        return false
    }

    /** Queues the engine's sole decode behind the load-time options it reads. */
    private fun scheduleDecode(view: SplatSurfaceView, world: WorldRequest) {
        val file = File(world.filePath)
        view.sourceFrame = world.frame
        if (world.kind == WorldKind.TILESET) {
            // The SDK's tiled load takes no options; it reads these, set first, when the
            // tileset uploads. A tileset builds no tree, so it has no LOD capacity to set.
            view.maxShDegree = world.maxShDegree
            view.residencyBudget = world.residencyCapacitySplats
            view.loadTiledWorld(file)
        } else {
            view.loadWorld(
                file,
                world.maxShDegree,
                world.lodCapacitySplats,
                world.residencyCapacitySplats
            )
        }
    }

    private fun clearNative() {
        session.replace()
        main.removeCallbacks(statsTick)
        nativeView?.let {
            it.listener = null
            it.cameraPoseListener = null
            // Remove first so SurfaceHolder detaches before the render thread shuts down.
            removeView(it)
            it.release()
        }
        nativeView = null
    }

    private val shouldRun get() = !dropped && isAttachedToWindow && hostResumed && !paused

    private fun updateRunning() {
        main.removeCallbacks(statsTick)
        if (shouldRun) {
            nativeView?.resume()
            if (nativeView != null) main.postDelayed(statsTick, STATS_INTERVAL_MILLIS)
        } else {
            nativeView?.pause()
        }
    }

    private val statsTick = object : Runnable {
        override fun run() {
            if (!shouldRun) return
            val view = nativeView ?: return
            val world = request ?: return
            if (session.sample(SystemClock.uptimeMillis())) {
                val stats = view.readStats()
                emit(
                    EventType.STATS,
                    Arguments.createMap().apply {
                        putString("requestId", world.requestId)
                        putDouble("loadedSplats", stats.loadedSplatCount.toDouble())
                        putDouble("drawnSplats", stats.drawnSplatCount.toDouble())
                        // Zero is the SDK's own "not measured": the GPU and sort times are zero
                        // without timestamp queries, and the frame time is zero while nothing
                        // redraws. A host reads those as no measurement, which is what they are.
                        putDouble("frameMillis", stats.frameMillis.toDouble())
                        putBoolean("frameTimingAvailable", stats.frameMillis > 0f)
                        putDouble("gpuMillis", stats.gpuMillis.toDouble())
                        putBoolean("gpuTimingAvailable", stats.gpuMillis > 0f)
                        putDouble("sortMillis", stats.sortMillis.toDouble())
                        putBoolean("sortTimingAvailable", stats.sortMillis > 0f)
                    }
                )
            }
            main.postDelayed(this, STATS_INTERVAL_MILLIS)
        }
    }

    private fun emitWorld(id: String, phase: String, count: Int, code: String, message: String) {
        emit(
            EventType.WORLD,
            Arguments.createMap().apply {
                putString("requestId", id)
                putString("phase", phase)
                putDouble("loadedSplats", count.toDouble())
                putString("errorCode", code)
                putString("message", message)
            }
        )
    }

    private fun emitCollider(id: String, phase: String, code: String, message: String) {
        emit(
            EventType.COLLIDER,
            Arguments.createMap().apply {
                putString("requestId", id)
                putString("phase", phase)
                putString("errorCode", code)
                putString("message", message)
            }
        )
    }

    /** Native limits, features and accepted policy; emitted once per engine. */
    private fun emitCapabilities(view: SplatSurfaceView) {
        val caps = view.deviceCapabilities ?: return
        emit(
            EventType.CAPABILITIES,
            Arguments.createMap().apply {
                putInt("maxLodCapacitySplats", caps.limits.maxLodCapacitySplats)
                putInt("minResidencyCapacitySplats", caps.limits.minResidencyCapacitySplats)
                putInt("maxResidencyCapacitySplats", caps.limits.maxResidencyCapacitySplats)
                putBoolean("supportsHiZOcclusion", caps.supportsHiZOcclusion)
                putBoolean("supportsSubgroups", caps.supportsSubgroups)
                putInt("maxTextureDimension", caps.maxTextureDimension)
                putBoolean("policyLodErrorPixels", caps.policy.lodErrorPixels)
                putBoolean("policyAlphaThreshold", caps.policy.alphaThreshold)
                putBoolean("policySubpixelThreshold", caps.policy.subpixelThreshold)
                putBoolean("policyEnableFrustumCulling", caps.policy.enableFrustumCulling)
                putBoolean("policyEnableHiZOcclusion", caps.policy.enableHiZOcclusion)
                putBoolean("policyEnableEarlyTermination", caps.policy.enableEarlyTermination)
                putBoolean("policySortDepth", caps.policy.sortDepth)
            }
        )
    }

    /** The outcome and the policy in effect afterwards, tagged with the revision it answers. */
    private fun emitPolicy(revision: Int, resolution: RenderPolicyResolution) {
        val outcome = policyOutcome(resolution)
        val effective = resolution.effective
        emit(
            EventType.POLICY,
            Arguments.createMap().apply {
                putInt("revision", revision)
                putString("phase", outcome.phase)
                putString("errorCode", outcome.errorCode)
                putString("message", outcome.message)
                putDouble("lodErrorPixels", effective.lodErrorPixels.toDouble())
                putDouble("alphaThreshold", effective.alphaThreshold.toDouble())
                putDouble("subpixelThreshold", effective.subpixelThreshold.toDouble())
                putBoolean("enableFrustumCulling", effective.enableFrustumCulling)
                putBoolean("enableHiZOcclusion", effective.enableHiZOcclusion)
                putBoolean("enableEarlyTermination", effective.enableEarlyTermination)
                putInt("sortDepth", effective.sortDepth.wire)
            }
        )
    }

    private fun emitCamera(revision: Int, resolution: CameraResolution) {
        val effective = resolution.effective
        emit(
            EventType.CAMERA,
            Arguments.createMap().apply {
                putInt("revision", revision)
                putInt("mode", effective.mode.wire)
                putDouble("anchorX", effective.anchor.x.toDouble())
                putDouble("anchorY", effective.anchor.y.toDouble())
                putDouble("anchorZ", effective.anchor.z.toDouble())
                putDouble("radius", effective.radius.toDouble())
                putDouble("azimuth", effective.azimuth.toDouble())
                putDouble("elevation", effective.elevation.toDouble())
                putDouble("orbitRadiansPerSecond", effective.orbitRadiansPerSecond.toDouble())
                putBoolean("hasAnchor", effective.hasAnchor)
                putString(
                    "phase",
                    if (resolution.accepted) CameraPhase.APPLIED else CameraPhase.REJECTED
                )
                putString("errorCode", if (resolution.accepted) "" else ErrorCode.INVALID_CAMERA)
                putString("message", resolution.error)
            }
        )
    }

    private fun emit(name: String, payload: WritableMap) {
        if (dropped) return
        UIManagerHelper.getEventDispatcher(
            reactContext
        )?.dispatchEvent(SplatKitEvent(UIManagerHelper.getSurfaceId(this), id, name, payload))
    }

    override fun onAttachedToWindow() {
        super.onAttachedToWindow()
        createNative()
        updateRunning()
    }
    override fun onDetachedFromWindow() {
        nativeView?.pause()
        main.removeCallbacks(statsTick)
        super.onDetachedFromWindow()
    }
    override fun onHostResume() {
        hostResumed = true
        updateRunning()
    }
    override fun onHostPause() {
        hostResumed = false
        updateRunning()
    }
    override fun onHostDestroy() {
        dispose()
    }

    fun dispose() {
        if (dropped) return
        dropped = true
        reactContext.removeLifecycleEventListener(this)
        clearNative()
        request = null
        pendingRequest = null
        policy = null
        cameraPending = null
        cameraAccepted = null
        collider = null
        pendingCollider = null
        character = null
    }
}
