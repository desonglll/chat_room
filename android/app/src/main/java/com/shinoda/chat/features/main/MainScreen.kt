package com.shinoda.chat.features.main

import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.padding
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.Bookmark
import androidx.compose.material.icons.rounded.Chat
import androidx.compose.material.icons.rounded.Contacts
import androidx.compose.material.icons.rounded.Settings
import androidx.compose.material3.Badge
import androidx.compose.material3.BadgedBox
import androidx.compose.material3.Icon
import androidx.compose.material3.NavigationBar
import androidx.compose.material3.NavigationBarItem
import androidx.compose.material3.Scaffold
import androidx.compose.material3.SnackbarHost
import androidx.compose.material3.SnackbarHostState
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.navigation.NavType
import androidx.navigation.compose.NavHost
import androidx.navigation.compose.composable
import androidx.navigation.compose.rememberNavController
import androidx.navigation.navArgument
import com.shinoda.chat.app.AppState
import com.shinoda.chat.features.auth.AuthScreen
import com.shinoda.chat.features.chat.ChatScreen
import com.shinoda.chat.features.chats.ChatListScreen
import com.shinoda.chat.features.contacts.ContactsScreen
import com.shinoda.chat.features.saved.SavedMessagesScreen
import com.shinoda.chat.features.settings.SettingsScreen
import kotlinx.coroutines.launch
import java.net.URLDecoder
import java.net.URLEncoder

@Composable
fun EchoAppRoot(appState: AppState) {
    val token by appState.token.collectAsState()
    val isHydrating by appState.isHydrating.collectAsState()
    val toast by appState.toastMessage.collectAsState()
    val snackbarHostState = remember { SnackbarHostState() }

    LaunchedEffect(toast) {
        val msg = toast ?: return@LaunchedEffect
        snackbarHostState.showSnackbar(msg)
        appState.clearToast()
    }

    if (isHydrating) {
        Box(Modifier.fillMaxSize())
        return
    }

    Scaffold(
        snackbarHost = { SnackbarHost(snackbarHostState) },
    ) { outerPadding ->
        Box(modifier = Modifier.fillMaxSize().padding(outerPadding)) {
            if (token.isNullOrBlank()) {
                AuthScreen(appState = appState)
            } else {
                AuthenticatedNavigation(appState = appState)
            }
        }
    }
}

@Composable
private fun AuthenticatedNavigation(appState: AppState) {
    val navController = rememberNavController()
    val conversations by appState.conversations.collectAsState()
    val requests by appState.incomingRequests.collectAsState()
    val pendingChat by appState.pendingChatRoute.collectAsState()
    val pendingInvite by appState.pendingInviteToken.collectAsState()
    val scope = rememberCoroutineScope()
    var selectedTab by remember { mutableIntStateOf(0) }

    fun openChat(roomId: String) {
        val encoded = URLEncoder.encode(roomId, "UTF-8")
        navController.navigate("chat/$encoded") {
            launchSingleTop = true
        }
    }

    LaunchedEffect(pendingChat) {
        val target = appState.consumePendingChatRoute() ?: return@LaunchedEffect
        openChat(target)
    }

    LaunchedEffect(pendingInvite) {
        val inviteToken = appState.consumePendingInviteToken() ?: return@LaunchedEffect
        val tok = appState.token.value ?: return@LaunchedEffect
        scope.launch {
            runCatching {
                val res = appState.api.joinByInviteLink(tok, inviteToken)
                appState.refreshConversations()
                if (!res.chatId.isNullOrBlank()) openChat(res.chatId)
                else appState.showToast("已提交加群申请")
            }.onFailure { appState.showToast("加入群聊失败：${it.message}") }
        }
    }

    val totalUnread = remember(conversations) {
        conversations.filterNot { it.locked || it.preferences.isArchived }.sumOf { it.unreadCount }
    }

    NavHost(navController = navController, startDestination = "home") {
        composable("home") {
            Scaffold(
                bottomBar = {
                    NavigationBar {
                        NavigationBarItem(
                            selected = selectedTab == 0,
                            onClick = { selectedTab = 0 },
                            icon = {
                                BadgedBox(
                                    badge = {
                                        if (totalUnread > 0) {
                                            Badge { Text(if (totalUnread > 99) "99+" else "$totalUnread") }
                                        }
                                    },
                                ) { Icon(Icons.Rounded.Chat, contentDescription = "消息") }
                            },
                            label = { Text("消息") },
                        )
                        NavigationBarItem(
                            selected = selectedTab == 1,
                            onClick = { selectedTab = 1 },
                            icon = {
                                BadgedBox(
                                    badge = {
                                        if (requests.isNotEmpty()) Badge { Text("${requests.size}") }
                                    },
                                ) { Icon(Icons.Rounded.Contacts, contentDescription = "联系人") }
                            },
                            label = { Text("联系人") },
                        )
                        NavigationBarItem(
                            selected = selectedTab == 2,
                            onClick = { selectedTab = 2 },
                            icon = { Icon(Icons.Rounded.Bookmark, contentDescription = "收藏") },
                            label = { Text("收藏") },
                        )
                        NavigationBarItem(
                            selected = selectedTab == 3,
                            onClick = { selectedTab = 3 },
                            icon = { Icon(Icons.Rounded.Settings, contentDescription = "设置") },
                            label = { Text("设置") },
                        )
                    }
                },
            ) { innerPadding ->
                Box(modifier = Modifier.fillMaxSize().padding(innerPadding)) {
                    when (selectedTab) {
                        0 -> ChatListScreen(appState = appState, onOpenChat = ::openChat)
                        1 -> ContactsScreen(appState = appState, onOpenChat = ::openChat)
                        2 -> SavedMessagesScreen(appState = appState)
                        else -> SettingsScreen(appState = appState)
                    }
                }
            }
        }

        composable(
            route = "chat/{roomId}",
            arguments = listOf(navArgument("roomId") { type = NavType.StringType }),
        ) { backStackEntry ->
            val rawId = backStackEntry.arguments?.getString("roomId").orEmpty()
            val roomId = URLDecoder.decode(rawId, "UTF-8")
            ChatScreen(
                appState = appState,
                roomId = roomId,
                onBack = { navController.popBackStack() },
            )
        }
    }
}
