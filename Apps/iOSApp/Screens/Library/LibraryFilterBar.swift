import SwiftUI
import DesignSystem
import DomainModels
import Storage

/// Horizontal row of filter chips: multi-select menus plus on/off toggles.
struct LibraryFilterBar: View {
    @Binding var query: ExerciseQuery

    var body: some View {
        ScrollView(.horizontal) {
            HStack(spacing: DSSpacing.s) {
                if query.hasFilters {
                    Button {
                        query.clearFilters()
                    } label: {
                        Label("Clear", systemImage: "xmark")
                    }
                    .buttonStyle(FilterChipStyle(isActive: false))
                }
                ToggleChip(title: "Favorites", systemImage: "star", isOn: $query.favoritesOnly)
                ToggleChip(title: "Recent", systemImage: "clock", isOn: $query.recentOnly)
                MultiSelectChip(title: "Muscle", selection: $query.muscles)
                MultiSelectChip(title: "Equipment", selection: $query.equipment)
                MultiSelectChip(title: "Type", selection: $query.modalities)
                MultiSelectChip(title: "Wrist tracking", selection: $query.observability, label: \.detailName)
                ToggleChip(title: "Custom", systemImage: "person", isOn: $query.customOnly)
            }
            .padding(.horizontal, DSSpacing.m)
            .padding(.vertical, DSSpacing.s)
        }
        .scrollIndicators(.hidden)
    }
}

private struct ToggleChip: View {
    let title: String
    let systemImage: String
    @Binding var isOn: Bool

    var body: some View {
        Button {
            isOn.toggle()
        } label: {
            Label(title, systemImage: isOn ? "\(systemImage).fill" : systemImage)
        }
        .buttonStyle(FilterChipStyle(isActive: isOn))
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

private struct MultiSelectChip<Value: ExerciseVocabulary>: View {
    let title: String
    @Binding var selection: Set<Value>
    var label: KeyPath<Value, String> = \.displayName

    private var chipTitle: String {
        switch selection.count {
        case 0: title
        case 1: selection.first![keyPath: label]
        default: "\(title) · \(selection.count)"
        }
    }

    var body: some View {
        Menu {
            if !selection.isEmpty {
                Button("Any \(title.lowercased())", systemImage: "xmark") { selection = [] }
                Divider()
            }
            ForEach(Value.allCases) { value in
                Toggle(value[keyPath: label], isOn: Binding(
                    get: { selection.contains(value) },
                    set: { isOn in
                        if isOn { selection.insert(value) } else { selection.remove(value) }
                    }
                ))
            }
        } label: {
            HStack(spacing: DSSpacing.xs) {
                Text(chipTitle)
                Image(systemName: "chevron.down")
                    .font(DSFont.caption)
                    .accessibilityHidden(true)
            }
        }
        .menuActionDismissBehavior(.disabled)
        .buttonStyle(FilterChipStyle(isActive: !selection.isEmpty))
        .accessibilityLabel(selection.isEmpty ? "\(title) filter" : "\(title) filter, \(selection.count) selected")
    }
}

private struct FilterChipStyle: ButtonStyle {
    let isActive: Bool

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(DSFont.caption.weight(.medium))
            .foregroundStyle(isActive ? DSColor.accent : DSColor.primaryText)
            .padding(.horizontal, DSSpacing.m - DSSpacing.xs)
            .frame(minHeight: 36)
            .background(isActive ? DSColor.accentSubtle : DSColor.surface, in: Capsule())
            .overlay(Capsule().strokeBorder(isActive ? DSColor.accent : DSColor.divider))
            .opacity(configuration.isPressed ? 0.7 : 1)
    }
}
