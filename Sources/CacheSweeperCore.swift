import Foundation
import Darwin

/// 小于 1 GB 用 MB，达到 1 GB 改用 GB。
func humanReadableSize(_ bytes: Int64) -> String {
    let megabytes = Double(bytes) / 1_048_576.0
    if megabytes >= 1024 { return String(format: "%.2f GB", megabytes / 1024.0) }
    return String(format: "%.1f MB", megabytes)
}

// MARK: - 数据模型

struct ScanHit {
    var projectPath: String
    var targetPath: String
    var projectType: ProjectType
    var allocatedBytes: Int64 = 0
    var logicalBytes: Int64 = 0
    var fileCount: Int = 0
    var modified: Date? = nil
    var isSelected: Bool = true
}

struct DiscoveredProject {
    let path: String
    let type: ProjectType
    let cleanPaths: [String]
}

final class CancelFlag {
    private let lock = NSLock()
    private var cancelled = false

    func cancel() { lock.lock(); cancelled = true; lock.unlock() }
    func reset() { lock.lock(); cancelled = false; lock.unlock() }
    var isCancelled: Bool { lock.lock(); defer { lock.unlock() }; return cancelled }
}

final class Counter {
    private let lock = NSLock()
    private var value = 0

    func increment() { lock.lock(); value += 1; lock.unlock() }
    func reset() { lock.lock(); value = 0; lock.unlock() }
    var current: Int { lock.lock(); defer { lock.unlock() }; return value }
}

// MARK: - 扫描核心

enum CacheSweeperCore {

    /// 统计因 macOS 隐私权限而无法读取的目录数量。
    static let permissionDenied = Counter()

    /// 发现阶段不深入这些目录：既是构建产物，也避免把依赖当成项目。
    private static let skipped: Set<String> = [
        ".git", ".hg", ".svn", "target", "node_modules", "dist", "build", "out",
        ".next", ".nuxt", ".vite", ".parcel-cache", ".cache", "release", "coverage",
        ".gradle", ".dart_tool", "cmake-build-debug", "cmake-build-release",
        "htmlcov", ".tox", ".pytest_cache", ".mypy_cache", ".ruff_cache", "__pycache__",
        "Library", ".Trash", "Caches", "DerivedData", ".rustup", ".cargo", ".npm",
        ".venv", "venv", ".idea", ".vscode", "Pods", ".swiftpm"
    ]

    // MARK: 目录项读取

    private static func name(of entry: UnsafeMutablePointer<dirent>) -> String {
        withUnsafePointer(to: &entry.pointee.d_name) { pointer in
            pointer.withMemoryRebound(to: CChar.self, capacity: 1024) { chars in
                String(cString: chars)
            }
        }
    }

    /// 返回 (名称, 是否为目录)，不跟随符号链接。
    private static func entries(in directory: String) -> [(String, Bool)] {
        guard let handle = opendir(directory) else {
            if errno == EACCES || errno == EPERM { permissionDenied.increment() }
            return []
        }
        defer { closedir(handle) }

        var result: [(String, Bool)] = []
        while let entry = readdir(handle) {
            let entryName = name(of: entry)
            if entryName == "." || entryName == ".." { continue }

            let type = Int32(entry.pointee.d_type)
            let isDirectory: Bool
            if type == DT_DIR {
                isDirectory = true
            } else if type == DT_UNKNOWN {
                var info = stat()
                let fullPath = directory + "/" + entryName
                isDirectory = lstat(fullPath, &info) == 0 && (info.st_mode & S_IFMT) == S_IFDIR
            } else {
                isDirectory = false
            }
            result.append((entryName, isDirectory))
        }
        return result
    }

    private static func exists(_ path: String) -> Bool {
        var info = stat()
        return lstat(path, &info) == 0 && (info.st_mode & S_IFMT) == S_IFDIR
    }

    // MARK: 项目发现

    static func discover(roots: [String], cancel: CancelFlag? = nil,
                         onProgress: ((Int) -> Void)? = nil) -> [DiscoveredProject] {
        var found: [DiscoveredProject] = []
        var visited = Set<String>()
        var directoryCount = 0

        func walk(_ directory: String, depth: Int) {
            if depth > 48 || cancel?.isCancelled == true { return }
            let key = (directory as NSString).standardizingPath
            if visited.contains(key) { return }
            visited.insert(key)

            let items = entries(in: directory)
            directoryCount += 1
            if directoryCount % 200 == 0 { onProgress?(directoryCount) }

            var fileNames: Set<String> = []
            var directoryNames: Set<String> = []
            for (itemName, isDirectory) in items {
                if isDirectory { directoryNames.insert(itemName) } else { fileNames.insert(itemName) }
            }

            var matched: [ProjectType] = []
            if fileNames.contains("Cargo.toml") { matched.append(.rust) }
            if fileNames.contains("package.json") {
                matched.append(isElectronPackage(directory + "/package.json") ? .electron : .node)
            }
            for type in [ProjectType.python, .java, .flutter, .cmake] {
                if !type.markerFiles.isDisjoint(with: fileNames) { matched.append(type) }
            }

            for type in matched {
                let paths = cleanPaths(for: type, at: directory, directoryNames: directoryNames)
                if !paths.isEmpty {
                    found.append(DiscoveredProject(path: directory, type: type, cleanPaths: paths))
                }
            }

            for (itemName, isDirectory) in items where isDirectory {
                if skipped.contains(itemName) { continue }
                walk(directory + "/" + itemName, depth: depth + 1)
            }
        }

        for root in roots {
            if cancel?.isCancelled == true { break }
            walk((root as NSString).standardizingPath, depth: 0)
        }
        onProgress?(directoryCount)
        return found
    }

    /// package.json 中依赖了 electron，或使用了 electron-builder / electron-forge，才算 Electron 项目。
    private static func isElectronPackage(_ path: String) -> Bool {
        guard let text = try? String(contentsOfFile: path, encoding: .utf8) else { return false }
        if let data = text.data(using: .utf8),
           let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] {
            let dependencies = (json["dependencies"] as? [String: Any]) ?? [:]
            let devDependencies = (json["devDependencies"] as? [String: Any]) ?? [:]
            if dependencies["electron"] != nil || devDependencies["electron"] != nil { return true }
            if json["electron"] != nil { return true }
        }
        return text.localizedCaseInsensitiveContains("electron-builder") ||
               text.localizedCaseInsensitiveContains("electron-forge")
    }

    private static func cleanPaths(for type: ProjectType, at directory: String,
                                   directoryNames: Set<String>) -> [String] {
        var paths: [String] = []

        if type == .rust {
            if let target = targetDirectory(for: directory), exists(target) { paths.append(target) }
            return paths
        }

        for name in type.cleanDirectories where directoryNames.contains(name) {
            let candidate = directory + "/" + name
            if exists(candidate) { paths.append(candidate) }
        }
        if type == .python {
            for name in directoryNames where name.hasSuffix(".egg-info") {
                let candidate = directory + "/" + name
                if exists(candidate) { paths.append(candidate) }
            }
            paths.append(contentsOf: findCacheDirectories(under: directory, names: type.recursiveCacheNames))
        }
        return paths
    }

    /// 在项目源码目录内递归查找缓存目录（如 __pycache__），跳过已知的大型产物目录。
    private static func findCacheDirectories(under root: String, names: Set<String>) -> [String] {
        guard !names.isEmpty else { return [] }
        var result: [String] = []
        var stack: [(String, Int)] = [(root, 0)]

        while let current = stack.popLast(), current.1 < 16 {
            for (itemName, isDirectory) in entries(in: current.0) {
                guard isDirectory else { continue }
                let fullPath = current.0 + "/" + itemName
                if names.contains(itemName) {
                    result.append(fullPath)
                    continue
                }
                if skipped.contains(itemName) { continue }
                if itemName.hasPrefix(".") { continue }
                stack.append((fullPath, current.1 + 1))
            }
        }
        return result
    }

    // MARK: Rust target 目录解析

    private static func targetDirectory(for project: String) -> String? {
        var directory = (project as NSString).standardizingPath
        var depth = 0

        while depth < 16 {
            for configName in ["config.toml", "config"] {
                let configPath = directory + "/.cargo/" + configName
                guard let text = try? String(contentsOfFile: configPath, encoding: .utf8) else { continue }
                if let configured = parseTargetDir(from: text) {
                    if configured.hasPrefix("~") {
                        return (NSHomeDirectory() + configured.dropFirst() as NSString).standardizingPath
                    }
                    if configured.hasPrefix("/") { return (configured as NSString).standardizingPath }
                    return (directory + "/" + configured as NSString).standardizingPath
                }
            }
            let parent = (directory as NSString).deletingLastPathComponent
            if parent == directory { break }
            directory = parent
            depth += 1
        }
        return project + "/target"
    }

    /// 只解析 TOML 里 [build] 段落下的 target-dir = "..." 这种常见写法。
    private static func parseTargetDir(from text: String) -> String? {
        var inBuildSection = false
        for rawLine in text.split(separator: "\n") {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("[") {
                inBuildSection = (line == "[build]")
                continue
            }
            guard inBuildSection, line.hasPrefix("target-dir") else { continue }
            guard let equals = line.firstIndex(of: "=") else { continue }
            var value = String(line[line.index(after: equals)...]).trimmingCharacters(in: .whitespaces)
            if value.hasPrefix("#") { continue }
            if let first = value.first, first == "\"" || first == "'" {
                value.removeFirst()
                if let last = value.last, last == first { value.removeLast() }
            }
            if !value.isEmpty { return value }
        }
        return nil
    }

    // MARK: 体积统计

    /// 并行统计每个可清理目录的真实磁盘占用（按分配块计算，与 du 接近）。
    static func measure(paths: [String], cancel: CancelFlag? = nil,
                        onProgress: ((Int) -> Void)? = nil) -> [ScanHit] {
        var results = [ScanHit?](repeating: nil, count: paths.count)
        let lock = NSLock()

        DispatchQueue.concurrentPerform(iterations: paths.count) { index in
            if cancel?.isCancelled == true { return }
            let hit = measureOne(path: paths[index])
            lock.lock()
            results[index] = hit
            lock.unlock()
            onProgress?(index + 1)
        }
        return results.compactMap { $0 }
    }

    private static func measureOne(path: String) -> ScanHit? {
        var allocated: Int64 = 0
        var logical: Int64 = 0
        var fileCount = 0
        var latest = Date(timeIntervalSince1970: 0)
        var stack = [path]

        while let directory = stack.popLast() {
            for (itemName, isDirectory) in entries(in: directory) {
                let fullPath = directory + "/" + itemName
                if isDirectory {
                    stack.append(fullPath)
                    continue
                }
                var info = stat()
                guard lstat(fullPath, &info) == 0 else { continue }
                guard (info.st_mode & S_IFMT) == S_IFREG else { continue }

                allocated += Int64(info.st_blocks) * 512
                logical += Int64(info.st_size)
                fileCount += 1
                let modified = Date(timeIntervalSince1970: TimeInterval(info.st_mtimespec.tv_sec))
                if modified > latest { latest = modified }
            }
        }
        guard fileCount > 0 else { return nil }
        return ScanHit(projectPath: "", targetPath: path, projectType: .all,
                       allocatedBytes: allocated, logicalBytes: logical,
                       fileCount: fileCount, modified: latest)
    }

    /// 把发现结果整理成按占用降序排列的展示数据；同一目录只统计一次，归属给路径最短的项目。
    static func buildHits(projects: [DiscoveredProject], cancel: CancelFlag? = nil,
                          onProgress: ((Int) -> Void)? = nil) -> [ScanHit] {
        var owners: [String: (path: String, type: ProjectType)] = [:]
        for project in projects {
            for cleanPath in project.cleanPaths {
                let key = (cleanPath as NSString).standardizingPath
                if let existing = owners[key], existing.path.count <= project.path.count { continue }
                owners[key] = (project.path, project.type)
            }
        }

        let paths = Array(owners.keys)
        var hits = measure(paths: paths, cancel: cancel, onProgress: onProgress)
        for index in hits.indices {
            let key = (hits[index].targetPath as NSString).standardizingPath
            if let owner = owners[key] {
                hits[index].projectPath = owner.path
                hits[index].projectType = owner.type
            }
        }
        return hits.sorted { $0.allocatedBytes > $1.allocatedBytes }
    }
}

// MARK: - 命令行模式（用于验证与脚本调用）

enum CacheSweeperCLI {
    static func run(_ arguments: [String]) -> Bool {
        guard let command = arguments.first else { return false }

        switch command {
        case "--scan":
            let roots = Array(arguments.dropFirst())
            guard !roots.isEmpty else { return false }
            let projects = CacheSweeperCore.discover(roots: roots)
            let hits = CacheSweeperCore.buildHits(projects: projects)
            let total = hits.reduce(Int64(0)) { $0 + $1.allocatedBytes }
            print("清理目录数\t\(hits.count)")
            print("总占用\t\(humanReadableSize(total))")
            for hit in hits {
                let date = hit.modified.map { $0.formatted(date: .abbreviated, time: .shortened) } ?? "-"
                print("[\(hit.projectType.name)] [\(humanReadableSize(hit.allocatedBytes))]\t\(hit.fileCount) 文件\t\(date)\t\(hit.projectPath)\t\(hit.targetPath)")
            }
            return true

        case "--help", "-h":
            print("用法: CacheSweeper --scan <目录...>")
            return true

        default:
            return false
        }
    }
}
