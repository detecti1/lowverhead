public struct NetworkUsage: Codable, Sendable, Equatable {
    public let pid: Int32
    /// Bytes per second, truncated after dividing by the monotonic interval.
    public let download, upload: Int

    package init(pid: Int32, download: Int, upload: Int) {
        self.pid = pid
        self.download = download
        self.upload = upload
    }
}
