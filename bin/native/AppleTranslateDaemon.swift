import Foundation
import Translation
import Darwin

struct TranslateRequest: Codable, Sendable {
    let source: String
    let target: String
    let text: String
}

struct TranslateResponse: Codable, Sendable {
    let ok: Bool
    let text: String?
    let error: String?
}

actor TranslationService {
    private var jaToEn: TranslationSession?
    private var enToJa: TranslationSession?

    private func makeSession(source: String, target: String) -> TranslationSession {
        TranslationSession(
            installedSource: Locale.Language(identifier: source),
            target: Locale.Language(identifier: target)
        )
    }

    private func session(for source: String, target: String) -> TranslationSession {
        if source == "ja" && target == "en" {
            if let existing = jaToEn { return existing }
            let created = makeSession(source: "ja", target: "en")
            jaToEn = created
            return created
        }
        if source == "en" && target == "ja" {
            if let existing = enToJa { return existing }
            let created = makeSession(source: "en", target: "ja")
            enToJa = created
            return created
        }
        return makeSession(source: source, target: target)
    }

    private func resetSession(for source: String, target: String) {
        if source == "ja" && target == "en" {
            jaToEn = nil
        } else if source == "en" && target == "ja" {
            enToJa = nil
        }
    }

    func warmUp() async {
        _ = try? await translate(source: "ja", target: "en", text: "テスト")
        _ = try? await translate(source: "en", target: "ja", text: "test")
    }

    func translate(source: String, target: String, text: String) async throws -> String {
        let s = session(for: source, target: target)
        do {
            let response = try await s.translate(text)
            return response.targetText
        } catch {
            // Recover once if translationd restarted across sleep/wake.
            resetSession(for: source, target: target)
            let retrySession = session(for: source, target: target)
            let response = try await retrySession.translate(text)
            return response.targetText
        }
    }
}

enum SocketError: Error {
    case pathTooLong
    case syscallFailed(String, Int32)
    case payloadTooLarge
}

func makeUnixAddr(_ path: String) throws -> sockaddr_un {
    var addr = sockaddr_un()
    addr.sun_family = sa_family_t(AF_UNIX)
    let pathBytes = Array(path.utf8)
    let maxLen = MemoryLayout.size(ofValue: addr.sun_path)
    guard pathBytes.count < maxLen else {
        throw SocketError.pathTooLong
    }
    withUnsafeMutableBytes(of: &addr.sun_path) { rawBuf in
        rawBuf.copyBytes(from: pathBytes)
        rawBuf[pathBytes.count] = 0
    }
    return addr
}

func setSocketTimeouts(fd: Int32, seconds: Int) {
    var tv = timeval(tv_sec: seconds, tv_usec: 0)
    _ = withUnsafePointer(to: &tv) { ptr in
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, ptr, socklen_t(MemoryLayout<timeval>.size))
    }
    _ = withUnsafePointer(to: &tv) { ptr in
        setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, ptr, socklen_t(MemoryLayout<timeval>.size))
    }
}

func readAll(fd: Int32, maxBytes: Int) throws -> Data {
    var data = Data()
    var buffer = [UInt8](repeating: 0, count: 8192)
    while true {
        let n = Darwin.read(fd, &buffer, buffer.count)
        if n > 0 {
            if data.count + n > maxBytes {
                throw SocketError.payloadTooLarge
            }
            data.append(contentsOf: buffer[0..<n])
        } else if n == 0 {
            break
        } else {
            if errno == EINTR { continue }
            throw SocketError.syscallFailed("read", errno)
        }
    }
    return data
}

func writeAll(fd: Int32, data: Data) throws {
    try data.withUnsafeBytes { rawBuf in
        guard let base = rawBuf.baseAddress else { return }
        var totalWritten = 0
        while totalWritten < data.count {
            let n = Darwin.write(fd, base.advanced(by: totalWritten), data.count - totalWritten)
            if n > 0 {
                totalWritten += n
            } else if n < 0 && errno == EINTR {
                continue
            } else {
                throw SocketError.syscallFailed("write", errno)
            }
        }
    }
}

func runServer(socketPath: String) async -> Int32 {
    signal(SIGPIPE, SIG_IGN)

    let socketURL = URL(fileURLWithPath: socketPath)
    let dirURL = socketURL.deletingLastPathComponent()
    do {
        try FileManager.default.createDirectory(at: dirURL, withIntermediateDirectories: true)
        _ = chmod(dirURL.path, 0o700)
    } catch {
        fputs("apple-translate-daemon: failed to create socket directory\n", stderr)
        return 1
    }

    _ = unlink(socketPath)

    let serverFD = socket(AF_UNIX, SOCK_STREAM, 0)
    guard serverFD >= 0 else {
        fputs("apple-translate-daemon: socket() failed (\(errno))\n", stderr)
        return 1
    }

    let oldUmask = umask(0o077)
    do {
        var addr = try makeUnixAddr(socketPath)
        let bindResult = withUnsafePointer(to: &addr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sa in
                Darwin.bind(serverFD, sa, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        _ = umask(oldUmask)
        guard bindResult == 0 else {
            fputs("apple-translate-daemon: bind() failed (\(errno))\n", stderr)
            close(serverFD)
            return 1
        }
        _ = chmod(socketPath, 0o600)
    } catch {
        _ = umask(oldUmask)
        fputs("apple-translate-daemon: invalid socket path\n", stderr)
        close(serverFD)
        return 1
    }

    guard listen(serverFD, 16) == 0 else {
        fputs("apple-translate-daemon: listen() failed (\(errno))\n", stderr)
        close(serverFD)
        _ = unlink(socketPath)
        return 1
    }

    let service = TranslationService()
    await service.warmUp()
    fputs("apple-translate-daemon: ready\n", stderr)

    let encoder = JSONEncoder()
    let decoder = JSONDecoder()

    while true {
        let clientFD = Darwin.accept(serverFD, nil, nil)
        if clientFD < 0 {
            if errno == EINTR { continue }
            fputs("apple-translate-daemon: accept() failed (\(errno))\n", stderr)
            break
        }

        setSocketTimeouts(fd: clientFD, seconds: 5)
        let response: TranslateResponse
        do {
            let reqData = try readAll(fd: clientFD, maxBytes: 1_048_576)
            let req = try decoder.decode(TranslateRequest.self, from: reqData)
            if req.text.isEmpty || req.source.isEmpty || req.target.isEmpty {
                response = TranslateResponse(ok: false, text: nil, error: "invalid_request")
            } else {
                let translated = try await service.translate(
                    source: req.source,
                    target: req.target,
                    text: req.text
                )
                if translated.isEmpty {
                    response = TranslateResponse(ok: false, text: nil, error: "empty_translation")
                } else {
                    response = TranslateResponse(ok: true, text: translated, error: nil)
                }
            }
        } catch {
            response = TranslateResponse(ok: false, text: nil, error: "translation_failed")
        }

        if let respData = try? encoder.encode(response) {
            try? writeAll(fd: clientFD, data: respData)
        }
        close(clientFD)
    }

    close(serverFD)
    _ = unlink(socketPath)
    return 0
}

func runClient(socketPath: String, source: String, target: String) -> Int32 {
    signal(SIGPIPE, SIG_IGN)

    guard let inputData = try? FileHandle.standardInput.readToEnd(),
          let text = String(data: inputData, encoding: .utf8),
          !text.isEmpty else {
        return 1
    }

    let fd = socket(AF_UNIX, SOCK_STREAM, 0)
    guard fd >= 0 else { return 1 }
    defer { close(fd) }

    setSocketTimeouts(fd: fd, seconds: 4)

    do {
        var addr = try makeUnixAddr(socketPath)
        let connResult = withUnsafePointer(to: &addr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sa in
                Darwin.connect(fd, sa, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        guard connResult == 0 else { return 1 }

        let req = TranslateRequest(source: source, target: target, text: text)
        let reqData = try JSONEncoder().encode(req)
        try writeAll(fd: fd, data: reqData)
        _ = shutdown(fd, SHUT_WR)

        let respData = try readAll(fd: fd, maxBytes: 2_097_152)
        let resp = try JSONDecoder().decode(TranslateResponse.self, from: respData)
        guard resp.ok, let translated = resp.text, !translated.isEmpty else {
            return 1
        }
        if let outData = translated.data(using: .utf8) {
            FileHandle.standardOutput.write(outData)
            return 0
        }
        return 1
    } catch {
        return 1
    }
}

@main
struct AppleTranslateDaemonCLI {
    static func main() async {
        let args = CommandLine.arguments
        if args.count == 3 && args[1] == "--serve" {
            let code = await runServer(socketPath: args[2])
            exit(code)
        } else if args.count == 5 && args[1] == "--client" {
            let code = runClient(socketPath: args[2], source: args[3], target: args[4])
            exit(code)
        } else {
            fputs("Usage:\n  apple-translate-daemon --serve <socket>\n  apple-translate-daemon --client <socket> <source> <target>\n", stderr)
            exit(2)
        }
    }
}
