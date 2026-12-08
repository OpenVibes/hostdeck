package com.openvibes.hostdeck.ui

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.outlined.VolumeOff
import androidx.compose.material.icons.automirrored.outlined.VolumeUp
import androidx.compose.material.icons.outlined.ArrowDropDown
import androidx.compose.material.icons.outlined.BrightnessMedium
import androidx.compose.material.icons.outlined.Pause
import androidx.compose.material.icons.outlined.PlayArrow
import androidx.compose.material.icons.outlined.SkipNext
import androidx.compose.material.icons.outlined.SkipPrevious
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.OutlinedTextFieldDefaults
import androidx.compose.material3.Slider
import androidx.compose.material3.SliderDefaults
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.openvibes.hostdeck.HostdeckViewModel
import com.openvibes.hostdeck.protocol.HostConfig
import com.openvibes.hostdeck.protocol.HostStatus
import com.openvibes.hostdeck.protocol.HostdeckProtocol
import java.util.Locale
import kotlin.math.roundToInt

private data class StatSpec(
    val label: String,
    val value: String,
    val detail: String,
    val fraction: Float? = null,
    val highIsGood: Boolean = false,
)

private enum class ConfirmKind { QuitBrowser, Sleep, Shutdown }

@Composable
fun ControlTabContent(
    model: HostdeckViewModel,
    host: HostConfig,
    s: HostStatus,
    modifier: Modifier = Modifier,
) {
    var linkText by rememberSaveable(host.id) { mutableStateOf("") }
    var notifyText by rememberSaveable(host.id) { mutableStateOf("") }
    var browserMenuOpen by remember { mutableStateOf(false) }
    var confirmKind by remember { mutableStateOf<ConfirmKind?>(null) }

    val serverVol = ((s.volume ?: 0.0) * 100.0).roundToInt().coerceIn(0, 100).toFloat()
    val serverBright = ((s.brightness ?: 0.5) * 100.0).roundToInt().coerceIn(1, 100).toFloat()
    var volSlider by remember(host.id) { mutableFloatStateOf(serverVol) }
    var brightSlider by remember(host.id) { mutableFloatStateOf(serverBright) }

    LaunchedEffect(serverVol) {
        if (System.currentTimeMillis() > model.holdSliderUntilMs) {
            volSlider = serverVol
        }
    }
    LaunchedEffect(serverBright) {
        if (System.currentTimeMillis() > model.holdSliderUntilMs) {
            brightSlider = serverBright
        }
    }

    val stats = remember(s) { buildStatsList(s) }

    Column(
        modifier = modifier
            .fillMaxWidth()
            .alpha(if (model.online) 1f else 0.58f),
        verticalArrangement = Arrangement.spacedBy(12.dp),
    ) {
        // Responsive 2/3-col live stats grid
        BoxWithConstraints(Modifier.fillMaxWidth()) {
            val cols = if (maxWidth >= 560.dp) 3 else 2
            Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
                for (rowItems in stats.chunked(cols)) {
                    Row(
                        modifier = Modifier.fillMaxWidth(),
                        horizontalArrangement = Arrangement.spacedBy(10.dp),
                    ) {
                        for (item in rowItems) {
                            StatTile(
                                label = item.label,
                                value = item.value,
                                detail = item.detail,
                                fraction = item.fraction,
                                highIsGood = item.highIsGood,
                                modifier = Modifier.weight(1f),
                            )
                        }
                        repeat(cols - rowItems.size) {
                            Spacer(Modifier.weight(1f))
                        }
                    }
                }
            }
        }

        // Sound & Display card
        if (s.can("volume") || s.can("brightness") || s.can("night") || s.can("dnd")) {
            HdCard(title = "Sound and display") {
                if (s.can("volume")) {
                    Row(
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(8.dp),
                    ) {
                        IconButton(
                            onClick = { model.performAction("Mute", listOf("mute")) },
                            modifier = Modifier
                                .size(38.dp)
                                .clip(RoundedCornerShape(10.dp))
                                .border(1.dp, HdColors.Line2, RoundedCornerShape(10.dp)),
                        ) {
                            Icon(
                                imageVector = if (s.muted) Icons.AutoMirrored.Outlined.VolumeOff else Icons.AutoMirrored.Outlined.VolumeUp,
                                contentDescription = if (s.muted) "Unmute" else "Mute",
                                tint = if (s.muted) HdColors.Red else HdColors.Text,
                                modifier = Modifier.size(20.dp),
                            )
                        }
                        Slider(
                            value = volSlider,
                            onValueChange = {
                                volSlider = it
                                model.holdSliderUntilMs = System.currentTimeMillis() + 3_500L
                            },
                            onValueChangeFinished = {
                                model.holdSliderUntilMs = System.currentTimeMillis() + 3_500L
                                model.performAction("Volume", listOf("volume", volSlider.roundToInt().toString()))
                            },
                            valueRange = 0f..100f,
                            colors = SliderDefaults.colors(
                                thumbColor = HdColors.Lime,
                                activeTrackColor = HdColors.Lime,
                                inactiveTrackColor = Color(0xFF2A2F3B),
                            ),
                            modifier = Modifier.weight(1f),
                        )
                        Text(
                            text = "${volSlider.roundToInt()}%",
                            color = HdColors.Muted,
                            fontSize = 13.sp,
                            textAlign = TextAlign.End,
                            modifier = Modifier.width(42.dp),
                        )
                    }
                }

                if (s.can("brightness") && s.brightness != null) {
                    Row(
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(8.dp),
                    ) {
                        Box(
                            contentAlignment = Alignment.Center,
                            modifier = Modifier.size(38.dp),
                        ) {
                            Icon(
                                imageVector = Icons.Outlined.BrightnessMedium,
                                contentDescription = "Brightness",
                                tint = HdColors.Amber,
                                modifier = Modifier.size(20.dp),
                            )
                        }
                        Slider(
                            value = brightSlider,
                            onValueChange = {
                                brightSlider = it
                                model.holdSliderUntilMs = System.currentTimeMillis() + 3_500L
                            },
                            onValueChangeFinished = {
                                model.holdSliderUntilMs = System.currentTimeMillis() + 3_500L
                                model.performAction("Brightness", listOf("brightness", brightSlider.roundToInt().toString()))
                            },
                            valueRange = 1f..100f,
                            colors = SliderDefaults.colors(
                                thumbColor = HdColors.Cyan,
                                activeTrackColor = HdColors.Cyan,
                                inactiveTrackColor = Color(0xFF2A2F3B),
                            ),
                            modifier = Modifier.weight(1f),
                        )
                        Text(
                            text = "${brightSlider.roundToInt()}%",
                            color = HdColors.Muted,
                            fontSize = 13.sp,
                            textAlign = TextAlign.End,
                            modifier = Modifier.width(42.dp),
                        )
                    }
                }

                if (s.can("night")) {
                    HdSwitchRow(
                        label = "Night light",
                        checked = s.night,
                        onCheckedChange = { on ->
                            model.performAction("Night light", listOf("night", if (on) "on" else "off"))
                        },
                    )
                }
                if (s.can("dnd")) {
                    HdSwitchRow(
                        label = "Do not disturb",
                        checked = s.dnd,
                        onCheckedChange = { on ->
                            model.performAction("Do not disturb", listOf("dnd", if (on) "on" else "off"))
                        },
                    )
                }
            }
        }

        // Open Link / YouTube search card
        if (s.can("open")) {
            val browsers = s.browsers.ifEmpty { listOf("default") }
            val activeBrowser = model.selectedBrowser.takeIf { it in browsers } ?: browsers.first()
            val activeBrowserLabel = HostdeckProtocol.BROWSER_LABELS[activeBrowser] ?: activeBrowser

            fun submitOpenLink() {
                val url = HostdeckProtocol.resolveLink(linkText) ?: return
                val unlockFlag = if (model.unlockFirst && s.can("unlock")) "1" else "0"
                model.performAction(
                    label = "Open link",
                    command = listOf("open", url, activeBrowser, unlockFlag),
                    successToast = "Opened on ${host.name}.",
                    onSuccess = { linkText = "" },
                )
            }

            HdCard(title = "Open on ${host.name}") {
                OutlinedTextField(
                    value = linkText,
                    onValueChange = { linkText = it },
                    placeholder = {
                        Text(
                            "Paste a link, or type to search YouTube",
                            color = HdColors.Muted,
                            fontSize = 13.5.sp,
                        )
                    },
                    singleLine = true,
                    keyboardOptions = KeyboardOptions(imeAction = ImeAction.Go),
                    keyboardActions = KeyboardActions(onGo = { submitOpenLink() }),
                    colors = hdTextFieldColors(),
                    shape = RoundedCornerShape(10.dp),
                    modifier = Modifier.fillMaxWidth(),
                )
                Row(
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(8.dp),
                    modifier = Modifier.fillMaxWidth(),
                ) {
                    Box {
                        Row(
                            verticalAlignment = Alignment.CenterVertically,
                            modifier = Modifier
                                .clip(RoundedCornerShape(10.dp))
                                .background(HdColors.InputBg)
                                .border(1.dp, HdColors.Line2, RoundedCornerShape(10.dp))
                                .clickable { browserMenuOpen = true }
                                .padding(horizontal = 12.dp, vertical = 9.dp),
                        ) {
                            Text(activeBrowserLabel, color = HdColors.Text, fontSize = 13.5.sp)
                            Icon(
                                Icons.Outlined.ArrowDropDown,
                                contentDescription = "Choose browser",
                                tint = HdColors.Muted,
                            )
                        }
                        DropdownMenu(
                            expanded = browserMenuOpen,
                            onDismissRequest = { browserMenuOpen = false },
                            containerColor = HdColors.Panel2,
                        ) {
                            for (b in browsers) {
                                val lbl = HostdeckProtocol.BROWSER_LABELS[b] ?: b
                                DropdownMenuItem(
                                    text = { Text(lbl, color = HdColors.Text) },
                                    onClick = {
                                        model.setBrowserPreference(b)
                                        browserMenuOpen = false
                                    },
                                )
                            }
                        }
                    }

                    Spacer(Modifier.weight(1f))

                    HdButton(
                        text = "Open",
                        style = HdBtnStyle.Primary,
                        enabled = linkText.isNotBlank(),
                        onClick = { submitOpenLink() },
                    )
                }

                if (s.can("unlock")) {
                    HdSwitchRow(
                        label = "Unlock the screen first",
                        checked = model.unlockFirst,
                        onCheckedChange = { model.setUnlockFirstPreference(it) },
                    )
                }
                if (activeBrowser != "default" && s.can("quit-browser")) {
                    HdButton(
                        text = "Quit $activeBrowserLabel…",
                        style = HdBtnStyle.Ghost,
                        compact = true,
                        onClick = { confirmKind = ConfirmKind.QuitBrowser },
                    )
                }
            }
        }

        // Now Playing media card
        if (s.can("media")) {
            val hasPlayer = s.player.isNotBlank()
            HdCard(title = "Now playing") {
                if (hasPlayer) {
                    Column(verticalArrangement = Arrangement.spacedBy(2.dp)) {
                        Text(
                            text = s.title.ifBlank { "Unknown title" },
                            color = HdColors.Text,
                            fontSize = 15.sp,
                            fontWeight = FontWeight.SemiBold,
                            maxLines = 2,
                            overflow = TextOverflow.Ellipsis,
                        )
                        val meta = listOf(s.artist, s.player, s.pstatus).filter { it.isNotBlank() }.joinToString(" · ")
                        if (meta.isNotEmpty()) {
                            Text(text = meta, color = HdColors.Muted, fontSize = 12.5.sp)
                        }
                    }
                } else {
                    Text("Nothing is playing.", color = HdColors.Muted, fontSize = 13.5.sp)
                }

                Row(
                    modifier = Modifier.fillMaxWidth(),
                    horizontalArrangement = Arrangement.spacedBy(10.dp, Alignment.CenterHorizontally),
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    IconButton(
                        enabled = hasPlayer,
                        onClick = { model.performAction("Previous track", listOf("media", "previous")) },
                        modifier = Modifier
                            .clip(RoundedCornerShape(10.dp))
                            .border(1.dp, HdColors.Line2, RoundedCornerShape(10.dp)),
                    ) {
                        Icon(Icons.Outlined.SkipPrevious, contentDescription = "Previous", tint = if (hasPlayer) HdColors.Text else HdColors.Muted)
                    }
                    HdButton(
                        text = if (s.pstatus == "Playing") "Pause" else "Play",
                        enabled = hasPlayer,
                        onClick = { model.performAction("Media", listOf("media", "play-pause")) },
                    )
                    IconButton(
                        enabled = hasPlayer,
                        onClick = { model.performAction("Next track", listOf("media", "next")) },
                        modifier = Modifier
                            .clip(RoundedCornerShape(10.dp))
                            .border(1.dp, HdColors.Line2, RoundedCornerShape(10.dp)),
                    ) {
                        Icon(Icons.Outlined.SkipNext, contentDescription = "Next", tint = if (hasPlayer) HdColors.Text else HdColors.Muted)
                    }
                }
            }
        }

        // Power & Screen card
        HdCard(title = "Power and screen") {
            if (s.can("profile")) {
                HdSegmentedRow(
                    options = listOf(
                        "power-saver" to "Saver",
                        "balanced" to "Balanced",
                        "performance" to "Performance",
                    ),
                    selectedKey = s.profile,
                    onSelect = { key -> model.performAction("Power mode", listOf("profile", key)) },
                )
            } else if (s.profile.isNotBlank()) {
                Text(
                    text = "Low Power Mode is ${if (s.profile == "power-saver") "on" else "off"}.",
                    color = HdColors.Muted,
                    fontSize = 12.5.sp,
                )
            }

            if (s.can("awake")) {
                HdSwitchRow(
                    label = "Stay awake",
                    checked = s.awake,
                    onCheckedChange = { on ->
                        model.performAction("Stay awake", listOf("awake", if (on) "on" else "off"))
                    },
                )
            }

            val screenLabel = when (s.seat) {
                "user" -> if (s.locked) "Locked" else "Unlocked"
                "greeter" -> "Login screen"
                "other" -> "Someone else is logged in"
                else -> "No desktop"
            }

            Row(
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(8.dp),
                modifier = Modifier.fillMaxWidth(),
            ) {
                Text(screenLabel, color = HdColors.Muted, fontSize = 13.5.sp)
                Spacer(Modifier.weight(1f))
                if (s.seat != "user" && s.can("login")) {
                    HdButton(
                        text = "Log in",
                        compact = true,
                        onClick = { model.performAction("Log in", listOf("login"), "Logged in. The screen is locked.") },
                    )
                }
                if (s.can("lock")) {
                    HdButton(
                        text = "Lock",
                        compact = true,
                        onClick = { model.performAction("Lock", listOf("lock")) },
                    )
                }
                if (s.can("unlock")) {
                    HdButton(
                        text = "Unlock",
                        compact = true,
                        onClick = { model.performAction("Unlock", listOf("unlock")) },
                    )
                }
            }

            if (s.can("sleep") || s.can("shutdown")) {
                Row(
                    horizontalArrangement = Arrangement.spacedBy(8.dp),
                    modifier = Modifier.fillMaxWidth(),
                ) {
                    if (s.can("sleep")) {
                        HdButton(
                            text = "Sleep…",
                            style = HdBtnStyle.Danger,
                            onClick = { confirmKind = ConfirmKind.Sleep },
                            modifier = Modifier.weight(1f),
                        )
                    }
                    if (s.can("shutdown")) {
                        HdButton(
                            text = "Shut down…",
                            style = HdBtnStyle.Danger,
                            onClick = { confirmKind = ConfirmKind.Shutdown },
                            modifier = Modifier.weight(1f),
                        )
                    }
                }
            }
        }

        // Services & Docker Containers card
        if (s.can("docker") || s.services.isNotEmpty() || s.containers.isNotEmpty()) {
            HdCard(title = "Services and containers") {
                if (s.services.isEmpty() && s.containers.isEmpty()) {
                    Text(
                        "No containers. Add services to watch in this host's settings.",
                        color = HdColors.Muted,
                        fontSize = 13.sp,
                    )
                } else {
                    Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
                        for (svc in s.services) {
                            ServiceOrContainerItem(
                                title = svc.displayName,
                                subtitle = "${svc.scopeLabel} service · ${svc.state}",
                                running = svc.isActive,
                                onRestart = {
                                    model.performAction(
                                        "restart ${svc.displayName}",
                                        listOf("service", "restart", svc.spec),
                                        "${svc.displayName}: restart done.",
                                    )
                                },
                                onToggle = {
                                    val verb = if (svc.isActive) "stop" else "start"
                                    model.performAction(
                                        "$verb ${svc.displayName}",
                                        listOf("service", verb, svc.spec),
                                        "${svc.displayName}: $verb done.",
                                    )
                                },
                            )
                        }
                        for (c in s.containers) {
                            val running = c.state == "running"
                            ServiceOrContainerItem(
                                title = c.name,
                                subtitle = c.status,
                                running = running,
                                onRestart = {
                                    model.performAction(
                                        "restart ${c.name}",
                                        listOf("docker", "restart", c.name),
                                        "${c.name}: restart done.",
                                    )
                                },
                                onToggle = {
                                    val verb = if (running) "stop" else "start"
                                    model.performAction(
                                        "$verb ${c.name}",
                                        listOf("docker", verb, c.name),
                                        "${c.name}: $verb done.",
                                    )
                                },
                            )
                        }
                    }
                }
            }
        }

        // Busiest Processes card
        if (s.procs.isNotEmpty()) {
            HdCard(title = "Busiest processes") {
                Row(
                    modifier = Modifier
                        .fillMaxWidth()
                        .padding(horizontal = 4.dp),
                ) {
                    Text("Process", color = HdColors.Muted, fontSize = 12.sp, modifier = Modifier.weight(1f))
                    Text("CPU", color = HdColors.Muted, fontSize = 12.sp, textAlign = TextAlign.End, modifier = Modifier.width(64.dp))
                    Text("Memory", color = HdColors.Muted, fontSize = 12.sp, textAlign = TextAlign.End, modifier = Modifier.width(70.dp))
                }
                for (p in s.procs) {
                    HdTableRow {
                        Text(
                            text = p.name,
                            color = HdColors.Text,
                            fontSize = 13.5.sp,
                            maxLines = 1,
                            overflow = TextOverflow.Ellipsis,
                            modifier = Modifier.weight(1f),
                        )
                        Text(
                            text = String.format(Locale.US, "%.1f%%", p.cpu),
                            color = HdColors.Text,
                            fontSize = 13.sp,
                            textAlign = TextAlign.End,
                            modifier = Modifier.width(64.dp),
                        )
                        Text(
                            text = String.format(Locale.US, "%.1f%%", p.mem),
                            color = HdColors.Muted,
                            fontSize = 13.sp,
                            textAlign = TextAlign.End,
                            modifier = Modifier.width(70.dp),
                        )
                    }
                }
            }
        }

        // Send Desktop Notification card
        if (s.can("notify")) {
            fun submitNotification() {
                val msg = notifyText.trim()
                if (msg.isEmpty()) return
                model.performAction(
                    label = "Message",
                    command = listOf("notify", msg, "Message from Hostdeck"),
                    successToast = "Message sent.",
                    onSuccess = { notifyText = "" },
                )
            }

            HdCard(title = "Send a message") {
                Text(
                    text = "Shows as a notification on ${host.name}'s screen.",
                    color = HdColors.Muted,
                    fontSize = 12.5.sp,
                )
                Row(
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(8.dp),
                ) {
                    OutlinedTextField(
                        value = notifyText,
                        onValueChange = { notifyText = it },
                        placeholder = { Text("Message", color = HdColors.Muted, fontSize = 13.5.sp) },
                        singleLine = true,
                        keyboardOptions = KeyboardOptions(imeAction = ImeAction.Send),
                        keyboardActions = KeyboardActions(onSend = { submitNotification() }),
                        colors = hdTextFieldColors(),
                        shape = RoundedCornerShape(10.dp),
                        modifier = Modifier.weight(1f),
                    )
                    HdButton(
                        text = "Send",
                        style = HdBtnStyle.Primary,
                        enabled = notifyText.isNotBlank(),
                        onClick = { submitNotification() },
                    )
                }
            }
        }

        // System Info card
        HdCard(title = "System") {
            val kernelArch = listOf(s.kernel, s.arch).filter { it.isNotBlank() }.joinToString(" · ")
            val sysRows = buildList {
                if (s.distro.isNotBlank()) add("System" to (s.distro to false))
                if (kernelArch.isNotBlank()) add("Kernel" to (kernelArch to false))
                if (s.desktop.isNotBlank()) add("Desktop" to (s.desktop to false))
                if (s.ip.isNotBlank()) add("Address" to (s.ip to true))
                if (s.vpn.isNotBlank()) add("Tailscale" to (s.vpn to true))
                add("Uptime" to (HostdeckProtocol.formatDuration(s.uptime) to false))
            }
            for ((k, pair) in sysRows) {
                HdKeyValueRow(label = k, value = pair.first, monoValue = pair.second, rightAlignValue = true)
            }
        }
    }

    when (confirmKind) {
        ConfirmKind.QuitBrowser -> {
            val browserLabel = HostdeckProtocol.BROWSER_LABELS[model.selectedBrowser] ?: model.selectedBrowser
            ConfirmActionDialog(
                title = "Quit $browserLabel?",
                message = "This closes every window and tab of that browser on ${host.name}.",
                confirmLabel = "Quit",
                onConfirm = {
                    model.performAction("Quit browser", listOf("quit-browser", model.selectedBrowser))
                },
                onDismiss = { confirmKind = null },
            )
        }
        ConfirmKind.Sleep -> {
            ConfirmActionDialog(
                title = "Put ${host.name} to sleep?",
                message = "You may not be able to wake it from here.",
                confirmLabel = "Sleep",
                onConfirm = {
                    model.performAction("Sleep", listOf("sleep"), "Sleep requested.")
                },
                onDismiss = { confirmKind = null },
            )
        }
        ConfirmKind.Shutdown -> {
            ConfirmActionDialog(
                title = "Shut down ${host.name}?",
                message = "Everything running on it stops and unsaved work is lost. You can't turn it back on from here.",
                confirmLabel = "Shut down",
                onConfirm = {
                    model.performAction("Shut down", listOf("shutdown"), "Shutdown requested.")
                },
                onDismiss = { confirmKind = null },
            )
        }
        null -> {}
    }
}

@Composable
private fun ServiceOrContainerItem(
    title: String,
    subtitle: String,
    running: Boolean,
    onRestart: () -> Unit,
    onToggle: () -> Unit,
) {
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .clip(RoundedCornerShape(10.dp))
            .background(HdColors.ItemBg)
            .padding(horizontal = 10.dp, vertical = 8.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(8.dp),
    ) {
        StatusDot(state = if (running) DotState.Up else DotState.Idle)
        Column(modifier = Modifier.weight(1f)) {
            Text(
                text = title,
                color = HdColors.Text,
                fontSize = 14.sp,
                fontWeight = FontWeight.SemiBold,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
            )
            Text(
                text = subtitle,
                color = HdColors.Muted,
                fontSize = 12.sp,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
            )
        }
        HdButton(text = "Restart", compact = true, onClick = onRestart)
        HdButton(
            text = if (running) "Stop" else "Start",
            style = HdBtnStyle.Ghost,
            compact = true,
            onClick = onToggle,
        )
    }
}

private fun buildStatsList(s: HostStatus): List<StatSpec> = buildList {
    val load1 = s.load.split(" ").firstOrNull()?.takeIf { it.isNotBlank() } ?: "—"
    add(
        StatSpec(
            label = "CPU",
            value = HostdeckProtocol.formatPct(s.cpu),
            detail = "Load $load1 · ${s.ncpu} threads",
            fraction = (s.cpu ?: 0.0).toFloat(),
        )
    )
    if (s.memTotal != null && s.memTotal > 0.0) {
        val used = s.memTotal - (s.memAvail ?: 0.0)
        add(
            StatSpec(
                label = "Memory",
                value = HostdeckProtocol.formatBytes(used),
                detail = "of ${HostdeckProtocol.formatBytes(s.memTotal)}",
                fraction = (used / s.memTotal).toFloat(),
            )
        )
    }
    if (s.diskSize != null && s.diskSize > 0.0) {
        val used = s.diskUsed ?: 0.0
        add(
            StatSpec(
                label = "Storage",
                value = "${HostdeckProtocol.formatBytes(s.diskAvail)} free",
                detail = "${HostdeckProtocol.formatBytes(used)} used of ${HostdeckProtocol.formatBytes(s.diskSize)}",
                fraction = (used / s.diskSize).toFloat(),
            )
        )
    }
    s.gpu?.let { g ->
        val pwr = g.powerW?.let { " · ${it.roundToInt()} W" } ?: ""
        add(
            StatSpec(
                label = "GPU",
                value = HostdeckProtocol.formatPct(g.util),
                detail = "${g.name}$pwr",
                fraction = g.util.toFloat(),
            )
        )
        val vu = (g.vramUsedMb ?: 0.0) * 1048576.0
        val vt = (g.vramTotalMb ?: 0.0) * 1048576.0
        add(
            StatSpec(
                label = "VRAM",
                value = HostdeckProtocol.formatBytes(vu),
                detail = "of ${HostdeckProtocol.formatBytes(vt)}",
                fraction = if (vt > 0.0) (vu / vt).toFloat() else 0f,
            )
        )
    }
    if (s.cpuTemp != null || s.gpu?.temp != null) {
        val extra = listOfNotNull(
            s.gpu?.temp?.let { "GPU ${HostdeckProtocol.formatDeg(it)}" },
            s.nvmeTemp?.let { "SSD ${HostdeckProtocol.formatDeg(it)}" },
        ).joinToString(" · ")
        add(
            StatSpec(
                label = "Temperatures",
                value = "${HostdeckProtocol.formatDeg(s.cpuTemp)} CPU",
                detail = extra.ifEmpty { "Thermal sensors" },
                fraction = s.cpuTemp?.let { (it / 100.0).toFloat() },
            )
        )
    }
    if (s.fans.isNotEmpty()) {
        add(
            StatSpec(
                label = "Fans",
                value = "${s.fans.max()} rpm",
                detail = s.fans.joinToString(" · ") + " rpm",
            )
        )
    }
    if (s.battery != null) {
        add(
            StatSpec(
                label = "Battery",
                value = "${s.battery}%",
                detail = s.batteryStatus,
                fraction = s.battery / 100f,
                highIsGood = true,
            )
        )
    }
    add(
        StatSpec(
            label = "Network",
            value = "↓ ${HostdeckProtocol.formatSpeed(s.rx)}",
            detail = "↑ ${HostdeckProtocol.formatSpeed(s.tx)}",
        )
    )
}

@Composable
fun hdTextFieldColors() = OutlinedTextFieldDefaults.colors(
    focusedTextColor = HdColors.Text,
    unfocusedTextColor = HdColors.Text,
    focusedContainerColor = HdColors.InputBg,
    unfocusedContainerColor = HdColors.InputBg,
    focusedBorderColor = HdColors.Cyan,
    unfocusedBorderColor = HdColors.Line2,
    cursorColor = HdColors.Lime,
)
