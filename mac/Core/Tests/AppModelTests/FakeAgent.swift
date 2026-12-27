@testable import AppModel
@testable import Core
import Foundation

/// Stands in for the agent: a shell script that speaks the same lines.
enum FakeAgent {
    /// `plan`, `run` and `ask` are shell commands. `$job` is the job, and `$folder` is where files belong.
    static func program(
        in folder: URL, plan: String = "", run: String = "", ask: String = ""
    ) throws -> AgentService.Program {
        let script = folder.appending(path: "agent.sh")
        try """
        field() { printf '%s' "$line" | sed -n "s/.*\\"$1\\":\\"\\([^\\"]*\\)\\".*/\\1/p"; }
        say() { printf '{"job_id":"%s",%s}\\n' "$job" "$1"; }
        while read -r line; do
          printf '%s\\n' "$line" >> asked.txt
          job=$(field job_id)
          case "$line" in
            *'"type":"plan"'*) \(plan) ;;
            *'"type":"ask"'*) \(ask) ;;
            *'"type":"run"'*) folder=$(field folder); mkdir -p "$folder"; \(run) ;;
          esac
        done
        """.write(to: script, atomically: true, encoding: .utf8)
        return .init(executable: URL(filePath: "/bin/sh"), arguments: [script.path], folder: folder)
    }

    static let plans = """
    say '"type":"planned","plan":{"steps":[{"id":"s1","max_mb":1.5}]},'\
    '"sentences":["Read it","Make it"],"unused":["b.jpg"]'
    """
    static let works = """
    say '"type":"step","number":0'; say '"type":"step","number":1'; echo result > "$folder/notes.pdf"; \
    say "\\"type\\":\\"done\\",\\"files\\":[\\"$folder/notes.pdf\\"],\\"remarks\\":[\\"b.jpg: No text was found.\\"]"
    """
}
