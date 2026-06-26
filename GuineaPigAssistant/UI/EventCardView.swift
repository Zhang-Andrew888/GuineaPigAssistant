import SwiftUI

struct EventCardList: View {
    let events: [CalendarEvent]
    let calendarColors: [String: String]

    var body: some View {
        VStack(spacing: 6) {
            ForEach(events) { event in
                EventCard(event: event, hexColor: calendarColors[event.calendarId])
            }
        }
        .padding(.horizontal, 12)
    }
}

struct EventCard: View {
    let event: CalendarEvent
    let hexColor: String?

    var body: some View {
        HStack(spacing: 10) {
            Circle()
                .fill(Color(hex: hexColor ?? "#4285F4"))
                .frame(width: 9, height: 9)

            VStack(alignment: .leading, spacing: 2) {
                Text(event.title)
                    .font(.callout)
                    .fontWeight(.medium)
                    .lineLimit(1)
                Text(event.formattedTime)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Spacer()

            Text(event.calendarName)
                .font(.caption2)
                .foregroundStyle(.tertiary)
                .lineLimit(1)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(Color.secondary.opacity(0.07))
        .clipShape(RoundedRectangle(cornerRadius: 10))
    }
}
