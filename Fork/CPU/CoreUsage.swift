import Kit

extension CPU_Load {
    // Existing bar charts use dense positional arrays. A slot without a tick
    // delta has no fill, but must remain distinct from a measured idle core.
    func coreUsage(_ id: Int) -> Double? {
        guard usagePerCore.indices.contains(id), missingCoreIDs?.contains(id) != true else { return nil }
        return usagePerCore[id]
    }

    mutating func updateCores(_ logical: [Double?], combiningThreads: Bool, cores: [core_s]) {
        let step = combiningThreads ? 2 : 1
        usagePerCore = []
        usagePerCore.reserveCapacity(logical.count / step)
        var missing = Set<Int>()
        for i in stride(from: 0, to: logical.count, by: step) {
            var value = logical[i]
            if combiningThreads, i + 1 < logical.count, let sibling = logical[i + 1] {
                value = value.map { ($0 + sibling) / 2 } ?? sibling
            }
            if value == nil { missing.insert(usagePerCore.count) }
            usagePerCore.append(value ?? 0)
        }
        missingCoreIDs = missing.isEmpty ? nil : missing

        func mean(_ type: coreType) -> Double? {
            var total = 0.0, count = 0
            for core in cores where core.type == type {
                if let usage = coreUsage(Int(core.id)) {
                    total += usage
                    count += 1
                }
            }
            return count == 0 ? nil : total / Double(count)
        }
        usageECores = mean(.efficiency)
        usagePCores = mean(.performance)
        usageSCores = mean(.super)
    }
}
