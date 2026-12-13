import SwiftUI
import ZapCore

struct CategoryPickerView: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var sound: SoundManager
    let mode: GameMode
    @State private var packRequest: PackSheetRequest?
    private let packs = PackStore.shared

    private let columns = [GridItem(.flexible(), spacing: 14), GridItem(.flexible(), spacing: 14)]
    /// Wide canvases fit as many tiles per row as the width allows.
    private let wideColumns = [GridItem(.adaptive(minimum: 150, maximum: 220), spacing: 14)]

    var body: some View {
        GeometryReader { geo in
            picker(columns: PlayLayout.isWide(geo.size) ? wideColumns : columns)
        }
    }

    private func picker(columns: [GridItem]) -> some View {
        VStack(spacing: 16) {
            header
            ScrollView {
                LazyVGrid(columns: columns, spacing: 14) {
                    ForEach(model.bank.categories) { category in
                        categoryTile(category)
                    }
                }
                .padding(.horizontal, 20)
                .padding(.bottom, 24)
            }
        }
        .padding(.top, 8)
        .packSheet($packRequest)
        .onAppear {
            if model.pendingPackSheet {
                model.pendingPackSheet = false
                packRequest = PackSheetRequest(slug: nil)
            }
        }
    }

    private var header: some View {
        ZStack {
            Text(mode == .solo ? "Solo Play" : "Pass N' Play")
                .font(.system(size: 22, weight: .heavy, design: .rounded))
                .foregroundStyle(ZapTheme.ink)
                .accessibilityIdentifier("category.title")
            HStack {
                Button { sound.tap(); model.route = .menu } label: {
                    Image(systemName: "chevron.left").font(.title3.weight(.bold))
                        .foregroundStyle(ZapTheme.inkDim)
                }
                .accessibilityIdentifier("category.back")
                Spacer()
            }
            .padding(.horizontal, 20)
        }
    }

    private func categoryTile(_ category: TriviaCategory) -> some View {
        let accent = Color(hex: category.accentHex)
        let count = model.bank.questions(in: category.id).count
        let locked = !packs.isUnlocked(category: category.id)
        return Button {
            sound.tap()
            // Paid packs are checked only here, when the game is created.
            if locked {
                packRequest = PackSheetRequest(slug: packs.catalog.pack(containing: category.id)?.slug)
                return
            }
            sound.play(.click)
            model.route = .game(GameConfig(categoryID: category.id, mode: mode))
        } label: {
            VStack(spacing: 10) {
                Image(systemName: category.symbol)
                    .font(.system(size: 34, weight: .bold))
                    .foregroundStyle(accent)
                    .shadow(color: accent.opacity(0.6), radius: 10)
                Text(category.title)
                    .font(.system(size: 15, weight: .bold, design: .rounded))
                    .foregroundStyle(ZapTheme.ink)
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
                    .frame(height: 38)
                Text("\(count) Qs")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(ZapTheme.inkDim)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 20)
            .background(
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .fill(Color.white.opacity(0.06))
                    .overlay(
                        RoundedRectangle(cornerRadius: 20, style: .continuous)
                            .strokeBorder(accent.opacity(0.5), lineWidth: 1.5)
                    )
            )
            .opacity(locked ? 0.55 : 1)
            .overlay(alignment: .topTrailing) {
                if locked {
                    Image(systemName: "lock.fill").font(.footnote.weight(.bold))
                        .foregroundStyle(ZapTheme.inkDim).padding(12)
                }
            }
        }
        .buttonStyle(.plain)
        .accessibilityValue(locked ? Text("Locked") : Text(verbatim: ""))
        .accessibilityIdentifier("category.tile.\(category.id)")
    }
}
