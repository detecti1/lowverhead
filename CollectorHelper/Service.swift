import Foundation
import Collector

@main
enum Service {
    static let source = SnapshotSource()

    static func main() {
        let args = CommandLine.arguments
        guard args.count == 4, let uid = uid_t(args[3]), uid > 0,
              geteuid() == 0 || geteuid() == uid else { exit(2) }
        serve_ram(args[1], args[2], uid) { buffer, capacity in
            let begin = clock_gettime_nsec_np(CLOCK_PROCESS_CPUTIME_ID)
            do {
                let sample = try Service.source.snapshot()
                let individual = sample.isComplete ? try sample.ram(combined: false, limit: 8) : nil
                let combined = sample.isComplete ? try sample.ram(combined: true, limit: 8) : nil
                let report = Report(readable: sample.samples.count, denied: sample.denied,
                                    exited: sample.exited, failed: sample.failed,
                                    cpuNS: clock_gettime_nsec_np(CLOCK_PROCESS_CPUTIME_ID) - begin,
                                    individual: individual, combined: combined)
                let data = try JSONEncoder().encode(report)
                guard let buffer, data.count <= capacity else { return 0 }
                data.copyBytes(to: buffer, count: data.count)
                return data.count
            } catch {
                return 0
            }
        }
    }
}
