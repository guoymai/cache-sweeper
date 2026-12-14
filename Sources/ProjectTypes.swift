import AppKit

enum ProjectType: String, CaseIterable {
    case all
    case rust
    case electron
    case node
    case python
    case java
    case flutter
    case cmake

    var name: String {
        switch self {
        case .all: return "全部类型"
        case .rust: return "Rust"
        case .electron: return "Electron"
        case .node: return "Node.js"
        case .python: return "Python"
        case .java: return "Java / Gradle"
        case .flutter: return "Flutter / Dart"
        case .cmake: return "CMake"
        }
    }

    var symbolName: String {
        switch self {
        case .all: return "square.grid.2x2"
        case .rust: return "gearshape"
        case .electron: return "atom"
        case .node: return "curlybraces"
        case .python: return "tortoise"
        case .java: return "cup.and.saucer"
        case .flutter: return "swift"
        case .cmake: return "hammer"
        }
    }

    var markerFiles: Set<String> {
        switch self {
        case .all: return []
        case .rust: return ["Cargo.toml"]
        case .electron, .node: return ["package.json"]
        case .python: return ["pyproject.toml", "setup.py", "requirements.txt"]
        case .java: return ["build.gradle", "build.gradle.kts", "pom.xml"]
        case .flutter: return ["pubspec.yaml"]
        case .cmake: return ["CMakeLists.txt"]
        }
    }

    /// 项目根目录下可清理的目录名。Rust 的 target 由 Cargo 配置单独解析。
    var cleanDirectories: [String] {
        switch self {
        case .all, .rust: return []
        case .electron, .node:
            return ["node_modules", "dist", "build", "out", ".cache", ".vite", ".next", ".nuxt", ".parcel-cache", "release", "coverage"]
        case .python:
            return ["build", "dist", ".pytest_cache", ".mypy_cache", ".ruff_cache", ".tox", "htmlcov"]
        case .java:
            return ["build", ".gradle", "target"]
        case .flutter:
            return ["build", ".dart_tool"]
        case .cmake:
            return ["build", "cmake-build-debug", "cmake-build-release"]
        }
    }

    /// 需要在项目内递归查找的缓存目录名。
    var recursiveCacheNames: Set<String> {
        self == .python ? ["__pycache__"] : []
    }

    var tint: NSColor {
        switch self {
        case .all: return .controlAccentColor
        case .rust: return .systemOrange
        case .electron: return .systemTeal
        case .node: return .systemGreen
        case .python: return .systemBlue
        case .java: return .systemRed
        case .flutter: return .systemCyan
        case .cmake: return .systemPurple
        }
    }

    var icon: NSImage {
        if #available(macOS 11.0, *) {
            if let image = NSImage(systemSymbolName: symbolName, accessibilityDescription: nil) { return image }
        }
        return NSImage(systemSymbolName: "square.grid.2x2", accessibilityDescription: nil) ?? NSImage()
    }
}
