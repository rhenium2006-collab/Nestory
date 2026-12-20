import AppKit
import Foundation

@MainActor
final class EmbeddedServer {
    let executable = Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/NestoryServer")
    let home = URL.applicationSupportDirectory.appendingPathComponent("Nestory", isDirectory: true)
    let port: UInt16 = 18765
    private var process: Process?
    private var input: Pipe?
    private(set) var secret = ""
    var running: Bool { process?.isRunning == true }
    var pid: String { running ? String(process!.processIdentifier) : "-" }
    var bundled: Bool { FileManager.default.isExecutableFile(atPath: executable.path) }

    func start(address: String) throws {
        guard !running else { return }
        let fm = FileManager.default
        try fm.createDirectory(at: home, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let service = Process()
        let pipe = Pipe()
        service.executableURL = executable
        service.currentDirectoryURL = home
        service.standardInput = pipe
        func log(_ name: String) throws -> FileHandle {
            let url = home.appendingPathComponent(name)
            if !fm.fileExists(atPath: url.path) { fm.createFile(atPath: url.path, contents: nil) }
            let handle = try FileHandle(forWritingTo: url)
            _ = fcntl(handle.fileDescriptor, F_SETFL, O_APPEND)
            try handle.seekToEnd()
            return handle
        }
        service.standardOutput = try log("server.out.log")
        service.standardError = try log("server.err.log")
        secret = UUID().uuidString + UUID().uuidString
        let config: [String: Any] = ["address": address, "home": home.path, "secret": secret, "port": Int(port)]
        let json = try JSONSerialization.data(withJSONObject: config)
        try service.run()
        process = service
        input = pipe
        try pipe.fileHandleForWriting.write(contentsOf: json + Data([10]))
    }

    func stop() async {
        try? input?.fileHandleForWriting.close()
        input = nil
        for _ in 0..<70 where running {
            try? await Task.sleep(for: .milliseconds(100))
        }
        if running { process?.terminate() }
    }

    // Never listen on Wi-Fi, Ethernet or a wildcard interface.
    static func tunnelIP() -> String? {
        var list: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&list) == 0 else { return nil }
        defer { freeifaddrs(list) }
        var addresses = Set<String>()
        var ptr = list
        while let entry = ptr?.pointee {
            ptr = entry.ifa_next
            guard String(cString: entry.ifa_name).hasPrefix("utun"),
                  let addr = entry.ifa_addr, addr.pointee.sa_family == AF_INET,
                  entry.ifa_flags & UInt32(IFF_UP) != 0 else { continue }
            var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            guard getnameinfo(addr, socklen_t(addr.pointee.sa_len), &host, socklen_t(host.count),
                              nil, 0, NI_NUMERICHOST) == 0 else { continue }
            let ip = String(cString: host)
            let octets = ip.split(separator: ".").compactMap { Int($0) }
            if octets.count == 4 && octets[0] == 100 && (64...127).contains(octets[1]) { addresses.insert(ip) }
        }
        return addresses.count == 1 ? addresses.first : nil
    }
}
