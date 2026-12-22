import SwiftUI

struct PaletteItem: Identifiable {
    let id: String
    let title: String
    let subtitle: String
    let icon: String
    let action: () -> Void
}

/// ⌘K command palette: type to jump to any module or run an action.
struct CommandPaletteView: View {

    let items: [PaletteItem]
    var dynamicItems: (String) -> [PaletteItem] = { _ in [] }
    var onClose: () -> Void

    @State private var query = ""
    @State private var selectedIndex = 0
    @FocusState private var searchFocused: Bool

    private var filtered: [PaletteItem] {
        let base: [PaletteItem]
        if query.isEmpty {
            base = items
        } else {
            base = items.filter {
                $0.title.localizedCaseInsensitiveContains(query)
                    || $0.subtitle.localizedCaseInsensitiveContains(query)
            }
        }
        // Parsed intents rank first so Enter runs them.
        return dynamicItems(query) + base
    }

    var body: some View {
        ZStack {
            Color.black.opacity(0.25)
                .ignoresSafeArea()
                .onTapGesture { onClose() }

            VStack(spacing: 0) {
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass")
                        .foregroundStyle(.secondary)
                    TextField("Type a command or destination…", text: $query)
                        .textFieldStyle(.plain)
                        .font(.title3)
                        .focused($searchFocused)
                        .onSubmit { runSelected() }
                        .onKeyPress(.upArrow) {
                            selectedIndex = PaletteSelection.move(selectedIndex, delta: -1, count: filtered.count)
                            return .handled
                        }
                        .onKeyPress(.downArrow) {
                            selectedIndex = PaletteSelection.move(selectedIndex, delta: 1, count: filtered.count)
                            return .handled
                        }
                    Badge(text: "esc")
                }
                .padding(12)

                Divider()

                if filtered.isEmpty {
                    Text("No matches")
                        .font(.callout)
                        .foregroundStyle(.tertiary)
                        .padding(24)
                } else {
                    ScrollViewReader { proxy in
                        ScrollView {
                            LazyVStack(spacing: 2) {
                                ForEach(Array(filtered.enumerated()), id: \.element.id) { index, item in
                                    Button {
                                        item.action()
                                        onClose()
                                    } label: {
                                        HStack(spacing: 10) {
                                            Image(systemName: item.icon)
                                                .foregroundStyle(.tint)
                                                .frame(width: 22)
                                            VStack(alignment: .leading, spacing: 0) {
                                                Text(item.title)
                                                    .font(.callout.weight(.medium))
                                                Text(item.subtitle)
                                                    .font(.caption)
                                                    .foregroundStyle(.secondary)
                                                    .lineLimit(1)
                                            }
                                            Spacer()
                                            if index == selectedIndex {
                                                Badge(text: "↩")
                                            }
                                        }
                                        .padding(.horizontal, 12)
                                        .padding(.vertical, 6)
                                        .background(index == selectedIndex
                                                    ? Color.accentColor.opacity(0.14) : Color.clear)
                                        .contentShape(Rectangle())
                                    }
                                    .buttonStyle(.plain)
                                    .id(item.id)
                                }
                            }
                            .padding(.vertical, 6)
                        }
                        .frame(maxHeight: 320)
                        .onChange(of: selectedIndex) { _, index in
                            if filtered.indices.contains(index) {
                                proxy.scrollTo(filtered[index].id, anchor: .center)
                            }
                        }
                    }
                }
            }
            .frame(width: 480)
            .marmotGlass(in: RoundedRectangle(cornerRadius: 12))
            .overlay(
                RoundedRectangle(cornerRadius: 12)
                    .strokeBorder(Color.primary.opacity(0.1))
            )
            .shadow(radius: 24, y: 8)
        }
        .onAppear { searchFocused = true }
        .onExitCommand { onClose() }
        .onChange(of: query) { _, _ in
            selectedIndex = 0
        }
        .onChange(of: filtered.count) { _, count in
            selectedIndex = PaletteSelection.clamp(selectedIndex, count: count)
        }
    }

    private func runSelected() {
        let index = PaletteSelection.clamp(selectedIndex, count: filtered.count)
        guard filtered.indices.contains(index) else { return }
        filtered[index].action()
        onClose()
    }
}
