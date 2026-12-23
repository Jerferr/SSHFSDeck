import Foundation

struct SSHConfigParser {
    private struct MutableRule {
        let patterns: [String]
        var hostName: String?
        var user: String?
        var port: Int?
        var identityFiles: [String] = []
        var proxyJump: String?
        var proxyCommand: String?
        let sourceFile: String
    }

    struct ParseResult {
        let hosts: [SSHHostEntry]
        let fileExists: Bool
        let errorMessage: String?
        let scannedFiles: [String]
    }

    static func parse(configPath: String) -> ParseResult {
        let expandedPath = (configPath as NSString).expandingTildeInPath
        let fm = FileManager.default

        guard fm.fileExists(atPath: expandedPath) else {
            return ParseResult(
                hosts: [],
                fileExists: false,
                errorMessage: "未找到 SSH 配置文件：\(configPath)",
                scannedFiles: []
            )
        }

        var visited = Set<String>()
        var rules: [MutableRule] = []
        var scannedFiles: [String] = []
        var lastError: String?

        func parseFile(_ filePath: String) {
            let stdPath = URL(fileURLWithPath: filePath).standardizedFileURL.path
            guard !visited.contains(stdPath) else { return }
            visited.insert(stdPath)

            let content: String
            do {
                content = try String(contentsOfFile: stdPath, encoding: .utf8)
            } catch {
                lastError = error.localizedDescription
                return
            }

            scannedFiles.append(stdPath)
            var currentRule: MutableRule?
            var insideMatchBlock = false

            func flushCurrentRule() {
                if let rule = currentRule {
                    rules.append(rule)
                    currentRule = nil
                }
            }

            let lines = content.components(separatedBy: .newlines)
            for rawLine in lines {
                let line = stripInlineComment(rawLine).trimmingCharacters(in: .whitespacesAndNewlines)
                if line.isEmpty { continue }

                guard let (keyword, value) = splitDirective(line) else { continue }
                let lowerKey = keyword.lowercased()

                if lowerKey == "include" {
                    let includePaths = expandIncludePaths(value: value, baseFile: stdPath)
                    // Flush before processing includes if we are at top level; if inside Host block, keep simple by flushing.
                    if currentRule != nil && !insideMatchBlock {
                        flushCurrentRule()
                    }
                    for inc in includePaths {
                        parseFile(inc)
                    }
                    continue
                }

                if lowerKey == "host" {
                    flushCurrentRule()
                    insideMatchBlock = false
                    let tokens = tokenizeValues(value)
                    guard !tokens.isEmpty else { continue }
                    currentRule = MutableRule(patterns: tokens, sourceFile: stdPath)
                    continue
                }

                if lowerKey == "match" {
                    flushCurrentRule()
                    insideMatchBlock = true
                    continue
                }

                if insideMatchBlock { continue }

                // Directives before any Host block act like Host *
                if currentRule == nil {
                    currentRule = MutableRule(patterns: ["*"], sourceFile: stdPath)
                }

                switch lowerKey {
                case "hostname":
                    if currentRule?.hostName == nil {
                        currentRule?.hostName = unquote(value)
                    }
                case "user":
                    if currentRule?.user == nil {
                        currentRule?.user = unquote(value)
                    }
                case "port":
                    if currentRule?.port == nil, let p = Int(unquote(value)) {
                        currentRule?.port = p
                    }
                case "identityfile":
                    let idFile = unquote(value)
                    if !idFile.isEmpty {
                        currentRule?.identityFiles.append(idFile)
                    }
                case "proxyjump":
                    if currentRule?.proxyJump == nil {
                        currentRule?.proxyJump = unquote(value)
                    }
                case "proxycommand":
                    if currentRule?.proxyCommand == nil {
                        currentRule?.proxyCommand = unquote(value)
                    }
                default:
                    break
                }
            }

            flushCurrentRule()
        }

        parseFile(expandedPath)

        // Gather concrete host aliases in appearance order
        var orderedAliases: [String] = []
        var aliasGroupMap: [String: [String]] = [:]
        var aliasSourceMap: [String: String] = [:]

        for rule in rules {
            let concretePatterns = rule.patterns.filter { isConcreteAlias($0) }
            guard let primary = concretePatterns.first else { continue }
            if aliasGroupMap[primary] == nil {
                orderedAliases.append(primary)
                aliasGroupMap[primary] = Array(concretePatterns.dropFirst())
                aliasSourceMap[primary] = rule.sourceFile
            }
        }

        // OpenSSH semantics: first obtained value for each parameter wins across matching rules.
        var entries: [SSHHostEntry] = []
        for alias in orderedAliases {
            var hostName: String?
            var user: String?
            var port: Int?
            var identityFiles: [String] = []
            var proxyJump: String?
            var proxyCommand: String?

            let groupAliases = [alias] + (aliasGroupMap[alias] ?? [])
            for rule in rules {
                let matches = groupAliases.contains { candidate in
                    matchesPatterns(host: candidate, patterns: rule.patterns)
                }
                guard matches else { continue }
                if hostName == nil { hostName = rule.hostName }
                if user == nil { user = rule.user }
                if port == nil { port = rule.port }
                identityFiles.append(contentsOf: rule.identityFiles)
                if proxyJump == nil { proxyJump = rule.proxyJump }
                if proxyCommand == nil { proxyCommand = rule.proxyCommand }
            }

            let dedupedKeys = Array(NSOrderedSet(array: identityFiles)) as? [String] ?? identityFiles

            entries.append(
                SSHHostEntry(
                    alias: alias,
                    otherAliases: aliasGroupMap[alias] ?? [],
                    hostName: hostName,
                    user: user,
                    port: port,
                    identityFiles: dedupedKeys,
                    proxyJump: proxyJump,
                    proxyCommand: proxyCommand,
                    sourceFile: aliasSourceMap[alias] ?? expandedPath,
                    isManual: false
                )
            )
        }

        return ParseResult(
            hosts: entries,
            fileExists: true,
            errorMessage: lastError,
            scannedFiles: scannedFiles
        )
    }

    private static func isConcreteAlias(_ pattern: String) -> Bool {
        if pattern.isEmpty { return false }
        if pattern.hasPrefix("!") { return false }
        if pattern.contains("*") || pattern.contains("?") { return false }
        return true
    }

    private static func matchesPatterns(host: String, patterns: [String]) -> Bool {
        var matchedPositive = false
        for rawPattern in patterns {
            if rawPattern.hasPrefix("!") {
                let neg = String(rawPattern.dropFirst())
                if wildcardMatch(text: host, pattern: neg) {
                    return false
                }
            } else if wildcardMatch(text: host, pattern: rawPattern) {
                matchedPositive = true
            }
        }
        return matchedPositive
    }

    private static func wildcardMatch(text: String, pattern: String) -> Bool {
        let t = Array(text.lowercased())
        let p = Array(pattern.lowercased())
        var ti = 0
        var pi = 0
        var starIdx = -1
        var matchIdx = 0

        while ti < t.count {
            if pi < p.count && (p[pi] == "?" || p[pi] == t[ti]) {
                ti += 1
                pi += 1
            } else if pi < p.count && p[pi] == "*" {
                starIdx = pi
                matchIdx = ti
                pi += 1
            } else if starIdx != -1 {
                pi = starIdx + 1
                matchIdx += 1
                ti = matchIdx
            } else {
                return false
            }
        }

        while pi < p.count && p[pi] == "*" {
            pi += 1
        }
        return pi == p.count
    }

    private static func stripInlineComment(_ line: String) -> String {
        var result = ""
        var inQuotes = false
        for ch in line {
            if ch == "\"" {
                inQuotes.toggle()
                result.append(ch)
            } else if ch == "#" && !inQuotes {
                break
            } else {
                result.append(ch)
            }
        }
        return result
    }

    private static func splitDirective(_ line: String) -> (String, String)? {
        var key = ""
        var restIndex = line.startIndex
        for idx in line.indices {
            let ch = line[idx]
            if ch == " " || ch == "\t" || ch == "=" {
                restIndex = idx
                break
            }
            key.append(ch)
            restIndex = line.index(after: idx)
        }
        guard !key.isEmpty, restIndex < line.endIndex else { return nil }
        var value = String(line[restIndex...]).trimmingCharacters(in: .whitespaces)
        if value.hasPrefix("=") {
            value = String(value.dropFirst()).trimmingCharacters(in: .whitespaces)
        }
        guard !value.isEmpty else { return nil }
        return (key, value)
    }

    private static func tokenizeValues(_ value: String) -> [String] {
        var tokens: [String] = []
        var current = ""
        var inQuotes = false
        for ch in value {
            if ch == "\"" {
                inQuotes.toggle()
            } else if (ch == " " || ch == "\t") && !inQuotes {
                if !current.isEmpty {
                    tokens.append(current)
                    current = ""
                }
            } else {
                current.append(ch)
            }
        }
        if !current.isEmpty {
            tokens.append(current)
        }
        return tokens
    }

    private static func unquote(_ value: String) -> String {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.count >= 2 && trimmed.hasPrefix("\"") && trimmed.hasSuffix("\"") {
            return String(trimmed.dropFirst().dropLast())
        }
        return trimmed
    }

    private static func expandIncludePaths(value: String, baseFile: String) -> [String] {
        let tokens = tokenizeValues(value)
        let baseDir = (baseFile as NSString).deletingLastPathComponent
        let sshDir = ("~/.ssh" as NSString).expandingTildeInPath
        var resolved: [String] = []

        for token in tokens {
            let expanded: String
            if token.hasPrefix("~") {
                expanded = (token as NSString).expandingTildeInPath
            } else if token.hasPrefix("/") {
                expanded = token
            } else {
                // OpenSSH resolves relative Include paths against ~/.ssh
                let candidateSSH = (sshDir as NSString).appendingPathComponent(token)
                let candidateBase = (baseDir as NSString).appendingPathComponent(token)
                expanded = FileManager.default.fileExists(atPath: (candidateSSH as NSString).deletingLastPathComponent) ? candidateSSH : candidateBase
            }

            if expanded.contains("*") || expanded.contains("?") {
                resolved.append(contentsOf: globMatch(pattern: expanded))
            } else {
                resolved.append(expanded)
            }
        }
        return resolved.sorted()
    }

    private static func globMatch(pattern: String) -> [String] {
        var gt = glob_t()
        let flags = GLOB_TILDE
        let result = glob(pattern, flags, nil, &gt)
        defer { globfree(&gt) }
        guard result == 0 else { return [] }

        var paths: [String] = []
        for i in 0..<Int(gt.gl_matchc) {
            if let cStr = gt.gl_pathv[i] {
                paths.append(String(cString: cStr))
            }
        }
        return paths
    }
}
