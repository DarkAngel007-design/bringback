import Crypto
import Foundation
import Testing
@testable import Core

@Suite struct JobDeskTests {
    private let phone = Fingerprint(publicKey: [1])
    private let mac = Fingerprint(publicKey: [2])
    private let key = P256.Signing.PrivateKey()
    private let decided = Locked<[String]>([])
    private let said = Locked<[String]>([])
    private let live = LivePhone()

    private func gate() -> RemoteGate {
        RemoteGate(store: MemoryStore(), hooks: .init(
            ask: { true }, act: { _ in RemoteStatus(volume: nil, isAwake: false) }, openUntil: { _ in }
        ))
    }

    private func desk(_ gate: RemoteGate) -> JobDesk {
        JobDesk(gate: gate, live: live) { [decided] plan, isApproved in
            decided.with { $0.append("\(plan) \(isApproved)") }
            return true
        }
    }

    private func body(_ reply: LinkReply) throws -> [String: Any] {
        try #require(try JSONSerialization.jsonObject(with: reply.body) as? [String: Any])
    }

    private func say(_ type: String, _ body: [String: Any], to gate: RemoteGate) async throws -> [String: Any] {
        let message: [String: Any] = ["v": 1, "type": type, "id": "msg_01HZR", "body": body]
        let reply = await gate.answer(try JSONSerialization.data(withJSONObject: message), from: phone, mac: mac)
        return try #require(try self.body(reply)["body"] as? [String: Any])
    }

    /// The token of a remote that the person has unlocked.
    private func opened(_ gate: RemoteGate) async throws -> String {
        let public64 = key.publicKey.derRepresentation.base64EncodedString()
        let nonce = try #require(try await say("remote.enroll", ["key": public64], to: gate)["nonce"] as? String)
        let signature = try key.signature(for: RemoteGate.proof(mac: mac, nonce: nonce)).derRepresentation
        let open = ["nonce": nonce, "signature": signature.base64EncodedString()]
        return try #require(try await say("remote.open", open, to: gate)["token"] as? String)
    }

    private func ask(
        _ desk: JobDesk, _ method: String, token: String, as who: Fingerprint? = nil, _ message: [String: Any]? = nil
    ) async throws -> LinkReply {
        let json = try message.map { try JSONSerialization.data(withJSONObject: $0) }
        return await desk.answer(method, json, token: token, from: who ?? phone)
    }

    private func decision(_ plan: String, _ word: String = "approve") -> [String: Any] {
        [
            "v": 1, "type": "plan.decision", "id": "msg_01HZR", "job_id": "job_01",
            "body": ["plan_id": plan, "decision": word]
        ]
    }

    private func news(_ state: JobNews.State, plan: String = "plan_01") -> JobNews {
        JobNews(job: "job_01", state: state, wish: "Make notes", plan: plan, steps: ["Read", "Write"], model: "m")
    }

    @Test func thePlanIsOnlyForAnOpenRemote() async throws {
        let gate = gate()
        let desk = desk(gate)
        await desk.show(news(.awaitingApproval))
        let wrong = String(repeating: "0", count: 64)
        #expect(try await ask(desk, "GET", token: wrong).status == 403)
        #expect(try await ask(desk, "POST", token: wrong, decision("plan_01")).status == 403)
        let token = try await opened(gate)
        #expect(try await ask(desk, "GET", token: token, as: mac).status == 403)

        let seen = try #require(try body(await ask(desk, "GET", token: token))["messages"] as? [[String: Any]])
        #expect(seen.map { $0["type"] as? String } == ["job.status", "plan.review"])
        #expect((seen[1]["body"] as? [String: Any])?["summary"] as? String == "Make notes")
        #expect(decided.with { $0.isEmpty })
    }

    @Test func onlyThePlanThatWaitsCanBeApproved() async throws {
        let gate = gate()
        let desk = desk(gate)
        let token = try await opened(gate)
        await desk.show(news(.awaitingApproval, plan: "plan_02"))
        // The phone still showed an older plan.
        #expect(try await ask(desk, "POST", token: token, decision("plan_01")).status == 409)
        #expect(try await ask(desk, "POST", token: token, decision("plan_02")).status == 200)
        await desk.show(news(.running, plan: "plan_02"))
        #expect(try await ask(desk, "POST", token: token, decision("plan_02", "reject")).status == 409)
        #expect(decided.with { $0 } == ["plan_02 true"])
        #expect(try await ask(desk, "POST", token: token, ["v": 1]).status == 400)
    }

    /// Whoever only holds the phone learns that something waits, and not what.
    @Test func theOpenLineSaysNothingAboutTheJob() async throws {
        let desk = desk(gate())
        let line = live.opened {} say: { [said] text in said.with { $0.append(text) } }
        _ = live.received(.ready(port: 1), on: line, from: "127.0.0.1")
        await desk.show(news(.awaitingApproval))
        let reason = "secret.jpg is dark"
        await desk.show(JobNews(job: "job_01", state: .failed, wish: "Make notes", reason: reason, model: "m"))
        await desk.show(nil)
        let all = said.with { $0 }
        #expect(all.count == 2)
        #expect(all[0].contains("awaiting_approval") && all[1].contains("failed"))
        #expect(!all.joined().contains("notes") && !all.joined().contains("secret"))
    }

    @Test func readsTheSharedExamples() throws {
        let root = URL(filePath: #filePath).appending(path: "../../../../../protocol/examples").standardized
        let good = try Data(contentsOf: root.appending(path: "valid/plan.decision.json"))
        #expect(PlanDecision(json: good)?.isApproved == true)
        #expect(PlanDecision(json: try Data(contentsOf: root.appending(path: "invalid/plan.decision.json"))) == nil)
        let hello = try Data(contentsOf: root.appending(path: "valid/anywhere.hello.json"))
        #expect(LiveMessage(json: hello) == .anywhere(String(repeating: "3f", count: 32)))
        #expect(LiveMessage(json: try Data(contentsOf: root.appending(path: "invalid/anywhere.hello.json"))) == nil)
    }
}
