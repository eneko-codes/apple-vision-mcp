import Foundation

enum FilePath {
    static func resolve(_ raw: String, argument: String) throws -> String {
        canonical(try absolute(raw, argument: argument)).path
    }

    static func followingAliases(_ raw: String, argument: String, includingLast: Bool = true) throws -> String {
        let path = try absolute(raw, argument: argument).path
        do {
            let followed = try FinderAlias.following(path, includingLast: includingLast, isReadable: FileAccess.canOpen)
            return canonical(URL(fileURLWithPath: followed)).path
        } catch let problem as FinderAlias.Problem {
            throw ToolError.aliasNotFollowed(problem)
        }
    }

    private static func absolute(_ raw: String, argument: String) throws -> URL {
        let trimmed = withoutFileScheme(raw)
        guard !trimmed.isEmpty else {
            throw ToolError.badArgument(name: argument, reason: "it is empty")
        }
        let expanded = UserHome.expandingTilde(in: trimmed)
        guard expanded.hasPrefix("/") else {
            throw ToolError.badArgument(
                name: argument,
                reason: "'\(ToolStandard.echo(trimmed))' is not absolute. Give a full path, one starting with ~, or a file:// URL")
        }
        return URL(fileURLWithPath: expanded).standardizedFileURL
    }

    private static func withoutFileScheme(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.lowercased().hasPrefix("file://") else { return trimmed }
        let rest = String(trimmed.dropFirst("file://".count))
        return rest.removingPercentEncoding ?? rest
    }

    private static func canonical(_ standardised: URL) -> URL {
        let fileManager = FileManager.default
        if fileManager.fileExists(atPath: standardised.path) { return standardised.resolvingSymlinksInPath() }
        var missing: [String] = []
        var ancestor = standardised
        while ancestor.path != "/" {
            missing.append(ancestor.lastPathComponent)
            ancestor = ancestor.deletingLastPathComponent()
            if fileManager.fileExists(atPath: ancestor.path) {
                return missing.reversed().reduce(ancestor.resolvingSymlinksInPath()) { $0.appendingPathComponent($1) }
            }
        }
        return standardised
    }

    static func name(_ path: String) -> String { URL(fileURLWithPath: path).lastPathComponent }

    static func object(_ path: String) -> TouchedObject { TouchedObject(name: name(path), identifier: path) }
}

enum FileAccess {
    enum Kind {
        case regularFile
        case folder
    }

    static func describe(mode: mode_t) -> String {
        switch mode & S_IFMT {
        case S_IFREG: "a regular file"
        case S_IFDIR: "a folder"
        case S_IFLNK: "a symbolic link"
        case S_IFIFO: "a pipe"
        case S_IFSOCK: "a socket"
        default: "a device"
        }
    }

    static func failure(errno code: Int32, path: String, writing: Bool) -> ToolError {
        switch code {
        case ENOENT: .notFound(path: path)
        case EEXIST: .outputExists(path: path)
        case EPERM: .macOSRefused(path: path, writing: writing)
        case EACCES: .filePermissionRefused(path: path, writing: writing)
        default: .accessFailed(path: path, detail: String(cString: strerror(code)))
        }
    }

    static func canOpen(_ path: String) -> Bool {
        let descriptor = open(path, O_RDONLY | O_NONBLOCK | O_CLOEXEC)
        guard descriptor >= 0 else { return false }
        close(descriptor)
        return true
    }

    static func requireReadable(_ path: String, kind: Kind = .regularFile) throws {
        let descriptor = open(path, O_RDONLY | O_NONBLOCK | O_CLOEXEC)
        guard descriptor >= 0 else { throw failure(errno: errno, path: path, writing: false) }
        defer { close(descriptor) }
        var status = stat()
        guard fstat(descriptor, &status) == 0 else { throw failure(errno: errno, path: path, writing: false) }
        let wanted = kind == .regularFile ? S_IFREG : S_IFDIR
        guard status.st_mode & S_IFMT == wanted else {
            throw ToolError.notARegularFile(path: path, found: describe(mode: status.st_mode), wanted: kind == .regularFile ? "a regular file" : "a folder")
        }
    }

    static func requireNewOutput(_ path: String, sources: [String]) throws {
        var output = stat()
        guard lstat(path, &output) == 0 else { return }
        for source in sources {
            var original = stat()
            if stat(source, &original) == 0, original.st_dev == output.st_dev, original.st_ino == output.st_ino {
                throw ToolError.outputIsSource(path: path)
            }
        }
        throw ToolError.outputExists(path: path)
    }

    static func createNew(_ path: String, contents: Data) throws {
        let descriptor = open(path, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o644)
        guard descriptor >= 0 else { throw failure(errno: errno, path: path, writing: true) }
        var written = 0
        var problem: Int32 = 0
        contents.withUnsafeBytes { bytes in
            while written < bytes.count {
                let count = write(descriptor, bytes.baseAddress! + written, bytes.count - written)
                if count < 0 {
                    problem = errno
                    return
                }
                written += count
            }
        }
        close(descriptor)
        if problem != 0 {
            unlink(path)
            throw failure(errno: problem, path: path, writing: true)
        }
    }
}
