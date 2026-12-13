// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 ElRaxy

import Foundation

// La página de GitHub de la isla (fork VanguardIA): los PR abiertos de la persona, los que esperan su revisión y la
// CI de la rama por defecto de sus repos con actividad reciente. Todo sale de una sola consulta de lectura que hace
// `gh` con la sesión que ya tiene; aquí solo hay tipos cerrados y reglas puras, para que los tests las cubran sin red.

/// El estado de la CI de un commit tal como lo resume GitHub (`statusCheckRollup.state`).
/// `unknown` es «no consta»: el dato no llegó o no se entiende. Nunca cuenta ni se pinta como verde.
enum GitHubCI: String, Equatable, CaseIterable {
    case success, failure, pending, none, unknown

    /// Lo que pide atención antes: rojo, en curso, no consta, verde y, al final, sin CI.
    var urgency: Int {
        switch self {
        case .failure: return 0
        case .pending: return 1
        case .unknown: return 2
        case .success: return 3
        case .none: return 4
        }
    }

    /// Solo un `success` leído es verde.
    var isGreen: Bool { self == .success }
}

/// La última revisión que recibió un PR.
enum GitHubReview: String, Equatable {
    case approved, changesRequested, commented, none, unknown
}

struct GitHubPR: Identifiable, Equatable {
    enum Role: String, Equatable { case mine, review }

    /// La dirección del PR, única en todo GitHub.
    let id: String
    let role: Role
    let repo: String
    let isPrivate: Bool
    let number: Int
    let title: String
    let url: URL
    let draft: Bool
    let updated: Date?
    let author: String?
    let ci: GitHubCI
    /// La ejecución que explica el estado: la primera roja, si no la primera en curso, si no la primera.
    let ciURL: URL?
    /// Cuántas revisiones lleva; nil si no consta.
    let reviews: Int?
    let lastReview: GitHubReview
}

struct GitHubRepo: Identifiable, Equatable {
    var id: String { name }
    let name: String
    let url: URL
    let isPrivate: Bool
    let branch: String?
    let ci: GitHubCI
    let ciURL: URL?
    let pushed: Date?

    /// Las ejecuciones de la rama por defecto, cuando no hay una concreta que abrir.
    var actionsURL: URL {
        guard let branch, let escaped = "branch:\(branch)".addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed)
        else { return url.appendingPathComponent("actions") }
        return URL(string: url.appendingPathComponent("actions").absoluteString + "?query=" + escaped) ?? url
    }
}

struct GitHubRate: Equatable {
    let remaining: Int
    let limit: Int?
    let reset: Date?
}

struct GitHubSnapshot: Equatable {
    let login: String?
    let mine: [GitHubPR]
    let review: [GitHubPR]
    /// Totales que da la búsqueda (pueden pasar de los 20 que se traen); nil si no constan.
    let mineTotal: Int?
    let reviewTotal: Int?
    let repos: [GitHubRepo]
    let rate: GitHubRate?
    let read: Date
    /// Las tres partes (repos, tus PR, los que te esperan) llegaron; con una a medias, el conjunto no es verde.
    var complete = true
}

/// Lo que impide leer GitHub, en tipos cerrados; la página lo dice con su texto.
enum GitHubProblem: Equatable {
    case noGH, noSession, offline, rateLimited(until: Date?), unreadable
}

/// El color de conjunto de la página y de las baldosas.
enum GitHubTone: String, Equatable {
    case green, red, pending, unknown, empty
}

/// Un cambio que merece un aviso breve en la isla cerrada.
enum GitHubChange: Equatable {
    /// La CI de un PR propio (con su número) o de la rama por defecto de un repo pasó de verde (o en curso) a rojo.
    case broke(repo: String, number: Int?, branch: String?, url: URL)
    /// Un PR propio recibió una revisión nueva.
    case reviewed(GitHubPR)
    /// Alguien pidió la revisión de la persona en un PR.
    case reviewRequested(GitHubPR)

    var priority: Int {
        switch self {
        case .broke: return 0
        case .reviewRequested: return 1
        case .reviewed: return 2
        }
    }

    /// La línea del aviso, corta para caber en el ala de la isla cerrada: «kairo #41», «kairo · main».
    var line: String {
        switch self {
        case .broke(let repo, let number, let branch, _):
            if let number { return "\(GitHubSupport.short(repo)) #\(number)" }
            return [GitHubSupport.short(repo), branch].compactMap { $0 }.joined(separator: " · ")
        case .reviewed(let pr), .reviewRequested(let pr):
            return "\(GitHubSupport.short(pr.repo)) #\(pr.number)"
        }
    }
}

enum GitHubSupport {
    // MARK: Consulta

    /// La única consulta que se hace: solo lectura (`query`, nunca `mutation`), unos 2 puntos de los 5000 por hora.
    static let query = """
    query {
      viewer {
        login
        repositories(first: \(repoLimit), orderBy: {field: PUSHED_AT, direction: DESC}, isArchived: false, \
    affiliations: [OWNER, COLLABORATOR, ORGANIZATION_MEMBER], ownerAffiliations: [OWNER, COLLABORATOR, ORGANIZATION_MEMBER]) {
          nodes { ...repo }
        }
      }
      mine: search(query: "is:open is:pr author:@me archived:false sort:updated-desc", type: ISSUE, first: \(prLimit)) {
        issueCount
        nodes { ...pr }
      }
      review: search(query: "is:open is:pr review-requested:@me archived:false sort:updated-desc", type: ISSUE, \
    first: \(prLimit)) {
        issueCount
        nodes { ...pr }
      }
      rateLimit { limit remaining resetAt cost }
    }
    fragment rollup on Commit {
      oid
      url
      statusCheckRollup {
        state
        contexts(first: 20) {
          nodes {
            __typename
            ... on CheckRun { name status conclusion detailsUrl url }
            ... on StatusContext { context state targetUrl }
          }
        }
      }
    }
    fragment repo on Repository {
      nameWithOwner
      url
      isPrivate
      pushedAt
      defaultBranchRef { name target { ... on Commit { ...rollup } } }
    }
    fragment pr on PullRequest {
      number
      title
      url
      isDraft
      updatedAt
      author { login }
      repository { ...repo }
      commits(last: 1) { nodes { commit { ...rollup } } }
      reviews(last: 1) { totalCount nodes { state } }
    }
    """

    /// «owner/repo» → «repo».
    static func short(_ repo: String) -> String {
        repo.split(separator: "/").last.map(String.init) ?? repo
    }

    static let repoLimit = 8
    static let prLimit = 20

    /// Los argumentos de `gh`: una consulta GraphQL de lectura y nada más.
    static var arguments: [String] { ["api", "graphql", "-f", "query=\(query)"] }

    /// `gh` en el `PATH` de la app y donde lo dejan sus instaladores; nil es «falta gh».
    static func locate(path: String?, home: URL,
                       isExecutable: (String) -> Bool = FileManager.default.isExecutableFile(atPath:)) -> String? {
        let onPath = (path ?? "").split(separator: ":").map { "\($0)/gh" }
        let usual = ["/opt/homebrew/bin/gh", "/usr/local/bin/gh", home.appendingPathComponent(".local/bin/gh").path]
        return (onPath + usual).first(where: isExecutable)
    }

    /// Una consulta que escribiera en GitHub no sale nunca de aquí.
    static func isReadOnly(_ query: String) -> Bool {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return trimmed.hasPrefix("query") && !trimmed.contains("mutation")
    }

    // MARK: Parseo

    private static let isoFull: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter
    }()
    private static let iso: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        return formatter
    }()

    static func date(_ value: Any?) -> Date? {
        guard let text = value as? String else { return nil }
        return iso.date(from: text) ?? isoFull.date(from: text)
    }

    private static func url(_ value: Any?) -> URL? {
        guard let text = value as? String, text.hasPrefix("https://") else { return nil }
        return URL(string: text)
    }

    /// El estado de un commit. Sin commit, o sin la clave, «no consta»; con la clave a `null`, el repo no tiene CI.
    static func ci(of commit: [String: Any]?) -> GitHubCI {
        guard let commit, let raw = commit["statusCheckRollup"] else { return .unknown }
        if raw is NSNull { return .none }
        guard let rollup = raw as? [String: Any], let state = rollup["state"] as? String else { return .unknown }
        switch state.uppercased() {
        case "SUCCESS": return .success
        case "FAILURE", "ERROR": return .failure
        case "PENDING", "EXPECTED": return .pending
        default: return .unknown
        }
    }

    private static let failedConclusions: Set<String> = ["FAILURE", "TIMED_OUT", "CANCELLED", "ACTION_REQUIRED",
                                                         "STARTUP_FAILURE"]

    /// La ejecución que abrir: la primera roja, si no la primera en curso, si no la primera; si no hay ninguna,
    /// la página de comprobaciones del commit.
    static func ciURL(of commit: [String: Any]?) -> URL? {
        guard let commit else { return nil }
        let nodes = ((commit["statusCheckRollup"] as? [String: Any])?["contexts"] as? [String: Any])?["nodes"]
            as? [[String: Any]] ?? []
        func link(_ node: [String: Any]) -> URL? { url(node["detailsUrl"]) ?? url(node["url"]) ?? url(node["targetUrl"]) }
        func failed(_ node: [String: Any]) -> Bool {
            if let conclusion = node["conclusion"] as? String { return failedConclusions.contains(conclusion.uppercased()) }
            if let state = node["state"] as? String { return ["FAILURE", "ERROR"].contains(state.uppercased()) }
            return false
        }
        func running(_ node: [String: Any]) -> Bool {
            if node["__typename"] as? String == "CheckRun" {
                return (node["status"] as? String)?.uppercased() != "COMPLETED"
            }
            return ["PENDING", "EXPECTED"].contains((node["state"] as? String)?.uppercased() ?? "")
        }
        if let node = nodes.first(where: failed), let found = link(node) { return found }
        if let node = nodes.first(where: running), let found = link(node) { return found }
        if let found = nodes.lazy.compactMap(link).first { return found }
        return url(commit["url"]).map { $0.appendingPathComponent("checks") }
    }

    static func repo(_ node: [String: Any]?) -> GitHubRepo? {
        guard let node, let name = node["nameWithOwner"] as? String, !name.isEmpty, let link = url(node["url"])
        else { return nil }
        let branch = node["defaultBranchRef"] as? [String: Any]
        let commit = branch?["target"] as? [String: Any]
        // Un repo vacío no tiene rama por defecto: no tiene CI que leer.
        let state: GitHubCI = node["defaultBranchRef"] is NSNull ? .none : ci(of: commit)
        return GitHubRepo(name: name, url: link, isPrivate: node["isPrivate"] as? Bool ?? true,
                          branch: branch?["name"] as? String, ci: state, ciURL: ciURL(of: commit),
                          pushed: date(node["pushedAt"]))
    }

    static func review(_ state: Any?) -> GitHubReview {
        guard let state = state as? String else { return .unknown }
        switch state.uppercased() {
        case "APPROVED": return .approved
        case "CHANGES_REQUESTED": return .changesRequested
        case "COMMENTED", "DISMISSED": return .commented
        case "PENDING": return .none
        default: return .unknown
        }
    }

    static func pr(_ node: [String: Any], role: GitHubPR.Role) -> GitHubPR? {
        // La búsqueda puede devolver nodos vacíos (lo que no es PR): fuera.
        guard let number = node["number"] as? Int, let link = url(node["url"]),
              let repository = node["repository"] as? [String: Any],
              let repoName = repository["nameWithOwner"] as? String else { return nil }
        let commits = (node["commits"] as? [String: Any])?["nodes"] as? [[String: Any]]
        let commit = commits?.last?["commit"] as? [String: Any]
        let reviews = node["reviews"] as? [String: Any]
        let lastNodes = reviews?["nodes"] as? [[String: Any]]
        let last: GitHubReview
        if let lastNodes { last = lastNodes.last.map { review($0["state"]) } ?? GitHubReview.none } else { last = .unknown }
        return GitHubPR(id: link.absoluteString, role: role, repo: repoName,
                        isPrivate: repository["isPrivate"] as? Bool ?? true, number: number,
                        title: (node["title"] as? String) ?? "#\(number)", url: link,
                        draft: node["isDraft"] as? Bool ?? false, updated: date(node["updatedAt"]),
                        author: (node["author"] as? [String: Any])?["login"] as? String,
                        ci: ci(of: commit), ciURL: ciURL(of: commit),
                        reviews: reviews?["totalCount"] as? Int, lastReview: last)
    }

    /// Lo que respondió `gh api graphql`. Nil si no hay `data.viewer`: entonces no se sabe nada y no se pinta nada.
    /// Un error parcial deja los campos que faltan en «no consta».
    static func parse(_ data: Data, now: Date) -> GitHubSnapshot? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let body = root["data"] as? [String: Any], let viewer = body["viewer"] as? [String: Any] else { return nil }
        func prs(_ key: String, _ role: GitHubPR.Role) -> (list: [GitHubPR], total: Int?, repos: [GitHubRepo]) {
            guard let search = body[key] as? [String: Any] else { return ([], nil, []) }
            let nodes = search["nodes"] as? [[String: Any]] ?? []
            let list = nodes.compactMap { pr($0, role: role) }
            let repos = nodes.compactMap { repo($0["repository"] as? [String: Any]) }
            return (list, search["issueCount"] as? Int, repos)
        }
        let mine = prs("mine", .mine)
        let review = prs("review", .review)
        let own = ((viewer["repositories"] as? [String: Any])?["nodes"] as? [[String: Any]] ?? []).compactMap { repo($0) }
        // Los repos con actividad reciente y, detrás, los de los PR abiertos de la persona; cada uno una vez.
        var seen = Set<String>()
        let repos = (own + mine.repos).filter { seen.insert($0.name).inserted }
        let rate = (body["rateLimit"] as? [String: Any]).flatMap { raw -> GitHubRate? in
            guard let remaining = raw["remaining"] as? Int else { return nil }
            return GitHubRate(remaining: remaining, limit: raw["limit"] as? Int, reset: date(raw["resetAt"]))
        }
        let complete = body["mine"] is [String: Any] && body["review"] is [String: Any]
            && viewer["repositories"] is [String: Any]
        return GitHubSnapshot(login: viewer["login"] as? String, mine: mine.list, review: review.list,
                              mineTotal: mine.total, reviewTotal: review.total, repos: repos, rate: rate, read: now,
                              complete: complete)
    }

    // MARK: Errores de `gh`

    /// Qué impidió leer, por el código de salida y lo que `gh` dijo en stderr (que nunca se enseña entero).
    static func problem(status: Int32, error: String) -> GitHubProblem {
        let text = error.lowercased()
        if status == 4 || text.contains("gh auth login") || text.contains("not logged in")
            || text.contains("authentication required") || text.contains("http 401") || text.contains("bad credentials") {
            return .noSession
        }
        if text.contains("rate limit") || text.contains("http 429") { return .rateLimited(until: nil) }
        let offline = ["error connecting", "dial tcp", "no such host", "could not resolve", "network is unreachable",
                       "i/o timeout", "tls handshake timeout", "connection refused", "context deadline exceeded",
                       "internet connection appears to be offline"]
        if offline.contains(where: { text.contains($0) }) { return .offline }
        return .unreadable
    }

    // MARK: Composición

    /// Todos los estados de CI que enseña la página.
    static func states(_ snapshot: GitHubSnapshot) -> [GitHubCI] {
        (snapshot.mine + snapshot.review).map(\.ci) + snapshot.repos.map(\.ci)
    }

    /// Rojo si algo está en rojo; en curso si algo corre; «no consta» si algo no se pudo leer; verde solo si todo lo
    /// que tiene CI está en verde (sin CI no cuenta ni a favor ni en contra).
    static func tone(_ snapshot: GitHubSnapshot) -> GitHubTone {
        let all = states(snapshot)
        if all.contains(.failure) { return .red }
        if all.contains(.pending) { return .pending }
        if all.contains(.unknown) || !snapshot.complete { return .unknown }
        return all.contains(.success) ? .green : .empty
    }

    static func tone(_ states: [GitHubCI]) -> GitHubTone {
        if states.contains(.failure) { return .red }
        if states.contains(.pending) { return .pending }
        if states.contains(.unknown) { return .unknown }
        return states.contains(.success) ? .green : .empty
    }

    /// Cuántos de cada estado, para las baldosas.
    static func count(_ states: [GitHubCI]) -> [GitHubCI: Int] {
        Dictionary(states.map { ($0, 1) }, uniquingKeysWith: +)
    }

    /// La lista de la página: primero lo rojo, luego lo que espera tu revisión, luego lo que corre, lo que no consta y
    /// el resto; dentro de cada tramo, lo más reciente arriba.
    static func ordered(_ snapshot: GitHubSnapshot) -> [GitHubPR] {
        var seen = Set<String>()
        let all = (snapshot.review + snapshot.mine).filter { seen.insert($0.id).inserted }
        func rank(_ pr: GitHubPR) -> Int {
            if pr.ci == .failure { return 0 }
            if pr.role == .review { return 1 }
            switch pr.ci {
            case .pending: return 2
            case .unknown: return 3
            default: return 4
            }
        }
        return all.sorted { a, b in
            let (ra, rb) = (rank(a), rank(b))
            if ra != rb { return ra < rb }
            return (a.updated ?? .distantPast) > (b.updated ?? .distantPast)
        }
    }

    /// Los repos, de lo rojo a lo verde, y por actividad dentro de cada estado.
    static func orderedRepos(_ snapshot: GitHubSnapshot) -> [GitHubRepo] {
        snapshot.repos.sorted { a, b in
            if a.ci.urgency != b.ci.urgency { return a.ci.urgency < b.ci.urgency }
            return (a.pushed ?? .distantPast) > (b.pushed ?? .distantPast)
        }
    }

    // MARK: Avisos

    /// Solo un estado conocido y no rojo que pasa a rojo; desde «no consta» no se avisa, porque no se sabe qué había.
    static func broke(_ before: GitHubCI, _ after: GitHubCI) -> Bool {
        after == .failure && (before == .success || before == .pending)
    }

    /// Los cambios entre dos lecturas que merecen aviso. La primera lectura (sin anterior) no avisa de nada.
    static func changes(from old: GitHubSnapshot?, to new: GitHubSnapshot) -> [GitHubChange] {
        guard let old else { return [] }
        var found: [GitHubChange] = []
        let before = Dictionary(old.mine.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        for pr in new.mine {
            guard let previous = before[pr.id] else { continue }
            if broke(previous.ci, pr.ci) {
                found.append(.broke(repo: pr.repo, number: pr.number, branch: nil, url: pr.ciURL ?? pr.url))
            }
            if let was = previous.reviews, let now = pr.reviews, now > was { found.append(.reviewed(pr)) }
        }
        let repos = Dictionary(old.repos.map { ($0.name, $0) }, uniquingKeysWith: { first, _ in first })
        for repo in new.repos {
            guard let previous = repos[repo.name], broke(previous.ci, repo.ci) else { continue }
            found.append(.broke(repo: repo.name, number: nil, branch: repo.branch, url: repo.ciURL ?? repo.actionsURL))
        }
        let asked = Set(old.review.map(\.id))
        for pr in new.review where !asked.contains(pr.id) { found.append(.reviewRequested(pr)) }
        return found.sorted { $0.priority < $1.priority }
    }

    // MARK: Ritmo

    enum Pace {
        /// Con la página a la vista.
        static let open: TimeInterval = 120
        /// Con la isla cerrada y alguna CI en curso.
        static let busy: TimeInterval = 180
        /// Con la isla cerrada y todo quieto: un latido para enterarse de un rojo nuevo.
        static let idle: TimeInterval = 900
        /// Al abrir la página no se vuelve a leer si la última lectura es más reciente que esto.
        static let fresh: TimeInterval = 60
        /// Por debajo de estos puntos de la cuota se espera al reinicio.
        static let reserve = 100
        /// Sin hora de reinicio conocida, tras un aviso de límite.
        static let limitedFallback: TimeInterval = 900
    }

    /// Cuándo volver a leer, en segundos desde `now`; nil es no leer hasta que se abra la página.
    static func nextDelay(pageShown: Bool, snapshot: GitHubSnapshot?, problem: GitHubProblem?, now: Date) -> TimeInterval? {
        if case .rateLimited(let until) = problem {
            return max(Pace.fresh, until.map { $0.timeIntervalSince(now) } ?? Pace.limitedFallback)
        }
        if let rate = snapshot?.rate, rate.remaining < Pace.reserve {
            let wait = rate.reset.map { $0.timeIntervalSince(now) } ?? Pace.limitedFallback
            if wait > 0 { return max(Pace.fresh, wait) }
        }
        switch problem {
        case .noGH, .noSession: return pageShown ? 300 : nil
        default: break
        }
        if pageShown { return Pace.open }
        if let snapshot, states(snapshot).contains(.pending) { return Pace.busy }
        return Pace.idle
    }

    /// Al abrir la página: leer ya solo si la última lectura no es reciente.
    static func refreshesOnOpen(lastRead: Date?, now: Date) -> Bool {
        guard let lastRead else { return true }
        return now.timeIntervalSince(lastRead) >= Pace.fresh
    }
}

// MARK: Textos

/// Los textos de la página, en castellano y en inglés (el resto de idiomas lee el inglés).
struct GitHubStrings: Equatable {
    let title: String
    let summary: String
    let mine: String
    let review: String
    let branches: String
    let allGreen: String
    let noData: String
    let noGH: String
    let noGHHint: String
    let noSession: String
    let noSessionHint: String
    let offline: String
    let rateLimited: String
    let unreadable: String
    let loading: String
    let empty: String
    let refresh: String
    let openPR: String
    let openRun: String
    let copyLink: String
    let draft: String
    let reviewChip: String
    let brokeTitle: String
    let requestedTitle: String
    let settingsHint: String

    static let es = GitHubStrings(
        title: "GitHub",
        summary: "Tus PR, los que esperan tu revisión y la CI, con tu sesión de gh",
        mine: "Tus PR", review: "Te esperan", branches: "Ramas principales",
        allGreen: "Todo en verde", noData: "No consta",
        noGH: "Falta gh", noGHHint: "Instala GitHub CLI (gh) para ver aquí tus PR y la CI.",
        noSession: "gh sin sesión", noSessionHint: "Abre una terminal y entra con «gh auth login».",
        offline: "Sin red", rateLimited: "Límite de GitHub: espero al reinicio", unreadable: "GitHub no respondió bien",
        loading: "Leyendo GitHub…", empty: "Sin PR abiertos",
        refresh: "Actualizar", openPR: "Abrir el PR", openRun: "Abrir la ejecución", copyLink: "Copiar enlace",
        draft: "Borrador", reviewChip: "Revisar",
        brokeTitle: "CI en rojo", requestedTitle: "Te piden revisión",
        settingsHint: "Lee con la sesión que ya tiene gh, sin guardar claves. Cada 2 min con la página abierta, "
            + "3 si algo corre y 15 en reposo. Nada sale del Mac salvo la consulta a GitHub.")

    static let en = GitHubStrings(
        title: "GitHub",
        summary: "Your PRs, reviews waiting on you and CI, through your gh session",
        mine: "Your PRs", review: "Waiting on you", branches: "Default branches",
        allGreen: "All green", noData: "Unknown",
        noGH: "gh is missing", noGHHint: "Install GitHub CLI (gh) to see your PRs and CI here.",
        noSession: "gh is signed out", noSessionHint: "Open a terminal and run “gh auth login”.",
        offline: "Offline", rateLimited: "GitHub rate limit: waiting for the reset", unreadable: "GitHub answered oddly",
        loading: "Reading GitHub…", empty: "No open PRs",
        refresh: "Refresh", openPR: "Open Pull Request", openRun: "Open Run", copyLink: "Copy Link",
        draft: "Draft", reviewChip: "Review",
        brokeTitle: "CI failed", requestedTitle: "Review requested",
        settingsHint: "Reads through the session gh already has, keeping no keys. Every 2 min while the page is open, "
            + "3 while something runs and 15 otherwise. Nothing leaves this Mac but the query to GitHub.")

    static func of(_ languageCode: String) -> GitHubStrings { languageCode.hasPrefix("es") ? .es : .en }

    func problem(_ problem: GitHubProblem) -> String {
        switch problem {
        case .noGH: return noGH
        case .noSession: return noSession
        case .offline: return offline
        case .rateLimited: return rateLimited
        case .unreadable: return unreadable
        }
    }

    func ci(_ ci: GitHubCI) -> String {
        let spanish = self == .es
        switch ci {
        case .success: return spanish ? "En verde" : "Passing"
        case .failure: return spanish ? "En rojo" : "Failing"
        case .pending: return spanish ? "En curso" : "Running"
        case .none: return spanish ? "Sin CI" : "No CI"
        case .unknown: return noData
        }
    }

    func review(_ review: GitHubReview) -> String {
        let spanish = self == .es
        switch review {
        case .approved: return spanish ? "Aprobado" : "Approved"
        case .changesRequested: return spanish ? "Piden cambios" : "Changes requested"
        case .commented: return spanish ? "Comentado" : "Commented"
        case .none: return spanish ? "Sin revisión" : "No review"
        case .unknown: return noData
        }
    }
}
