import SwiftUI
import AsterCore

@MainActor
struct SettingsView: View {
    @ObservedObject var settings: AppSettings
    @ObservedObject var thumbnails: ThumbnailService

    var body: some View {
        TabView {
            GeneralSettingsView(settings: settings)
                .tabItem { Label("General", systemImage: "gearshape") }
            StorageSettingsView(settings: settings, thumbnails: thumbnails)
                .tabItem { Label("Storage", systemImage: "internaldrive") }
        }
        .frame(width: 540, height: 360)
    }
}

@MainActor
struct GeneralSettingsView: View {
    @ObservedObject var settings: AppSettings

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Toggle("Show hidden files", isOn: $settings.showHiddenFiles)
            Toggle("Keep folders above files when sorting", isOn: $settings.foldersFirst)
            Toggle("Verify every copied file byte for byte", isOn: $settings.copyVerifiesContents)
            Text("Verification reads both files again after copying. It is slower for large files, but helps when you copy important files to another drive.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            HStack {
                Text("Path style")
                Spacer()
                Picker("Path style", selection: $settings.pathStyle) {
                    Text("Windows (C:\\…)").tag(PathStyle.windows)
                    Text("Mac (/)").tag(PathStyle.macOS)
                }
                .labelsHidden()
                .pickerStyle(.segmented)
                .frame(width: 230)
            }
            Text("Windows style uses C: for this Mac and D:, E:… for mounted volumes. Switch with the “C:\\” button in the path bar or ⌥⌘P.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer()
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

@MainActor
struct StorageSettingsView: View {
    @ObservedObject var settings: AppSettings
    @ObservedObject var thumbnails: ThumbnailService

    private var cacheUsedText: String {
        if thumbnails.diskUsageBytes == 0 {
            return settings.cacheLimitMiB == 0 ? "Off" : "Empty"
        }
        return "\(DisplayFormat.bytes(thumbnails.diskUsageBytes)) of \(DisplayFormat.bytes(thumbnails.diskLimitBytes))"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Thumbnail Cache")
                .font(.headline)
            Text("Cached thumbnails and icons can always be recreated. Clearing them does not change your files, active transfers, favorites or settings.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            HStack {
                Text("Disk cache limit")
                Spacer()
                Picker("Disk cache limit", selection: $settings.cacheLimitMiB) {
                    ForEach(AppSettings.cacheLimitOptions, id: \.self) { limit in
                        Text(limit == 0 ? "Off" : "\(limit) MiB").tag(limit)
                    }
                }
                .labelsHidden()
                .frame(width: 140)
            }

            HStack {
                Text("Used on disk")
                Spacer()
                Text(cacheUsedText)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }

            HStack(spacing: 10) {
                Button("Clear Cache") {
                    Task { _ = await thumbnails.clearCache() }
                }
                .disabled(thumbnails.diskUsageBytes == 0 || thumbnails.isClearing)
                if thumbnails.isClearing {
                    ProgressView()
                        .controlSize(.small)
                }
                Spacer()
            }

            Text("Memory cache: up to 32 MiB. Turn the disk cache off to remove old thumbnails and stop new disk entries. macOS manages its own preview data separately.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer()
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}
