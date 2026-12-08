import Testing
import Foundation
@testable import AirStatKit

@Suite("Process network comes from the kernel's per-socket counters", .serialized)
struct ProcessNetworkTests {

    /// Three samples: a baseline for the collector and the meter, one that ships rows,
    /// and one with a full interval behind it.
    private func sample(activity: SamplingActivity, interval: TimeInterval = 0.5,
                        between: () -> Void = {}) -> ProcessSnapshot? {
        let collector = ProcessCollector()
        collector.start()
        defer { collector.stop() }
        var last: ProcessSnapshot?
        var previous: ContinuousClock.Instant?
        for index in 0..<3 {
            if index > 0 {
                between()
                Thread.sleep(forTimeInterval: interval)
            }
            let now = Monotonic.now
            let elapsed = previous.map { Monotonic.seconds(since: $0) } ?? 0
            previous = now
            last = collector.collect(context: SampleContext(
                elapsed: elapsed, isFirstSample: index == 0, activity: activity)).value
        }
        return last
    }

    @Test("with the panel closed nothing is read, so nothing is shown as zero")
    func closedPanelReadsNothing() throws {
        let processes = try #require(sample(activity: .menuBar))
        for row in processes.processes {
            #expect(row.networkReceiveBytesPerSecond == nil, "\(row.name)")
            #expect(row.networkSendBytesPerSecond == nil, "\(row.name)")
        }
    }

    @Test("with the panel open every row carries a real, non-negative rate",
          .enabled(if: ProcessNetworkMeter.isAvailable))
    func openPanelReadsEveryRow() throws {
        let processes = try #require(sample(activity: .panel))
        for row in processes.processes {
            let received = try #require(row.networkReceiveBytesPerSecond, "\(row.name)")
            let sent = try #require(row.networkSendBytesPerSecond, "\(row.name)")
            #expect(received.isFinite && received >= 0, "\(row.name) received \(received)")
            #expect(sent.isFinite && sent >= 0, "\(row.name) sent \(sent)")
        }
        let cpu = processes.processes.map(\.cpuPercent)
        #expect(cpu == cpu.sorted(by: >), "the network rows must not break CPU order")
    }

    /// Loopback is excluded on purpose, so the traffic has to leave the machine. UDP to
    /// TEST-NET-1 does, through the default route, without anything answering and
    /// without needing the internet: only a route.
    @Test("a process sending over a physical interface is ranked and credited",
          .enabled(if: ProcessNetworkMeter.isAvailable))
    func senderIsCredited() throws {
        let sender = Process()
        sender.executableURL = URL(fileURLWithPath: "/usr/bin/perl")
        // About 400 KB/s: 1 KB datagrams every 2.5 ms, far above anything idle.
        sender.arguments = ["-MIO::Socket::INET", "-MTime::HiRes=usleep", "-e", """
            my $s = IO::Socket::INET->new(PeerAddr => '192.0.2.1:9', Proto => 'udp') or exit 3;
            my $p = 'x' x 1024;
            $s->send($p) or exit 4;
            $| = 1; print "sending\n";
            while (1) { $s->send($p) or exit 4; usleep(2500); }
            """]
        let ready = Pipe()
        sender.standardOutput = ready
        try sender.run()
        defer { sender.terminate() }
        // Waited on rather than slept for: a cold perl can take longer to start than
        // the whole sampling window, and a socket that does not exist yet is a test
        // that measured nothing.
        let started = DispatchSemaphore(value: 0)
        DispatchQueue.global().async {
            _ = ready.fileHandleForReading.availableData
            started.signal()
        }
        _ = started.wait(timeout: .now() + 10)
        try #require(sender.isRunning, "no default route to send over, so the test cannot say anything")

        let processes = try #require(sample(activity: .panel))
        let row = try #require(processes.processes.first { $0.pid == sender.processIdentifier },
                               "the sender was not shipped")
        let sent = try #require(row.networkSendBytesPerSecond)
        #expect(sent > 100_000, "a 400 KB/s sender was credited \(sent) B/s")
        #expect(sent < 1_000_000, "a 400 KB/s sender was credited \(sent) B/s")
    }

    @Test("a row's total is nil only when neither direction was read")
    func totalKeepsUnreadDistinct() {
        #expect(ProcessRow(pid: 1, name: "a").networkBytesPerSecond == nil)
        #expect(ProcessRow(pid: 1, name: "a", networkReceiveBytesPerSecond: 0,
                           networkSendBytesPerSecond: 0).networkBytesPerSecond == 0)
        #expect(ProcessRow(pid: 1, name: "a", networkReceiveBytesPerSecond: 300,
                           networkSendBytesPerSecond: 20).networkBytesPerSecond == 320)
    }
}
