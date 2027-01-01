import Foundation

/// The job that the agent works on, as the phone may see it.
public struct JobNews: Equatable, Sendable {
    public enum State: String, Sendable {
        case planning, running, done, failed, cancelled
        case awaitingApproval = "awaiting_approval"
    }

    public let job: String
    public let state: State
    /// Counted from 1, while it runs.
    public let step: Int?
    /// What the person asked for.
    public let wish: String
    /// Names exactly one plan. A changed plan gets another.
    public let plan: String?
    public let steps: [String]
    /// Why it stopped.
    public let reason: String?
    public let isCloud: Bool
    public let model: String

    public init(
        job: String, state: State, step: Int? = nil, wish: String, plan: String? = nil, steps: [String] = [],
        reason: String? = nil, model: String, isCloud: Bool = false
    ) {
        self.job = job
        self.state = state
        self.step = step
        self.wish = wish
        self.plan = plan
        self.steps = steps
        self.reason = reason
        self.isCloud = isCloud
        self.model = model
    }

    /// See `protocol/schemas/job.status.schema.json`. It says nothing about what the job is.
    var status: [String: Any] {
        var body: [String: Any] = ["state": state.rawValue]
        if let step, !steps.isEmpty { body["progress"] = ["step": step, "total_steps": steps.count] }
        if state == .failed { body["reason"] = Self.short(reason ?? "The agent stopped") }
        return body
    }

    /// See `protocol/schemas/plan.review.schema.json`.
    var review: [String: Any]? {
        guard let plan, !steps.isEmpty else { return nil }
        return [
            "plan_id": plan, "summary": Self.short(wish),
            "steps": steps.prefix(50).map { ["tool": "step", "description": Self.short($0)] },
            "model": ["kind": isCloud ? "cloud" : "local", "name": model]
        ]
    }

    private static func short(_ text: String) -> String { String(text.prefix(1_000)) }
}

/// Shows the agent's job to the phone and takes the answer, but only while its remote is open.
public actor JobDesk {
    private let gate: RemoteGate
    private let live: LivePhone
    /// Returns false if this plan is not the one that waits.
    private let decide: @Sendable (_ plan: String, _ isApproved: Bool) async -> Bool
    private var news: JobNews?

    public init(
        gate: RemoteGate, live: LivePhone,
        decide: @escaping @Sendable (_ plan: String, _ isApproved: Bool) async -> Bool
    ) {
        self.gate = gate
        self.live = live
        self.decide = decide
    }

    /// Something about the job has changed. The phone hears that it did, and not what it is about.
    public func show(_ news: JobNews?) {
        let old = self.news
        self.news = news
        if let news {
            tell(news)
        } else if let old, old.state != .done, old.state != .failed {
            // Put away at the Mac, so nothing waits for the phone any more.
            tell(JobNews(job: old.job, state: .cancelled, wish: old.wish, model: old.model))
        }
    }

    /// Call when the phone has just connected.
    public func phoneIsHere() {
        if let news { tell(news) }
    }

    private func tell(_ news: JobNews) {
        // Without the reason, which could name a file.
        var body = news.status
        if body["reason"] != nil { body["reason"] = "See your Mac or the remote" }
        live.say("job.status", body, job: news.job)
    }

    func answer(_ request: LinkRequest) async -> LinkReply {
        let message = request.method == "POST" ? await request.body.message() : nil
        let token = request.headers.first(name: "remote-token") ?? ""
        return await answer(request.method, message, token: token, from: request.device)
    }

    func answer(_ method: String, _ message: Data?, token: String, from phone: Fingerprint) async -> LinkReply {
        switch method {
        case "GET":
            // Looking does not keep the remote open.
            guard await gate.admits(token, from: phone, isUse: false) else { return LinkReply(status: 403) }
            return current
        case "POST":
            guard let message, let decision = PlanDecision(json: message) else {
                return LinkReply(status: 400)
            }
            guard await gate.admits(token, from: phone, isUse: true) else { return LinkReply(status: 403) }
            // Exactly the plan that was on the phone, and no newer one.
            guard let news, news.job == decision.job, news.plan == decision.plan, news.state == .awaitingApproval,
                  await decide(decision.plan, decision.isApproved)
            else { return LinkReply(status: 409) }
            return current
        default:
            return LinkReply(status: 404)
        }
    }

    private var current: LinkReply {
        guard let news else { return LinkReply(status: 200, json: ["messages": [Any]()]) }
        func message(_ type: String, _ body: [String: Any]) -> [String: Any] {
            [
                "v": 1, "type": type, "id": "msg_" + UUID().uuidString.lowercased(), "job_id": news.job, "body": body
            ]
        }
        let review = news.review.map { [message("plan.review", $0)] } ?? []
        return LinkReply(status: 200, json: ["messages": [message("job.status", news.status)] + review])
    }
}

/// The person's answer, from the phone. See `protocol/schemas/plan.decision.schema.json`.
struct PlanDecision: Equatable {
    let job: String
    let plan: String
    let isApproved: Bool

    init?(json: Data) {
        guard let object = MessageText.object(json),
              Set(object.keys) == ["v", "type", "id", "job_id", "body"],
              object["v"] as? Int == 1, object["type"] as? String == "plan.decision",
              let id = object["id"] as? String, FileOffer.isID(id, prefix: "msg_"),
              let job = object["job_id"] as? String, FileOffer.isID(job, prefix: "job_"),
              let body = object["body"] as? [String: Any], Set(body.keys) == ["plan_id", "decision"],
              let plan = body["plan_id"] as? String, FileOffer.isID(plan, prefix: "plan_"),
              let decision = body["decision"] as? String, ["approve", "reject"].contains(decision)
        else { return nil }
        self.job = job
        self.plan = plan
        isApproved = decision == "approve"
    }
}
