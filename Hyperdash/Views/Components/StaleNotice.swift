import SwiftUI

/// Says that some figures on screen are last known rather than fresh, with a
/// retry. The retry shows its progress in text, not a spinner.
struct StaleNotice: View {
    let message: String
    var detail: String? = nil
    let retry: () async -> Void

    @State private var retrying = false

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: "exclamationmark.arrow.triangle.2.circlepath")
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(message)
                if let detail {
                    Text(detail).foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 8)
            Button(retrying ? "Retrying…" : "Retry") {
                Task {
                    retrying = true
                    await retry()
                    retrying = false
                }
            }
            .fontWeight(.semibold)
            .buttonStyle(.borderless)
            .tint(Color.cautionText)
            .disabled(retrying)
        }
        .font(.footnote)
        .foregroundStyle(.cautionText)
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.caution.opacity(Theme.badgeFillOpacity),
                    in: RoundedRectangle(cornerRadius: Theme.surfaceRadius))
    }
}

struct SavedBalancesNotice: View {
    var title = "Showing saved balances"
    var detail = "Refresh failed. Pull down to retry."

    var body: some View {
        HStack(alignment: .center, spacing: 10) {
            Image(systemName: "clock")
                .font(.body)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.footnote.weight(.semibold))
                Text(detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .foregroundStyle(.cautionText)
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.caution.opacity(Theme.badgeFillOpacity),
                    in: RoundedRectangle(cornerRadius: Theme.surfaceRadius))
        .accessibilityElement(children: .combine)
    }
}
