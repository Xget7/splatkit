package com.splatkit.reactnative

import com.facebook.react.bridge.ReadableMap
import com.facebook.react.uimanager.SimpleViewManager
import com.facebook.react.uimanager.ThemedReactContext
import com.facebook.react.uimanager.ViewManagerDelegate
import com.facebook.react.viewmanagers.SplatKitViewManagerDelegate
import com.facebook.react.viewmanagers.SplatKitViewManagerInterface
import com.splatkit.CharacterSettings

// Codegen sends an absent lens field as zero or leaves it out; either keeps the engine default.
private fun ReadableMap.lensField(key: String): Float? =
    if (hasKey(key) && !isNull(key)) getDouble(key).takeIf { it != 0.0 }?.toFloat() else null

// Codegen sends an absent frame as empty or leaves it out; either keeps each file's own frame.
private fun ReadableMap.sourceFrame(): String? =
    if (hasKey("sourceFrame") && !isNull("sourceFrame")) {
        getString("sourceFrame")?.ifEmpty { null }
    } else {
        null
    }

/**
 * Runs [apply] on a prop from JS and hands a malformed one to [reject] instead of crashing the
 * host. ReadableMap getters and the prop parsers throw several RuntimeException subtypes.
 */
@Suppress("TooGenericExceptionCaught")
private inline fun parseProp(fallback: String, reject: (String) -> Unit, apply: () -> Unit) {
    try {
        apply()
    } catch (error: RuntimeException) {
        reject(error.message ?: fallback)
    }
}

class SplatKitViewManager :
    SimpleViewManager<SplatKitView>(),
    SplatKitViewManagerInterface<SplatKitView> {
    private val generatedDelegate = SplatKitViewManagerDelegate(this)
    override fun getDelegate(): ViewManagerDelegate<SplatKitView> = generatedDelegate
    override fun getName() = "SplatKitView"
    override fun createViewInstance(context: ThemedReactContext) = SplatKitView(context)
    override fun setPaused(view: SplatKitView, value: Boolean) = view.setPaused(value)
    override fun setRenderScale(view: SplatKitView, value: Double) = view.setRenderScale(value)
    override fun setShDegree(view: SplatKitView, value: Int) = view.setShDegree(value)
    override fun setWorld(view: SplatKitView, value: ReadableMap?) {
        if (value == null) {
            view.setWorld(null)
            return
        }
        parseProp("Malformed world request", view::invalidRequest) {
            // Optional on the wire: a request written before tilesets is a file.
            val kind = if (value.hasKey("kind") && !value.isNull("kind")) {
                value.int32("kind")
            } else {
                WorldKind.FILE
            }
            view.setWorld(
                WorldRequest(
                    value.getString("requestId") ?: "",
                    value.getString("filePath") ?: "",
                    kind,
                    value.int32("maxShDegree"),
                    value.int32("lodCapacitySplats"),
                    value.int32("residencyCapacitySplats"),
                    value.lensField("fieldOfViewDegrees"),
                    value.lensField("nearPlane"),
                    value.lensField("farPlane"),
                    value.sourceFrame()
                )
            )
        }
    }
    override fun setLinearBlending(view: SplatKitView, value: Boolean) =
        view.setLinearBlending(value)
    override fun setCullMarginDegrees(view: SplatKitView, value: Double) =
        view.setCullMarginDegrees(value)
    override fun setMaxFramesPerSecond(view: SplatKitView, value: Double) =
        view.setMaxFramesPerSecond(value)
    override fun setMotionEnabled(view: SplatKitView, value: Boolean) = view.setMotionEnabled(value)
    override fun setTouchLookEnabled(view: SplatKitView, value: Boolean) =
        view.setTouchLookEnabled(value)
    override fun setLookSensitivity(view: SplatKitView, value: Double) =
        view.setLookSensitivity(value)
    override fun setCameraPoseInterval(view: SplatKitView, value: Double) =
        view.setCameraPoseInterval(value)
    override fun setCollider(view: SplatKitView, value: ReadableMap?) {
        if (value == null) {
            view.setCollider(null)
            return
        }
        parseProp("Malformed collider request", view::invalidCollider) {
            view.setCollider(
                ColliderRequest(
                    value.getString("requestId") ?: "",
                    value.getString("filePath") ?: ""
                )
            )
        }
    }
    override fun setCharacter(view: SplatKitView, value: ReadableMap?) {
        if (value == null) {
            view.setCharacter(null)
            return
        }
        parseProp("", { _ -> view.setCharacter(null) }) {
            view.setCharacter(
                CharacterSettings(
                    value.getDouble("eyeHeight").toFloat(),
                    value.getDouble("bodyRadius").toFloat(),
                    value.getDouble("stepHeight").toFloat()
                )
            )
        }
    }
    override fun setWalkVelocity(view: SplatKitView, forward: Double, right: Double) =
        view.walk(forward, right)
    override fun look(view: SplatKitView, deltaYaw: Double, deltaPitch: Double) =
        view.look(deltaYaw, deltaPitch)
    override fun setCameraPose(
        view: SplatKitView,
        x: Double,
        y: Double,
        z: Double,
        yaw: Double,
        pitch: Double
    ) = view.teleport(x, y, z, yaw, pitch)
    override fun lookAt(
        view: SplatKitView,
        x: Double,
        y: Double,
        z: Double,
        targetX: Double,
        targetY: Double,
        targetZ: Double,
        upX: Double,
        upY: Double,
        upZ: Double
    ) = view.lookAt(x, y, z, targetX, targetY, targetZ, upX, upY, upZ)
    override fun setAnchor(view: SplatKitView, x: Double, y: Double, z: Double) =
        view.setAnchor(x, y, z)
    override fun orbit(view: SplatKitView, deltaAzimuth: Double, deltaElevation: Double) =
        view.orbit(deltaAzimuth, deltaElevation)
    override fun dolly(view: SplatKitView, deltaRadius: Double) = view.dolly(deltaRadius)
    override fun focus(view: SplatKitView, requestId: String, x: Double, y: Double) =
        view.focus(requestId, x, y)
    override fun animateOrbit(
        view: SplatKitView,
        degrees: Double,
        degreesPerSecond: Double,
        easeInOut: Boolean
    ) = view.animateOrbit(degrees, degreesPerSecond, easeInOut)
    override fun setPolicy(view: SplatKitView, value: ReadableMap?) {
        if (value == null) {
            view.setPolicy(null)
            return
        }
        parseProp("Malformed policy", { view.invalidPolicy(policyPropRevision(value), it) }) {
            view.setPolicy(parsePolicyProp(value))
        }
    }
    override fun setCamera(view: SplatKitView, value: ReadableMap?) {
        // Fabric may omit or clear the prop during a later update; neither resets the camera.
        if (value == null) return
        parseProp(
            "Malformed camera request",
            { view.invalidCamera(cameraPropRevision(value), it) }
        ) {
            parseCameraProp(value)?.let(view::setCamera)
        }
    }

    // Fabric sets each changed prop, then ends the transaction here: a world and a policy
    // changed together are applied once, to the engine the new world builds.
    override fun onAfterUpdateTransaction(view: SplatKitView) {
        super.onAfterUpdateTransaction(view)
        view.commitProps()
    }
    override fun getExportedCustomDirectEventTypeConstants(): MutableMap<String, Any> =
        mutableMapOf(
            EventType.WORLD to mapOf("registrationName" to "onWorldEvent"),
            EventType.STATS to mapOf("registrationName" to "onStats"),
            EventType.POLICY to mapOf("registrationName" to "onPolicyEvent"),
            EventType.CAMERA to mapOf("registrationName" to "onCameraEvent"),
            EventType.CAPABILITIES to mapOf("registrationName" to "onCapabilities"),
            EventType.COLLIDER to mapOf("registrationName" to "onColliderEvent"),
            EventType.CAMERA_POSE to mapOf("registrationName" to "onCameraPose"),
            EventType.FOCUS_RESULT to mapOf("registrationName" to "onFocusResult")
        )
    override fun onDropViewInstance(view: SplatKitView) {
        view.dispose()
        super.onDropViewInstance(view)
    }
}
