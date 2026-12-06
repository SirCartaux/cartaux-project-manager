import SwiftUI

/// Opening an invoice and marking it paid are separate sibling buttons.
/// One stationary card surrounds both animated content layers.
struct InvoiceLedgerRow: View {
    let invoice: Invoice
    @Environment(SelectionMirror.self) private var selection: SelectionMirror?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let freshness: Double
    let onSelect: () -> Void
    let onHoverChange: (Bool) -> Void
    let onMarkPaid: () -> Void

    @State private var isHovering = false
    private var isSelected: Bool { selection?.itemRow(for: invoice.id).isSelected ?? false }
    private var isOpen: Bool { !invoice.isPaid }
    private var showsPaidControl: Bool { isHovering && isOpen }
    private var animationsEnabled: Bool { !reduceMotion && AppSettingsStore.shared.animationsEnabled }
    private var travel: CGFloat { animationsEnabled ? 6 : 0 }
    private var swapAnimation: Animation? { animationsEnabled ? .smooth(duration: 0.26) : nil }

    var body: some View {
        ZStack(alignment: .trailing) {
            Button(action: onSelect) {
                ZStack {
                    LedgerRow(
                        marker: .document,
                        title: "Rechnung \(invoice.number)",
                        secondary: nil,
                        amount: invoice.total,
                        currency: .euro,
                        isSelected: isSelected,
                        freshness: freshness,
                        tintOverride: isOpen ? .red : nil
                    ).rowContent
                        .opacity(showsPaidControl ? 0 : 1)
                        .offset(y: showsPaidControl ? -travel : 0)

                    HStack(spacing: 8) {
                        Image(systemName: "doc.text")
                            .font(.system(size: 11, weight: .medium))
                            .frame(width: 16)
                        Text("Bezahlt?")
                            .font(.appFont(size: 13, weight: .medium))
                            .lineLimit(1)
                        Spacer(minLength: 8)
                        // Reserve the checkbox's space without expanding its hit area.
                        Color.clear.frame(width: 16, height: 16)
                    }
                    .foregroundStyle(.red)
                    .opacity(showsPaidControl ? 1 : 0)
                    .offset(y: showsPaidControl ? 0 : travel)
                    .accessibilityHidden(true)
                }
                .padding(.vertical, 7)
                .padding(.horizontal, 8)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Rechnung \(invoice.number) öffnen")
            .accessibilityIdentifier("invoice.open")

            Button(action: onMarkPaid) {
                checkBox
                    .offset(y: showsPaidControl ? 0 : travel)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .padding(.trailing, 8)
            .opacity(showsPaidControl ? 1 : 0)
            .allowsHitTesting(showsPaidControl)
            .disabled(!showsPaidControl)
            .accessibilityHidden(!showsPaidControl)
            .accessibilityLabel("Rechnung \(invoice.number) als bezahlt markieren")
            .accessibilityIdentifier("invoice.markPaid")
        }
        .animation(swapAnimation, value: showsPaidControl)
        .hoverLiftCard(
            isActive: isHovering,
            borderColor: LedgerRow.cardBorderColor(
                isSelected: isSelected, isHovering: isHovering,
                tintOverride: isOpen ? .red : nil),
            borderLineWidth: LedgerRow.cardBorderLineWidth(isSelected: isSelected, isHovering: isHovering),
            tintColor: LedgerRow.cardTintColor(isSelected: isSelected)
        )
        // A single, unmoving hover region prevents flicker at the row's edges.
        .contentShape(Rectangle())
        .scrollSafeHover { hovering in
            isHovering = hovering
            onHoverChange(hovering)
        }
    }

    private var checkBox: some View {
        RoundedRectangle(cornerRadius: 4)
            .stroke(invoice.isPaid ? Color.accentColor : .red, lineWidth: 1.5)
            .background(
                RoundedRectangle(cornerRadius: 4)
                    .fill(invoice.isPaid ? Color.accentColor : .clear)
            )
            .frame(width: 16, height: 16)
            .overlay {
                if invoice.isPaid {
                    Image(systemName: "checkmark")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(.white)
                }
            }
    }
}
