import SwiftUI
import TapsoTransit

// The three surface tiers (`TAPSO_V6_CLARITY.md`, M1). V3 drew nearly every block as the same
// Shore card, so the one thing a screen is for weighed the same as its footnotes.
//
// 1. Lead: the screen's subject. A journey colour, or a large numeral on Shore (`TapsoCard`,
//    the ride hero).
// 2. Choices: rows the rider taps, grouped in one container with hairlines (`RowGroup`).
// 3. Notes: small text with no background (`NoteLine`). What a number is based on and what it
//    does not know goes behind an ⓘ (`InfoButton`), never deleted.

/// Rows the rider chooses from, in one container; `RowDivider` goes between them
/// (iOS 17 has no public way to read a builder's children, so the caller places it).
struct RowGroup<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        VStack(spacing: 0) { content }
            .background(TapsoColor.backgroundSecondary, in: RoundedRectangle(cornerRadius: TapsoRadius.md, style: .continuous))
    }
}

/// The hairline between two rows of a `RowGroup`.
struct RowDivider: View {
    var body: some View {
        Divider().overlay(TapsoColor.separator).padding(.leading, TapsoSpace.md)
    }
}

/// A plain footnote: one line of fact, an optional symbol, no card behind it.
struct NoteLine: View {
    let text: Text
    var systemImage: String? = nil

    init(_ key: LocalizedStringKey, systemImage: String? = nil) {
        self.text = Text(key)
        self.systemImage = systemImage
    }

    init(verbatim: String, systemImage: String? = nil) {
        self.text = Text(verbatim: verbatim)
        self.systemImage = systemImage
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: TapsoSpace.xs) {
            if let systemImage {
                Image(systemName: systemImage)
                    .accessibilityHidden(true)
            }
            text.fixedSize(horizontal: false, vertical: true)
        }
        .font(.tapso(.footnote))
        .foregroundStyle(TapsoColor.textSecondary)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// One explanation the screen keeps but does not show: a heading and its paragraphs.
struct InfoTopic: Identifiable {
    let id: String
    let title: LocalizedStringKey
    let paragraphs: [String]
}

/// ⓘ: opens what a screen's numbers are based on. The facts stay one tap away; the
/// screen itself carries one fact and one action.
struct InfoButton: View {
    let title: LocalizedStringKey
    let topics: [InfoTopic]
    @State private var presented = false

    var body: some View {
        Button { presented = true } label: {
            Image(systemName: "info.circle")
                .font(.tapso(.body, .semibold))
                .foregroundStyle(TapsoColor.textSecondary)
                .frame(width: TapsoSize.minimumTouch, height: TapsoSize.minimumTouch)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text("common.moreInfo"))
        .sheet(isPresented: $presented) {
            InfoSheet(title: title, topics: topics)
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
        }
    }
}

struct InfoSheet: View {
    let title: LocalizedStringKey
    let topics: [InfoTopic]
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: TapsoSpace.lg) {
                    ForEach(topics) { topic in
                        VStack(alignment: .leading, spacing: TapsoSpace.xs) {
                            Text(topic.title)
                                .font(.tapso(.headline))
                                .foregroundStyle(TapsoColor.textPrimary)
                                .accessibilityAddTraits(.isHeader)
                            ForEach(topic.paragraphs, id: \.self) { paragraph in
                                Text(verbatim: paragraph)
                                    .font(.tapso(.subheadline))
                                    .foregroundStyle(TapsoColor.textSecondary)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                    }
                }
                .padding(TapsoSpace.gutter)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .background(TapsoColor.backgroundPrimary)
            .navigationTitle(Text(title))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("common.done") { dismiss() }
                }
            }
        }
    }
}
