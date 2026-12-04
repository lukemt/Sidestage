import Foundation
import Testing

@testable import SidestageDiscordKit

private func json(_ data: Data) -> [String: Any] {
    (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
}

private func message(_ text: String) -> RPCMessage {
    RPCMessage(payload: Data(text.utf8))!
}

@Suite("Frames")
struct FrameTests {
    @Test func encodesLittleEndianHeader() {
        let frame = DiscordFrame(.frame, payload: Data("{}".utf8))
        #expect([UInt8](frame.encoded()) == [1, 0, 0, 0, 2, 0, 0, 0, 0x7B, 0x7D])
        let big = DiscordFrame(opcode: 0x0403_0201, payload: Data(count: 0x0102))
        #expect([UInt8](big.encoded().prefix(8)) == [1, 2, 3, 4, 2, 1, 0, 0])
    }

    @Test func decodesAcrossPartialReads() throws {
        let first = DiscordFrame(.frame, payload: Data(#"{"cmd":"DISPATCH"}"#.utf8))
        let second = DiscordFrame(.ping, payload: Data("x".utf8))
        let stream = first.encoded() + second.encoded()
        var decoder = FrameDecoder()
        var frames: [DiscordFrame] = []
        for byte in stream {
            decoder.append(Data([byte]))
            while let frame = try decoder.next() { frames.append(frame) }
        }
        #expect(frames == [first, second])
        #expect(decoder.pendingByteCount == 0)
    }

    @Test func decodesSeveralFramesFromOneChunkAndWaitsForTheRest() throws {
        let a = DiscordFrame(.frame, payload: Data("a".utf8))
        let b = DiscordFrame(.close, payload: Data("bb".utf8))
        let c = DiscordFrame(.pong, payload: Data("ccc".utf8)).encoded()
        var decoder = FrameDecoder()
        decoder.append(a.encoded() + b.encoded() + c.prefix(9))
        #expect(try decoder.next() == a)
        #expect(try decoder.next() == b)
        #expect(try decoder.next() == nil)
        decoder.append(c.dropFirst(9))
        #expect(try decoder.next()?.payload == Data("ccc".utf8))
        #expect(try decoder.next() == nil)
    }

    @Test func emptyPayloadAndTooLargeFrames() throws {
        var decoder = FrameDecoder()
        decoder.append(DiscordFrame(.ping, payload: Data()).encoded())
        #expect(try decoder.next() == DiscordFrame(.ping, payload: Data()))
        var broken = FrameDecoder()
        broken.append(Data([1, 0, 0, 0, 0xFF, 0xFF, 0xFF, 0x7F]))
        #expect(throws: FrameDecoder.DecodeError.frameTooLarge(0x7FFF_FFFF)) { try broken.next() }
    }
}

@Suite("RPC messages")
struct RPCTests {
    @Test func buildsHandshakeAndCommands() {
        let handshake = DiscordRPC.handshake(clientID: "123")
        #expect(handshake.opcode == 0)
        #expect(json(handshake.payload)["v"] as? Int == 1)
        #expect(json(handshake.payload)["client_id"] as? String == "123")

        let get = DiscordRPC.command("GET_VOICE_SETTINGS", nonce: "n1")
        #expect(get.opcode == 1)
        #expect(json(get.payload)["cmd"] as? String == "GET_VOICE_SETTINGS")
        #expect((json(get.payload)["args"] as? [String: Any])?.isEmpty == true)
        #expect(json(get.payload)["nonce"] as? String == "n1")
        #expect(json(get.payload)["evt"] == nil)

        let subscribe = json(DiscordRPC.subscribe("VOICE_CHANNEL_SELECT", nonce: "n2").payload)
        #expect(subscribe["cmd"] as? String == "SUBSCRIBE")
        #expect(subscribe["evt"] as? String == "VOICE_CHANNEL_SELECT")

        let authorize = json(DiscordRPC.authorize(clientID: "42", nonce: "n3").payload)
        let args = authorize["args"] as? [String: Any]
        #expect(args?["client_id"] as? String == "42")
        #expect(args?["scopes"] as? [String] == ["rpc", "identify"])

        let authenticate = json(DiscordRPC.authenticate(accessToken: "tok", nonce: "n4").payload)
        #expect((authenticate["args"] as? [String: Any])?["access_token"] as? String == "tok")
    }

    @Test func readsAnswersAndErrors() {
        let ok = message(#"{"cmd":"AUTHORIZE","data":{"code":"abc"},"evt":null,"nonce":"n"}"#)
        #expect(ok.nonce == "n")
        #expect(!ok.isError)
        #expect(ok.authorizationCode == "abc")

        let error = message(#"{"cmd":"AUTHENTICATE","evt":"ERROR","data":{"code":4009,"message":"Invalid access token"},"nonce":"n"}"#)
        #expect(error.isError)
        #expect(error.errorCode == 4009)
        #expect(error.errorDescription == "4009 Invalid access token")
        #expect(error.authorizationCode == nil)

        let close = message(#"{"code":4000,"message":"Invalid Client ID"}"#)
        #expect(close.errorCode == 4000)
        #expect(close.errorMessage == "Invalid Client ID")

        #expect(RPCMessage(payload: Data("not json".utf8)) == nil)
    }

    @Test func readsVoiceEvents() {
        #expect(message(#"{"cmd":"DISPATCH","evt":"VOICE_SETTINGS_UPDATE","data":{"mute":true,"deaf":false}}"#)
            .voiceEvent == .settings(mute: true, deaf: false))
        #expect(message(#"{"cmd":"DISPATCH","evt":"VOICE_CHANNEL_SELECT","data":{"channel_id":null,"guild_id":null}}"#)
            .voiceEvent == .channel(id: nil))
        #expect(message(#"{"cmd":"DISPATCH","evt":"VOICE_CHANNEL_SELECT","data":{"channel_id":"99","guild_id":"1"}}"#)
            .voiceEvent == .channel(id: "99"))
        #expect(message(#"{"cmd":"DISPATCH","evt":"VOICE_CONNECTION_STATUS","data":{"state":"VOICE_CONNECTED","ping":20}}"#)
            .voiceEvent == .connection(state: "VOICE_CONNECTED"))
        // Answers to commands and other events are no voice events.
        #expect(message(#"{"cmd":"DISPATCH","evt":"READY","data":{}}"#).voiceEvent == nil)
        #expect(message(#"{"cmd":"SUBSCRIBE","evt":"VOICE_CHANNEL_SELECT","data":{},"nonce":"n"}"#).voiceEvent == nil)
    }

    @Test func readsQueryAnswers() {
        let settings = message(#"{"cmd":"GET_VOICE_SETTINGS","data":{"mute":false,"deaf":true,"input":{}},"nonce":"n"}"#)
        #expect(VoiceEvent.fromVoiceSettings(settings) == .settings(mute: false, deaf: true))
        let none = message(#"{"cmd":"GET_SELECTED_VOICE_CHANNEL","data":null,"evt":null,"nonce":"n"}"#)
        #expect(VoiceEvent.fromSelectedChannel(none) == .channel(id: nil))
        let some = message(#"{"cmd":"GET_SELECTED_VOICE_CHANNEL","data":{"id":"77","name":"General"},"nonce":"n"}"#)
        #expect(VoiceEvent.fromSelectedChannel(some) == .channel(id: "77"))
        let failed = message(#"{"cmd":"GET_VOICE_SETTINGS","evt":"ERROR","data":{"code":4006,"message":"Not authenticated"},"nonce":"n"}"#)
        #expect(VoiceEvent.fromVoiceSettings(failed) == nil)
        #expect(VoiceEvent.fromSelectedChannel(failed) == nil)
    }
}

@Suite("Voice state")
struct VoiceStateTests {
    @Test func notInAChannelWantsNoStatus() {
        var state = VoiceState()
        state.apply(.settings(mute: true, deaf: true))
        #expect(!state.inChannel)
        #expect(state.desiredStatus == nil)
    }

    @Test func flagsFollowMuteAndDeafen() {
        var state = VoiceState()
        state.apply(.channel(id: "1"))
        #expect(state.desiredStatus == DesiredStatus(flags: []))
        state.apply(.settings(mute: true, deaf: false))
        #expect(state.desiredStatus?.flags == ["mic-off"])
        state.apply(.settings(mute: nil, deaf: true))
        #expect(state.desiredStatus?.flags == ["mic-off", "deafened"])
        state.apply(.settings(mute: false, deaf: true))
        #expect(state.desiredStatus?.flags == ["mic-off", "deafened"])
        state.apply(.settings(mute: false, deaf: false))
        #expect(state.desiredStatus?.flags == [])
    }

    @Test func leavingAndDisconnecting() {
        var state = VoiceState(channelID: "1")
        #expect(state.inChannel)
        state.apply(.connection(state: "DISCONNECTED"))
        #expect(!state.inChannel)
        // Discord repeats VOICE_CONNECTED every 5 s while connected: back in the call.
        state.apply(.connection(state: "VOICE_CONNECTED"))
        #expect(state.inChannel)
        state.apply(.connection(state: "AWAITING_ENDPOINT"))
        #expect(state.inChannel)
        state.apply(.channel(id: nil))
        #expect(!state.inChannel)
        // Without a channel VOICE_CONNECTED does not count.
        state.apply(.connection(state: "VOICE_CONNECTED"))
        #expect(!state.inChannel)
        state.apply(.connection(state: "DISCONNECTED"))
        state.apply(.channel(id: "2"))
        #expect(state.inChannel)
    }

    @Test func statusBody() {
        let body = json(DesiredStatus(flags: ["mic-off", "deafened"]).jsonBody())
        #expect(body["state"] as? String == "call")
        #expect(body["prominence"] as? String == "top")
        #expect(body["ttl"] as? Int == 30)
        #expect(body["flags"] as? [String] == ["mic-off", "deafened"])
    }
}

@Suite("Report planner")
struct ReportPlannerTests {
    let start = Date(timeIntervalSinceReferenceDate: 1000)

    @Test func nothingToDoAtStart() {
        #expect(ReportPlanner().nextAction(now: start) == nil)
    }

    @Test func putsAtOnceAndRefreshesEvery15Seconds() {
        var planner = ReportPlanner()
        let call = DesiredStatus(flags: [])
        planner.setDesired(call)
        #expect(planner.nextAction(now: start) == .put(call))
        planner.record(.put(call), succeeded: true, now: start)
        #expect(planner.confirmed == call)
        #expect(planner.nextAction(now: start.addingTimeInterval(14)) == nil)
        #expect(planner.nextAction(now: start.addingTimeInterval(15)) == .put(call))

        // A change goes out at once, without waiting for the tick.
        let muted = DesiredStatus(flags: ["mic-off"])
        planner.setDesired(muted)
        #expect(planner.nextAction(now: start.addingTimeInterval(1)) == .put(muted))
        // Setting the same status again changes nothing.
        planner.record(.put(muted), succeeded: true, now: start.addingTimeInterval(1))
        planner.setDesired(muted)
        #expect(planner.nextAction(now: start.addingTimeInterval(2)) == nil)
    }

    @Test func deletesOnceAfterAStatusWasShown() {
        var planner = ReportPlanner()
        let call = DesiredStatus(flags: [])
        planner.setDesired(call)
        planner.record(.put(call), succeeded: true, now: start)
        planner.setDesired(nil)
        #expect(planner.nextAction(now: start.addingTimeInterval(1)) == .delete)
        planner.record(.delete, succeeded: true, now: start.addingTimeInterval(1))
        #expect(planner.confirmed == nil)
        #expect(planner.nextAction(now: start.addingTimeInterval(100)) == nil)
    }

    @Test func failuresAreRetriedOnTheTick() {
        var planner = ReportPlanner()
        let call = DesiredStatus(flags: [])
        planner.setDesired(call)
        planner.record(.put(call), succeeded: false, now: start)
        #expect(planner.confirmed == nil)
        #expect(planner.nextAction(now: start.addingTimeInterval(5)) == nil)
        #expect(planner.nextAction(now: start.addingTimeInterval(15)) == .put(call))

        // The failed PUT may still have arrived: leaving needs a DELETE, retried until it works.
        planner.setDesired(nil)
        #expect(planner.nextAction(now: start.addingTimeInterval(16)) == .delete)
        planner.record(.delete, succeeded: false, now: start.addingTimeInterval(16))
        #expect(planner.nextAction(now: start.addingTimeInterval(20)) == nil)
        #expect(planner.nextAction(now: start.addingTimeInterval(31)) == .delete)
        planner.record(.delete, succeeded: true, now: start.addingTimeInterval(31))
        #expect(planner.nextAction(now: start.addingTimeInterval(60)) == nil)
    }
}
