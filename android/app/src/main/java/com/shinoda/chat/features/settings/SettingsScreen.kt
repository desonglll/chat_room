package com.shinoda.chat.features.settings

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Scaffold
import androidx.compose.material3.SegmentedButton
import androidx.compose.material3.SegmentedButtonDefaults
import androidx.compose.material3.SingleChoiceSegmentedButtonRow
import androidx.compose.material3.Surface
import androidx.compose.material3.Switch
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.TopAppBar
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.PasswordVisualTransformation
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.shinoda.chat.BuildConfig
import com.shinoda.chat.app.AppState
import com.shinoda.chat.core.DateFormatting
import com.shinoda.chat.core.EchoConfig
import com.shinoda.chat.core.models.DeviceSession
import com.shinoda.chat.core.models.PrivacyRule
import com.shinoda.chat.core.network.getPrivacySettings
import com.shinoda.chat.core.network.listDeviceSessions
import com.shinoda.chat.core.network.revokeDeviceSession
import com.shinoda.chat.core.network.updatePrivacyRule
import com.shinoda.chat.ui.components.AvatarView
import kotlinx.coroutines.launch

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun SettingsScreen(appState: AppState) {
    val user by appState.currentUser.collectAsState()
    val themeMode by appState.themeMode.collectAsState()
    val pushEnabled by appState.pushEnabled.collectAsState()
    val pushDetail by appState.pushDetailLevel.collectAsState()
    val scope = rememberCoroutineScope()

    var showProfileDialog by remember { mutableStateOf(false) }
    var showPasswordDialog by remember { mutableStateOf(false) }
    var sessions by remember { mutableStateOf<List<DeviceSession>>(emptyList()) }
    var privacyRules by remember { mutableStateOf<List<PrivacyRule>>(emptyList()) }

    LaunchedEffect(Unit) {
        val tok = appState.token.value ?: return@LaunchedEffect
        runCatching { appState.api.listDeviceSessions(tok) }.getOrNull()?.let { sessions = it }
        runCatching { appState.api.getPrivacySettings(tok) }.getOrNull()?.let { privacyRules = it.rules }
    }

    Scaffold(
        topBar = { TopAppBar(title = { Text("设置", fontWeight = FontWeight.Bold) }) },
    ) { padding ->
        LazyColumn(
            modifier = Modifier
                .fillMaxSize()
                .padding(padding)
                .padding(horizontal = 14.dp),
            verticalArrangement = Arrangement.spacedBy(12.dp),
        ) {
            item {
                Surface(
                    color = MaterialTheme.colorScheme.surfaceVariant.copy(alpha = 0.55f),
                    shape = RoundedCornerShape(16.dp),
                    modifier = Modifier.fillMaxWidth(),
                ) {
                    Row(
                        verticalAlignment = Alignment.CenterVertically,
                        modifier = Modifier.padding(14.dp),
                    ) {
                        AvatarView(
                            title = user?.effectiveName ?: "我",
                            avatarEmoji = user?.avatarEmoji.orEmpty(),
                            size = 56.dp,
                            online = true,
                        )
                        Spacer(Modifier.width(12.dp))
                        Column(modifier = Modifier.weight(1f)) {
                            Text(user?.effectiveName ?: "", fontWeight = FontWeight.Bold, fontSize = 17.sp)
                            Text("@${user?.username.orEmpty()}", fontSize = 13.sp, color = MaterialTheme.colorScheme.onSurfaceVariant)
                            if (!user?.signature.isNullOrBlank()) {
                                Text(user!!.signature, fontSize = 12.5.sp, color = MaterialTheme.colorScheme.onSurfaceVariant)
                            }
                        }
                        TextButton(onClick = { showProfileDialog = true }) { Text("编辑") }
                    }
                }
            }

            item {
                SettingsCard("外观主题") {
                    val modes = listOf("system" to "跟随系统", "light" to "浅色", "dark" to "深色")
                    SingleChoiceSegmentedButtonRow(modifier = Modifier.fillMaxWidth()) {
                        modes.forEachIndexed { idx, (key, label) ->
                            SegmentedButton(
                                selected = themeMode == key,
                                onClick = { appState.setThemeMode(key) },
                                shape = SegmentedButtonDefaults.itemShape(idx, modes.size),
                            ) { Text(label) }
                        }
                    }
                }
            }

            item {
                SettingsCard("通知与后台强提醒（双引擎）") {
                    Row(
                        verticalAlignment = Alignment.CenterVertically,
                        modifier = Modifier.fillMaxWidth(),
                    ) {
                        Column(modifier = Modifier.weight(1f)) {
                            Text("后台实时强提醒服务", fontWeight = FontWeight.Medium)
                            Text(
                                "结合前台保活通道 + FCM，退后台与锁屏也能及时响铃横幅提醒",
                                fontSize = 12.sp,
                                color = MaterialTheme.colorScheme.onSurfaceVariant,
                            )
                        }
                        Switch(checked = pushEnabled, onCheckedChange = { appState.setPushEnabled(it) })
                    }
                    Spacer(Modifier.height(8.dp))
                    val levels = listOf("full" to "完整内容", "sender_only" to "仅发送人", "minimal" to "极简隐藏")
                    SingleChoiceSegmentedButtonRow(modifier = Modifier.fillMaxWidth()) {
                        levels.forEachIndexed { idx, (key, label) ->
                            SegmentedButton(
                                selected = pushDetail == key,
                                onClick = { appState.setPushDetailLevel(key) },
                                shape = SegmentedButtonDefaults.itemShape(idx, levels.size),
                            ) { Text(label, fontSize = 12.sp) }
                        }
                    }
                    Spacer(Modifier.height(8.dp))
                    OutlinedButton(
                        onClick = {
                            scope.launch { appState.showToast(appState.triggerTestPush()) }
                        },
                        modifier = Modifier.fillMaxWidth(),
                    ) { Text("发送测试强提醒") }
                }
            }

            if (privacyRules.isNotEmpty()) {
                item {
                    SettingsCard("隐私设置") {
                        val tiers = listOf("everybody" to "所有人", "contacts" to "仅好友", "nobody" to "无人")
                        privacyRules.forEachIndexed { idx, rule ->
                            if (idx > 0) HorizontalDivider(modifier = Modifier.padding(vertical = 6.dp), thickness = 0.5.dp)
                            Text(rule.localizedTitle, fontSize = 13.5.sp, fontWeight = FontWeight.Medium)
                            Spacer(Modifier.height(4.dp))
                            SingleChoiceSegmentedButtonRow(modifier = Modifier.fillMaxWidth()) {
                                tiers.forEachIndexed { tIdx, (tierKey, tierLabel) ->
                                    SegmentedButton(
                                        selected = rule.tier == tierKey,
                                        onClick = {
                                            val tok = appState.token.value ?: return@SegmentedButton
                                            scope.launch {
                                                runCatching {
                                                    val updated = appState.api.updatePrivacyRule(tok, rule.key, tierKey)
                                                    privacyRules = privacyRules.map { if (it.key == updated.key) updated else it }
                                                }
                                            }
                                        },
                                        shape = SegmentedButtonDefaults.itemShape(tIdx, tiers.size),
                                    ) { Text(tierLabel, fontSize = 12.sp) }
                                }
                            }
                        }
                    }
                }
            }

            if (sessions.isNotEmpty()) {
                item {
                    SettingsCard("已登录设备 (${sessions.size})") {
                        sessions.forEachIndexed { idx, s ->
                            if (idx > 0) HorizontalDivider(modifier = Modifier.padding(vertical = 6.dp), thickness = 0.5.dp)
                            Row(verticalAlignment = Alignment.CenterVertically, modifier = Modifier.fillMaxWidth()) {
                                Column(modifier = Modifier.weight(1f)) {
                                    Text(
                                        text = s.deviceName.ifBlank { "未知设备" } + if (s.current) "（当前设备）" else "",
                                        fontSize = 13.5.sp,
                                        fontWeight = FontWeight.Medium,
                                    )
                                    Text(
                                        text = "最近活跃：${DateFormatting.clockOrDateTime(s.lastUsedAt)}",
                                        fontSize = 12.sp,
                                        color = MaterialTheme.colorScheme.onSurfaceVariant,
                                    )
                                }
                                if (!s.current) {
                                    TextButton(onClick = {
                                        val tok = appState.token.value ?: return@TextButton
                                        scope.launch {
                                            runCatching {
                                                appState.api.revokeDeviceSession(tok, s.id)
                                                sessions = sessions.filterNot { it.id == s.id }
                                                appState.showToast("已下线该设备")
                                            }
                                        }
                                    }) { Text("下线", color = MaterialTheme.colorScheme.error) }
                                }
                            }
                        }
                    }
                }
            }

            item {
                SettingsCard("账号与安全") {
                    OutlinedButton(
                        onClick = { showPasswordDialog = true },
                        modifier = Modifier.fillMaxWidth(),
                    ) { Text("修改登录密码") }
                    Spacer(Modifier.height(8.dp))
                    Button(
                        colors = ButtonDefaults.buttonColors(containerColor = MaterialTheme.colorScheme.error),
                        onClick = { appState.signOut() },
                        modifier = Modifier.fillMaxWidth(),
                    ) { Text("退出登录") }
                    Spacer(Modifier.height(8.dp))
                    Text(
                        text = "Echo Chat Native Android v${BuildConfig.VERSION_NAME} · ${EchoConfig.serverOrigin}",
                        fontSize = 11.5.sp,
                        color = MaterialTheme.colorScheme.onSurfaceVariant,
                    )
                }
                Spacer(Modifier.height(20.dp))
            }
        }
    }

    if (showProfileDialog && user != null) {
        var displayName by remember { mutableStateOf(user!!.displayName) }
        var signature by remember { mutableStateOf(user!!.signature) }
        var avatarEmoji by remember { mutableStateOf(user!!.avatarEmoji) }

        AlertDialog(
            onDismissRequest = { showProfileDialog = false },
            title = { Text("编辑个人资料") },
            text = {
                Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    OutlinedTextField(value = displayName, onValueChange = { displayName = it }, label = { Text("昵称") }, singleLine = true)
                    OutlinedTextField(value = signature, onValueChange = { signature = it }, label = { Text("个性签名") })
                    OutlinedTextField(value = avatarEmoji, onValueChange = { avatarEmoji = it }, label = { Text("头像 Emoji") }, singleLine = true)
                }
            },
            confirmButton = {
                TextButton(onClick = {
                    val tok = appState.token.value ?: return@TextButton
                    scope.launch {
                        runCatching {
                            val updated = appState.api.updateProfile(tok, displayName.trim(), signature.trim(), avatarEmoji.trim())
                            appState.updateCurrentUser(updated)
                            appState.showToast("资料已更新")
                            showProfileDialog = false
                        }.onFailure { appState.showToast("更新失败：${it.message}") }
                    }
                }) { Text("保存") }
            },
            dismissButton = { TextButton(onClick = { showProfileDialog = false }) { Text("取消") } },
        )
    }

    if (showPasswordDialog) {
        var currentPwd by remember { mutableStateOf("") }
        var newPwd by remember { mutableStateOf("") }
        AlertDialog(
            onDismissRequest = { showPasswordDialog = false },
            title = { Text("修改密码") },
            text = {
                Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    OutlinedTextField(
                        value = currentPwd,
                        onValueChange = { currentPwd = it },
                        label = { Text("当前密码") },
                        visualTransformation = PasswordVisualTransformation(),
                        singleLine = true,
                    )
                    OutlinedTextField(
                        value = newPwd,
                        onValueChange = { newPwd = it },
                        label = { Text("新密码") },
                        visualTransformation = PasswordVisualTransformation(),
                        singleLine = true,
                    )
                }
            },
            confirmButton = {
                TextButton(
                    enabled = currentPwd.isNotEmpty() && newPwd.length >= 6,
                    onClick = {
                        val tok = appState.token.value ?: return@TextButton
                        scope.launch {
                            runCatching {
                                appState.api.changePassword(tok, currentPwd, newPwd)
                                appState.showToast("密码已修改")
                                showPasswordDialog = false
                            }.onFailure { appState.showToast("修改失败：${it.message}") }
                        }
                    },
                ) { Text("确认修改") }
            },
            dismissButton = { TextButton(onClick = { showPasswordDialog = false }) { Text("取消") } },
        )
    }
}

@Composable
private fun SettingsCard(title: String, content: @Composable () -> Unit) {
    Surface(
        color = MaterialTheme.colorScheme.surfaceVariant.copy(alpha = 0.5f),
        shape = RoundedCornerShape(16.dp),
        modifier = Modifier.fillMaxWidth(),
    ) {
        Column(modifier = Modifier.padding(14.dp)) {
            Text(title, fontWeight = FontWeight.SemiBold, fontSize = 14.sp, color = MaterialTheme.colorScheme.primary)
            Spacer(Modifier.height(8.dp))
            content()
        }
    }
}
