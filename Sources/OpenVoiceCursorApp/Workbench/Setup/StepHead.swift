import Providers
import SwiftUI

struct StepHead: View {
    let title: String, help: String

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.system(size: 18, weight: .semibold)).accessibilityAddTraits(.isHeader)
            Text(help).foregroundStyle(Bench.muted).fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// The head of a page one level in.
struct BackHead: View {
    let title: String, help: String
    let back: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Button(action: back) {
                Image(systemName: "chevron.left").font(.system(size: 12, weight: .semibold)).frame(width: 26, height: 26)
                    .background(Bench.hover, in: Circle()).contentShape(Circle())
            }
            .buttonStyle(.plain).accessibilityLabel("Back to all providers")
            StepHead(title: title, help: help)
        }
    }
}
