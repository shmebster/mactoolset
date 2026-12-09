import SwiftUI

/// Оборот панели для «Сетевых папок»: список папок с состоянием, добавление и действие при недоступности.
struct NetworkSharesOptions: View {
    private let model = NetworkShares.shared
    private let vpn = WireGuard.shared

    @State private var input = ""
    @State private var newProfile: String?
    @State private var isInvalid = false

    private var tint: Color { Tool.networkShares.tint }

    private var vpnProfiles: [String] {
        vpn.isEnabled ? vpn.profiles.map(\.name) : []
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if model.shares.isEmpty {
                Text("Добавьте сетевую папку. Пока переключатель включён, Mac Toolbox подключает её раз в минуту и после сна; пароль берётся из связки ключей.")
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                VStack(spacing: 6) {
                    ForEach(model.shares) { share in
                        ShareRow(share: share, state: model.state(of: share), tint: tint, vpnProfiles: vpnProfiles)
                    }
                }
                .onAppear { model.refreshMountStates() }
            }

            suggestions

            addForm

            HStack {
                if let lastCheck = model.lastCheck {
                    Text("Проверено \(lastCheck.formatted(date: .omitted, time: .shortened))")
                        .foregroundStyle(.secondary)
                        .font(.system(size: 11))
                }
                Spacer()
                Button(model.isChecking ? String(localized: "Проверка…") : String(localized: "Проверить сейчас")) {
                    model.checkNow()
                }
                .disabled(model.isChecking || model.shares.isEmpty)
            }
        }
    }

    /// Уже смонтированные сетевые папки, которых нет в списке.
    @ViewBuilder
    private var suggestions: some View {
        let mounted = model.mountedSuggestions()
        if !mounted.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                SectionCaption(String(localized: "Уже подключены — добавить?"))
                FlowChips(items: mounted) { share in
                    Button {
                        model.add(NetworkShare(url: share.url, wireGuardProfile: newProfile))
                    } label: {
                        Text("+ \(share.displayName)")
                            .padding(.horizontal, 8)
                    }
                    .buttonStyle(ChipStyle(tint: tint, isActive: false, isDefault: false))
                    .fixedSize()
                    .help(share.url)
                }
            }
        }
    }

    private var addForm: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                TextField("smb://сервер/папка", text: $input)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit(add)
                    .onChange(of: input) { isInvalid = false }
                Button("Добавить", action: add)
                    .disabled(input.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            if !vpnProfiles.isEmpty {
                Picker("Если сервер не отвечает:", selection: $newProfile) {
                    Text("ничего не делать").tag(String?.none)
                    ForEach(vpnProfiles, id: \.self) { name in
                        Text("поднять WireGuard \(name)").tag(Optional(name))
                    }
                }
                .font(.system(size: 11))
            }
            if isInvalid {
                Text("Нужен адрес вида smb://сервер/папка, afp://… или nfs://…")
                    .foregroundStyle(.red)
                    .font(.system(size: 11))
            }
        }
    }

    private func add() {
        if model.add(input, wireGuardProfile: newProfile) {
            input = ""
        } else {
            isInvalid = true
        }
    }
}

/// Чипы, переносящиеся на новую строку.
private struct FlowChips<Content: View>: View {
    let items: [NetworkShare]
    let chip: (NetworkShare) -> Content

    var body: some View {
        FlowLayout(spacing: 6) {
            ForEach(items) { chip($0) }
        }
    }
}

private struct FlowLayout: Layout {
    var spacing: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let rows = arrange(width: proposal.width ?? .infinity, subviews: subviews)
        let height = rows.last.map { $0.y + $0.height } ?? 0
        return CGSize(width: proposal.width ?? rows.map(\.width).max() ?? 0, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for row in arrange(width: bounds.width, subviews: subviews) {
            for (index, x) in zip(row.indices, row.xs) {
                subviews[index].place(at: CGPoint(x: bounds.minX + x, y: bounds.minY + row.y), proposal: .unspecified)
            }
        }
    }

    private struct Row {
        var indices: [Int] = []
        var xs: [CGFloat] = []
        var y: CGFloat = 0
        var width: CGFloat = 0
        var height: CGFloat = 0
    }

    private func arrange(width: CGFloat, subviews: Subviews) -> [Row] {
        var rows: [Row] = []
        var row = Row()
        for (index, subview) in subviews.enumerated() {
            let size = subview.sizeThatFits(.unspecified)
            if !row.indices.isEmpty && row.width + spacing + size.width > width {
                let y = row.y + row.height + spacing
                rows.append(row)
                row = Row(y: y)
            }
            let x = row.indices.isEmpty ? 0 : row.width + spacing
            row.indices.append(index)
            row.xs.append(x)
            row.width = x + size.width
            row.height = max(row.height, size.height)
        }
        if !row.indices.isEmpty { rows.append(row) }
        return rows
    }
}

private struct ShareRow: View {
    let share: NetworkShare
    let state: NetworkShares.State
    let tint: Color
    let vpnProfiles: [String]

    private var model: NetworkShares { .shared }

    var body: some View {
        Button { model.open(share) } label: {
            HStack(spacing: 8) {
                Circle()
                    .fill(dotColor)
                    .frame(width: 7, height: 7)
                VStack(alignment: .leading, spacing: 1) {
                    Text(share.displayName)
                        .font(.system(size: 12, weight: .medium))
                    Text(subtitle)
                        .font(.system(size: 10.5))
                        .foregroundStyle(state.isProblem ? AnyShapeStyle(.red) : AnyShapeStyle(.secondary))
                }
                .lineLimit(1)
                .truncationMode(.middle)
                Spacer(minLength: 4)
                if share.wireGuardProfile != nil {
                    SVGImage("wireguard", size: 12)
                        .foregroundStyle(.secondary)
                        .help(String(localized: "Если сервер не отвечает, поднимается WireGuard \(share.wireGuardProfile ?? "")"))
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(Color.primary.opacity(0.07))
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(state.isMounted ? String(localized: "Открыть в Finder") : String(localized: "Подключить"))
        .contextMenu {
            if state.isMounted {
                Button("Открыть в Finder") { model.open(share) }
                Button("Отключить") { model.unmount(share) }
            } else {
                Button("Подключить") { model.open(share) }
            }
            if !vpnProfiles.isEmpty {
                Picker("Если сервер не отвечает", selection: Binding(
                    get: { share.wireGuardProfile },
                    set: { model.setWireGuardProfile($0, for: share) }
                )) {
                    Text("ничего не делать").tag(String?.none)
                    ForEach(vpnProfiles, id: \.self) { name in
                        Text("поднять WireGuard \(name)").tag(Optional(name))
                    }
                }
            }
            Divider()
            Button("Удалить") { model.remove(share) }
        }
    }

    private var dotColor: Color {
        switch state {
        case .mounted: .green
        case .unreachable, .failed: .red
        case .unknown: .secondary.opacity(0.5)
        case .checking, .mounting, .connectingVPN: .orange
        }
    }

    private var subtitle: String {
        switch state {
        case .unknown: share.url
        case .checking: String(localized: "проверка…")
        case .connectingVPN(let profile): String(localized: "поднимаю WireGuard \(profile)…")
        case .mounting: String(localized: "подключение…")
        case .mounted(let path): (path.path(percentEncoded: false) as NSString).standardizingPath
        case .unreachable: String(localized: "сервер не отвечает на ping")
        case .failed(let message): message
        }
    }
}
