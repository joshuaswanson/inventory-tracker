import SwiftUI

/// A month calendar for picking a day that has already happened.
struct CalendarPicker: View {
    let selection: String?
    let onPick: (String?) -> Void
    @State private var month: Date

    private let calendar = Calendar.current
    private let today = Day.today

    init(selection: String?, onPick: @escaping (String?) -> Void) {
        self.selection = selection
        self.onPick = onPick
        let shown = selection.flatMap { Day.localDate(from: $0) } ?? Date()
        _month = State(initialValue: Calendar.current.dateInterval(of: .month, for: shown)?.start ?? shown)
    }

    var body: some View {
        VStack(spacing: 12) {
            header
            VStack(spacing: 4) {
                weekdayRow
                ForEach(weeks.indices, id: \.self) { index in
                    HStack(spacing: 4) {
                        ForEach(weeks[index].indices, id: \.self) { column in
                            if let day = weeks[index][column] {
                                DayCell(
                                    number: Int(day.suffix(2)) ?? 0,
                                    isSelected: day == selection,
                                    isToday: day == today,
                                    isFuture: day > today
                                ) { onPick(day) }
                            } else {
                                Color.clear.frame(width: DayCell.size, height: DayCell.size)
                            }
                        }
                    }
                }
            }
            Divider().overlay(Theme.borderLight)
            HStack(spacing: 8) {
                QuickDayButton(title: "Today", isSelected: selection == today) { onPick(today) }
                QuickDayButton(title: "Yesterday", isSelected: selection == Day.offset(today, by: -1)) {
                    onPick(Day.offset(today, by: -1))
                }
                Spacer(minLength: 0)
                if selection != nil {
                    TextLinkButton(title: "Clear", color: Theme.red) { onPick(nil) }
                        .font(.system(size: 13, weight: .medium))
                }
            }
        }
        .padding(16)
        .frame(width: DayCell.size * 7 + 4 * 6 + 32)
        .background(Theme.surface)
    }

    private var header: some View {
        HStack(spacing: 4) {
            Text(month.formatted(.dateTime.month(.wide).year()))
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(Theme.text)
            Spacer(minLength: 0)
            MonthArrow(systemImage: "chevron.left", label: "Previous month") { move(by: -1) }
            MonthArrow(systemImage: "chevron.right", label: "Next month", isEnabled: !isShowingThisMonth) { move(by: 1) }
        }
    }

    private var weekdayRow: some View {
        let symbols = calendar.veryShortStandaloneWeekdaySymbols
        let first = calendar.firstWeekday - 1
        return HStack(spacing: 4) {
            ForEach(0..<7, id: \.self) { offset in
                Text(symbols[(first + offset) % 7])
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Theme.textTertiary)
                    .frame(width: DayCell.size, height: 20)
            }
        }
    }

    private var isShowingThisMonth: Bool {
        calendar.isDate(month, equalTo: Date(), toGranularity: .month)
    }

    private var weeks: [[String?]] {
        guard let range = calendar.range(of: .day, in: .month, for: month) else { return [] }
        let leading = (calendar.component(.weekday, from: month) - calendar.firstWeekday + 7) % 7
        let days: [String?] = Array(repeating: nil, count: leading) + range.map { day in
            calendar.date(byAdding: .day, value: day - 1, to: month).map { Day.string(from: $0) }
        }
        let padded = days + Array(repeating: nil, count: (7 - days.count % 7) % 7)
        return stride(from: 0, to: padded.count, by: 7).map { Array(padded[$0..<$0 + 7]) }
    }

    private func move(by months: Int) {
        if let moved = calendar.date(byAdding: .month, value: months, to: month) {
            withAnimation(.easeOut(duration: 0.15)) { month = moved }
        }
    }
}

private struct DayCell: View {
    static let size: CGFloat = 34

    let number: Int
    let isSelected: Bool
    let isToday: Bool
    let isFuture: Bool
    let action: () -> Void
    @State private var isHovering = false

    var body: some View {
        Button(action: action) {
            Text("\(number)")
                .font(.system(size: 13, weight: isSelected || isToday ? .semibold : .regular))
                .monospacedDigit()
                .foregroundStyle(foreground)
                .frame(width: Self.size, height: Self.size)
                .background(Circle().fill(fill))
                .overlay(Circle().strokeBorder(isToday && !isSelected ? Theme.primary : .clear, lineWidth: 1.5))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .disabled(isFuture)
        .onHover { isHovering = $0 && !isFuture }
    }

    private var foreground: Color {
        if isSelected { return .white }
        if isFuture { return Theme.textTertiary.opacity(0.45) }
        return isToday ? Theme.primaryDark : Theme.text
    }

    private var fill: Color {
        if isSelected { return Theme.primary }
        return isHovering ? Theme.primaryBackground : .clear
    }
}

private struct MonthArrow: View {
    let systemImage: String
    let label: String
    var isEnabled = true
    let action: () -> Void
    @State private var isHovering = false

    var body: some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(isEnabled ? (isHovering ? Theme.primaryDark : Theme.textSecondary) : Theme.border)
                .frame(width: 28, height: 28)
                .background(Circle().fill(isHovering && isEnabled ? Theme.primaryBackground : .clear))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .disabled(!isEnabled)
        .accessibilityLabel(label)
        .onHover { isHovering = $0 }
    }
}

private struct QuickDayButton: View {
    let title: String
    let isSelected: Bool
    let action: () -> Void
    @State private var isHovering = false

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(isSelected ? .white : Theme.primaryDark)
                .padding(.horizontal, 10)
                .frame(height: 26)
                .background(Capsule().fill(isSelected ? Theme.primary : (isHovering ? Theme.primaryBackground : Theme.borderLight)))
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .onHover { isHovering = $0 }
    }
}

/// A day shown as text that opens a `CalendarPicker` when clicked.
struct PastDayButton: View {
    let day: String?
    var emptyTitle = "Add"
    var fillsField = false
    let onPick: (String?) -> Void
    @State private var isPicking = false
    @State private var isHovering = false

    var body: some View {
        Button { isPicking = true } label: {
            HStack(spacing: 6) {
                Image(systemName: "calendar")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(isHovering || isPicking ? Theme.primary : Theme.textTertiary)
                Text(day.map { Format.longDate($0) } ?? emptyTitle)
                    .foregroundStyle(day == nil ? (isHovering ? Theme.primary : Theme.textTertiary) : (isHovering ? Theme.primary : Theme.text))
                    .lineLimit(1)
                if fillsField { Spacer(minLength: 0) }
            }
            .padding(.horizontal, fillsField ? 12 : 8)
            .frame(minHeight: fillsField ? 38 : 26)
            .background(
                RoundedRectangle(cornerRadius: Theme.radiusSmall)
                    .fill(fillsField ? Theme.surface : (isHovering || isPicking ? Theme.primaryBackground : .clear))
            )
            .overlay(
                RoundedRectangle(cornerRadius: Theme.radiusSmall)
                    .strokeBorder(fillsField ? (isPicking ? Theme.primary : Theme.border) : .clear)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovering = $0 }
        .popover(isPresented: $isPicking, arrowEdge: .bottom) {
            CalendarPicker(selection: day) { picked in
                onPick(picked)
                isPicking = false
            }
        }
    }
}
