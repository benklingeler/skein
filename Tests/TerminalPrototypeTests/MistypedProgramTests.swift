import Testing
@testable import TerminalPrototype

struct MistypedProgramTests {
    private func correct(_ command: String, output: String, used: [String] = ["git", "ls"]) -> String? {
        MistypedProgram.correction(of: command, output: output, path: "", used: used, uses: { $0.map { _ in 0 } })?.command
    }

    @Test(arguments: [
        ("zsh: command not found: gti", ["gti"]),
        ("zsh: command not found: gti\r", ["gti"]),
        ("bash: gti: command not found", ["gti"]),
        ("bash: gti: Kommando nicht gefunden", ["gti"]),
        ("bash: line 1: gti: command not found", ["gti"]),
        ("fish: Unknown command: gti\ngti status\n^~^", ["gti"]),
        ("first\nzsh: command not found: one\nzsh: command not found: two", ["two", "one"]),
        ("fatal: not a git repository", []),
    ])
    func theShellSaysWhatItMisses(output: String, words: [String]) {
        #expect(MistypedProgram.missing(in: output) == words)
    }

    @Test(arguments: [
        ("git", "git", 0), ("gti", "git", 1), ("gi", "git", 1), ("gitt", "git", 1), ("got", "git", 1),
        ("dokcer", "docker", 1), ("dcoekr", "docker", 2), ("", "git", 3),
    ])
    func mistakesAreCounted(word: String, name: String, count: Int) {
        #expect(MistypedProgram.mistakes(between: word, and: name) == count)
    }

    @Test func theOrderOfTheLettersAndTheUseDecide() {
        let uses = ["sh": 9, "sw": 0, "ls": 1, "cat": 1, "car": 5]
        func nearest(_ word: String, _ names: [String]) -> String? {
            MistypedProgram.nearest(to: word, among: names) { $0.map { uses[$0] ?? 0 } }
        }
        #expect(nearest("sl", ["ls", "sh", "sw"]) == "ls")
        #expect(nearest("caz", ["cat", "car"]) == "car")
        #expect(nearest("gti", ["docker"]) == nil)
        #expect(nearest("x", ["w"]) == nil, "one letter says nothing")
    }

    @Test func ofSeveralProgramsTheStatusTellsOnlyAboutTheLast() {
        #expect(MistypedProgram.canExplain(status: 127, of: "gti log"))
        #expect(!MistypedProgram.canExplain(status: 0, of: "git log"))
        #expect(!MistypedProgram.canExplain(status: 1, of: "git log"))
        #expect(MistypedProgram.canExplain(status: 0, of: "gti log | cat"))
        #expect(MistypedProgram.canExplain(status: 1, of: "gti log; false"))
        let printed = "x: cat: y\nz: cat"
        #expect(MistypedProgram.correction(
            of: "echo 'z: cat' | cat", output: printed, path: "/bin", used: ["cut"], uses: { $0.map { _ in 0 } }
        ) == nil, "a program that is there is not missing")
        #expect(correct("ls | gti | cat", output: "bash: gti: command not found") == "ls | git | cat")
    }

    @Test func onlyTheMissingNameChanges() {
        let message = "zsh: command not found: gti"
        #expect(correct("gti status", output: message) == "git status")
        #expect(correct("echo gtin && gti log | cat", output: message) == "echo gtin && git log | cat")
        #expect(correct("(gti log)", output: message) == "(git log)")
        #expect(correct("PAGER=cat gti log", output: message) == "PAGER=cat git log")
        #expect(correct("time gti log", output: message) == "time git log")
        #expect(correct("for i in 1 2; do gti log; done", output: message) == "for i in 1 2; do git log; done")
        #expect(correct("env A=b gti log", output: "env: gti: No such file or directory") == "env A=b git log")
        #expect(correct("bash gti", output: "bash: gti: No such file or directory") == nil, "a file is missing")
        #expect(correct("./build.sh", output: message) == nil, "a script misses it, not the line")
        #expect(correct("gti status", output: message, used: ["gti", "docker"]) == nil)
    }
}
