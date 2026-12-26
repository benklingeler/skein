import Foundation
import Testing

/// How long a test waits for something that has to happen. Only a failure takes this long, and the other suites
/// start shells and draw at the same time.
nonisolated let patience = Duration.seconds(30)

func wait(for condition: () -> Bool, at place: SourceLocation = #_sourceLocation) async throws {
    let end = ContinuousClock.now + patience
    while !condition(), ContinuousClock.now < end { try await Task.sleep(for: .milliseconds(10)) }
    #expect(condition(), "still waiting", sourceLocation: place)
}

/// The time that this thread worked, whatever else the Mac does meanwhile.
nonisolated func workingTime(of work: () -> Void) -> Duration {
    let start = clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID)
    work()
    return .nanoseconds(clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID) - start)
}
