import SwiftUI

/// The Finder-style source list.
struct SidebarView: View {
    let library: Library
    @State private var volumes = Self.mountedVolumes()

    private static let places: [URL] = {
        let home = URL.homeDirectory
        let folders = ["Desktop", "Documents", "Downloads", "Pictures", "Movies", "Music"].map { home.appending(path: $0) }
        return [home] + folders + [URL(filePath: "/Applications")]
    }()

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                SidebarSection(title: "LIBRARY") { searches(SmartSearch.libraries) }
                SidebarSection(title: "DEVICES") {
                    ForEach(volumes, id: \.self) { url in
                        SidebarRow(title: Self.name(of: url), icon: Self.icon(for: url),
                                   isSelected: isCurrent(url), eject: ejector(for: url)) { library.open(url) }
                    }
                }
                SidebarSection(title: "PLACES") {
                    ForEach(Self.places, id: \.self) { url in
                        SidebarRow(title: Self.name(of: url), icon: Self.icon(for: url),
                                   isSelected: isCurrent(url)) { library.open(url) }
                    }
                }
                SidebarSection(title: "SEARCH FOR") {
                    searches(SmartSearch.saved)
                }
            }
            .padding(.vertical, 5)
        }
        .background(Retro.sidebar)
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didMountNotification)) { _ in refresh() }
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didUnmountNotification)) { _ in refresh() }
    }

    private func searches(_ searches: [SmartSearch]) -> some View {
        ForEach(searches) { search in
            SidebarRow(title: search.rawValue, icon: search.icon, iconTint: search.tint,
                       isSelected: library.location == .search(search)) { library.go(to: .search(search)) }
        }
    }

    private func refresh() { volumes = Self.mountedVolumes() }

    private func isCurrent(_ url: URL) -> Bool {
        library.folder?.standardizedFileURL.path == url.standardizedFileURL.path
    }

    private func ejector(for url: URL) -> (() -> Void)? {
        let values = try? url.resourceValues(forKeys: [.volumeIsEjectableKey, .volumeIsRemovableKey, .volumeIsInternalKey])
        guard values?.volumeIsEjectable == true || values?.volumeIsRemovable == true || values?.volumeIsInternal == false,
              url.path != "/" else { return nil }
        return {
            do { try NSWorkspace.shared.unmountAndEjectDevice(at: url) }
            catch { library.errorMessage = "Couldn’t eject “\(Self.name(of: url))”. \(error.localizedDescription)" }
        }
    }

    private static func mountedVolumes() -> [URL] {
        FileManager.default.mountedVolumeURLs(includingResourceValuesForKeys: nil, options: .skipHiddenVolumes) ?? []
    }
    private static func name(of url: URL) -> String { FileManager.default.displayName(atPath: url.path) }
    private static func icon(for url: URL) -> Image { Image(nsImage: NSWorkspace.shared.icon(forFile: url.path)) }
}

private struct SidebarSection<Content: View>: View {
    let title: String
    @ViewBuilder let content: Content
    @State private var isOpen = true

    var body: some View {
        Button { isOpen.toggle() } label: {
            HStack(spacing: 5) {
                Image(systemName: "arrowtriangle.right.fill")
                    .font(.system(size: 7))
                    .rotationEffect(.degrees(isOpen ? 90 : 0))
                Text(title).font(Retro.font(11, bold: true))
                Spacer()
            }
            .foregroundStyle(Color(red: 0.43, green: 0.48, blue: 0.54))
            .shadow(color: .white.opacity(0.7), radius: 0, y: 1)
            .padding(.leading, 9)
            .frame(height: 21)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        if isOpen { content }
        Spacer().frame(height: 6)
    }
}

private struct SidebarRow: View {
    let title: String
    let icon: Image
    var iconTint: Color?
    let isSelected: Bool
    var eject: (() -> Void)?
    let action: () -> Void

    var body: some View {
        HStack(spacing: 6) {
            Button(action: action) {
                HStack(spacing: 6) {
                    icon.resizable().scaledToFit()
                        .padding(iconTint == nil ? 0 : 1.5)
                        .foregroundStyle(isSelected ? .white : iconTint ?? .black)
                        .frame(width: 16, height: 16)
                    Text(title).font(Retro.font(11, bold: isSelected)).lineLimit(1)
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(isSelected ? .isSelected : [])
            if let eject {
                Button("Eject \(title)", systemImage: "eject.fill", action: eject)
                    .labelStyle(.iconOnly).buttonStyle(.plain).font(.system(size: 9)).opacity(0.6)
            }
        }
        .foregroundStyle(isSelected ? .white : .black)
        .padding(.leading, 24)
        .padding(.trailing, 9)
        .frame(height: 20)
        .background { if isSelected { Retro.selection } }
    }
}
