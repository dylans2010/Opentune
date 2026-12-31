import OpenTuneCore
import SwiftUI

/// Mini bar chart of monthly plays — pure Canvas over Rewind buckets,
/// no chart framework.
struct ArtistListeningSparkline: View {
    let buckets: ArraySlice<StatisticsBucket>

    var body: some View {
        let maxPlays = max(1, buckets.map(\.plays).max() ?? 1)
        HStack(alignment: .bottom, spacing: 4) {
            ForEach(Array(buckets.enumerated()), id: \.element.id) { _, bucket in
                RoundedRectangle(cornerRadius: 2, style: .continuous)
                    .fill(AppTheme.textAccent.opacity(bucket.plays == maxPlays ? 1.0 : 0.55))
                    .frame(height: max(3, 44 * CGFloat(bucket.plays) / CGFloat(maxPlays)))
                    .accessibilityHidden(true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .frame(height: 44)
        .accessibilityLabel("Monthly Listening Trend")
    }
}
