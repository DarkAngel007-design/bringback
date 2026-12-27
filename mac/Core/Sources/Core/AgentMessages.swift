import Foundation

/// A plan as the agent wrote it. The app never looks inside. It keeps it exactly as it was shown
/// to the person, and hands it back if they approve.
public struct AgentPlan: Equatable, Sendable {
    let json: Data
}

/// What the agent says about a job. See `protocol/examples/agent.json`.
public enum AgentEvent: Equatable, Sendable {
    /// `sentences` has one for each step. `unused` names files that no step reads.
    case planned(AgentPlan, sentences: [String], unused: [String])
    case cannotDo(String)
    /// It needs an answer before it can plan. Only for words that were spoken.
    case question(String)
    /// The words were not meant for the agent.
    case nothing
    /// The step with this number has started, counted from 0.
    case step(Int)
    case done([URL], remarks: [String])
    case failed(String)
    /// The agent's program ended by itself.
    case crashed
}

enum AgentRequest {
    case plan(job: String, instruction: String, files: [URL])
    case ask(job: String, words: String)
    case run(job: String, plan: AgentPlan, files: [URL], folder: URL)
    case warm(job: String)
    case cancel(job: String)

    /// One line of JSON.
    func line() throws -> Data {
        var values: [String: Any]
        switch self {
        case .plan(let job, let instruction, let files):
            values = ["type": "plan", "job_id": job, "instruction": instruction, "files": files.map(\.path)]
        case .ask(let job, let words):
            values = ["type": "ask", "job_id": job, "words": words]
        case .run(let job, let plan, let files, let folder):
            values = [
                "type": "run", "job_id": job, "files": files.map(\.path), "folder": folder.path,
                "plan": try JSONSerialization.jsonObject(with: plan.json)
            ]
        case .warm(let job):
            values = ["type": "warm", "job_id": job]
        case .cancel(let job):
            values = ["type": "cancel", "job_id": job]
        }
        return try JSONSerialization.data(withJSONObject: values, options: .withoutEscapingSlashes) + Data("\n".utf8)
    }
}

extension AgentEvent {
    /// Reads one line from the agent. Nil if it makes no sense.
    static func read(_ line: Data) -> (job: String, event: AgentEvent)? {
        guard let values = try? JSONSerialization.jsonObject(with: line) as? [String: Any],
              let job = values["job_id"] as? String, let type = values["type"] as? String,
              let event = AgentEvent(type: type, values: values)
        else { return nil }
        return (job, event)
    }

    private init?(type: String, values: [String: Any]) {
        switch type {
        case "planned":
            guard let plan = values["plan"] as? [String: Any],
                  let json = try? JSONSerialization.data(withJSONObject: plan, options: .sortedKeys),
                  let sentences = values["sentences"] as? [String], !sentences.isEmpty,
                  let unused = values["unused"] as? [String]
            else { return nil }
            self = .planned(AgentPlan(json: json), sentences: sentences, unused: unused)
        case "cannot_do":
            guard let reason = values["reason"] as? String else { return nil }
            self = .cannotDo(reason)
        case "question":
            guard let question = values["question"] as? String else { return nil }
            self = .question(question)
        case "nothing": self = .nothing
        case "step":
            guard let number = values["number"] as? Int else { return nil }
            self = .step(number)
        case "done":
            guard let files = values["files"] as? [String], let remarks = values["remarks"] as? [String] else {
                return nil
            }
            self = .done(files.map { URL(filePath: $0) }, remarks: remarks)
        case "failed":
            guard let message = values["message"] as? String else { return nil }
            self = .failed(message)
        default:
            return nil
        }
    }
}
