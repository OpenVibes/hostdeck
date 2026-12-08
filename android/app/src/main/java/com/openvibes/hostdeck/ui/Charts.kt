package com.openvibes.hostdeck.ui

import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.PathEffect
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.StrokeJoin
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.text.SpanStyle
import androidx.compose.ui.text.buildAnnotatedString
import androidx.compose.ui.text.withStyle
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.openvibes.hostdeck.protocol.HistoryPoint
import kotlin.math.max
import kotlin.math.min

data class ChartSpan(
    val startTs: Double,
    val endTs: Double,
    val color: Color,
)

@Composable
fun Temperature24hChart(
    history: List<HistoryPoint>,
    modifier: Modifier = Modifier,
) {
    val cpuPts = history.filter { it.cpuTemp != null }
    if (cpuPts.size < 2) {
        Text("Collecting 24-hour thermal history…", color = HdColors.Muted, fontSize = 12.5.sp)
        return
    }
    val t0 = cpuPts.first().ts
    val t1 = max(t0 + 60.0, cpuPts.last().ts)

    Column(modifier = modifier, verticalArrangement = Arrangement.spacedBy(8.dp)) {
        Canvas(
            modifier = Modifier
                .fillMaxWidth()
                .height(145.dp)
                .clip(RoundedCornerShape(10.dp))
                .background(HdColors.InputBg)
                .border(1.dp, HdColors.Line, RoundedCornerShape(10.dp))
                .padding(vertical = 6.dp, horizontal = 2.dp),
        ) {
            val w = size.width
            val h = size.height
            fun xOf(ts: Double): Float = (((ts - t0) / (t1 - t0)).coerceIn(0.0, 1.0) * w).toFloat()
            fun yOf(temp: Double): Float {
                val clamped = temp.coerceIn(20.0, 105.0)
                return (h - ((clamped - 20.0) / 85.0) * h).toFloat()
            }

            // Subtle horizontal guide lines at 50°C and 70°C
            for (guide in listOf(50.0, 70.0)) {
                val gy = yOf(guide)
                drawLine(
                    color = HdColors.Line,
                    start = Offset(0f, gy),
                    end = Offset(w, gy),
                    strokeWidth = 1.dp.toPx(),
                )
            }

            // 90°C dashed threshold line
            val y90 = yOf(90.0)
            drawLine(
                color = HdColors.Red.copy(alpha = 0.75f),
                start = Offset(0f, y90),
                end = Offset(w, y90),
                strokeWidth = 1.3.dp.toPx(),
                pathEffect = PathEffect.dashPathEffect(floatArrayOf(12f, 10f), 0f),
            )

            // GPU temperature line (Lime)
            val gpuPts = history.filter { it.gpuTemp != null }
            if (gpuPts.size >= 2) {
                val gpuPath = Path()
                gpuPts.forEachIndexed { idx, p ->
                    val px = xOf(p.ts)
                    val py = yOf(p.gpuTemp ?: 0.0)
                    if (idx == 0) gpuPath.moveTo(px, py) else gpuPath.lineTo(px, py)
                }
                drawPath(
                    path = gpuPath,
                    color = HdColors.Lime,
                    style = Stroke(width = 2.dp.toPx(), cap = StrokeCap.Round, join = StrokeJoin.Round),
                )
            }

            // CPU temperature line (Cyan)
            val cpuPath = Path()
            cpuPts.forEachIndexed { idx, p ->
                val px = xOf(p.ts)
                val py = yOf(p.cpuTemp ?: 0.0)
                if (idx == 0) cpuPath.moveTo(px, py) else cpuPath.lineTo(px, py)
            }
            drawPath(
                path = cpuPath,
                color = HdColors.Cyan,
                style = Stroke(width = 2.dp.toPx(), cap = StrokeCap.Round, join = StrokeJoin.Round),
            )
        }

        Row(horizontalArrangement = Arrangement.spacedBy(6.dp)) {
            Text(
                text = buildAnnotatedString {
                    withStyle(SpanStyle(color = HdColors.Muted)) { append("Last 24 hours · ") }
                    withStyle(SpanStyle(color = HdColors.Cyan)) { append("CPU") }
                    withStyle(SpanStyle(color = HdColors.Muted)) { append(" · ") }
                    withStyle(SpanStyle(color = HdColors.Lime)) { append("GPU") }
                    withStyle(SpanStyle(color = HdColors.Muted)) { append(" · dashed line is 90°C") }
                },
                fontSize = 12.sp,
            )
        }
    }
}

@Composable
fun Spark24hChart(
    history: List<HistoryPoint>,
    valueOf: (HistoryPoint) -> Double?,
    lo: Double,
    hi: Double,
    lineColor: Color,
    spans: List<ChartSpan> = emptyList(),
    nowEpochSec: Double = System.currentTimeMillis() / 1000.0,
    modifier: Modifier = Modifier,
) {
    val pts = history.mapNotNull { p -> valueOf(p)?.let { p.ts to it } }
    if (pts.size < 2 || history.isEmpty()) return

    val t0 = history.first().tsStart
    val t1 = max(max(nowEpochSec, pts.last().first), t0 + 60.0)

    Canvas(
        modifier = modifier
            .fillMaxWidth()
            .height(115.dp)
            .clip(RoundedCornerShape(10.dp))
            .background(HdColors.InputBg)
            .border(1.dp, HdColors.Line, RoundedCornerShape(10.dp)),
    ) {
        val w = size.width
        val h = size.height
        val padY = 6.dp.toPx()
        val innerH = (h - padY * 2f).coerceAtLeast(1f)
        fun xOf(ts: Double): Float = (((ts - t0) / (t1 - t0)).coerceIn(0.0, 1.0) * w).toFloat()
        fun yOf(v: Double): Float {
            val clamped = min(hi, max(lo, v))
            val norm = (clamped - lo) / (hi - lo).coerceAtLeast(1e-6)
            return (padY + innerH - norm * innerH).toFloat()
        }

        for (span in spans) {
            val sx = xOf(span.startTs)
            val ex = xOf(span.endTs)
            val rw = max(2.dp.toPx(), ex - sx)
            drawRect(
                color = span.color,
                topLeft = Offset(sx, 0f),
                size = Size(rw.coerceAtMost(w - sx), h),
            )
        }

        val path = Path()
        pts.forEachIndexed { idx, (ts, v) ->
            val px = xOf(ts)
            val py = yOf(v)
            if (idx == 0) path.moveTo(px, py) else path.lineTo(px, py)
        }
        drawPath(
            path = path,
            color = lineColor,
            style = Stroke(width = 2.dp.toPx(), cap = StrokeCap.Round, join = StrokeJoin.Round),
        )
    }
}
