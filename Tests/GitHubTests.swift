// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 ElRaxy

import Foundation

/// La página de GitHub (fork VanguardIA): parseo del JSON de `gh api graphql` (fixtures con repos de ejemplo),
/// composición de estados, «no consta» nunca verde, errores de `gh`, ritmo y límite de GitHub, y avisos.
enum GitHubTests {
    static func run(_ suite: TestSuite) {
        let ahora = GitHubSupport.date("2026-12-13T10:00:00Z")!

        suite.run("github: todo verde") {
            guard let foto = cargar("todo-verde.json", ahora) else { return suite.expect(false, "todo-verde: nil") }
            suite.expect(foto.login == "alex-ejemplo", "login: \(String(describing: foto.login))")
            suite.expect(foto.mine.count == 2 && foto.mineTotal == 2 && foto.review.isEmpty && foto.reviewTotal == 0,
                         "PR: \(foto.mine.count)/\(String(describing: foto.mineTotal)), revisión \(foto.review.count)")
            suite.expect(foto.repos.map(\.name) == ["ejemplo/app", "ejemplo/web", "ejemplo/privado"],
                         "repos: \(foto.repos.map(\.name))")
            suite.expect(foto.repos.last?.ci == GitHubCI.none && foto.repos.last?.isPrivate == true,
                         "rollup null = sin CI, privado: \(String(describing: foto.repos.last))")
            suite.expect(GitHubSupport.tone(foto) == .green, "tono: \(GitHubSupport.tone(foto))")
            suite.expect(foto.mine.first { $0.number == 7 }?.lastReview == .approved
                         && foto.mine.first { $0.number == 7 }?.reviews == 1, "revisión del #7")
            suite.expect(foto.rate == GitHubRate(remaining: 4990, limit: 5000,
                                                 reset: GitHubSupport.date("2026-12-13T11:00:00Z")),
                         "cuota: \(String(describing: foto.rate))")
            suite.expect(foto.complete, "lectura completa")
        }

        suite.run("github: algo rojo") {
            guard let foto = cargar("algo-rojo.json", ahora) else { return suite.expect(false, "algo-rojo: nil") }
            suite.expect(GitHubSupport.tone(foto) == .red, "tono: \(GitHubSupport.tone(foto))")
            let orden = GitHubSupport.ordered(foto).map(\.number)
            suite.expect(orden == [13, 40, 14, 12], "orden rojo, te espera, en curso, resto: \(orden)")
            let rojo = foto.mine.first { $0.number == 13 }
            suite.expect(rojo?.ci == .failure
                         && rojo?.ciURL?.absoluteString == "https://github.com/ejemplo/app/actions/runs/104/job/904",
                         "el rojo abre la ejecución que falla: \(String(describing: rojo?.ciURL))")
            let curso = foto.mine.first { $0.number == 14 }
            suite.expect(curso?.ci == .pending && curso?.ciURL?.absoluteString.contains("/runs/105/") == true,
                         "en curso abre la que corre: \(String(describing: curso?.ciURL))")
            suite.expect(foto.review.first?.role == .review && foto.review.first?.author == "compi", "revisión pedida")
            // Los repos propios primero; el de un PR, una vez; el estado del repo propio gana al copiado en el PR.
            suite.expect(foto.repos.map(\.name) == ["ejemplo/app", "ejemplo/web", "ejemplo/otro"]
                         && foto.repos.first?.ci == .failure, "repos: \(foto.repos.map { "\($0.name) \($0.ci)" })")
            suite.expect(GitHubSupport.orderedRepos(foto).first?.name == "ejemplo/app", "repo rojo arriba")
            let cuenta = GitHubSupport.count(GitHubSupport.states(foto))
            suite.expect(cuenta[.failure] == 2 && cuenta[.pending] == 2, "recuento: \(cuenta)")
        }

        suite.run("github: no consta nunca es verde") {
            suite.expect(GitHubSupport.ci(of: nil) == .unknown, "sin commit")
            suite.expect(GitHubSupport.ci(of: ["oid": "x"]) == .unknown, "sin la clave del estado")
            suite.expect(GitHubSupport.ci(of: ["statusCheckRollup": NSNull()]) == GitHubCI.none, "null = sin CI")
            suite.expect(GitHubSupport.ci(of: ["statusCheckRollup": ["state": "NEUTRAL"]]) == .unknown, "estado raro")
            suite.expect(GitHubSupport.ci(of: ["statusCheckRollup": "SUCCESS"]) == .unknown, "forma rara")
            suite.expect(GitHubCI.allCases.filter(\.isGreen) == [.success], "solo success es verde")
            suite.expect(GitHubSupport.tone([.success, .unknown]) == .unknown, "verde + no consta")
            suite.expect(GitHubSupport.tone([GitHubCI.none]) == .empty, "sin CI no es verde")
            suite.expect(GitHubSupport.tone([]) == .empty, "nada no es verde")

            guard let foto = cargar("no-consta.json", ahora) else { return suite.expect(false, "no-consta: nil") }
            suite.expect(foto.mine.map(\.number) == [21, 22], "el nodo vacío se descarta: \(foto.mine.map(\.number))")
            suite.expect(foto.mine.allSatisfy { $0.ci == .unknown }, "PR sin estado: \(foto.mine.map(\.ci))")
            suite.expect(foto.mine.last?.reviews == nil && foto.mine.last?.lastReview == .unknown
                         && foto.mine.last?.draft == true, "revisión sin leer = no consta")
            suite.expect(foto.repos.prefix(2).allSatisfy { $0.ci == .unknown }, "repos: \(foto.repos.map(\.ci))")
            suite.expect(GitHubSupport.tone(foto) == .unknown, "tono con no consta: \(GitHubSupport.tone(foto))")

            // Un error parcial con solo los repos (en verde) no da la página por verde.
            guard let parcial = cargar("error-parcial.json", ahora) else { return suite.expect(false, "parcial: nil") }
            suite.expect(!parcial.complete && parcial.mineTotal == nil && parcial.reviewTotal == nil && parcial.rate == nil,
                         "parcial: totales y cuota no constan")
            suite.expect(parcial.repos.map(\.ci) == [.success] && GitHubSupport.tone(parcial) == .unknown,
                         "parcial no es verde: \(GitHubSupport.tone(parcial))")

            suite.expect(cargar("sin-data.json", ahora) == nil, "sin data.viewer no hay foto")
            suite.expect(GitHubSupport.parse(Data("no es json".utf8), now: ahora) == nil, "basura")
        }

        suite.run("github: errores de gh") {
            let casos: [(Int32, String, GitHubProblem)] = [
                (4, "", .noSession),
                (1, "To get started with GitHub CLI, please run:  gh auth login", .noSession),
                (1, "HTTP 401: Bad credentials (https://api.github.com/graphql)", .noSession),
                (1, "error connecting to api.github.com", .offline),
                (1, "Post \"https://api.github.com/graphql\": dial tcp: lookup api.github.com: no such host", .offline),
                (1, "GraphQL: API rate limit exceeded for user ID 1.", .rateLimited(until: nil)),
                (1, "HTTP 429: Too Many Requests", .rateLimited(until: nil)),
                (1, "algo que no se entiende", .unreadable),
            ]
            for (estado, texto, esperado) in casos {
                let visto = GitHubSupport.problem(status: estado, error: texto)
                suite.expect(visto == esperado, "«\(texto)» (\(estado)): \(visto), esperaba \(esperado)")
            }
            let casa = URL(fileURLWithPath: "/Users/ejemplo")
            suite.expect(GitHubSupport.locate(path: "/usr/bin:/bin", home: casa, isExecutable: { _ in false }) == nil,
                         "sin gh: nil")
            suite.expect(GitHubSupport.locate(path: "/usr/bin", home: casa,
                                              isExecutable: { $0 == "/opt/homebrew/bin/gh" }) == "/opt/homebrew/bin/gh",
                         "gh de Homebrew fuera del PATH de la app")
            suite.expect(GitHubSupport.locate(path: "/x/bin:/opt/homebrew/bin", home: casa,
                                              isExecutable: { $0.hasSuffix("/gh") }) == "/x/bin/gh",
                         "el PATH manda")
        }

        suite.run("github: solo lectura") {
            suite.expect(GitHubSupport.isReadOnly(GitHubSupport.query), "la consulta es de lectura")
            suite.expect(!GitHubSupport.isReadOnly("mutation { addStar(input: {}) { clientMutationId } }"), "mutation")
            suite.expect(!GitHubSupport.isReadOnly("query { a } mutation { b }"), "mutation escondida")
            let argumentos = GitHubSupport.arguments
            suite.expect(Array(argumentos.prefix(3)) == ["api", "graphql", "-f"] && argumentos.count == 4
                         && argumentos[3].hasPrefix("query=query"), "argumentos: \(argumentos.prefix(3))")
            suite.expect(!argumentos.contains { ["-X", "--method", "--input", "-H", "--header"].contains($0) },
                         "sin método, cuerpo ni cabeceras añadidas")
        }

        suite.run("github: ritmo y límite") {
            let rojo = cargar("algo-rojo.json", ahora)
            let verde = cargar("todo-verde.json", ahora)
            // Quedan 60 puntos (< 100): se espera al reinicio de las 10:10.
            suite.expect(GitHubSupport.nextDelay(pageShown: true, snapshot: rojo, problem: nil, now: ahora) == 600,
                         "cuota baja: espera al reinicio")
            suite.expect(GitHubSupport.nextDelay(pageShown: false, snapshot: verde, problem: nil, now: ahora) == 900,
                         "reposo: 15 min")
            suite.expect(GitHubSupport.nextDelay(pageShown: true, snapshot: verde, problem: nil, now: ahora) == 120,
                         "página abierta: 2 min")
            suite.expect(GitHubSupport.nextDelay(pageShown: false, snapshot: corriendo(verde!), problem: nil, now: ahora) == 180,
                         "algo en curso: 3 min")
            let hasta = ahora.addingTimeInterval(1200)
            suite.expect(GitHubSupport.nextDelay(pageShown: true, snapshot: verde, problem: .rateLimited(until: hasta),
                                                 now: ahora) == 1200, "límite con hora")
            suite.expect(GitHubSupport.nextDelay(pageShown: true, snapshot: nil, problem: .rateLimited(until: nil),
                                                 now: ahora) == 900, "límite sin hora")
            suite.expect(GitHubSupport.nextDelay(pageShown: false, snapshot: nil, problem: .noSession, now: ahora) == nil,
                         "sin sesión y cerrada: no se lee")
            suite.expect(GitHubSupport.nextDelay(pageShown: true, snapshot: nil, problem: .noGH, now: ahora) == 300,
                         "sin gh y abierta: 5 min")
            suite.expect(GitHubSupport.nextDelay(pageShown: false, snapshot: verde, problem: .offline, now: ahora) == 900,
                         "sin red: el latido")
            suite.expect(!GitHubSupport.refreshesOnOpen(lastRead: ahora.addingTimeInterval(-30), now: ahora)
                         && GitHubSupport.refreshesOnOpen(lastRead: ahora.addingTimeInterval(-61), now: ahora)
                         && GitHubSupport.refreshesOnOpen(lastRead: nil, now: ahora), "abrir no martillea")
        }

        suite.run("github: avisos") {
            guard let verde = cargar("todo-verde.json", ahora), let rojo = cargar("algo-rojo.json", ahora) else {
                return suite.expect(false, "fixtures nil")
            }
            suite.expect(GitHubSupport.changes(from: nil, to: rojo).isEmpty, "la primera lectura no avisa")
            suite.expect(GitHubSupport.changes(from: rojo, to: rojo).isEmpty, "sin cambios, sin aviso")
            let cambios = GitHubSupport.changes(from: verde, to: rojo)
            // app: verde → rojo (repo); el #13 no estaba antes; el #40 es una revisión pedida nueva.
            suite.expect(cambios.count == 2, "cambios: \(cambios)")
            if case .broke(let repo, let numero, let rama, let url) = cambios.first {
                suite.expect(repo == "ejemplo/app" && numero == nil && rama == "main"
                             && url.absoluteString.contains("/runs/102/"), "rojo del repo: \(repo) \(url)")
                suite.expect(cambios.first?.line == "app · main" && cambios.last?.line == "web #40",
                             "líneas cortas del aviso: \(cambios.map(\.line))")
            } else {
                suite.expect(false, "el primero es el rojo: \(String(describing: cambios.first))")
            }
            suite.expect(pedida(cambios.last) == 40, "revisión pedida: \(String(describing: cambios.last))")
            suite.expect(GitHubSupport.broke(.success, .failure) && GitHubSupport.broke(.pending, .failure),
                         "verde o en curso → rojo avisa")
            suite.expect(!GitHubSupport.broke(.unknown, .failure) && !GitHubSupport.broke(GitHubCI.none, .failure)
                         && !GitHubSupport.broke(.failure, .failure), "desde no consta, sin CI o rojo no avisa")
            // Una revisión nueva en un PR propio.
            let revisado = con(verde, numero: 12) { pr in
                GitHubPR(id: pr.id, role: pr.role, repo: pr.repo, isPrivate: pr.isPrivate, number: pr.number,
                         title: pr.title, url: pr.url, draft: pr.draft, updated: pr.updated, author: pr.author,
                         ci: pr.ci, ciURL: pr.ciURL, reviews: 1, lastReview: .changesRequested)
            }
            let revision = GitHubSupport.changes(from: verde, to: revisado)
            suite.expect(revision.count == 1 && revisada(revision.first) == 12, "revisión nueva: \(revision)")
        }
    }

    private static func pedida(_ cambio: GitHubChange?) -> Int? {
        if case .reviewRequested(let pr)? = cambio { return pr.number }
        return nil
    }

    private static func revisada(_ cambio: GitHubChange?) -> Int? {
        if case .reviewed(let pr)? = cambio { return pr.number }
        return nil
    }

    private static func cargar(_ fichero: String, _ ahora: Date) -> GitHubSnapshot? {
        guard let datos = try? Data(contentsOf: URL(fileURLWithPath: "Tests/Fixtures/github/\(fichero)")) else { return nil }
        return GitHubSupport.parse(datos, now: ahora)
    }

    private static func con(_ foto: GitHubSnapshot, numero: Int, _ cambio: (GitHubPR) -> GitHubPR) -> GitHubSnapshot {
        GitHubSnapshot(login: foto.login, mine: foto.mine.map { $0.number == numero ? cambio($0) : $0 }, review: foto.review,
                       mineTotal: foto.mineTotal, reviewTotal: foto.reviewTotal, repos: foto.repos, rate: foto.rate,
                       read: foto.read, complete: foto.complete)
    }

    /// La misma foto con su primer repo en curso.
    private static func corriendo(_ foto: GitHubSnapshot) -> GitHubSnapshot {
        let repos = foto.repos.enumerated().map { indice, repo in
            indice > 0 ? repo : GitHubRepo(name: repo.name, url: repo.url, isPrivate: repo.isPrivate, branch: repo.branch,
                                           ci: .pending, ciURL: repo.ciURL, pushed: repo.pushed)
        }
        return GitHubSnapshot(login: foto.login, mine: foto.mine, review: foto.review, mineTotal: foto.mineTotal,
                              reviewTotal: foto.reviewTotal, repos: repos, rate: foto.rate, read: foto.read,
                              complete: foto.complete)
    }
}
