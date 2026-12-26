import Foundation
import Testing
@testable import SkeinLink
@testable import TerminalPrototype

struct ProgramCompletionTests {
    /// A folder with programs that write down how they are asked.
    private func programs(_ scripts: [String: String]) throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appending(path: "programs-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for (name, script) in scripts {
            #expect(FileManager.default.createFile(
                atPath: folder.appending(path: name).path,
                contents: Data("#!/bin/sh\necho \"$*|$COMP_LINE|$COMP_CWORD\" >> '\(folder.path)/calls'\n\(script)\n".utf8),
                attributes: [.posixPermissions: 0o755]
            ))
        }
        return folder
    }

    private func calls(in folder: URL) -> [String] {
        ((try? String(contentsOf: folder.appending(path: "calls"), encoding: .utf8)) ?? "").split(separator: "\n").map(String.init)
    }

    private func message(_ line: String, _ entries: [[String]] = []) -> Data {
        let head = ["matches", "7", "typed", String(line.unicodeScalars.count), line, "/bin/unknown"]
        let group = ["\u{1}", "", "0", "0", String(entries.count)] + entries.flatMap(\.self)
        return Data((head + group).flatMap { Array($0.utf8) + [0] })
    }

    private func extend(_ message: Data, alias: String = "", in folder: URL) async -> [[String]] {
        let answer = await ProgramCompletion.extend(
            message, alias: alias, environment: ["PATH": "\(folder.path):/usr/bin:/bin"], folder: folder
        )
        var rest = answer.split(separator: 0, omittingEmptySubsequences: false).map { String(decoding: $0, as: UTF8.self) }.dropFirst(6)
        var entries: [[String]] = []
        while rest.first == "\u{1}", let count = Int(rest[rest.startIndex + 4]) {
            rest = rest.dropFirst(5)
            for _ in 0 ..< count {
                entries.append(Array(rest.prefix(5)))
                rest = rest.dropFirst(5)
            }
        }
        return entries
    }

    private let file = ["Makefile", "Makefile", "", "file", " "]

    @Test func aProgramWithAQueryIsAsked() async throws {
        let folder = try programs(["kubectl": """
        case "$3" in
            po*|"") printf 'pods\\tWhat runs\\nport forward\\n_activeHelp_ hint\\n:4\\n' ;;
            *) echo ':4' ;;
        esac
        """])
        defer { try? FileManager.default.removeItem(at: folder) }
        let pods = ["pods", "pods", "What runs", "", " "]
        let port = ["port\\ forward", "port forward", "", "", " "]
        #expect(await extend(message("sudo kubectl get ", [file]), in: folder) == [pods, port])
        #expect(await extend(message("k po"), alias: "kubectl get", in: folder) == [pods, port])
        #expect(await extend(message("ls; kubectl get xo"), in: folder) == [pods, port], "a similar one may fit")
        #expect(calls(in: folder) == ["__complete get ||", "__complete get po||", "__complete get xo||", "__complete get ||"])
    }

    @Test func otherLinesStayAsTheyAre() async throws {
        let folder = try programs(["kubectl": "echo ':4'", "tool": "echo no", "docker": "printf 'up\\tStart\\n:4\\n'"])
        defer { try? FileManager.default.removeItem(at: folder) }
        let word = ["get", "get", "Show", "", " "]
        #expect(await extend(message("kubectl ", [word]), in: folder) == [word], "the shell knows it")
        #expect(await extend(message("tool ", [file]), in: folder) == [file], "nobody knows what it would do")
        #expect(await extend(message("kubectl", [file]), in: folder) == [file])
        #expect(await extend(message("kubectl \"$x\" ", [file]), in: folder) == [file])
        #expect(calls(in: folder).isEmpty)
        #expect(await ProgramCompletion.extend(Data("prompt\u{0}1\u{0}".utf8)) == Data("prompt\u{0}1\u{0}".utf8))
        #expect(await extend(message("docker compose ", [word]), in: folder) == [["up", "up", "Start", "", " "]])
    }

    @Test func theAnswerSaysWhetherFilesFit() {
        func words(_ output: String) -> [ProgramCompletion.Word]? { ProgramCompletion.cobraWords(in: output)?.words }
        #expect(ProgramCompletion.cobraWords(in: "a\n:0\n")?.allowsFiles == true)
        #expect(ProgramCompletion.cobraWords(in: "a\n:4\n")?.allowsFiles == false)
        #expect(words("--output=\n:6\n") == [.init(text: "--output=", end: "")])
        #expect(words("yaml\njson\n:8\n") == [], "endings of files are no words")
        #expect(words("a\n:1\n") == nil)
        #expect(words("usage: something\n") == nil)
    }

    @Test func terraformAndNpmReadTheLineFromVariables() async throws {
        let folder = try programs(["terraform": "printf 'plan\\nplan-x\\n'", "npm": "printf 'build\\ntest:unit\\n'"])
        defer { try? FileManager.default.removeItem(at: folder) }
        #expect(await extend(message("terraform pl", [file]), in: folder).map(\.[0]) == ["plan", "plan-x"])
        #expect(await extend(message("npm run ", [file]), in: folder).map(\.[0]) == ["build", "test:unit"])
        #expect(calls(in: folder) == ["|terraform pl|", "completion -- npm run |npm run |2"])
    }

    @Test func scriptsSayWhatTheyRun() async throws {
        let folder = try programs(["yarn": "echo no", "pnpm": "echo no"])
        defer { try? FileManager.default.removeItem(at: folder) }
        let inside = folder.appending(path: "src/deep")
        try FileManager.default.createDirectory(at: inside, withIntermediateDirectories: true)
        try Data(#"{"scripts": {"dev": "vite\n  --port 5173", "add": "own"}}"#.utf8)
            .write(to: folder.appending(path: "package.json"))
        #expect(PackageScripts(in: inside).commands["dev"] == "vite --port 5173")
        #expect(PackageScripts(in: URL(filePath: "/usr/bin")).commands.isEmpty)

        let run = await extend(message("yarn run ", [file]), in: folder)
        #expect(run == [["add", "add", "own", "", " "], ["dev", "dev", "vite --port 5173", "", " "]])
        let all = await extend(message("yarn ", [file]), in: folder)
        #expect(all.first?[0] == "dev")
        #expect(all.filter { $0[0] == "add" }.count == 1 && all.contains { $0[0] == "install" })
        let found = [["dev", "dev", "values", "", " "], ["--dir", "--dir", "", "", " "], ["dev", "dev", "", "folder", "/"]]
        #expect(await extend(message("pnpm run ", found), in: folder).map(\.[2]) == ["vite --port 5173", "", ""])
        #expect(await extend(message("yarn add ", [file]), in: folder) == [file])
        #expect(calls(in: folder).isEmpty, "yarn could download itself first")
    }

    @Test func theTargetsOfAMakefileAreFound() {
        let targets = MakeTargets("""
        CC := clang
        FLAGS = -O2 # a: b
        .PHONY: test
        build lib/a.o: main.c ## Build it
        \techo not: this
        test: build
        test:: again
        %.o: %.c
        $(OUT): build
        """).words
        #expect(targets == [
            .init(text: "build", note: "Build it"), .init(text: "lib/a.o", note: "Build it"),
            .init(text: "test", note: "make target"),
        ])
    }

    /// The whole way through zsh, which knows nothing about the program but its files.
    @Test func zshPassesItsFilesOn() async throws {
        let folder = try programs(["velero": "printf 'backup\\tSave it\\n:4\\n'"])
        defer { try? FileManager.default.removeItem(at: folder) }
        let harness = try await PaneHarness(directory: folder.path)
        defer { harness.close() }
        _ = try await harness.output(of: "PATH=\(folder.path):$PATH; rehash;")
        try await harness.wait { harness.pane.shell.takesLines }
        harness.type("velero ")
        try await harness.wait { harness.pane.shell.menu.completions.map(\.label) == ["backup"] }
        #expect(harness.pane.shell.menu.completions.first?.note == "Save it")
        harness.type("ba")
        // On a busy Mac the shell can take longer to report the line than Tab waits for it.
        try await harness.wait { harness.pane.shell.line == "velero ba" }
        harness.press(.tab)
        try await harness.wait { harness.pane.shell.line == "velero backup " }
    }

    /// The app itself puts a function around claude, which passes its plugin.
    @Test(arguments: ["/bin/zsh", "/opt/homebrew/bin/bash"].filter(FileManager.default.isExecutableFile))
    func aFunctionAroundAProgramHidesNothing(shell: String) async throws {
        let folder = try programs(["claude": "printf '  --model <name>    The model\\n'"])
        defer { try? FileManager.default.removeItem(at: folder) }
        let harness = try await PaneHarness(directory: folder.path, shell: shell)
        defer { harness.close() }
        _ = try await harness.output(of: "PATH=\(folder.path):$PATH; hash -r;")
        try await harness.wait { harness.pane.shell.takesLines }
        harness.type("claude --m")
        try await harness.wait { harness.pane.shell.menu.completions.map(\.label) == ["--model"] }
        #expect(calls(in: folder) == ["--help||"])
    }
}
