import Darwin
import Foundation

/// The processes of this Mac at one moment, read from the kernel without starting a program.
nonisolated struct ProcessTable: Sendable {
    struct Entry: Sendable {
        let id: pid_t
        let parent: pid_t
        let terminal: dev_t
        let started: Date
        let name: String
        var group: pid_t = 0
        /// The group that has the keyboard of the terminal.
        var foregroundGroup: pid_t = 0
    }

    let entries: [Entry]

    init(entries: [Entry]) {
        self.entries = entries
    }

    static func current() -> ProcessTable {
        var query = [CTL_KERN, KERN_PROC, KERN_PROC_ALL]
        var size = 0
        guard sysctl(&query, 3, nil, &size, nil, 0) == 0 else { return ProcessTable(entries: []) }
        let stride = MemoryLayout<kinfo_proc>.stride
        // Some more, because processes may start between the two calls.
        var list = [kinfo_proc](repeating: kinfo_proc(), count: size / stride + 64)
        size = list.count * stride
        guard sysctl(&query, 3, &list, &size, nil, 0) == 0 else { return ProcessTable(entries: []) }
        return ProcessTable(entries: list.prefix(size / stride).map(Entry.init))
    }

    /// Everything that runs in a terminal. Agents start their commands without a terminal, so all
    /// descendants count too.
    func processes(in terminal: dev_t) -> [Entry] {
        let children = Dictionary(grouping: entries, by: \.parent)
        var found: [pid_t: Entry] = [:]
        var open = entries.filter { $0.terminal == terminal }
        while let entry = open.popLast() {
            guard found.updateValue(entry, forKey: entry.id) == nil else { continue }
            open += children[entry.id] ?? []
        }
        return found.values.sorted { $0.id < $1.id }
    }

    /// The programs that closing the terminal would stop: the job in the foreground, if wanted, and every
    /// other one that listens on a port. The shell and `login` are none.
    func runningPrograms(
        in terminal: dev_t,
        includingForeground: Bool,
        isListening: (Entry) -> Bool = { !$0.listeningPorts.isEmpty }
    ) -> [String] {
        let all = processes(in: terminal)
        let ids = Set(all.map(\.id))
        // Programs that outlived their parent belong to process 1. The app starts the shell, so that one never does.
        let roots = all.filter { !ids.contains($0.parent) && $0.parent != 1 }
        let logins = Set(roots.filter { $0.name == "login" }.map(\.id))
        let shells = roots + all.filter { logins.contains($0.parent) }
        let shellIDs = Set(shells.map(\.id))
        let attached = all.filter { $0.terminal == terminal }
        let foregroundGroup = attached.first?.foregroundGroup
        // At the prompt the shell itself has the keyboard.
        let isAtPrompt = shells.contains { $0.group == foregroundGroup }
        let foreground = isAtPrompt ? [] : attached.filter { $0.group == foregroundGroup && !shellIDs.contains($0.id) }
        let foregroundIDs = Set(foreground.map(\.id))

        var names: [String] = []
        if includingForeground, let leader = foreground.first(where: { $0.id == $0.group }) ?? foreground.first {
            names.append(leader.label)
        }
        names += all.filter { !shellIDs.contains($0.id) && !foregroundIDs.contains($0.id) && isListening($0) }
            .map(\.label)
        var seen: Set<String> = []
        return names.filter { seen.insert($0).inserted }
    }

    /// The first process of each terminal of an app, which leads a group of its own. Usually it is the `login` around
    /// the shell.
    func shells(startedBy app: pid_t) -> [Entry] {
        entries.filter { $0.parent == app && $0.group == $0.id && $0.terminal != -1 }
    }

    static func terminal(at path: String) -> dev_t? {
        var info = stat()
        return stat(path, &info) == 0 ? info.st_rdev : nil
    }
}

nonisolated extension ProcessTable.Entry {
    init(_ info: kinfo_proc) {
        id = info.kp_proc.p_pid
        parent = info.kp_eproc.e_ppid
        terminal = info.kp_eproc.e_tdev
        started = Date(timeIntervalSince1970: Double(info.kp_proc.p_starttime.tv_sec))
        name = withUnsafeBytes(of: info.kp_proc.p_comm) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
        group = info.kp_eproc.e_pgid
        foregroundGroup = info.kp_eproc.e_tpgid
    }

    /// The memory macOS charges to the process and its CPU time in seconds. Nil for processes of other users,
    /// such as `login` or a command under `sudo`.
    var consumption: (memory: UInt64, cpuSeconds: Double)? {
        var info = rusage_info_v4()
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(id, RUSAGE_INFO_V4, $0) }
        }
        guard result == 0 else { return nil }
        let ticks = Double(info.ri_user_time + info.ri_system_time)
        return (info.ri_phys_footprint, ticks * Self.secondsPerTick)
    }

    private static let secondsPerTick: Double = {
        var base = mach_timebase_info_data_t()
        mach_timebase_info(&base)
        return Double(base.numer) / Double(base.denom) / 1e9
    }()

    /// The TCP ports on which the process accepts connections.
    var listeningPorts: Set<UInt16> {
        let stride = MemoryLayout<proc_fdinfo>.stride
        let needed = proc_pidinfo(id, PROC_PIDLISTFDS, 0, nil, 0)
        guard needed > 0 else { return [] }
        var files = [proc_fdinfo](repeating: proc_fdinfo(), count: Int(needed) / stride + 16)
        let used = proc_pidinfo(id, PROC_PIDLISTFDS, 0, &files, Int32(files.count * stride))
        guard used > 0 else { return [] }
        return Set(files.prefix(Int(used) / stride).compactMap { file in
            guard file.proc_fdtype == UInt32(PROX_FDTYPE_SOCKET) else { return nil }
            var socket = socket_fdinfo()
            let size = Int32(MemoryLayout<socket_fdinfo>.size)
            guard proc_pidfdinfo(id, file.proc_fd, PROC_PIDFDSOCKETINFO, &socket, size) == size,
                  socket.psi.soi_kind == Int32(SOCKINFO_TCP),
                  socket.psi.soi_proto.pri_tcp.tcpsi_state == Int32(TSI_S_LISTEN)
            else { return nil }
            return UInt16(truncatingIfNeeded: socket.psi.soi_proto.pri_tcp.tcpsi_ini.insi_lport).byteSwapped
        })
    }

    /// The name people know: "vite" for "node /project/node_modules/.bin/vite".
    var label: String { Self.label(name: name, arguments: arguments) }

    static func label(name: String, arguments: [String]) -> String {
        guard let first = arguments.first else { return name }
        let program = baseName(first.hasPrefix("-") ? String(first.dropFirst()) : first)
        // The bash of a terminal starts with a file of this app, which is not a script that it runs.
        guard interpreters.contains(program.prefix { !$0.isNumber && $0 != "." }.lowercased()),
              !arguments.contains("--init-file"),
              let script = arguments.dropFirst().first(where: { !$0.hasPrefix("-") }), script.contains("/")
        else { return program.isEmpty ? name : program }
        return baseName(script)
    }

    private static let interpreters: Set<String> = ["node", "bun", "deno", "python", "ruby", "sh", "bash", "zsh"]

    private static func baseName(_ path: String) -> String {
        let command = path.hasPrefix("/") ? path : path.prefix { $0 != " " }.description
        return (command as NSString).lastPathComponent
    }

    /// Layout of KERN_PROCARGS2: argument count, path, zeros, then the arguments, each ending in a zero.
    private var arguments: [String] {
        var query = [CTL_KERN, KERN_PROCARGS2, id]
        var size = 0
        guard sysctl(&query, 3, nil, &size, nil, 0) == 0, size > 4 else { return [] }
        var bytes = [UInt8](repeating: 0, count: size)
        guard sysctl(&query, 3, &bytes, &size, nil, 0) == 0, size > 4 else { return [] }
        let count = bytes.withUnsafeBytes { Int($0.loadUnaligned(as: Int32.self)) }
        let rest = bytes[4 ..< size].drop { $0 != 0 }.drop { $0 == 0 }
        return rest.split(separator: 0, maxSplits: count, omittingEmptySubsequences: false)
            .prefix(count).map { String(decoding: $0, as: UTF8.self) }
    }
}
