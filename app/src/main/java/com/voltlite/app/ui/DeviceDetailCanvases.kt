package com.voltlite.app.ui

import androidx.compose.foundation.layout.Box
import androidx.compose.runtime.Composable
import androidx.compose.runtime.remember
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.drawWithCache
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.unit.dp
import com.voltlite.app.ui.theme.VoltBrushes
import com.voltlite.app.ui.theme.VoltColors

private const val SPARKLINE_MIN_SCALE = 0.9f
private const val SPARKLINE_MAX_SCALE = 1.1f
private const val SPARKLINE_MIN_SPAN = 1f
private const val SHUTTER_SLAT_COUNT = 8

@Composable
internal fun WattageSparkline(points: List<Float>, modifier: Modifier = Modifier) {
    val linePath = remember { Path() }
    val fillPath = remember { Path() }
    Box(
        modifier = modifier.drawWithCache {
            val stroke = Stroke(width = 3.dp.toPx(), cap = StrokeCap.Round)
            val count = points.size
            if (count >= 2) {
                var rawMin = points[0]
                var rawMax = points[0]
                for (i in 1 until count) {
                    val v = points[i]
                    if (v < rawMin) rawMin = v
                    if (v > rawMax) rawMax = v
                }
                val minVal = rawMin * SPARKLINE_MIN_SCALE
                val span = (rawMax * SPARKLINE_MAX_SCALE).coerceAtLeast(minVal + SPARKLINE_MIN_SPAN) - minVal
                val stepX = size.width / (count - 1)

                linePath.reset()
                fillPath.reset()
                for (i in 0 until count) {
                    val x = i * stepX
                    val y = size.height - ((points[i] - minVal) / span * size.height)
                    if (i == 0) {
                        linePath.moveTo(x, y)
                        fillPath.moveTo(x, size.height)
                        fillPath.lineTo(x, y)
                    } else {
                        linePath.lineTo(x, y)
                        fillPath.lineTo(x, y)
                    }
                }
                fillPath.lineTo(size.width, size.height)
                fillPath.close()
            }
            onDrawBehind {
                if (count < 2) return@onDrawBehind
                drawPath(path = fillPath, brush = VoltBrushes.SparklineFill)
                drawPath(path = linePath, color = VoltColors.AccentAmber, style = stroke)
            }
        }
    )
}

/**
 * Window & shutter-slat illustration whose open-ratio read is deferred to the Draw phase,
 * avoiding recompositions while the spring animation runs at 60/120 fps.
 */
@Composable
internal fun ShutterWindowCanvas(
    openRatioProvider: () -> Float,
    modifier: Modifier = Modifier
) {
    Box(
        modifier = modifier.drawWithCache {
            val frameRadius = CornerRadius(16.dp.toPx())
            val inset = 8.dp.toPx()
            val innerOrigin = Offset(inset, inset)
            val innerTotalHeight = size.height - inset * 2f
            val innerSize = Size(size.width - inset * 2f, innerTotalHeight)
            val innerRadius = CornerRadius(10.dp.toPx())
            val slatInset = 10.dp.toPx()
            val slatWidth = size.width - slatInset * 2f
            val slatGap = 3.dp.toPx()
            val slatRadius = CornerRadius(3.dp.toPx())
            val slatHeight = innerTotalHeight / SHUTTER_SLAT_COUNT
            val maxSlatDrawH = slatHeight - slatGap

            onDrawBehind {
                drawRoundRect(
                    color = VoltColors.WindowFrame,
                    topLeft = Offset.Zero,
                    size = size,
                    cornerRadius = frameRadius
                )
                drawRoundRect(
                    brush = VoltBrushes.WindowSky,
                    topLeft = innerOrigin,
                    size = innerSize,
                    cornerRadius = innerRadius
                )
                val closedRatio = (1f - openRatioProvider()).coerceIn(0f, 1f)
                val bottomLimit = inset + innerTotalHeight * closedRatio
                for (i in 0 until SHUTTER_SLAT_COUNT) {
                    val top = inset + i * slatHeight
                    if (top >= bottomLimit) break
                    val h = maxSlatDrawH.coerceAtMost(bottomLimit - top)
                    if (h > 0f) {
                        drawRoundRect(
                            color = VoltColors.ShutterSlat,
                            topLeft = Offset(slatInset, top),
                            size = Size(slatWidth, h),
                            cornerRadius = slatRadius
                        )
                    }
                }
            }
        }
    )
}
