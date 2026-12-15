package com.shinoda.chat

import com.shinoda.chat.core.DateFormatting
import com.shinoda.chat.core.NativeMediaSaver
import com.shinoda.chat.core.models.AccountServerFrame
import com.shinoda.chat.core.models.ChatAnalysisSnapshot
import com.shinoda.chat.core.models.ChatServerFrame
import com.shinoda.chat.core.models.ComposerAssistResponse
import com.shinoda.chat.core.models.EchoJson
import com.shinoda.chat.core.models.MessageReadDetails
import com.shinoda.chat.core.models.RoomPresenceSnapshot
import com.shinoda.chat.core.network.AttachmentUploader
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertTrue
import org.junit.Test

class WireProtocolTest {
    @Test
    fun decodesAuthOkAndBroadcastFrames() {
        val authJson = """
            {
              "type": "auth_ok",
              "room_name": "产品讨论",
              "members": [{"user_id": "u1", "username": "alice", "avatar_emoji": "🦊", "connected_at": "2026-12-15T01:00:00Z"}],
              "participants": [{"user_id": "u1", "username": "alice", "avatar_emoji": "🦊"}],
              "read_receipts": [{"user_id": "u2", "username": "bob", "message_id": "m1", "read_at": "2026-12-15T01:05:00Z"}],
              "statuses": [{"user_id": "u1", "status": {"kind": "online"}}]
            }
        """.trimIndent()
        val auth = ChatServerFrame.decode(authJson) as ChatServerFrame.AuthOK
        assertEquals("产品讨论", auth.roomName)
        assertEquals(1, auth.members.size)
        assertEquals("m1", auth.readReceipts.first().messageId)
        assertEquals("2026-12-15T01:05:00Z", auth.readReceipts.first().readAt)
        assertTrue(auth.statuses.first().status.isOnline)

        val broadcastJson = """
            {
              "type": "broadcast",
              "message_id": "m2",
              "client_message_id": "c-1",
              "sender_id": "u1",
              "sender": "Alice",
              "sender_avatar": "🦊",
              "content": "hello native android",
              "timestamp": "2026-12-15T01:06:00Z",
              "reactions": [{"emoji": "👍", "user_ids": ["u2"]}]
            }
        """.trimIndent()
        val bc = ChatServerFrame.decode(broadcastJson) as ChatServerFrame.Broadcast
        val msg = bc.frame.toMessage("room-1")
        assertEquals("m2", msg.id)
        assertEquals("hello native android", msg.content)
        assertEquals(1, msg.reactions.size)
    }

    @Test
    fun decodesTypingPreviewReadDetailsPresenceAndAiModels() {
        val typingJson = """{"type":"typing","user_id":"u2","username":"Bob","action":"typing","content":"正在写方案"}"""
        val typing = ChatServerFrame.decode(typingJson) as ChatServerFrame.Typing
        assertEquals("Bob", typing.username)
        assertEquals("正在写方案", typing.content)

        val readsJson = """
            {
              "message_id": "m1",
              "total_recipients": 2,
              "read_count": 1,
              "read_by": [{"user_id": "u2", "username": "bob", "display_name": "Bob", "avatar_emoji": "", "read_at": "2026-12-15T02:00:00Z"}],
              "unread_by": [{"user_id": "u3", "username": "carol", "display_name": "", "avatar_emoji": ""}]
            }
        """.trimIndent()
        val reads = EchoJson.decodeFromString<MessageReadDetails>(readsJson)
        assertEquals(1, reads.readCount)
        assertEquals("Bob", reads.readBy.first().shownName)
        assertEquals("carol", reads.unreadBy.first().shownName)

        val presenceJson = """
            {
              "room_id": "r1",
              "generated_at": "2026-12-15T02:00:00Z",
              "online_in_room_count": 1,
              "online_total_count": 2,
              "total_members_count": 3,
              "members": [
                {"user_id": "u1", "username": "alice", "display_name": "Alice", "avatar_emoji": "", "state": "in_room", "typing_content": "马上到"}
              ]
            }
        """.trimIndent()
        val presence = EchoJson.decodeFromString<RoomPresenceSnapshot>(presenceJson)
        assertEquals(1, presence.onlineInRoomCount)
        assertEquals("马上到", presence.members.first().typingContent)

        val analysisJson = """
            {
              "room_id": "r1",
              "summary": "讨论原生客户端方案",
              "topics": [{"topic": "Android Compose", "weight": 0.9, "summary": "原生开发"}],
              "decisions": [],
              "open_questions": [],
              "action_items": [],
              "mood_label": "积极",
              "mood_summary": "进展顺利",
              "message_count_analyzed": 42,
              "model_used": "gpt-4o",
              "updated_at": "2026-12-15T02:00:00Z",
              "is_stale": false,
              "new_messages_since": 0
            }
        """.trimIndent()
        val analysis = EchoJson.decodeFromString<ChatAnalysisSnapshot>(analysisJson)
        assertEquals(42, analysis.messageCountAnalyzed)

        val assistJson = """{"mode":"smart_reply","suggestions":["收到","马上处理"],"rewritten_draft":null,"rationale":"","model_used":"fast","latency_ms":120}"""
        val assist = EchoJson.decodeFromString<ComposerAssistResponse>(assistJson)
        assertEquals(2, assist.suggestions.size)
    }

    @Test
    fun decodesAccountFramesAndUtilityHelpers() {
        val accJson = """{"type":"unread_counts","chats":[{"room_id":"r1","unread_count":3,"membership_status":"active"}]}"""
        val frame = AccountServerFrame.decode(accJson) as AccountServerFrame.UnreadCounts
        assertEquals(3, frame.chats.first().unreadCount)

        assertEquals("e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855", AttachmentUploader.sha256Hex(ByteArray(0)))
        assertEquals("photo.jpg", NativeMediaSaver.sanitizeFileName("/tmp/dir/photo.jpg"))
        assertTrue(NativeMediaSaver.isVideo("clip.mp4", null))
        assertFalse(NativeMediaSaver.isVideo("doc.pdf", "application/pdf"))
        assertNotNull(DateFormatting.parseInstant("2026-12-15T02:00:00Z"))
        assertEquals("1:05", DateFormatting.formatDurationMs(65_000))
        assertEquals("1.5 MB", DateFormatting.formatFileSize(1_572_864L))
    }
}
