import SwiftUI

/// App-level tabs: the 3D surface (Map) and the new cardiovascular score
/// (Health). Distinct from the in-surface Heart/Steps mode toggle — this
/// switches between two fundamentally different views of the same
/// underlying Apple Health data.
enum AppTab: String, CaseIterable, Hashable {
    case map
    case health

    var title: String {
        switch self {
        case .map: return "Map"
        case .health: return "Health"
        }
    }

    var icon: String {
        switch self {
        case .map: return "mountain.2.fill"
        case .health: return "heart.text.square.fill"
        }
    }
}

/// Bottom two-segment tab bar. Replaces the old footer area. Tapping
/// either segment swaps the main content pane above; the selection is
/// held in an `@State` in `ContentView` (not persisted — tab selection
/// is a transient session thing, unlike the heart/steps mode).
struct AppTabBar: View {
    @Binding var tab: AppTab

    var body: some View {
        HStack(spacing: 10) {
            ForEach(AppTab.allCases, id: \.self) { t in
                Button {
                    guard t != tab else { return }
                    triggerLightHaptic()
                    withAnimation(.easeInOut(duration: 0.25)) { tab = t }
                } label: {
                    VStack(spacing: 2) {
                        Image(systemName: t.icon)
                            .font(.system(size: 17, weight: .semibold))
                        Text(t.title)
                            .font(.system(size: 10, weight: .semibold, design: .rounded))
                    }
                    .foregroundStyle(tab == t ? Color.white : Color.white.opacity(0.45))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 8)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(t.title)
                .accessibilityAddTraits(tab == t ? .isSelected : [])
            }
        }
        .padding(.horizontal, 20)
        .padding(.top, 6)
        .background(
            Rectangle()
                .fill(Color.white.opacity(0.02))
                .overlay(Rectangle().frame(height: 0.5).foregroundStyle(.white.opacity(0.08)),
                          alignment: .top)
        )
    }
}
