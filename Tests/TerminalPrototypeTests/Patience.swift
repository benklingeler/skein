import Foundation
import Testing

/// How long a test waits for something that has to happen. Only a failure takes this long, and the other suites
/// start shells and draw at the same time.
nonisolated let patience = Duration.seconds(30)

/// How often a test looks at least before it gives up. What it waits for needs turns on the main thread too, and on a
/// busy Mac the tests that share it can take so long that only a few fit into the time. On GitHub, a terminal that rings
/// the bell all the time took up to 320 looks in 40 seconds to close.
private let leastLooks = 1000

func wait(for condition: () -> Bool, at place: SourceLocation = #_sourceLocation) async throws {
    let isMet = try await comesTrue(condition)
    #expect(isMet, "still waiting", sourceLocation: place)
}

/// Whether the condition comes true before the patience is over.
func comesTrue(
    within time: Duration = patience, every pause: Duration = .milliseconds(10), _ condition: () -> Bool
) async throws -> Bool {
    let end = ContinuousClock.now + time
    var looks = 0
    while !condition() {
        looks += 1
        if looks >= leastLooks, ContinuousClock.now >= end { return false }
        try await Task.sleep(for: pause)
    }
    return true
}

/// The time that this thread worked, whatever else the Mac does meanwhile.
nonisolated func workingTime(of work: () -> Void) -> Duration {
    let start = clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID)
    work()
    return .nanoseconds(clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID) - start)
}
