import Foundation
import Testing
import UIKit
@testable import EchoChat

struct EchoChatWireTests {
    @Test func decodesConversationSummaryWithLockStatus() throws {
        let json = """
        {
          "room_id": "room-1",
          "kind": "group",
          "title": "Secret Team",
          "alias": "",
          "avatar_emoji": "🔒",
          "description": "Private",
          "unread_count": 3,
          "pending_join_requests": 0,
          "preferences": {
            "room_id": "room-1",
            "is_pinned": true,
            "is_archived": false,
            "notification_level": "all",
            "updated_at": "2026-12-14T08:00:00Z"
          },
          "last_message": {
            "message_id": "m-1",
            "sender_id": "u-1",
            "sender": "Alice",
            "content": "hello",
            "attachment_file_name": null,
            "media_kind": "photo",
            "recalled": false,
            "created_at": "2026-12-14T08:00:00Z"
          },
          "is_locked": true,
          "lock_scope": "members_and_admins",
          "last_activity_at": "2026-12-14T08:00:00Z",
          "created_at": "2026-12-14T07:00:00Z"
        }
        """
        let conv = try JSONDecoder().decode(ConversationSummary.self, from: Data(json.utf8))
        #expect(conv.roomId == "room-1")
        #expect(conv.displayTitle == "Secret Team")
        #expect(conv.locked == true)
        #expect(conv.preferences.isPinned == true)
        #expect(conv.lastMessage?.previewText == "[图片] hello")
    }

    @Test func decodesChatServerBroadcastFrame() throws {
        let json = """
        {
          "type": "broadcast",
          "message_id": "msg-42",
          "client_message_id": "ios-abc",
          "sender_id": "u-1",
          "sender": "Bob",
          "sender_avatar": "",
          "content": "Native SwiftUI!",
          "timestamp": "2026-12-14T10:15:00.123Z",
          "reactions": [{"emoji": "🔥", "user_ids": ["u-1", "u-2"]}]
        }
        """
        let frame = ChatServerFrame.decode(from: Data(json.utf8))
        guard case let .broadcast(b) = frame else {
            Issue.record("Expected broadcast frame")
            return
        }
        let msg = b.toMessage(roomId: "room-9")
        #expect(msg.id == "msg-42")
        #expect(msg.clientMessageId == "ios-abc")
        #expect(msg.reactions.first?.emoji == "🔥")
        #expect(msg.reactions.first?.userIds.count == 2)
    }

    @Test func compressesOversizedPhotoAndComputesSha256() throws {
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: 2400, height: 1200))
        let img = renderer.image { ctx in
            UIColor.systemBlue.setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: 2400, height: 1200))
        }
        let compressed = try #require(AttachmentUploader.compressPhoto(img, maxEdge: 1600, quality: 0.8))
        let decoded = try #require(UIImage(data: compressed))
        #expect(max(decoded.size.width, decoded.size.height) <= 1601)
        let hash = AttachmentUploader.sha256Hex(compressed)
        #expect(hash.count == 64)
    }

    @Test func resamplesVoiceWaveformToExpectedLength() {
        let bars = VoiceManager.resampleWaveform([0.0, 0.5, 1.0], count: 100, maxValue: 31)
        #expect(bars.count == 100)
        #expect(bars.first == 2)
        #expect(bars.last == 31)
    }

    @Test func resolvesRelativeAndAbsoluteAttachmentURLs() {
        let url = EchoConfig.resolveURL("/api/attachments/123?key=abc&variant=thumb")
        #expect(url?.absoluteString.hasSuffix("/api/attachments/123?key=abc&variant=thumb") == true)
        #expect(url?.scheme == "https")
    }

    @Test func cachesFormattedDatesAndDayKeys() {
        let isoFractional = "2026-12-14T10:15:00.123Z"
        let isoPlain = "2026-12-14T10:15:00Z"

        let t1 = DateFormatting.messageTime(isoFractional)
        let t2 = DateFormatting.messageTime(isoFractional)
        let tPlain = DateFormatting.messageTime(isoPlain)
        #expect(!t1.isEmpty)
        #expect(t1 == t2)
        #expect(t1 == tPlain)

        let key1 = DateFormatting.dayKey(isoFractional)
        let key2 = DateFormatting.dayKey(isoFractional)
        #expect(!key1.isEmpty)
        #expect(key1 == key2)

        let label = DateFormatting.daySectionLabel(isoFractional)
        #expect(!label.isEmpty)
        #expect(label == DateFormatting.daySectionLabel(isoFractional))
    }

    @Test func precomputesTimelineRowsGroupingAndDayPills() {
        let vm = ChatViewModel(roomId: "test-perf-room")
        func makeMsg(id: String, senderId: String, sender: String, content: String, createdAt: String) -> ChatMessage {
            ChatMessage(
                id: id,
                roomId: "test-perf-room",
                clientMessageId: nil,
                senderId: senderId,
                sender: sender,
                senderAvatar: "",
                content: content,
                createdAt: createdAt,
                forwardedFrom: nil,
                reactions: []
            )
        }
        vm.messages = [
            makeMsg(id: "m1", senderId: "u1", sender: "Alice", content: "hi", createdAt: "2026-12-14T08:00:00Z"),
            makeMsg(id: "m2", senderId: "u1", sender: "Alice", content: "second", createdAt: "2026-12-14T08:01:00Z"),
            makeMsg(id: "m3", senderId: "u2", sender: "Bob", content: "next day", createdAt: "2026-12-15T09:00:00Z"),
        ]

        #expect(vm.timelineRows.count == 3)
        #expect(vm.timelineRows[0].showDayPill == true)
        #expect(vm.timelineRows[0].showSenderHeader == true)
        #expect(vm.timelineRows[0].showTail == false)

        #expect(vm.timelineRows[1].showDayPill == false)
        #expect(vm.timelineRows[1].samePrevSender == true)
        #expect(vm.timelineRows[1].showSenderHeader == false)
        #expect(vm.timelineRows[1].showTail == true)

        #expect(vm.timelineRows[2].showDayPill == true)
        #expect(vm.timelineRows[2].samePrevSender == false)
        #expect(vm.timelineRows[2].showSenderHeader == true)
        #expect(vm.timelineRows[2].showTail == true)
    }
}
