package com.shinoda.chat.core

import android.content.Context
import com.shinoda.chat.core.models.ChatMessage
import com.shinoda.chat.core.models.ConversationSummary
import com.shinoda.chat.core.models.EchoJson
import kotlinx.serialization.encodeToString
import java.io.File

/**
 * Per-room LRU-style memory + disk cache (recent 50 messages per room + conversation list)
 * so re-entering a chat renders instantaneously with zero loading flicker.
 */
class LocalMessageCache(context: Context) {
    private val cacheRoot = File(context.applicationContext.cacheDir, "echo-chat-cache").apply { mkdirs() }
    private val memoryMessages = LinkedHashMap<String, List<ChatMessage>>(20, 0.75f, true)

    @Synchronized
    fun getMessages(roomId: String): List<ChatMessage> {
        memoryMessages[roomId]?.let { return it }
        val file = roomFile(roomId)
        if (!file.exists()) return emptyList()
        val loaded = runCatching {
            EchoJson.decodeFromString<List<ChatMessage>>(file.readText())
        }.getOrDefault(emptyList())
        if (loaded.isNotEmpty()) putMemory(roomId, loaded)
        return loaded
    }

    @Synchronized
    fun saveMessages(roomId: String, messages: List<ChatMessage>) {
        val recent = messages.takeLast(MAX_PER_ROOM)
        putMemory(roomId, recent)
        runCatching {
            roomFile(roomId).writeText(EchoJson.encodeToString(recent))
        }
    }

    @Synchronized
    fun getConversations(): List<ConversationSummary> {
        val file = File(cacheRoot, "conversations.json")
        if (!file.exists()) return emptyList()
        return runCatching {
            EchoJson.decodeFromString<List<ConversationSummary>>(file.readText())
        }.getOrDefault(emptyList())
    }

    @Synchronized
    fun saveConversations(conversations: List<ConversationSummary>) {
        runCatching {
            File(cacheRoot, "conversations.json").writeText(EchoJson.encodeToString(conversations))
        }
    }

    @Synchronized
    fun clearAll() {
        memoryMessages.clear()
        cacheRoot.listFiles()?.forEach { it.delete() }
    }

    private fun putMemory(roomId: String, messages: List<ChatMessage>) {
        memoryMessages[roomId] = messages
        while (memoryMessages.size > MAX_MEMORY_ROOMS) {
            val eldest = memoryMessages.entries.iterator().next().key
            memoryMessages.remove(eldest)
        }
    }

    private fun roomFile(roomId: String): File {
        val safe = roomId.replace(Regex("[^a-zA-Z0-9._-]"), "_")
        return File(cacheRoot, "room_$safe.json")
    }

    companion object {
        private const val MAX_PER_ROOM = 50
        private const val MAX_MEMORY_ROOMS = 15
    }
}
