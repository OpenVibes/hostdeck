package com.openvibes.hostdeck.ui

import android.content.ClipData
import android.content.ClipboardManager
import android.content.Context
import androidx.compose.animation.core.RepeatMode
import androidx.compose.animation.core.animateFloat
import androidx.compose.animation.core.infiniteRepeatable
import androidx.compose.animation.core.rememberInfiniteTransition
import androidx.compose.animation.core.tween
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ColumnScope
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.RowScope
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.Switch
import androidx.compose.material3.SwitchDefaults
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp

fun copyToClipboard(context: Context, label: String, text: String) {
    val cm = context.getSystemService(Context.CLIPBOARD_SERVICE) as? ClipboardManager ?: return
    cm.setPrimaryClip(ClipData.newPlainText(label, text))
}

@Composable
fun HostdeckDeckIcon(size: Dp = 44.dp, modifier: Modifier = Modifier) {
    Canvas(
        modifier = modifier
            .size(size)
            .clip(RoundedCornerShape(size * 0.23f))
            .background(Brush.verticalGradient(listOf(Color(0xFF1D2A33), HdColors.Bg)))
            .border(1.dp, HdColors.Line2, RoundedCornerShape(size * 0.23f)),
    ) {
        val s = this.size.minDimension / 64f
        val barFill = Color(0xFF222632)
        val strokeW = 2f * s

        // Top bar
        drawRoundRect(
            color = barFill.copy(alpha = 0.55f),
            topLeft = Offset(20f * s, 14f * s),
            size = Size(24f * s, 9f * s),
            cornerRadius = CornerRadius(3f * s, 3f * s),
        )
        drawRoundRect(
            color = Color.White.copy(alpha = 0.55f),
            topLeft = Offset(20f * s, 14f * s),
            size = Size(24f * s, 9f * s),
            cornerRadius = CornerRadius(3f * s, 3f * s),
            style = Stroke(width = strokeW),
        )
        drawCircle(
            color = HdColors.Cyan.copy(alpha = 0.6f),
            radius = 1.8f * s,
            center = Offset(24.5f * s, 18.5f * s),
        )

        // Middle bar
        drawRoundRect(
            color = barFill.copy(alpha = 0.8f),
            topLeft = Offset(17f * s, 27f * s),
            size = Size(30f * s, 9f * s),
            cornerRadius = CornerRadius(3f * s, 3f * s),
        )
        drawRoundRect(
            color = Color.White.copy(alpha = 0.8f),
            topLeft = Offset(17f * s, 27f * s),
            size = Size(30f * s, 9f * s),
            cornerRadius = CornerRadius(3f * s, 3f * s),
            style = Stroke(width = strokeW),
        )
        drawCircle(
            color = HdColors.Cyan.copy(alpha = 0.85f),
            radius = 1.8f * s,
            center = Offset(21.5f * s, 31.5f * s),
        )

        // Bottom bar
        drawRoundRect(
            color = barFill,
            topLeft = Offset(14f * s, 40f * s),
            size = Size(36f * s, 10f * s),
            cornerRadius = CornerRadius(3f * s, 3f * s),
        )
        drawRoundRect(
            color = Color.White,
            topLeft = Offset(14f * s, 40f * s),
            size = Size(36f * s, 10f * s),
            cornerRadius = CornerRadius(3f * s, 3f * s),
            style = Stroke(width = strokeW),
        )
        drawCircle(
            color = HdColors.Lime,
            radius = 2.2f * s,
            center = Offset(19.5f * s, 45f * s),
        )
    }
}

enum class DotState { Up, Down, Idle }

@Composable
fun StatusDot(state: DotState, size: Dp = 9.dp, modifier: Modifier = Modifier) {
    if (state == DotState.Up) {
        val transition = rememberInfiniteTransition(label = "dotPulse")
        val glowAlpha by transition.animateFloat(
            initialValue = 0.5f,
            targetValue = 0.0f,
            animationSpec = infiniteRepeatable(tween(1800), RepeatMode.Restart),
            label = "dotGlow",
        )
        Box(contentAlignment = Alignment.Center, modifier = modifier.size(size + 6.dp)) {
            Box(
                Modifier
                    .size(size + 6.dp)
                    .clip(CircleShape)
                    .background(HdColors.Lime.copy(alpha = glowAlpha * 0.45f)),
            )
            Box(
                Modifier
                    .size(size)
                    .clip(CircleShape)
                    .background(HdColors.Lime),
            )
        }
    } else {
        val color = if (state == DotState.Down) HdColors.Red else HdColors.DotIdle
        Box(
            modifier = modifier
                .size(size)
                .clip(CircleShape)
                .background(color),
        )
    }
}

@Composable
fun HdCard(
    title: String? = null,
    modifier: Modifier = Modifier,
    content: @Composable ColumnScope.() -> Unit,
) {
    val shape = RoundedCornerShape(16.dp)
    Column(
        modifier = modifier
            .fillMaxWidth()
            .clip(shape)
            .background(Brush.verticalGradient(listOf(HdColors.Panel2, HdColors.Panel)))
            .border(1.dp, HdColors.Line, shape)
            .padding(16.dp),
        verticalArrangement = Arrangement.spacedBy(10.dp),
    ) {
        if (title != null) {
            Text(
                text = title.uppercase(),
                color = HdColors.Muted,
                fontSize = 11.5.sp,
                fontWeight = FontWeight.SemiBold,
                letterSpacing = 1.sp,
            )
        }
        content()
    }
}

@Composable
fun StatTile(
    label: String,
    value: String,
    detail: String,
    fraction: Float? = null,
    highIsGood: Boolean = false,
    modifier: Modifier = Modifier,
) {
    val shape = RoundedCornerShape(16.dp)
    Column(
        modifier = modifier
            .clip(shape)
            .background(Brush.verticalGradient(listOf(HdColors.Panel2, HdColors.Panel)))
            .border(1.dp, HdColors.Line, shape)
            .padding(14.dp),
        verticalArrangement = Arrangement.spacedBy(4.dp),
    ) {
        Text(
            text = label,
            color = HdColors.Muted,
            fontSize = 12.5.sp,
            maxLines = 1,
            overflow = TextOverflow.Ellipsis,
        )
        Text(
            text = value,
            color = HdColors.Text,
            fontSize = 23.sp,
            fontWeight = FontWeight.Bold,
            maxLines = 1,
            overflow = TextOverflow.Ellipsis,
        )
        if (fraction != null) {
            val clamped = fraction.coerceIn(0f, 1f)
            val isHot = !highIsGood && clamped > 0.85f
            val brush = if (isHot) {
                Brush.horizontalGradient(listOf(HdColors.Amber, HdColors.Red))
            } else {
                Brush.horizontalGradient(listOf(HdColors.Cyan, HdColors.Lime))
            }
            Box(
                modifier = Modifier
                    .fillMaxWidth()
                    .padding(vertical = 2.dp)
                    .height(5.dp)
                    .clip(RoundedCornerShape(4.dp))
                    .background(Color(0x16FFFFFF)),
            ) {
                if (clamped > 0f) {
                    Box(
                        modifier = Modifier
                            .fillMaxWidth(clamped)
                            .fillMaxHeight()
                            .clip(RoundedCornerShape(4.dp))
                            .background(brush),
                    )
                }
            }
        }
        Text(
            text = detail,
            color = HdColors.Muted,
            fontSize = 11.5.sp,
            maxLines = 1,
            overflow = TextOverflow.Ellipsis,
        )
    }
}

enum class HdBtnStyle { Primary, Secondary, Ghost, Danger }

@Composable
fun HdButton(
    text: String,
    onClick: () -> Unit,
    modifier: Modifier = Modifier,
    style: HdBtnStyle = HdBtnStyle.Secondary,
    enabled: Boolean = true,
    compact: Boolean = false,
) {
    val shape = RoundedCornerShape(10.dp)
    val bg = when (style) {
        HdBtnStyle.Primary -> HdColors.Lime
        HdBtnStyle.Secondary -> HdColors.Panel2
        HdBtnStyle.Ghost -> Color.Transparent
        HdBtnStyle.Danger -> HdColors.RedSoft
    }
    val fg = when (style) {
        HdBtnStyle.Primary -> HdColors.OnLime
        HdBtnStyle.Danger -> HdColors.Red
        else -> HdColors.Text
    }
    val borderCol = when (style) {
        HdBtnStyle.Primary -> Color.Transparent
        HdBtnStyle.Danger -> HdColors.Red.copy(alpha = 0.45f)
        else -> HdColors.Line2
    }
    Button(
        onClick = onClick,
        enabled = enabled,
        shape = shape,
        contentPadding = if (compact) PaddingValues(horizontal = 10.dp, vertical = 5.dp)
        else PaddingValues(horizontal = 14.dp, vertical = 8.dp),
        colors = ButtonDefaults.buttonColors(
            containerColor = bg,
            contentColor = fg,
            disabledContainerColor = bg.copy(alpha = 0.4f),
            disabledContentColor = fg.copy(alpha = 0.45f),
        ),
        modifier = modifier.then(
            if (borderCol != Color.Transparent) Modifier.border(1.dp, borderCol, shape) else Modifier
        ),
    ) {
        Text(
            text = text,
            fontSize = if (compact) 12.5.sp else 13.5.sp,
            fontWeight = if (style == HdBtnStyle.Primary) FontWeight.SemiBold else FontWeight.Medium,
            maxLines = 1,
            overflow = TextOverflow.Ellipsis,
        )
    }
}

@Composable
fun HdSwitchRow(
    label: String,
    checked: Boolean,
    onCheckedChange: (Boolean) -> Unit,
    modifier: Modifier = Modifier,
) {
    Row(
        modifier = modifier
            .fillMaxWidth()
            .clip(RoundedCornerShape(10.dp))
            .clickable { onCheckedChange(!checked) }
            .padding(vertical = 2.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.SpaceBetween,
    ) {
        Text(text = label, color = HdColors.Text, fontSize = 14.sp)
        Switch(
            checked = checked,
            onCheckedChange = onCheckedChange,
            colors = SwitchDefaults.colors(
                checkedThumbColor = HdColors.OnLime,
                checkedTrackColor = HdColors.Lime,
                uncheckedThumbColor = Color.White,
                uncheckedTrackColor = Color(0xFF2A2F3B),
                uncheckedBorderColor = Color.Transparent,
            ),
        )
    }
}

enum class PillTone { Neutral, Ok, Bad, Warn }

@Composable
fun HdPill(
    text: String,
    tone: PillTone = PillTone.Neutral,
    modifier: Modifier = Modifier,
) {
    val (bg, fg) = when (tone) {
        PillTone.Ok -> HdColors.LimeSoft to HdColors.Lime
        PillTone.Bad -> HdColors.RedSoft to HdColors.Red
        PillTone.Warn -> HdColors.AmberSoft to HdColors.Amber
        PillTone.Neutral -> Color(0x18FFFFFF) to HdColors.Text
    }
    Text(
        text = text,
        color = fg,
        fontSize = 11.5.sp,
        fontWeight = FontWeight.Medium,
        modifier = modifier
            .clip(RoundedCornerShape(99.dp))
            .background(bg)
            .padding(horizontal = 9.dp, vertical = 2.dp),
    )
}

@Composable
fun HdBanner(
    text: String,
    isWarning: Boolean = false,
    modifier: Modifier = Modifier,
) {
    val bg = if (isWarning) HdColors.AmberSoft else HdColors.RedSoft
    val border = if (isWarning) HdColors.Amber.copy(alpha = 0.35f) else HdColors.Red.copy(alpha = 0.35f)
    val fg = if (isWarning) HdColors.Amber else HdColors.Text
    val shape = RoundedCornerShape(12.dp)
    Row(
        modifier = modifier
            .fillMaxWidth()
            .clip(shape)
            .background(bg)
            .border(1.dp, border, shape)
            .padding(horizontal = 14.dp, vertical = 11.dp),
    ) {
        Text(text = text, color = fg, fontSize = 13.5.sp)
    }
}

@Composable
fun HdSegmentedRow(
    options: List<Pair<String, String>>,
    selectedKey: String,
    onSelect: (String) -> Unit,
    modifier: Modifier = Modifier,
) {
    val outerShape = RoundedCornerShape(11.dp)
    Row(
        modifier = modifier
            .fillMaxWidth()
            .clip(outerShape)
            .background(HdColors.InputBg)
            .border(1.dp, HdColors.Line2, outerShape)
            .padding(3.dp),
        horizontalArrangement = Arrangement.spacedBy(3.dp),
    ) {
        for ((key, label) in options) {
            val active = key == selectedKey
            val itemShape = RoundedCornerShape(8.dp)
            Box(
                contentAlignment = Alignment.Center,
                modifier = Modifier
                    .weight(1f)
                    .clip(itemShape)
                    .background(if (active) HdColors.Panel2 else Color.Transparent)
                    .then(if (active) Modifier.border(1.dp, HdColors.Line2, itemShape) else Modifier)
                    .clickable { onSelect(key) }
                    .padding(vertical = 8.dp, horizontal = 6.dp),
            ) {
                Text(
                    text = label,
                    color = if (active) HdColors.Text else HdColors.Muted,
                    fontSize = 12.5.sp,
                    fontWeight = if (active) FontWeight.SemiBold else FontWeight.Normal,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                )
            }
        }
    }
}

@Composable
fun HdKeyValueRow(
    label: String,
    value: String,
    monoValue: Boolean = false,
    rightAlignValue: Boolean = false,
) {
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .padding(vertical = 4.dp),
        horizontalArrangement = Arrangement.SpaceBetween,
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Text(text = label, color = HdColors.Muted, fontSize = 13.sp, modifier = Modifier.padding(end = 12.dp))
        Text(
            text = value,
            color = if (monoValue) HdColors.Cyan else HdColors.Text,
            fontSize = 13.sp,
            fontFamily = if (monoValue) MonoFont else null,
            maxLines = 2,
            overflow = TextOverflow.Ellipsis,
            modifier = if (rightAlignValue) Modifier else Modifier.weight(1f, fill = false),
        )
    }
}

@Composable
fun HdTableRow(
    content: @Composable RowScope.() -> Unit,
) {
    Column(Modifier.fillMaxWidth()) {
        Box(
            Modifier
                .fillMaxWidth()
                .height(1.dp)
                .background(HdColors.Line),
        )
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .padding(vertical = 7.dp, horizontal = 4.dp),
            verticalAlignment = Alignment.CenterVertically,
            content = content,
        )
    }
}

@Composable
fun ConfirmActionDialog(
    title: String,
    message: String,
    confirmLabel: String,
    isDanger: Boolean = true,
    onConfirm: () -> Unit,
    onDismiss: () -> Unit,
) {
    AlertDialog(
        onDismissRequest = onDismiss,
        containerColor = HdColors.Panel,
        titleContentColor = HdColors.Text,
        textContentColor = HdColors.Muted,
        title = { Text(title, fontWeight = FontWeight.SemiBold) },
        text = { Text(message, fontSize = 14.sp) },
        confirmButton = {
            HdButton(
                text = confirmLabel,
                style = if (isDanger) HdBtnStyle.Danger else HdBtnStyle.Primary,
                onClick = {
                    onDismiss()
                    onConfirm()
                },
            )
        },
        dismissButton = {
            HdButton(
                text = "Cancel",
                style = HdBtnStyle.Ghost,
                onClick = onDismiss,
            )
        },
    )
}
