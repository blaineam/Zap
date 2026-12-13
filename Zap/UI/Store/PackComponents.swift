//
//  PackComponents.swift
//  Zap
//
//  Building blocks for the pack sheet: a per-pack accent, a wrapping chip
//  layout, a live sample-question teaser (real questions from the pack's own
//  categories) and the motion policy. Brand rule: no yellow, gold or amber.
//

import SwiftUI
import ZapCore

extension CategoryPack {
    /// Each pack's own electric accent. Never yellow.
    var accent: Color {
        switch slug {
        case "teamsports": Color(hex: "34C759")
        case "sportswheels": Color(hex: "1FB6FF")
        case "popculture": Color(hex: "FF5FA2")
        case "gamestech": Color(hex: "BF5AF2")
        case "legends": Color(hex: "7D7AFF")
        default: Color(hex: "1FB6FF")
        }
    }

    var gradient: LinearGradient {
        LinearGradient(colors: [accent, accent.opacity(0.55)], startPoint: .topLeading, endPoint: .bottomTrailing)
    }
}

/// Whether decorative motion may run: off for Reduce Motion and for the UI-test / screenshot
/// rigs (an endless animation would keep XCUITest from ever going idle).
func zapMotionAllowed(reduceMotion: Bool) -> Bool {
    if reduceMotion { return false }
    #if DEBUG
    if ProcessInfo.processInfo.arguments.contains("-zapScene") { return false }
    if UITestMode.isActive { return false }
    #endif
    return true
}

/// Left-aligned wrapping row of chips that reflows with Dynamic Type.
struct ChipFlow: Layout {
    var spacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        arrange(width: proposal.width ?? .infinity, subviews: subviews).size
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let result = arrange(width: bounds.width, subviews: subviews)
        for (i, origin) in result.origins.enumerated() {
            subviews[i].place(at: CGPoint(x: bounds.minX + origin.x, y: bounds.minY + origin.y), proposal: .unspecified)
        }
    }

    private func arrange(width: CGFloat, subviews: Subviews) -> (size: CGSize, origins: [CGPoint]) {
        var origins: [CGPoint] = []
        var x: CGFloat = 0, y: CGFloat = 0, rowHeight: CGFloat = 0, maxX: CGFloat = 0
        for sub in subviews {
            let size = sub.sizeThatFits(.unspecified)
            if x > 0, x + size.width > width { x = 0; y += rowHeight + spacing; rowHeight = 0 }
            origins.append(CGPoint(x: x, y: y))
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
            maxX = max(maxX, x - spacing)
        }
        return (CGSize(width: maxX, height: y + rowHeight), origins)
    }
}

/// A real question from the pack, answered for you: the correct option lights up, then the next
/// question fades in. Static (answer shown) when motion is off.
struct PackTeaser: View {
    let questions: [Question]
    let accent: Color
    @State private var index = 0
    @State private var revealed = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        if let q = questions.isEmpty ? nil : questions[index % questions.count] {
            VStack(alignment: .leading, spacing: 8) {
                Label("Try a question", systemImage: "bolt.fill")
                    .font(.caption.weight(.heavy)).foregroundStyle(accent)
                Text(verbatim: q.prompt)
                    .font(.subheadline.weight(.semibold)).foregroundStyle(ZapTheme.ink)
                    .fixedSize(horizontal: false, vertical: true)
                ChipFlow(spacing: 6) {
                    ForEach(Array(q.answers.enumerated()), id: \.offset) { i, answer in
                        answerChip(answer, correct: i == q.correctIndex)
                    }
                }
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.black.opacity(0.28)))
            .id(q.id)
            .transition(.opacity)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text("Sample question"))
            .accessibilityValue(Text(verbatim: "\(q.prompt) " + q.answers.joined(separator: ", ")))
            .task(id: reduceMotion) { await cycle() }
        }
    }

    private func answerChip(_ text: String, correct: Bool) -> some View {
        let on = revealed && correct
        return HStack(spacing: 4) {
            if on { Image(systemName: "checkmark").font(.caption2.weight(.heavy)) }
            Text(verbatim: text).font(.caption.weight(.semibold)).lineLimit(2)
        }
        .foregroundStyle(on ? Color.black : ZapTheme.ink)
        .padding(.horizontal, 10).padding(.vertical, 6)
        .background(Capsule().fill(on ? ZapTheme.correct : Color.white.opacity(0.1)))
    }

    private func cycle() async {
        guard zapMotionAllowed(reduceMotion: reduceMotion), questions.count > 1 else {
            revealed = true
            return
        }
        revealed = false
        while !Task.isCancelled {
            try? await Task.sleep(for: .seconds(2.4))
            withAnimation(.spring(duration: 0.35)) { revealed = true }
            try? await Task.sleep(for: .seconds(2.6))
            withAnimation(.easeInOut(duration: 0.3)) { revealed = false; index += 1 }
        }
    }
}
