import SwiftUI

/// Shows which app is about to be installed. Falls back to the filename until
/// the details are loaded, or if they can't be read.
struct IPAHeaderView: View {
    let url: URL?

    @State private var info: IPAInfo?
    @State private var icon: NSImage?
    @State private var couldNotRead = false

    var body: some View {
        HStack(spacing: 12) {
            iconView
                .frame(width: 48, height: 48)
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 2) {
                Text(info?.name ?? url?.lastPathComponent ?? "No IPA file")
                    .font(.headline)
                    .lineLimit(1)
                    .truncationMode(.middle)
                if let info {
                    Text(info.summary)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .textSelection(.enabled)
                } else if couldNotRead {
                    Text("Couldn't read the app's details")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            }
            Spacer()
        }
        .padding()
        .task(id: url) { await load() }
    }

    @ViewBuilder
    private var iconView: some View {
        if let icon {
            Image(nsImage: icon)
                .resizable()
                .scaledToFit()
                .clipShape(.rect(cornerRadius: 11, style: .continuous))
        } else {
            Image(systemName: "shippingbox")
                .font(.largeTitle)
                .foregroundStyle(.tint)
        }
    }

    private func load() async {
        guard let url else { return }
        let loaded = await IPAInfo.load(from: url)
        info = loaded
        icon = loaded?.iconData.flatMap(NSImage.init(data:))
        couldNotRead = loaded == nil
    }
}
