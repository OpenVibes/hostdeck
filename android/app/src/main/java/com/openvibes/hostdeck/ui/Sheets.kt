package com.openvibes.hostdeck.ui

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Text
import androidx.compose.material3.rememberModalBottomSheetState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.KeyboardCapitalization
import androidx.compose.ui.text.input.PasswordVisualTransformation
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.openvibes.hostdeck.HostdeckViewModel
import com.openvibes.hostdeck.protocol.HostdeckProtocol

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun HostEditorSheet(model: HostdeckViewModel) {
    val editing = model.editingHost
    val sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true)
    val ctx = LocalContext.current

    var name by rememberSaveable(editing?.id) { mutableStateOf(editing?.name ?: "") }
    var target by rememberSaveable(editing?.id) { mutableStateOf(editing?.target ?: "") }
    var services by rememberSaveable(editing?.id) { mutableStateOf(editing?.services?.joinToString(" ") ?: "") }
    var checks by rememberSaveable(editing?.id) {
        mutableStateOf(editing?.checks?.let { HostdeckProtocol.formatChecksInput(it) } ?: "")
    }
    var confirmRemove by remember { mutableStateOf(false) }

    ModalBottomSheet(
        onDismissRequest = { model.showHostEditor = false },
        sheetState = sheetState,
        containerColor = HdColors.Panel,
        contentColor = HdColors.Text,
    ) {
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .verticalScroll(rememberScrollState())
                .padding(horizontal = 20.dp)
                .navigationBarsPadding()
                .padding(bottom = 24.dp),
            verticalArrangement = Arrangement.spacedBy(14.dp),
        ) {
            Row(
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.SpaceBetween,
                modifier = Modifier.fillMaxWidth(),
            ) {
                Text(
                    text = if (editing != null) "Edit ${editing.name}" else "Add an SSH host",
                    fontSize = 20.sp,
                    fontWeight = FontWeight.Bold,
                    color = HdColors.Text,
                )
                model.sshIdentity?.let { id ->
                    HdButton(
                        text = "Copy SSH key",
                        compact = true,
                        onClick = {
                            copyToClipboard(ctx, "Hostdeck SSH public key", id.publicKeyLine)
                            model.toast("Copied SSH public key.")
                        },
                    )
                }
            }

            SheetField(
                label = "Display name",
                value = name,
                onValueChange = { name = it },
                placeholder = "Workstation",
            )

            SheetField(
                label = "SSH target (user@address or user@address:port)",
                value = target,
                onValueChange = { target = it },
                placeholder = "alex@192.168.1.40 or alex@100.101.102.103:22",
                mono = true,
            )

            SheetField(
                label = "Services to control (optional)",
                value = services,
                onValueChange = { services = it },
                placeholder = "user:syncthing system:docker",
                mono = true,
            )

            SheetField(
                label = "Health checks (optional, one Name = URL per line)",
                value = checks,
                onValueChange = { checks = it },
                placeholder = "Jellyfin = http://127.0.0.1:8096\nPostgres = tcp://127.0.0.1:5432",
                mono = true,
                minLines = 3,
            )

            val testMsg = model.testResultText
            if (testMsg != null) {
                val col = when (model.testResultOk) {
                    true -> HdColors.Lime
                    false -> HdColors.Red
                    null -> HdColors.Cyan
                }
                Text(
                    text = testMsg,
                    color = col,
                    fontSize = 12.5.sp,
                    modifier = Modifier
                        .fillMaxWidth()
                        .clip(RoundedCornerShape(10.dp))
                        .background(HdColors.InputBg)
                        .border(1.dp, HdColors.Line, RoundedCornerShape(10.dp))
                        .padding(11.dp),
                )
            } else {
                Text(
                    text = "Authenticates directly from Android with Hostdeck's on-device Ed25519 SSH key. Add the public key to ~/.ssh/authorized_keys on the target machine.",
                    color = HdColors.Muted,
                    fontSize = 12.sp,
                )
            }

            Row(
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(8.dp),
                modifier = Modifier.fillMaxWidth(),
            ) {
                if (editing != null) {
                    HdButton(
                        text = "Remove",
                        style = HdBtnStyle.Danger,
                        onClick = { confirmRemove = true },
                    )
                }
                HdButton(
                    text = if (model.testInProgress) "Testing…" else "Test",
                    enabled = !model.testInProgress && target.isNotBlank(),
                    onClick = { model.testHostTarget(target) },
                )
                Spacer(Modifier.weight(1f))
                HdButton(
                    text = "Cancel",
                    style = HdBtnStyle.Ghost,
                    onClick = { model.showHostEditor = false },
                )
                HdButton(
                    text = "Save",
                    style = HdBtnStyle.Primary,
                    enabled = target.isNotBlank(),
                    onClick = {
                        model.saveEditedHost(
                            existingId = editing?.id,
                            nameInput = name,
                            targetInput = target,
                            servicesInput = services,
                            checksInput = checks,
                        )
                    },
                )
            }
        }
    }

    if (confirmRemove && editing != null) {
        ConfirmActionDialog(
            title = "Remove ${editing.name}?",
            message = "It is only removed from Hostdeck. Nothing changes on the remote machine.",
            confirmLabel = "Remove",
            onConfirm = { model.removeHost(editing.id) },
            onDismiss = { confirmRemove = false },
        )
    }
}

@OptIn(ExperimentalMaterial3Api::class, ExperimentalLayoutApi::class)
@Composable
fun SshKeySheet(model: HostdeckViewModel) {
    val sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true)
    val ctx = LocalContext.current
    val identity = model.sshIdentity

    var showImport by rememberSaveable { mutableStateOf(false) }
    var importPem by rememberSaveable { mutableStateOf("") }
    var importPassphrase by rememberSaveable { mutableStateOf("") }
    var needPassphrase by rememberSaveable { mutableStateOf(false) }
    var importError by rememberSaveable { mutableStateOf<String?>(null) }
    var confirmRegen by remember { mutableStateOf(false) }

    ModalBottomSheet(
        onDismissRequest = { model.showSshKeySheet = false },
        sheetState = sheetState,
        containerColor = HdColors.Panel,
        contentColor = HdColors.Text,
    ) {
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .verticalScroll(rememberScrollState())
                .padding(horizontal = 20.dp)
                .navigationBarsPadding()
                .padding(bottom = 24.dp),
            verticalArrangement = Arrangement.spacedBy(14.dp),
        ) {
            Text(
                text = "On-device SSH Key",
                fontSize = 20.sp,
                fontWeight = FontWeight.Bold,
                color = HdColors.Text,
            )
            Text(
                text = "Stored strictly on this device (excluded from cloud backup & device transfer). Authorize this public key on your Linux or Mac hosts.",
                color = HdColors.Muted,
                fontSize = 12.5.sp,
            )

            if (identity != null) {
                Column(
                    modifier = Modifier
                        .fillMaxWidth()
                        .clip(RoundedCornerShape(12.dp))
                        .background(HdColors.InputBg)
                        .border(1.dp, HdColors.Line2, RoundedCornerShape(12.dp))
                        .padding(12.dp),
                    verticalArrangement = Arrangement.spacedBy(6.dp),
                ) {
                    Row(
                        horizontalArrangement = Arrangement.SpaceBetween,
                        verticalAlignment = Alignment.CenterVertically,
                        modifier = Modifier.fillMaxWidth(),
                    ) {
                        HdPill(identity.keyType, tone = PillTone.Ok)
                        Text(
                            text = identity.fingerprintSha256,
                            color = HdColors.Muted,
                            fontFamily = MonoFont,
                            fontSize = 11.sp,
                            maxLines = 1,
                            overflow = TextOverflow.Ellipsis,
                            modifier = Modifier.padding(start = 8.dp),
                        )
                    }
                    Text(
                        text = identity.publicKeyLine,
                        color = HdColors.Cyan,
                        fontFamily = MonoFont,
                        fontSize = 12.sp,
                    )
                }

                FlowRow(
                    horizontalArrangement = Arrangement.spacedBy(8.dp),
                    verticalArrangement = Arrangement.spacedBy(8.dp),
                ) {
                    HdButton(
                        text = "Copy public key",
                        style = HdBtnStyle.Primary,
                        onClick = {
                            copyToClipboard(ctx, "Hostdeck SSH public key", identity.publicKeyLine)
                            model.toast("Copied SSH public key.")
                        },
                    )
                    HdButton(
                        text = "Copy authorized_keys command",
                        onClick = {
                            copyToClipboard(ctx, "authorized_keys setup", identity.authorizedKeysCommand)
                            model.toast("Copied authorized_keys setup command.")
                        },
                    )
                }
            }

            // Import or Generate buttons
            Row(
                horizontalArrangement = Arrangement.spacedBy(8.dp),
                modifier = Modifier.fillMaxWidth(),
            ) {
                HdButton(
                    text = if (showImport) "Hide import" else "Import private key…",
                    onClick = {
                        showImport = !showImport
                        importError = null
                    },
                )
                HdButton(
                    text = "New Ed25519 key…",
                    style = HdBtnStyle.Danger,
                    onClick = { confirmRegen = true },
                )
            }

            if (showImport) {
                Column(
                    modifier = Modifier
                        .fillMaxWidth()
                        .clip(RoundedCornerShape(12.dp))
                        .background(HdColors.Panel2)
                        .border(1.dp, HdColors.Line2, RoundedCornerShape(12.dp))
                        .padding(14.dp),
                    verticalArrangement = Arrangement.spacedBy(10.dp),
                ) {
                    Text(
                        text = "Import OpenSSH / RSA / ECDSA Private Key",
                        fontWeight = FontWeight.SemiBold,
                        fontSize = 14.sp,
                        color = HdColors.Text,
                    )
                    OutlinedTextField(
                        value = importPem,
                        onValueChange = {
                            importPem = it
                            importError = null
                        },
                        placeholder = {
                            Text(
                                "-----BEGIN OPENSSH PRIVATE KEY-----\n…",
                                color = HdColors.Muted,
                                fontFamily = MonoFont,
                                fontSize = 12.sp,
                            )
                        },
                        textStyle = TextStyle(fontFamily = MonoFont, fontSize = 12.sp, color = HdColors.Text),
                        minLines = 4,
                        maxLines = 8,
                        colors = hdTextFieldColors(),
                        shape = RoundedCornerShape(10.dp),
                        modifier = Modifier.fillMaxWidth(),
                    )
                    OutlinedTextField(
                        value = importPassphrase,
                        onValueChange = {
                            importPassphrase = it
                            importError = null
                        },
                        placeholder = {
                            Text(
                                if (needPassphrase) "Passphrase required for this key" else "Passphrase (leave blank if unencrypted)",
                                color = if (needPassphrase) HdColors.Amber else HdColors.Muted,
                                fontSize = 13.sp,
                            )
                        },
                        singleLine = true,
                        visualTransformation = PasswordVisualTransformation(),
                        colors = hdTextFieldColors(),
                        shape = RoundedCornerShape(10.dp),
                        modifier = Modifier.fillMaxWidth(),
                    )
                    if (importError != null) {
                        Text(importError!!, color = HdColors.Red, fontSize = 12.5.sp)
                    }
                    Row(horizontalArrangement = Arrangement.End, modifier = Modifier.fillMaxWidth()) {
                        HdButton(
                            text = "Import key",
                            style = HdBtnStyle.Primary,
                            enabled = importPem.isNotBlank(),
                            onClick = {
                                model.importPrivateKey(
                                    pemText = importPem,
                                    passphrase = importPassphrase.takeIf { it.isNotEmpty() },
                                    onNeedPassphrase = {
                                        needPassphrase = true
                                        importError = "This key is encrypted — enter its passphrase above."
                                    },
                                    onResult = { ok, msg ->
                                        if (ok) {
                                            importPem = ""
                                            importPassphrase = ""
                                            needPassphrase = false
                                            importError = null
                                            showImport = false
                                            model.toast(msg)
                                        } else {
                                            importError = msg
                                        }
                                    },
                                )
                            },
                        )
                    }
                }
            }

            Spacer(Modifier.height(4.dp))

            // Trusted hosts (TOFU known_hosts)
            Text(
                text = "TRUSTED HOSTS (KNOWN_HOSTS)",
                color = HdColors.Muted,
                fontSize = 11.5.sp,
                fontWeight = FontWeight.SemiBold,
                letterSpacing = 1.sp,
            )
            if (model.trustedHosts.isEmpty()) {
                Text(
                    text = "No SSH host keys pinned yet. The first time you connect to a host, its fingerprint is verified and pinned automatically (TOFU).",
                    color = HdColors.Muted,
                    fontSize = 12.5.sp,
                )
            } else {
                Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    for (th in model.trustedHosts) {
                        Row(
                            modifier = Modifier
                                .fillMaxWidth()
                                .clip(RoundedCornerShape(10.dp))
                                .background(HdColors.ItemBg)
                                .border(1.dp, HdColors.Line, RoundedCornerShape(10.dp))
                                .padding(horizontal = 12.dp, vertical = 9.dp),
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.spacedBy(8.dp),
                        ) {
                            Column(modifier = Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                                Row(
                                    verticalAlignment = Alignment.CenterVertically,
                                    horizontalArrangement = Arrangement.spacedBy(6.dp),
                                ) {
                                    Text(th.hostPort, color = HdColors.Text, fontWeight = FontWeight.SemiBold, fontSize = 13.5.sp)
                                    HdPill(th.keyType, tone = PillTone.Neutral)
                                }
                                Text(
                                    text = th.fingerprintSha256,
                                    color = HdColors.Muted,
                                    fontFamily = MonoFont,
                                    fontSize = 11.sp,
                                    maxLines = 1,
                                    overflow = TextOverflow.Ellipsis,
                                )
                            }
                            HdButton(
                                text = "Forget",
                                style = HdBtnStyle.Danger,
                                compact = true,
                                onClick = { model.forgetTrustedHost(th.hostPort) },
                            )
                        }
                    }
                }
            }
        }
    }

    if (confirmRegen) {
        ConfirmActionDialog(
            title = "Generate a new Ed25519 key?",
            message = "This replaces Hostdeck's current SSH key on this phone. You will need to add the new public key to ~/.ssh/authorized_keys on your hosts.",
            confirmLabel = "Generate new key",
            onConfirm = { model.regenerateEd25519Key() },
            onDismiss = { confirmRegen = false },
        )
    }
}

@Composable
private fun SheetField(
    label: String,
    value: String,
    onValueChange: (String) -> Unit,
    placeholder: String,
    mono: Boolean = false,
    minLines: Int = 1,
) {
    Column(verticalArrangement = Arrangement.spacedBy(5.dp)) {
        Text(label, color = HdColors.Muted, fontSize = 12.5.sp)
        OutlinedTextField(
            value = value,
            onValueChange = onValueChange,
            placeholder = {
                Text(
                    placeholder,
                    color = HdColors.Muted.copy(alpha = 0.65f),
                    fontFamily = if (mono) MonoFont else null,
                    fontSize = 13.sp,
                )
            },
            textStyle = TextStyle(
                fontFamily = if (mono) MonoFont else null,
                fontSize = 13.5.sp,
                color = HdColors.Text,
            ),
            singleLine = minLines == 1,
            minLines = minLines,
            keyboardOptions = KeyboardOptions(
                capitalization = if (mono) KeyboardCapitalization.None else KeyboardCapitalization.Words,
                autoCorrectEnabled = !mono,
            ),
            colors = hdTextFieldColors(),
            shape = RoundedCornerShape(10.dp),
            modifier = Modifier.fillMaxWidth(),
        )
    }
}
