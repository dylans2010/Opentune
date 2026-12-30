import SwiftUI

struct AdminPageHeader: View {
    let title: String
    let subtitle: String
    var isLoading = false
    var action: (() -> Void)?

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.title2.weight(.semibold))
                Text(subtitle).font(.callout).foregroundStyle(.secondary)
            }
            Spacer()
            if let action {
                Button {
                    action()
                } label: {
                    HStack(spacing: 6) {
                        if isLoading { ProgressView().controlSize(.small) }
                        Label("Refresh", systemImage: "arrow.clockwise")
                    }
                }
                .disabled(isLoading)
                .keyboardShortcut("r", modifiers: .command)
            }
        }
    }
}

struct AdminCard<Content: View>: View {
    private let content: Content
    init(@ViewBuilder content: () -> Content) { self.content = content() }
    var body: some View {
        content
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color.primary.opacity(0.08)))
    }
}

struct AdminNotice: View {
    let text: String
    let isError: Bool

    var body: some View {
        Label(text, systemImage: isError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
            .font(.callout)
            .foregroundStyle(isError ? .orange : .green)
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background((isError ? Color.orange : Color.green).opacity(0.10), in: RoundedRectangle(cornerRadius: 8))
    }
}

struct AdminPill: View {
    let text: String
    let color: Color

    var body: some View {
        Text(text)
            .font(.caption2.weight(.semibold))
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .foregroundStyle(color)
            .background(color.opacity(0.14), in: Capsule())
    }
}

struct AdminKeyValue: View {
    let title: String
    let value: String

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title.uppercased())
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.secondary)
            Text(value.isEmpty ? "—" : value)
                .font(.callout)
                .textSelection(.enabled)
                .lineLimit(3)
        }
    }
}

struct AdminMetricCard: View {
    let title: String
    let value: String
    let tint: Color

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.caption.weight(.medium))
                .foregroundStyle(.secondary)
            Text(value)
                .font(.title.weight(.bold))
                .foregroundStyle(tint)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(tint.opacity(0.20)))
    }
}

enum AdminTint {
    static func status(_ status: String?) -> Color {
        switch (status ?? "").lowercased() {
        case "active", "issued", "verified", "completed", "enabled", "reviewed": return .green
        case "pending", "running", "in_progress", "eligible", "open": return .orange
        case "failed", "revoked", "rejected", "expired", "restricted", "critical": return .red
        case "removed", "released", "restored", "dismissed", "superseded", "disabled": return .secondary
        default: return .accentColor
        }
    }

    static func severity(_ severity: String?) -> Color {
        switch (severity ?? "").lowercased() {
        case "critical", "high": return .red
        case "medium": return .orange
        case "low": return .yellow
        default: return .secondary
        }
    }

    static func plan(_ plan: AdminPlan) -> Color {
        switch plan.id {
        case "plus": return .blue
        case "pro": return .purple
        case "premium": return .pink
        case "unlimited": return .orange
        case "one": return .red
        default: return .secondary
        }
    }
}

extension View {
    func adminCanvas() -> some View {
        self
            .padding(24)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(Color(nsColor: .windowBackgroundColor))
    }
}
