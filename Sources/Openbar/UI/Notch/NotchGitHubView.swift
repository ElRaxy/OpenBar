// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 ElRaxy

import AppKit
import SwiftUI

/// La forma y el color de cada estado, iguales en la página y en el aviso de la isla cerrada. Cada estado lleva su
/// forma además del color: palomita en círculo, aspa en octógono, medio círculo, interrogación y raya.
enum NotchGitHubStyle {
    static func symbol(_ ci: GitHubCI) -> String {
        switch ci {
        case .success: "checkmark.circle.fill"
        case .failure: "xmark.octagon.fill"
        case .pending: "circle.lefthalf.filled"
        case .unknown: "questionmark.circle"
        case .none: "minus.circle"
        }
    }

    /// Los mismos verde, coral y azul que los avisos de la isla (`IslandNoticeStyle`); gris para lo que no consta.
    static func rgb(_ ci: GitHubCI) -> NotchArtworkTint {
        switch ci {
        case .success: NotchArtworkTint(red: 0.36, green: 0.84, blue: 0.52)
        case .failure: NotchArtworkTint(red: 1.0, green: 0.46, blue: 0.42)
        case .pending: NotchArtworkTint(red: 0.42, green: 0.64, blue: 1.0)
        case .unknown: NotchArtworkTint(red: 0.62, green: 0.62, blue: 0.66)
        case .none: NotchArtworkTint(red: 0.46, green: 0.46, blue: 0.5)
        }
    }

    static func color(_ ci: GitHubCI) -> Color { rgb(ci).color }

    static func tone(_ tone: GitHubTone) -> GitHubCI {
        switch tone {
        case .green: .success
        case .red: .failure
        case .pending: .pending
        case .unknown: .unknown
        case .empty: .none
        }
    }

    /// Lo que espera a la persona va en el ámbar de las sesiones que esperan.
    static let waitingSymbol = "eye.circle.fill"
    static let waitingRGB = NotchArtworkTint(red: 1.0, green: 0.78, blue: 0.28)
    static var waiting: Color { waitingRGB.color }

    static func reviewSymbol(_ review: GitHubReview) -> String {
        switch review {
        case .approved: "checkmark.bubble.fill"
        case .changesRequested: "exclamationmark.bubble.fill"
        default: "text.bubble.fill"
        }
    }

    static func reviewRGB(_ review: GitHubReview) -> NotchArtworkTint {
        switch review {
        case .approved: rgb(.success)
        case .changesRequested: rgb(.failure)
        default: NotchArtworkTint(red: 0.8, green: 0.8, blue: 0.84)
        }
    }
}

/// La página de GitHub: tres baldosas grandes (tus PR, los que te esperan y las ramas principales) y, debajo, la
/// lista que manda: lo rojo arriba, luego lo que espera tu revisión, luego lo que corre. Un clic abre el PR; el
/// círculo de estado abre la ejecución.
struct NotchGitHubView: View {
    let size: CGSize
    @ObservedObject private var github = NotchGitHubService.shared
    @ObservedObject private var l10n = L10n.shared

    var body: some View {
        NotchGitHubPage(snapshot: github.snapshot, problem: github.problem, refreshing: github.refreshing,
                        text: GitHubStrings.of(l10n.language.rawValue), now: nil, size: size)
            .environment(\.locale, l10n.language.formattingLocale())
            .onAppear { github.pageAppeared() }
            .onDisappear { github.pageDisappeared() }
    }
}

/// La página sin servicio, para la isla y para los renders: todo entra por parámetros.
struct NotchGitHubPage: View {
    let snapshot: GitHubSnapshot?
    let problem: GitHubProblem?
    let refreshing: Bool
    let text: GitHubStrings
    /// Fija el reloj en los renders; nil es la hora de verdad.
    let now: Date?
    let size: CGSize

    static let tileHeight: CGFloat = 86
    static let gap: CGFloat = 12

    var body: some View {
        Group {
            if let snapshot {
                content(snapshot)
            } else if let problem {
                empty(problem)
            } else {
                loading
            }
        }
        .frame(width: size.width, height: size.height, alignment: .top)
    }

    // MARK: Con datos

    private func content(_ snapshot: GitHubSnapshot) -> some View {
        let reference = now ?? Date()
        let rows = GitHubSupport.ordered(snapshot)
        let repos = GitHubSupport.orderedRepos(snapshot)
        return VStack(spacing: Self.gap) {
            HStack(spacing: 10) {
                NotchGitHubTile(label: text.mine, value: snapshot.mineTotal.map(String.init) ?? "–",
                                states: snapshot.mine.map(\.ci), accent: nil, text: text) {
                    NotchGitHubService.shared.open(URL(string: "https://github.com/pulls")!)
                }
                NotchGitHubTile(label: text.review, value: snapshot.reviewTotal.map(String.init) ?? "–",
                                states: snapshot.review.map(\.ci),
                                accent: (snapshot.reviewTotal ?? 0) > 0 ? NotchGitHubStyle.waiting : nil, text: text) {
                    NotchGitHubService.shared.open(URL(string: "https://github.com/pulls/review-requested")!)
                }
                NotchGitHubBranchesTile(repos: repos, text: text)
            }
            .frame(height: Self.tileHeight)
            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 8) {
                    if rows.isEmpty {
                        Text(text.empty)
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(.white.opacity(0.55))
                            .frame(maxWidth: .infinity, minHeight: 46)
                    }
                    ForEach(rows) { pr in
                        NotchGitHubPRRow(pr: pr, now: reference, text: text)
                    }
                    if !repos.isEmpty {
                        Text(text.branches)
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(.white.opacity(0.5))
                            .padding(.top, 8)
                            .padding(.leading, 4)
                        ForEach(repos) { repo in
                            NotchGitHubRepoRow(repo: repo, now: reference, text: text)
                        }
                    }
                }
                .padding(.bottom, 4)
            }
        }
    }

    // MARK: Sin datos

    private var loading: some View {
        VStack(spacing: Self.gap) {
            HStack(spacing: 10) {
                ForEach(0..<3, id: \.self) { _ in
                    RoundedRectangle(cornerRadius: 18, style: .continuous).fill(.white.opacity(0.05))
                }
            }
            .frame(height: Self.tileHeight)
            ForEach(0..<3, id: \.self) { _ in
                RoundedRectangle(cornerRadius: 14, style: .continuous).fill(.white.opacity(0.04)).frame(height: 46)
            }
        }
        .overlay {
            Text(text.loading)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.white.opacity(0.6))
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(text.loading)
    }

    private func empty(_ problem: GitHubProblem) -> some View {
        let hint: String? = switch problem {
        case .noGH: text.noGHHint
        case .noSession: text.noSessionHint
        default: nil
        }
        return HStack(spacing: 16) {
            Image(systemName: problem == .offline ? "wifi.slash" : "chevron.left.forwardslash.chevron.right")
                .font(.system(size: 26, weight: .light))
                .foregroundStyle(.white.opacity(0.6))
                .frame(width: 64, height: 64)
                .background(.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 6) {
                Text(text.problem(problem)).font(.system(size: 17, weight: .semibold))
                if let hint {
                    Text(hint).font(.system(size: 12)).foregroundStyle(.white.opacity(0.65))
                        .fixedSize(horizontal: false, vertical: true)
                }
                switch problem {
                case .noGH:
                    NotchPillButton(title: text == .es ? "Abrir cli.github.com" : "Open cli.github.com", prominent: true) {
                        NotchGitHubService.shared.open(URL(string: "https://cli.github.com")!)
                    }
                case .noSession:
                    NotchPillButton(title: text == .es ? "Copiar «gh auth login»" : "Copy “gh auth login”",
                                    prominent: true) {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString("gh auth login", forType: .string)
                    }
                default:
                    NotchPillButton(title: text.refresh, prominent: true) { NotchGitHubService.shared.refresh() }
                        .disabled(refreshing)
                }
            }
            .frame(maxWidth: 300, alignment: .leading)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

// MARK: Baldosas

/// Una baldosa de cifra grande: la etiqueta arriba, la cifra en grande y una fila de circulitos, uno por PR.
struct NotchGitHubTile: View {
    let label: String
    let value: String
    let states: [GitHubCI]
    /// El ámbar de «te esperan» cuando hay alguno.
    let accent: Color?
    let text: GitHubStrings
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 5) {
                    if let accent {
                        Image(systemName: NotchGitHubStyle.waitingSymbol)
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(accent)
                    }
                    Text(label)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(accent ?? .white.opacity(0.6))
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
                Text(verbatim: value)
                    .font(.system(size: 30, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(.white)
                Spacer(minLength: 0)
                NotchGitHubDots(states: states)
            }
            .padding(12)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .background(.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay {
                if accent != nil {
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .strokeBorder(NotchGitHubStyle.waiting.opacity(0.35), lineWidth: 1)
                }
            }
            .contentShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        }
        .buttonStyle(NotchButtonStyle(cornerRadius: 18))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(label): \(value). \(NotchGitHubDots.reading(states, text: text))")
    }
}

/// La baldosa de las ramas principales: un aro con la parte en verde y, al lado, «6/8» y lo que falla.
struct NotchGitHubBranchesTile: View {
    let repos: [GitHubRepo]
    let text: GitHubStrings

    var body: some View {
        let states = repos.map(\.ci)
        let tone = GitHubSupport.tone(states)
        let counted = states.filter { $0 != GitHubCI.none }
        let green = counted.filter(\.isGreen).count
        let firstRed = repos.first { $0.ci == .failure }
        Button {
            if let firstRed { NotchGitHubService.shared.open(firstRed.ciURL ?? firstRed.actionsURL) }
            else if let first = repos.first { NotchGitHubService.shared.open(first.actionsURL) }
        } label: {
            VStack(alignment: .leading, spacing: 0) {
                Text(text.branches)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.white.opacity(0.6))
                    .lineLimit(1)
                Spacer(minLength: 0)
                HStack(spacing: 10) {
                    NotchAgentRing(value: counted.isEmpty ? 0 : Double(green) / Double(counted.count),
                                   tint: NotchGitHubStyle.color(NotchGitHubStyle.tone(tone)), lineWidth: 3.5)
                        .frame(width: 30, height: 30)
                        .overlay {
                            Image(systemName: NotchGitHubStyle.symbol(NotchGitHubStyle.tone(tone)))
                                .font(.system(size: 12, weight: .bold))
                                .foregroundStyle(NotchGitHubStyle.color(NotchGitHubStyle.tone(tone)))
                        }
                    Text(verbatim: counted.isEmpty ? "–" : "\(green)/\(counted.count)")
                        .font(.system(size: 26, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(.white)
                }
                Spacer(minLength: 0)
                Text(summary(states))
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(tone == .red ? NotchGitHubStyle.color(.failure) : .white.opacity(0.55))
                    .lineLimit(1)
            }
            .padding(12)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .background(.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        }
        .buttonStyle(NotchButtonStyle(cornerRadius: 18))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(text.branches): \(summary(states))")
    }

    /// «Todo en verde», «1 en rojo · 1 en curso» o «2 no consta»: lo que no está en verde, por orden de gravedad.
    private func summary(_ states: [GitHubCI]) -> String {
        let counts = GitHubSupport.count(states)
        let parts = [GitHubCI.failure, .pending, .unknown].compactMap { ci -> String? in
            guard let n = counts[ci], n > 0 else { return nil }
            return "\(n) \(text.ci(ci).lowercased())"
        }
        if !parts.isEmpty { return parts.joined(separator: " · ") }
        return counts[.success, default: 0] > 0 ? text.allGreen : text.ci(.none)
    }
}

/// Los circulitos: uno por elemento, con su forma y su color; si no caben, «+N».
struct NotchGitHubDots: View {
    let states: [GitHubCI]
    static let maximum = 7

    var body: some View {
        let shown = states.sorted { $0.urgency < $1.urgency }.prefix(Self.maximum)
        HStack(spacing: 3) {
            ForEach(Array(shown.enumerated()), id: \.offset) { _, ci in
                Image(systemName: NotchGitHubStyle.symbol(ci))
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(NotchGitHubStyle.color(ci))
            }
            if states.count > Self.maximum {
                Text(verbatim: "+\(states.count - Self.maximum)")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.55))
                    .fixedSize()
            }
        }
        .frame(height: 12)
    }

    static func reading(_ states: [GitHubCI], text: GitHubStrings) -> String {
        let counts = GitHubSupport.count(states)
        return GitHubCI.allCases.sorted { $0.urgency < $1.urgency }.compactMap { ci -> String? in
            guard let n = counts[ci], n > 0 else { return nil }
            return "\(n) \(text.ci(ci).lowercased())"
        }.joined(separator: ", ")
    }
}

// MARK: Filas

/// El círculo de estado de una fila; pulsarlo abre la ejecución.
struct NotchGitHubStateButton: View {
    let ci: GitHubCI
    let url: URL?
    let text: GitHubStrings

    var body: some View {
        Button { if let url { NotchGitHubService.shared.open(url) } } label: {
            Image(systemName: NotchGitHubStyle.symbol(ci))
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(NotchGitHubStyle.color(ci))
                .frame(width: 28, height: 28)
                .contentShape(Circle())
        }
        .buttonStyle(NotchButtonStyle(cornerRadius: 14))
        .disabled(url == nil)
        .help(url == nil ? text.ci(ci) : "\(text.ci(ci)) · \(text.openRun)")
        .accessibilityLabel(text.ci(ci))
    }
}

struct NotchGitHubPRRow: View {
    let pr: GitHubPR
    let now: Date
    let text: GitHubStrings
    @State private var hovering = false

    var body: some View {
        HStack(spacing: 8) {
            NotchGitHubStateButton(ci: pr.ci, url: pr.ciURL, text: text)
            Button { NotchGitHubService.shared.open(pr.url) } label: {
                HStack(spacing: 8) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(pr.title)
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(.white.opacity(pr.draft ? 0.62 : 1))
                            .lineLimit(1)
                            .truncationMode(.tail)
                        NotchGitHubByline(repo: pr.repo, isPrivate: pr.isPrivate, extra: "#\(pr.number)",
                                          date: pr.updated, now: now)
                    }
                    Spacer(minLength: 4)
                    chip
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .padding(.leading, 6)
        .padding(.trailing, 10)
        .frame(height: 46)
        .background(.white.opacity(hovering ? 0.1 : 0.06), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay {
            if pr.ci == .failure {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(NotchGitHubStyle.color(.failure).opacity(0.45), lineWidth: 1)
            } else if pr.role == .review {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(NotchGitHubStyle.waiting.opacity(0.4), lineWidth: 1)
            }
        }
        .onHover { hovering = $0 }
        .help(pr.url.absoluteString)
        .contextMenu {
            Button(text.openPR) { NotchGitHubService.shared.open(pr.url) }
            if let run = pr.ciURL { Button(text.openRun) { NotchGitHubService.shared.open(run) } }
            Divider()
            Button(text.copyLink) { NotchGitHubService.shared.copy(pr.url) }
        }
        .accessibilityElement(children: .combine)
    }

    /// Una sola etiqueta: «Revisar» si te espera, si no la última revisión o «Borrador».
    @ViewBuilder private var chip: some View {
        if pr.role == .review {
            NotchGitHubChip(title: text.reviewChip, symbol: NotchGitHubStyle.waitingSymbol, tint: NotchGitHubStyle.waiting)
        } else if pr.lastReview == .approved || pr.lastReview == .changesRequested {
            NotchGitHubChip(title: text.review(pr.lastReview), symbol: NotchGitHubStyle.reviewSymbol(pr.lastReview),
                            tint: NotchGitHubStyle.reviewRGB(pr.lastReview).color)
        } else if pr.draft {
            NotchGitHubChip(title: text.draft, symbol: nil, tint: .white.opacity(0.55))
        }
    }
}

struct NotchGitHubRepoRow: View {
    let repo: GitHubRepo
    let now: Date
    let text: GitHubStrings

    var body: some View {
        HStack(spacing: 8) {
            NotchGitHubStateButton(ci: repo.ci, url: repo.ciURL ?? repo.actionsURL, text: text)
            Button { NotchGitHubService.shared.open(repo.ciURL ?? repo.actionsURL) } label: {
                HStack(spacing: 8) {
                    NotchGitHubByline(repo: repo.name, isPrivate: repo.isPrivate, extra: repo.branch, date: repo.pushed,
                                      now: now, prominent: true)
                    Spacer(minLength: 4)
                    Text(text.ci(repo.ci))
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(repo.ci == GitHubCI.none || repo.ci == .unknown ? .white.opacity(0.5)
                                         : NotchGitHubStyle.color(repo.ci))
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .padding(.leading, 6)
        .padding(.trailing, 10)
        .frame(height: 34)
        .background(.white.opacity(0.04), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .contextMenu {
            Button(text.openRun) { NotchGitHubService.shared.open(repo.ciURL ?? repo.actionsURL) }
            Button(text.copyLink) { NotchGitHubService.shared.copy(repo.url) }
        }
        .accessibilityElement(children: .combine)
    }
}

/// «owner/repo · #12 · hace 2 h», con un candado si es privado.
struct NotchGitHubByline: View {
    let repo: String
    let isPrivate: Bool
    let extra: String?
    let date: Date?
    let now: Date
    var prominent = false

    var body: some View {
        HStack(spacing: 4) {
            if isPrivate {
                Image(systemName: "lock.fill").font(.system(size: 8, weight: .semibold)).accessibilityHidden(true)
            }
            Text(verbatim: repo).lineLimit(1).truncationMode(.middle)
            if let extra, !extra.isEmpty { Text(verbatim: "· \(extra)").lineLimit(1).fixedSize() }
            if let date {
                Text(verbatim: "·")
                Text(min(date, now), format: .relative(presentation: .numeric, unitsStyle: .abbreviated))
                    .lineLimit(1).fixedSize()
            }
        }
        .font(.system(size: prominent ? 12 : 10.5, weight: prominent ? .medium : .regular))
        .foregroundStyle(.white.opacity(prominent ? 0.85 : 0.5))
    }
}

struct NotchGitHubChip: View {
    let title: String
    let symbol: String?
    let tint: Color

    var body: some View {
        HStack(spacing: 3) {
            if let symbol { Image(systemName: symbol).font(.system(size: 9, weight: .bold)) }
            Text(title)
        }
        .font(.system(size: 10.5, weight: .semibold))
        .foregroundStyle(tint)
        .lineLimit(1)
        .padding(.horizontal, 7)
        .padding(.vertical, 3)
        .background(tint.opacity(0.14), in: Capsule(style: .continuous))
        .fixedSize()
    }
}

// MARK: Banda y ajustes

/// La banda de la página: cuándo se leyó (o qué falla) y actualizar.
struct NotchGitHubActions: View {
    @ObservedObject private var github = NotchGitHubService.shared
    @ObservedObject private var l10n = L10n.shared

    var body: some View {
        let text = GitHubStrings.of(l10n.language.rawValue)
        HStack(spacing: 4) {
            if let problem = github.problem, github.snapshot != nil {
                Label(text.problem(problem), systemImage: problem == .offline ? "wifi.slash" : "exclamationmark.triangle")
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(NotchGitHubStyle.waiting)
                    .lineLimit(1)
            } else if let read = github.snapshot?.read {
                TimelineView(.everyMinute) { context in
                    Text(min(read, context.date), format: .relative(presentation: .numeric, unitsStyle: .abbreviated))
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(.white.opacity(0.5))
                        .lineLimit(1)
                }
            }
            if github.refreshing {
                ProgressView().controlSize(.mini).frame(width: 28, height: 28)
            } else {
                NotchIconButton(symbol: "arrow.clockwise", title: text.refresh) { github.refresh() }
            }
        }
        .environment(\.locale, l10n.language.formattingLocale())
    }
}

/// Ajustes › Isla › GitHub: qué lee y cada cuánto.
struct NotchGitHubSettings: View {
    @ObservedObject private var l10n = L10n.shared

    var body: some View {
        Text(GitHubStrings.of(l10n.language.rawValue).settingsHint)
            .font(.callout)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }
}
