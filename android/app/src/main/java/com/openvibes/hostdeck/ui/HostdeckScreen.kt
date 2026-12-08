package com.openvibes.hostdeck.ui

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.Add
import androidx.compose.material.icons.outlined.Key
import androidx.compose.material.icons.outlined.Lan
import androidx.compose.material.icons.outlined.MonitorHeart
import androidx.compose.material.icons.outlined.Settings
import androidx.compose.material.icons.outlined.Tune
import androidx.compose.material.icons.outlined.Usb
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.NavigationBar
import androidx.compose.material3.NavigationBarItem
import androidx.compose.material3.NavigationBarItemDefaults
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Snackbar
import androidx.compose.material3.SnackbarHost
import androidx.compose.material3.SnackbarHostState
import androidx.compose.material3.Text
import androidx.compose.material3.pulltorefresh.PullToRefreshBox
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.SpanStyle
import androidx.compose.ui.text.buildAnnotatedString
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.text.withStyle
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.openvibes.hostdeck.DeckTab
import com.openvibes.hostdeck.HostdeckViewModel
import com.openvibes.hostdeck.protocol.HostConfig
import com.openvibes.hostdeck.protocol.HostStatus
import com.openvibes.hostdeck.protocol.HostdeckProtocol

@Composable
fun HostdeckApp(model: HostdeckViewModel) {
    val snackbarHostState = remember { SnackbarHostState() }

    LaunchedEffect(Unit) {
        model.toasts.collect { msg ->
            snackbarHostState.currentSnackbarData?.dismiss()
            snackbarHostState.showSnackbar(msg)
        }
    }

    val currentHost = model.currentHost
    val tabs = model.tabsForCurrentHost()

    Box(
        modifier = Modifier
            .fillMaxSize()
            .background(HdColors.Bg)
            .drawBehind {
                // Subtle obsidian aurora glow matching web/ui/style.css
                drawCircle(
                    brush = Brush.radialGradient(
                        colors = listOf(HdColors.Cyan.copy(alpha = 0.09f), Color.Transparent),
                        center = Offset(size.width * 0.85f, size.height * 0.12f),
                        radius = size.width * 0.7f,
                    ),
                    radius = size.width * 0.7f,
                    center = Offset(size.width * 0.85f, size.height * 0.12f),
                )
                drawCircle(
                    brush = Brush.radialGradient(
                        colors = listOf(HdColors.Lime.copy(alpha = 0.06f), Color.Transparent),
                        center = Offset(size.width * 0.2f, size.height * 0.35f),
                        radius = size.width * 0.65f,
                    ),
                    radius = size.width * 0.65f,
                    center = Offset(size.width * 0.2f, size.height * 0.35f),
                )
            },
    ) {
        Scaffold(
            containerColor = Color.Transparent,
            snackbarHost = {
                SnackbarHost(snackbarHostState) { data ->
                    Snackbar(
                        snackbarData = data,
                        containerColor = Color(0xFF1C202B),
                        contentColor = HdColors.Text,
                        shape = RoundedCornerShape(99.dp),
                    )
                }
            },
            topBar = {
                if (currentHost != null) {
                    HostSwitcherTopBar(model = model)
                }
            },
            bottomBar = {
                if (currentHost != null && model.loaded && tabs.size > 1) {
                    NavigationBar(
                        containerColor = HdColors.NavBg,
                        tonalElevation = 0.dp,
                    ) {
                        for (t in tabs) {
                            val icon = when (t) {
                                DeckTab.Control -> Icons.Outlined.Tune
                                DeckTab.Health -> Icons.Outlined.MonitorHeart
                                DeckTab.Network -> Icons.Outlined.Lan
                                DeckTab.Usb -> Icons.Outlined.Usb
                            }
                            NavigationBarItem(
                                selected = model.tab == t,
                                onClick = { model.selectTab(t) },
                                icon = { Icon(icon, contentDescription = t.label) },
                                label = { Text(t.label, fontSize = 12.sp) },
                                colors = NavigationBarItemDefaults.colors(
                                    selectedIconColor = HdColors.OnLime,
                                    selectedTextColor = HdColors.Lime,
                                    indicatorColor = HdColors.Lime,
                                    unselectedIconColor = HdColors.Muted,
                                    unselectedTextColor = HdColors.Muted,
                                ),
                            )
                        }
                    }
                }
            },
        ) { innerPadding ->
            if (currentHost == null) {
                WelcomeScreen(
                    model = model,
                    contentPadding = innerPadding,
                )
            } else {
                ActiveHostDeck(
                    model = model,
                    host = currentHost,
                    contentPadding = innerPadding,
                )
            }
        }
    }

    if (model.showHostEditor) {
        HostEditorSheet(model = model)
    }
    if (model.showSshKeySheet) {
        SshKeySheet(model = model)
    }
}

@Composable
private fun HostSwitcherTopBar(model: HostdeckViewModel) {
    Column(
        modifier = Modifier
            .fillMaxWidth()
            .background(Color(0xD90D0F14))
            .statusBarsPadding(),
    ) {
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .padding(horizontal = 12.dp, vertical = 8.dp),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(8.dp),
        ) {
            Row(
                modifier = Modifier
                    .weight(1f)
                    .horizontalScroll(rememberScrollState()),
                horizontalArrangement = Arrangement.spacedBy(6.dp),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                for (h in model.hosts) {
                    val selected = h.id == model.selectedId
                    val dotState = if (selected) {
                        when {
                            model.online -> DotState.Up
                            model.error.isNotEmpty() -> DotState.Down
                            else -> DotState.Idle
                        }
                    } else {
                        when (model.reachability[h.id]) {
                            true -> DotState.Up
                            false -> DotState.Down
                            null -> DotState.Idle
                        }
                    }
                    val chipShape = RoundedCornerShape(11.dp)
                    Row(
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(7.dp),
                        modifier = Modifier
                            .clip(chipShape)
                            .background(if (selected) Color(0x1EFFFFFF) else Color(0x0AFFFFFF))
                            .border(
                                width = 1.dp,
                                color = if (selected) HdColors.Lime.copy(alpha = 0.65f) else HdColors.Line,
                                shape = chipShape,
                            )
                            .clickable { model.selectHost(h.id) }
                            .padding(horizontal = 11.dp, vertical = 7.dp),
                    ) {
                        StatusDot(state = dotState, size = 8.dp)
                        Column {
                            Text(
                                text = h.name,
                                color = HdColors.Text,
                                fontSize = 13.sp,
                                fontWeight = if (selected) FontWeight.SemiBold else FontWeight.Medium,
                                maxLines = 1,
                            )
                            Text(
                                text = h.target,
                                color = HdColors.Muted,
                                fontSize = 10.5.sp,
                                maxLines = 1,
                            )
                        }
                    }
                }
            }

            // + Host button
            Row(
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(3.dp),
                modifier = Modifier
                    .clip(RoundedCornerShape(10.dp))
                    .background(HdColors.Panel2)
                    .border(1.dp, HdColors.Line2, RoundedCornerShape(10.dp))
                    .clickable { model.openAddHost() }
                    .padding(horizontal = 10.dp, vertical = 8.dp),
            ) {
                Icon(Icons.Outlined.Add, contentDescription = "Add host", tint = HdColors.Lime, modifier = Modifier.size(16.dp))
                Text("Host", color = HdColors.Text, fontSize = 12.5.sp, fontWeight = FontWeight.Medium)
            }

            // SSH Key icon button
            IconButton(
                onClick = { model.showSshKeySheet = true },
                modifier = Modifier
                    .size(36.dp)
                    .clip(RoundedCornerShape(10.dp))
                    .background(HdColors.Panel2)
                    .border(1.dp, HdColors.Line2, RoundedCornerShape(10.dp)),
            ) {
                Icon(
                    imageVector = Icons.Outlined.Key,
                    contentDescription = "SSH Key & Trusted Hosts",
                    tint = HdColors.Cyan,
                    modifier = Modifier.size(18.dp),
                )
            }
        }
        Box(
            Modifier
                .fillMaxWidth()
                .height(1.dp)
                .background(HdColors.Line),
        )
    }
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun ActiveHostDeck(
    model: HostdeckViewModel,
    host: HostConfig,
    contentPadding: PaddingValues,
) {
    val s = model.status

    PullToRefreshBox(
        isRefreshing = model.pullRefreshing,
        onRefresh = { model.manualRefresh() },
        modifier = Modifier
            .fillMaxSize()
            .padding(contentPadding),
    ) {
        Column(
            modifier = Modifier
                .fillMaxSize()
                .verticalScroll(rememberScrollState())
                .padding(horizontal = 16.dp, vertical = 14.dp),
            verticalArrangement = Arrangement.spacedBy(14.dp),
        ) {
            // Host header
            HostHeaderBar(model = model, host = host, status = s)

            // Status / warning banners
            if (model.loaded && !model.online) {
                HdBanner(
                    text = "Lost the connection. Showing the last values. ${model.error}".trim(),
                    isWarning = false,
                )
            } else if (model.tab != DeckTab.Control && model.viewError.isNotEmpty()) {
                HdBanner(text = model.viewError, isWarning = false)
            } else if (
                model.tab == DeckTab.Health &&
                model.currentOs == "linux" &&
                model.healthView != null &&
                model.healthView?.monitor?.daemonRunning == false
            ) {
                HdBanner(
                    text = "For 24-hour temperature history, install the optional monitor on this host: helpers/linux/install-monitor.sh (no sudo).",
                    isWarning = true,
                )
            }

            if (!model.loaded) {
                if (model.error.isNotEmpty()) {
                    HdCard(title = "Can't reach ${host.name}") {
                        Text(model.error, color = HdColors.Text, fontSize = 14.sp)
                        Text(
                            text = "Check that ${host.target} is awake and reachable, and that Hostdeck's SSH public key is listed in ~/.ssh/authorized_keys on the host.",
                            color = HdColors.Muted,
                            fontSize = 12.5.sp,
                        )
                        Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                            HdButton(
                                text = "Try again",
                                style = HdBtnStyle.Primary,
                                onClick = { model.manualRefresh() },
                            )
                            HdButton(
                                text = "SSH Key",
                                onClick = { model.showSshKeySheet = true },
                            )
                            HdButton(
                                text = "Edit host",
                                style = HdBtnStyle.Ghost,
                                onClick = { model.openEditCurrentHost() },
                            )
                        }
                    }
                } else {
                    HdCard {
                        Row(
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.spacedBy(12.dp),
                        ) {
                            CircularProgressIndicator(
                                color = HdColors.Lime,
                                strokeWidth = 2.dp,
                                modifier = Modifier.size(18.dp),
                            )
                            Text("Connecting to ${host.target}…", color = HdColors.Muted, fontSize = 14.sp)
                        }
                    }
                }
            } else if (s != null) {
                when (model.tab) {
                    DeckTab.Control -> ControlTabContent(model = model, host = host, s = s)
                    DeckTab.Health -> HealthTabContent(data = model.healthView, loading = model.viewLoading)
                    DeckTab.Network -> NetworkTabContent(data = model.networkView, loading = model.viewLoading)
                    DeckTab.Usb -> UsbTabContent(data = model.usbView, loading = model.viewLoading)
                }
            }

            Spacer(Modifier.height(12.dp))
        }
    }
}

@Composable
private fun HostHeaderBar(
    model: HostdeckViewModel,
    host: HostConfig,
    status: HostStatus?,
) {
    val subtitle = when {
        !model.loaded -> if (model.error.isNotEmpty()) "Offline" else "Connecting to ${host.target}…"
        !model.online -> "Offline"
        status != null -> listOfNotNull(
            status.host.takeIf { it.isNotBlank() },
            "up ${HostdeckProtocol.formatDuration(status.uptime)}",
            status.ip.takeIf { it.isNotBlank() },
            status.wifi?.let { "${it.ssid} ${it.signal} dBm" },
        ).joinToString(" · ")
        else -> host.target
    }

    val dotState = when {
        model.online -> DotState.Up
        model.error.isNotEmpty() -> DotState.Down
        else -> DotState.Idle
    }

    Row(
        modifier = Modifier.fillMaxWidth(),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(10.dp),
    ) {
        StatusDot(state = dotState, size = 10.dp)

        Column(modifier = Modifier.weight(1f)) {
            Text(
                text = host.name,
                color = HdColors.Text,
                fontSize = 23.sp,
                fontWeight = FontWeight.Bold,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
            )
            Text(
                text = subtitle,
                color = HdColors.Muted,
                fontSize = 12.5.sp,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
            )
        }

        if (model.isBusy) {
            CircularProgressIndicator(
                color = HdColors.Lime,
                strokeWidth = 2.dp,
                modifier = Modifier.size(18.dp),
            )
        }

        if (model.online && status != null) {
            val logged = status.seat == "user"
            val quickAction: Pair<String, () -> Unit>? = when {
                !logged && status.can("login") ->
                    "Log in" to { model.performAction("Log in", listOf("login"), "Logged in. The screen is locked.") }
                logged && status.locked && status.can("unlock") ->
                    "Unlock" to { model.performAction("Unlock", listOf("unlock")) }
                logged && !status.locked && status.can("lock") ->
                    "Lock" to { model.performAction("Lock", listOf("lock")) }
                else -> null
            }
            if (quickAction != null) {
                HdButton(
                    text = quickAction.first,
                    compact = true,
                    onClick = quickAction.second,
                )
            }
        }

        IconButton(
            onClick = { model.openEditCurrentHost() },
            modifier = Modifier
                .size(36.dp)
                .clip(RoundedCornerShape(10.dp))
                .background(HdColors.Panel2)
                .border(1.dp, HdColors.Line2, RoundedCornerShape(10.dp)),
        ) {
            Icon(
                imageVector = Icons.Outlined.Settings,
                contentDescription = "Host settings",
                tint = HdColors.Text,
                modifier = Modifier.size(18.dp),
            )
        }
    }
}

@OptIn(ExperimentalLayoutApi::class)
@Composable
private fun WelcomeScreen(
    model: HostdeckViewModel,
    contentPadding: PaddingValues,
) {
    val ctx = LocalContext.current
    val identity = model.sshIdentity

    Column(
        modifier = Modifier
            .fillMaxSize()
            .padding(contentPadding)
            .verticalScroll(rememberScrollState())
            .padding(horizontal = 22.dp, vertical = 32.dp),
        horizontalAlignment = Alignment.CenterHorizontally,
        verticalArrangement = Arrangement.spacedBy(18.dp),
    ) {
        Spacer(Modifier.height(16.dp))
        HostdeckDeckIcon(size = 72.dp)

        Text(
            text = buildAnnotatedString {
                withStyle(SpanStyle(color = HdColors.Lime, fontWeight = FontWeight.ExtraBold)) { append("Host") }
                withStyle(SpanStyle(color = HdColors.Cyan, fontWeight = FontWeight.ExtraBold)) { append("deck") }
            },
            fontSize = 36.sp,
            letterSpacing = (-1).sp,
        )

        Text(
            text = "Control and monitor your Linux & Mac machines directly over SSH — no cloud, no daemon required.",
            color = HdColors.Muted,
            fontSize = 14.5.sp,
            textAlign = TextAlign.Center,
        )

        // SSH Public Key Copy Card
        HdCard(title = "This phone's SSH public key") {
            if (identity != null) {
                Text(
                    text = identity.publicKeyLine,
                    color = HdColors.Cyan,
                    fontFamily = MonoFont,
                    fontSize = 11.5.sp,
                    maxLines = 3,
                    overflow = TextOverflow.Ellipsis,
                    modifier = Modifier
                        .fillMaxWidth()
                        .clip(RoundedCornerShape(9.dp))
                        .background(HdColors.InputBg)
                        .border(1.dp, HdColors.Line, RoundedCornerShape(9.dp))
                        .padding(10.dp),
                )
                Text(
                    text = identity.fingerprintSha256,
                    color = HdColors.Muted,
                    fontFamily = MonoFont,
                    fontSize = 11.sp,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                )
                FlowRow(
                    horizontalArrangement = Arrangement.spacedBy(8.dp),
                    verticalArrangement = Arrangement.spacedBy(8.dp),
                ) {
                    HdButton(
                        text = "Copy public key",
                        compact = true,
                        onClick = {
                            copyToClipboard(ctx, "Hostdeck SSH public key", identity.publicKeyLine)
                            model.toast("Copied SSH public key.")
                        },
                    )
                    HdButton(
                        text = "Copy authorized_keys cmd",
                        compact = true,
                        onClick = {
                            copyToClipboard(ctx, "authorized_keys setup", identity.authorizedKeysCommand)
                            model.toast("Copied authorized_keys command.")
                        },
                    )
                    HdButton(
                        text = "Manage key…",
                        style = HdBtnStyle.Ghost,
                        compact = true,
                        onClick = { model.showSshKeySheet = true },
                    )
                }
            } else {
                Text("Generating on-device Ed25519 SSH key…", color = HdColors.Muted, fontSize = 13.sp)
            }
        }

        Column(
            modifier = Modifier.fillMaxWidth(),
            verticalArrangement = Arrangement.spacedBy(10.dp),
        ) {
            HdButton(
                text = "Add SSH host",
                style = HdBtnStyle.Primary,
                onClick = { model.openAddHost() },
                modifier = Modifier.fillMaxWidth(),
            )
            HdButton(
                text = "Try demo hosts",
                onClick = { model.addDemoHosts() },
                modifier = Modifier.fillMaxWidth(),
            )
        }
    }
}
