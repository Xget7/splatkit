package com.splatkit

/** The distances the view draws between, in world units. Both bound one range, so they are set together. */
data class DepthRange(val nearPlane: Float, val farPlane: Float)

/**
 * The lens the view draws, picks and frames through. A null field keeps the engine default:
 * a 65 degree vertical field of view, a near plane at 0.05 and no far plane.
 *
 * [fieldOfViewDegrees] is vertical, 10 to 120. [depthRange] needs a positive near plane under
 * the far one, at most 100,000 times nearer: wider, the float projection loses the far plane.
 * 16-bit sort keys tie every depth past 65,536 times the near plane; a deeper world needs
 * [SortDepth.BITS_32].
 */
data class LensSettings(
    val fieldOfViewDegrees: Float? = null,
    val depthRange: DepthRange? = null,
)
