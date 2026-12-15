// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation

/// /diff and the files an agent sends to the phone (#497): the cases Windows
/// and Linux check too, then real git checkouts and real files.
enum PhoneFilesTests {
    static func run(_ suite: TestSuite) {
        guard let data = FileManager.default.contents(atPath: PhoneApprovalTests.casesPath),
              let cases = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let files = cases["files"] as? [String: Any], let diff = cases["diff"] as? [String: Any] else {
            suite.run("phone files: shared cases") { suite.expect(false, "files and diff cases readable") }
            return
        }

        suite.run("phone files: links found in an agent's words (shared)") {
            for item in files["paths"] as? [[String: Any]] ?? [] {
                let text = item["text"] as? String ?? ""
                let found = PhoneFiles.paths(in: text)
                suite.expect(found == item["expect"] as? [String] ?? [], "\(text) → \(found)")
            }
        }

        suite.run("phone files: the rules a file passes (shared)") {
            for item in files["rules"] as? [[String: Any]] ?? [] {
                let refusal = PhoneFiles.refusal(requested: item["requested"] as? String ?? "", resolved: item["resolved"] as? String ?? "",
                                                 roots: item["roots"] as? [String] ?? [], size: item["size"] as? Int,
                                                 hideCode: item["hideCode"] as? Bool ?? false,
                                                 caseInsensitive: item["caseInsensitive"] as? Bool ?? false)
                suite.expect(refusal?.rawValue == item["expect"] as? String,
                             "\(item["name"] ?? ""): \(refusal?.rawValue ?? "goes")")
            }
        }

        suite.run("phone files: the folders files come from (shared)") {
            for item in files["roots"] as? [[String: Any]] ?? [] {
                let git = Set(item["git"] as? [String] ?? [])
                let roots = PhoneFiles.roots(cwd: item["cwd"] as? String ?? "", home: item["home"] as? String ?? "",
                                             temps: item["temps"] as? [String] ?? [],
                                             exists: { path in git.contains { $0 + "/.git" == path || ($0 == "/" && path == "/.git") } })
                suite.expect(roots == item["expect"] as? [String] ?? [], "\(item["name"] ?? ""): \(roots)")
            }
        }

        suite.run("phone files: /diff's messages, numstat and file names (shared)") {
            for item in diff["messages"] as? [[String: Any]] ?? [] {
                let changes = PhoneDiff.Changes(project: item["project"] as? String ?? "",
                                                files: (item["files"] as? [[Any]] ?? []).map(Self.file),
                                                patch: item["patch"] as? String ?? "", leftOut: item["leftOut"] as? Int ?? 0)
                let expect = item["expect"] as? [String: Any] ?? [:]
                let (text, file) = PhoneDiff.message(changes)
                suite.expect(text == expect["text"] as? String, "\(item["name"] ?? ""): \(text)")
                suite.expect((file != nil) == (expect["file"] as? Bool ?? false), "\(item["name"] ?? ""): as a file")
                if let file { suite.expect(file == Data(changes.patch.utf8), "the file is the diff itself") }
            }
            for item in diff["numstat"] as? [[String: Any]] ?? [] {
                let parsed = PhoneDiff.parse(numstat: Data((item["raw"] as? String ?? "").utf8))
                let expect = (item["expect"] as? [[Any]] ?? []).map(Self.file)
                suite.expect(parsed == expect, "numstat \(parsed)")
            }
            for item in diff["private"] as? [[String: Any]] ?? [] {
                let path = item["path"] as? String ?? ""
                suite.expect(PhoneFiles.isPrivate(path) == item["expect"] as? Bool, "kept out of /diff: \(path)")
            }
            for item in diff["names"] as? [[String: Any]] ?? [] {
                let name = PhoneDiff.fileName(item["project"] as? String ?? "")
                suite.expect(name == item["expect"] as? String, "file name \(name)")
            }
        }

        suite.run("phone files: the hint names files, and old hints are still known (shared)") {
            suite.expect(PhoneHint.text == cases["hint"] as? String, "the hint as on Windows and Linux")
            let earlier = cases["hintEarlier"] as? [String] ?? []
            suite.expect(!earlier.isEmpty && earlier == PhoneHint.earlier, "the earlier hints as on Windows and Linux")
            for old in earlier {
                suite.expect(PhoneHint.isHint("\n" + old + " "), "an earlier hint never shows as the person's words")
                suite.expect(old != PhoneHint.text, "the hint changed")
            }
            suite.expect(PhoneHint.text.contains("[report](/absolute/path/report.pdf)"), "the hint shows how to link a file")
            suite.expect(!PhoneHint.isHint(PhoneHint.text + " more"), "only the hint itself is the hint")
        }

        suite.run("phone files: a /diff summary of many long paths stays one message") {
            let deep = String(repeating: "deep/", count: 40)
            let files = (0..<30).map { i in
                PhoneDiff.File(added: 1, deleted: 0,
                               path: "src/main/java/com/example/billing/invoices/service/\(deep)/InvoiceServiceImpl\(String(format: "%02d", i)).java")
            }
            let text = PhoneDiff.summary(PhoneDiff.Changes(project: "repo", files: files, patch: "x", leftOut: 3))
            let lines = text.components(separatedBy: "\n")
            suite.expect(text.utf16.count <= 3600, "under Telegram's limit: \(text.utf16.count)")
            suite.expect(lines.filter { $0.hasPrefix("+1 −0 …") }.count == PhoneDiff.listed && text.contains("… and 20 more"),
                         "ten listed, the rest counted")
            suite.expect(lines.allSatisfy { $0.utf16.count <= PhoneDiff.pathLimit + 20 }, "every path short")
            suite.expect(PhoneDiff.shortened("short/path.rs") == "short/path.rs", "a short path as it is")
        }

        suite.run("phone files: a turn counts pictures and files apart") {
            let turn = Date(timeIntervalSince1970: 1_800_000_000)
            var record = PhoneTurnPictures()
            record.add(["/p/a.png", "/p/b.png", "/p/c.png", "/p/r.pdf"], in: turn)
            suite.expect(record.left(in: turn) == 1, "one picture left: \(record.left(in: turn))")
            suite.expect(record.filesLeft(in: turn) == 3, "three files left: \(record.filesLeft(in: turn))")
            record.add(["/p/1.log", "/p/2.md", "/p/3.csv"], in: turn)
            suite.expect(record.filesLeft(in: turn) == 0 && record.left(in: turn) == 1, "four files a turn, pictures apart")
            suite.expect(record.filesLeft(in: turn.addingTimeInterval(60)) == PhoneFiles.most, "a new turn starts over")
            suite.expect(PhoneFiles.mime(of: "/p/A.PDF") == "application/pdf" && PhoneFiles.mime(of: "/p/x.patch") == "text/x-diff",
                         "documents go with their kind")
        }

        filesOnDisk(suite)
        diffsInGit(suite)
        sparseCheckout(suite)
    }

    private static func file(_ row: [Any]) -> PhoneDiff.File {
        PhoneDiff.File(added: row[0] as? Int, deleted: row[1] as? Int, path: row[2] as? String ?? "")
    }

    // MARK: Real files

    private static func filesOnDisk(_ suite: TestSuite) {
        suite.run("phone files: real files, links and sizes") {
            let manager = FileManager.default
            let base = manager.temporaryDirectory.appendingPathComponent("openbar-files-\(UUID().uuidString)").resolvingSymlinksInPath()
            defer { try? manager.removeItem(at: base) }
            let project = base.appendingPathComponent("project"), outside = base.appendingPathComponent("outside")
            for folder in [project.appendingPathComponent(".git"), project.appendingPathComponent("src"),
                           project.appendingPathComponent(".hidden"), outside] {
                try? manager.createDirectory(at: folder, withIntermediateDirectories: true)
            }
            func write(_ url: URL, _ text: String = "x") { try? Data(text.utf8).write(to: url) }
            let report = project.appendingPathComponent("report.pdf"), log = project.appendingPathComponent("src/build.LOG")
            write(report); write(log)
            write(project.appendingPathComponent(".hidden/r.pdf"))
            write(project.appendingPathComponent("empty.txt"), "")
            write(outside.appendingPathComponent("tax.pdf"))
            write(project.appendingPathComponent("credentials.json"))
            try? manager.createSymbolicLink(at: project.appendingPathComponent("escape.pdf"),
                                            withDestinationURL: outside.appendingPathComponent("tax.pdf"))
            try? manager.createSymbolicLink(at: project.appendingPathComponent("inside.pdf"), withDestinationURL: report)
            // Sparse: as big as it says, without writing it all.
            let huge = project.appendingPathComponent("huge.log")
            manager.createFile(atPath: huge.path, contents: nil)
            if let handle = try? FileHandle(forWritingTo: huge) {
                try? handle.truncate(atOffset: UInt64(PhoneFiles.maxBytes + 1))
                try? handle.close()
            }
            let cwd = project.appendingPathComponent("src").path
            func goes(_ url: URL, hideCode: Bool = false) -> URL? {
                PhoneFiles.check(url.path, cwd: cwd, hideCode: hideCode, temps: [], home: base.path)
            }
            suite.expect(goes(report)?.path == report.path, "a PDF at the checkout's top goes, from a session in its subfolder")
            suite.expect(goes(log) != nil, "a log, its extension in capitals")
            suite.expect(goes(log, hideCode: true) == nil && goes(report, hideCode: true) != nil,
                         "Don't send code keeps the log, not the PDF")
            suite.expect(goes(outside.appendingPathComponent("tax.pdf")) == nil, "nothing from outside the project")
            suite.expect(goes(project.appendingPathComponent("escape.pdf")) == nil, "a link out of the project stays")
            suite.expect(goes(project.appendingPathComponent("inside.pdf"))?.path == report.path, "a link within goes as its file")
            suite.expect(goes(project.appendingPathComponent(".hidden/r.pdf")) == nil, "nothing hidden")
            suite.expect(goes(project.appendingPathComponent("credentials.json")) == nil, "nothing that looks secret")
            suite.expect(goes(project.appendingPathComponent("empty.txt")) == nil, "nothing empty")
            suite.expect(goes(project.appendingPathComponent("gone.pdf")) == nil, "nothing that isn't there")
            suite.expect(goes(huge) == nil, "nothing over \(PhoneFiles.maxBytes) bytes")
            suite.expect(goes(project.appendingPathComponent("src")) == nil, "a folder is no file")
            suite.expect(PhoneFiles.check(outside.appendingPathComponent("tax.pdf").path, cwd: cwd, hideCode: false,
                                          temps: [outside.path], home: base.path) != nil, "a temp folder's file goes")
            // A session started in the home folder: only the temp folders.
            suite.expect(PhoneFiles.check(report.path, cwd: project.path, hideCode: false, temps: [], home: project.path) == nil,
                         "the home folder is no project")
        }
    }

    // MARK: Real git

    /// git as /diff runs it, found on this Mac's PATH.
    private static func runner(_ folder: String) -> (([String], [String: String]) -> ClaudeCLI.Output?)? {
        guard let git = SessionWorktrees.gitExecutable(path: ProcessInfo.processInfo.environment["PATH"]) else { return nil }
        return { arguments, extra in
            var environment = ProcessInfo.processInfo.environment
            environment["GIT_TERMINAL_PROMPT"] = "0"
            environment["GIT_OPTIONAL_LOCKS"] = "0"
            environment["GIT_CONFIG_NOSYSTEM"] = "1"
            environment["GIT_AUTHOR_NAME"] = "t"; environment["GIT_AUTHOR_EMAIL"] = "t@t"
            environment["GIT_COMMITTER_NAME"] = "t"; environment["GIT_COMMITTER_EMAIL"] = "t@t"
            environment.merge(extra) { _, new in new }
            return ClaudeCLI.run(git, ["-C", folder] + arguments, environment: environment, timeout: 30)
        }
    }

    private static func diffsInGit(_ suite: TestSuite) {
        suite.run("phone files: /diff in real checkouts") {
            let manager = FileManager.default
            let base = manager.temporaryDirectory.appendingPathComponent("openbar-diff-\(UUID().uuidString)").resolvingSymlinksInPath()
            defer { try? manager.removeItem(at: base) }
            let repo = base.appendingPathComponent("web")
            try? manager.createDirectory(at: repo.appendingPathComponent("src"), withIntermediateDirectories: true)
            guard let git = runner(repo.path) else { return suite.expect(false, "git on PATH for the test") }
            @discardableResult func sh(_ arguments: String...) -> String {
                String(decoding: git(arguments, [:])?.out ?? Data(), as: UTF8.self)
            }
            func write(_ name: String, _ text: String) { try? Data(text.utf8).write(to: repo.appendingPathComponent(name)) }

            // Not a checkout yet.
            let notYet = PhoneDiff.collect(in: repo.path, run: git)
            suite.expect(notYet == .failure(.notRepo), "a folder outside git: \(notYet)")

            sh("init", "-q")
            // No commit yet: everything is new.
            write("a.txt", "one\n")
            if case .success(let changes) = PhoneDiff.collect(in: repo.path, run: git) {
                suite.expect(changes.files == [PhoneDiff.File(added: 1, deleted: 0, path: "a.txt")], "unborn: \(changes.files)")
            } else {
                suite.expect(false, "a checkout with no commit still has changes")
            }
            write("gone.txt", "bye\n"); write("old.txt", "keep this line\nand this one\nand a third\n")
            try? Data([0, 1, 2, 3, 255]).write(to: repo.appendingPathComponent("blob.bin"))
            write(".gitignore", "ignored.log\n")
            sh("add", "-A"); sh("commit", "-q", "-m", "first")
            let clean = PhoneDiff.collect(in: repo.path, run: git)
            suite.expect(clean == .failure(.noChanges), "nothing changed: \(clean)")

            // Staged, unstaged, new, deleted, renamed, binary and ignored.
            write("a.txt", "one\ntwo\n")
            sh("add", "a.txt")
            write("a.txt", "one\ntwo\nthree\n")
            write("src/new.swift", "let x = 1 < 2\n")
            sh("rm", "-q", "gone.txt")
            sh("mv", "old.txt", "moved.txt")
            try? Data([0, 9, 9, 255, 1]).write(to: repo.appendingPathComponent("blob.bin"))
            write("ignored.log", "noise\n")
            write(".env", "SECRET=1\n")
            try? manager.createDirectory(at: repo.appendingPathComponent("secrets"), withIntermediateDirectories: true)
            write("secrets/prod.txt", "hunter2\n")
            let index = repo.appendingPathComponent(".git/index")
            let statusBefore = sh("status", "--porcelain")
            let before = manager.contents(atPath: index.path)
            let subfolder = repo.appendingPathComponent("src").path
            guard case .success(let changes) = PhoneDiff.collect(in: subfolder, run: runner(subfolder)!) else {
                return suite.expect(false, "changes from a session in a subfolder")
            }
            let paths = changes.files.map(\.path)
            suite.expect(changes.project == "web", "the checkout's name: \(changes.project)")
            suite.expect(paths.contains("a.txt") && paths.contains("src/new.swift") && paths.contains("gone.txt")
                         && paths.contains("old.txt → moved.txt") && paths.contains("blob.bin"), "every change: \(paths)")
            suite.expect(!paths.contains("ignored.log"), "ignored files stay out")
            suite.expect(!paths.contains(".env") && !paths.contains("secrets/prod.txt") && changes.leftOut == 2
                         && !changes.patch.contains("SECRET") && !changes.patch.contains("hunter2"),
                         "new hidden and secret-looking files stay on the computer: \(paths), \(changes.leftOut)")
            suite.expect(changes.files.first { $0.path == "a.txt" } == PhoneDiff.File(added: 2, deleted: 0, path: "a.txt"),
                         "staged and unstaged together, against the last commit")
            suite.expect(changes.files.first { $0.path == "blob.bin" }?.added == nil, "a binary file has no counts")
            suite.expect(changes.patch.contains("+let x = 1 < 2") && changes.patch.contains("Binary files"),
                         "the diff holds the new file, and no binary's bytes")
            suite.expect(manager.contents(atPath: index.path) == before, "the real index is never touched")
            suite.expect(sh("status", "--porcelain") == statusBefore, "git status reads the same after")
            let leftovers = (try? manager.contentsOfDirectory(atPath: manager.temporaryDirectory.path))?
                .filter { $0.hasPrefix("openbar-diff-") && $0.hasSuffix(".index") } ?? []
            suite.expect(leftovers.isEmpty, "the index's copy is removed: \(leftovers)")
            let (text, file) = PhoneDiff.message(changes)
            suite.expect(text.hasPrefix("<b>web</b> · 5 files") && text.hasSuffix("2 hidden or secret-looking new files left out")
                         && file != nil, "five files go as a file: \(text)")

            // A worktree: its own changes, its own index untouched.
            sh("commit", "-q", "-a", "-m", "second")
            sh("add", "-A"); sh("commit", "-q", "-m", "third")
            let tree = base.appendingPathComponent("web-tree")
            sh("worktree", "add", "-q", tree.path)
            try? Data("tree only\n".utf8).write(to: tree.appendingPathComponent("tree.md"))
            if let treeGit = runner(tree.path), case .success(let treeChanges) = PhoneDiff.collect(in: tree.path, run: treeGit) {
                suite.expect(treeChanges.files.map(\.path) == ["tree.md"] && treeChanges.project == "web-tree",
                             "a worktree shows its own: \(treeChanges.files)")
            } else {
                suite.expect(false, "a worktree's changes")
            }

            // Short: inline, colored as a diff.
            write("a.txt", "one\ntwo\nthree\nfour\n")
            if case .success(let short) = PhoneDiff.collect(in: repo.path, run: git) {
                let (inline, none) = PhoneDiff.message(short)
                suite.expect(none == nil && inline.contains("<pre><code class=\"language-diff\">") && inline.contains("+four"),
                             "a short diff shows inline: \(inline)")
            } else {
                suite.expect(false, "a short change")
            }

            // Too big for a file.
            let big = String(repeating: "a line of the big file\n", count: PhoneDiff.fileLimit / 20)
            write("big.txt", big)
            if case .success(let huge) = PhoneDiff.collect(in: repo.path, run: git) {
                let (said, none) = PhoneDiff.message(huge)
                suite.expect(none == nil && said.contains("too big to send"), "past \(PhoneDiff.fileLimit) bytes, only the summary")
            } else {
                suite.expect(false, "a huge change")
            }
        }
    }

    private static func sparseCheckout(_ suite: TestSuite) {
        suite.run("phone files: /diff in a sparse checkout with new files outside its cone") {
            let manager = FileManager.default
            let base = manager.temporaryDirectory.appendingPathComponent("openbar-sparse-\(UUID().uuidString)").resolvingSymlinksInPath()
            defer { try? manager.removeItem(at: base) }
            let repo = base.appendingPathComponent("mono")
            for folder in ["app", "lib"] {
                try? manager.createDirectory(at: repo.appendingPathComponent(folder), withIntermediateDirectories: true)
            }
            guard let git = runner(repo.path) else { return suite.expect(false, "git on PATH for the test") }
            func sh(_ arguments: String...) { suite.expect(git(arguments, [:])?.status == 0, "git \(arguments)") }
            func write(_ name: String, _ text: String) { try? Data(text.utf8).write(to: repo.appendingPathComponent(name)) }
            sh("init", "-q")
            write("app/main.rs", "fn main() {}\n"); write("lib/lib.rs", "pub fn x() {}\n")
            sh("add", "-A"); sh("commit", "-q", "-m", "first")
            sh("sparse-checkout", "set", "--cone", "app")
            write("app/main.rs", "fn main() { run() }\n")
            try? manager.createDirectory(at: repo.appendingPathComponent("lib"), withIntermediateDirectories: true)
            write("lib/new.rs", "pub fn y() {}\n")
            if case .success(let changes) = PhoneDiff.collect(in: repo.path, run: git) {
                let paths = changes.files.map(\.path)
                suite.expect(paths.contains("app/main.rs") && paths.contains("lib/new.rs"), "both show: \(paths)")
            } else {
                suite.expect(false, "a sparse checkout still shows its changes")
            }
        }
    }
}
