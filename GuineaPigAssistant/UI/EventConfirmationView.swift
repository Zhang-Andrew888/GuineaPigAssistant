import SwiftUI

struct EventConfirmationView: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var assistantService: AssistantService
    let payload: ConfirmationPayload

    @State private var selectedIDs: Set<String> = []

    var body: some View {
        VStack(spacing: 0) {
            headerBar
            Divider()
            detailArea
            Divider()
            actionBar
        }
        .frame(width: 400)
        .fixedSize(horizontal: false, vertical: true)
        .background(.regularMaterial)
        .task {
            if case .bulkCreate(let events) = payload {
                // Duplicate suspects default to unchecked; all others default to checked.
                selectedIDs = Set(events.filter { !$0.isDuplicateSuspect }.map { $0.id })
            }
        }
    }

    // MARK: - Header

    private var headerBar: some View {
        HStack(alignment: .center, spacing: 8) {
            Image(systemName: headerIcon)
                .font(.headline)
                .foregroundStyle(headerIconColor)
                .frame(width: 20, alignment: .center)
            Text(headerTitle)
                .font(.headline)
            Spacer()
            Button {
                assistantService.pendingConfirmation = nil
                dismiss()
            } label: {
                Image(systemName: "xmark.circle.fill")
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }

    // MARK: - Detail area

    @ViewBuilder
    private var detailArea: some View {
        switch payload {
        case .create(let event):
            VStack(alignment: .leading, spacing: 10) {
                eventRow(icon: "text.alignleft", label: "Event", value: event.title)
                eventRow(icon: "calendar", label: "Date", value: formatDate(event.start, isAllDay: event.isAllDay))
                if !event.isAllDay {
                    eventRow(icon: "clock", label: "Duration", value: formatDuration(from: event.start, to: event.end))
                }
                eventRow(icon: "tray", label: "Calendar", value: event.calendarName)
                if let loc = event.location {
                    eventRow(icon: "mappin", label: "Location", value: loc)
                }
                if let notes = event.notes {
                    eventRow(icon: "note.text", label: "Notes", value: notes)
                }
            }
            .padding()

        case .delete(let event):
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(.red)
                    Text("This will permanently remove the event from your calendar.")
                        .font(.subheadline)
                        .foregroundStyle(.red)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.red.opacity(0.08))
                .clipShape(RoundedRectangle(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color.red.opacity(0.25), lineWidth: 1))

                Divider()
                eventRow(icon: "text.alignleft", label: "Event", value: event.title)
                eventRow(icon: "calendar", label: "Date", value: formatDate(event.start, isAllDay: event.isAllDay))
                eventRow(icon: "tray", label: "Calendar", value: event.calendarName)
            }
            .padding()

        case .update(let original, let updated):
            VStack(alignment: .leading, spacing: 10) {
                Text("Save these changes?")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                Divider()
                if original.title != updated.title {
                    diffRow(label: "Title", from: original.title, to: updated.title)
                }
                if original.start != updated.start {
                    diffRow(label: "Date/Time",
                            from: formatDate(original.start, isAllDay: original.isAllDay),
                            to: formatDate(updated.start, isAllDay: updated.isAllDay))
                }
                if original.title == updated.title && original.start == updated.start {
                    eventRow(icon: "text.alignleft", label: "Event", value: original.title)
                    Text("No changes detected.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .padding()

        case .createWithConflict(let proposed, let conflicts):
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(.yellow)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Scheduling conflict")
                            .font(.subheadline)
                            .fontWeight(.medium)
                            .foregroundStyle(.primary)
                        ForEach(conflicts) { conflict in
                            Text("\(conflict.title) · \(conflict.formattedTime)")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.yellow.opacity(0.1))
                .clipShape(RoundedRectangle(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color.yellow.opacity(0.4), lineWidth: 1))

                Divider()
                eventRow(icon: "text.alignleft", label: "Event", value: proposed.title)
                eventRow(icon: "calendar", label: "Date", value: formatDate(proposed.start, isAllDay: proposed.isAllDay))
                if !proposed.isAllDay {
                    eventRow(icon: "clock", label: "Duration", value: formatDuration(from: proposed.start, to: proposed.end))
                }
                eventRow(icon: "tray", label: "Calendar", value: proposed.calendarName)
            }
            .padding()

        case .bulkCreate(let events):
            VStack(alignment: .leading, spacing: 0) {
                HStack {
                    Text("\(selectedIDs.count) of \(events.count) events selected")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("All")  { selectedIDs = Set(events.map { $0.id }) }
                        .buttonStyle(.plain).font(.caption).foregroundStyle(Color.accentColor)
                    Text("·").foregroundStyle(.tertiary)
                    Button("None") { selectedIDs = [] }
                        .buttonStyle(.plain).font(.caption).foregroundStyle(Color.accentColor)
                }
                .padding(.horizontal, 16)
                .padding(.top, 12)
                .padding(.bottom, 8)

                Divider()

                ScrollView {
                    VStack(spacing: 0) {
                        ForEach(events) { event in
                            HStack(spacing: 10) {
                                Toggle("", isOn: Binding(
                                    get: { selectedIDs.contains(event.id) },
                                    set: { if $0 { selectedIDs.insert(event.id) } else { selectedIDs.remove(event.id) } }
                                ))
                                .labelsHidden()
                                .toggleStyle(.checkbox)

                                VStack(alignment: .leading, spacing: 2) {
                                    HStack(spacing: 6) {
                                        Text(event.title)
                                            .font(.callout)
                                            .fontWeight(.medium)
                                            .lineLimit(1)
                                        if event.isDuplicateSuspect {
                                            Text("Possible duplicate")
                                                .font(.caption2)
                                                .fontWeight(.medium)
                                                .foregroundStyle(.white)
                                                .padding(.horizontal, 5)
                                                .padding(.vertical, 2)
                                                .background(Color.orange)
                                                .clipShape(Capsule())
                                        }
                                    }
                                    Text(formatDate(event.start, isAllDay: event.isAllDay))
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }

                                Spacer()

                                Text(eventTypeBadge(event.eventType))
                                    .font(.caption2)
                                    .fontWeight(.medium)
                                    .foregroundStyle(.secondary)
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .background(Color.secondary.opacity(0.12))
                                    .clipShape(Capsule())
                            }
                            .padding(.horizontal, 16)
                            .frame(minHeight: 44)
                            Divider().padding(.leading, 16)
                        }
                    }
                }
                .frame(maxHeight: 300)
            }
        }
    }

    // MARK: - Action bar

    @ViewBuilder
    private var actionBar: some View {
        HStack {
            Button("Cancel") {
                assistantService.pendingConfirmation = nil
                dismiss()
            }
            .foregroundStyle(.secondary)

            Spacer()

            switch payload {
            case .create(let event):
                Button("Add to Calendar") {
                    Task { await assistantService.confirmCreate(event) }
                    dismiss()
                }
                .buttonStyle(.borderedProminent)

            case .createWithConflict(let proposed, _):
                Button("Add Anyway") {
                    Task { await assistantService.confirmCreate(proposed) }
                    dismiss()
                }
                .buttonStyle(.borderedProminent)

            case .delete(let event):
                Button("Remove") {
                    Task { await assistantService.confirmDelete(event) }
                    dismiss()
                }
                .buttonStyle(.borderedProminent)
                .tint(.red)

            case .update(_, let updated):
                Button("Save Changes") {
                    Task { await assistantService.confirmUpdate(updated) }
                    dismiss()
                }
                .buttonStyle(.borderedProminent)

            case .bulkCreate(let events):
                let selected = events.filter { selectedIDs.contains($0.id) }
                Button("Add \(selected.count) Event\(selected.count == 1 ? "" : "s")") {
                    Task { await assistantService.confirmBulkCreate(selected) }
                    dismiss()
                }
                .buttonStyle(.borderedProminent)
                .disabled(selected.isEmpty)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }

    // MARK: - Row helpers

    private func eventRow(icon: String, label: String, value: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: icon)
                .frame(width: 16)
                .foregroundStyle(.secondary)
            Text(label + ":")
                .foregroundStyle(.secondary)
                .frame(width: 68, alignment: .leading)
            Text(value)
                .multilineTextAlignment(.leading)
            Spacer(minLength: 0)
        }
        .font(.callout)
    }

    private func diffRow(label: String, from old: String, to new: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(label)
                .font(.caption)
                .foregroundStyle(.secondary)
            HStack(alignment: .center, spacing: 10) {
                Text(old)
                    .strikethrough()
                    .foregroundStyle(.secondary)
                    .font(.callout)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(Color.secondary.opacity(0.1))
                    .clipShape(RoundedRectangle(cornerRadius: 6))

                Image(systemName: "arrow.right")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                Text(new)
                    .foregroundStyle(.primary)
                    .font(.callout)
                    .fontWeight(.medium)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(Color.accentColor.opacity(0.1))
                    .clipShape(RoundedRectangle(cornerRadius: 6))
            }
        }
        .padding(.vertical, 4)
    }

    // MARK: - Formatting

    private func formatDate(_ date: Date, isAllDay: Bool) -> String {
        if isAllDay {
            let f = DateFormatter()
            f.dateFormat = "EEEE, MMM d, yyyy"
            return f.string(from: date)
        } else {
            let f = DateFormatter()
            f.dateFormat = "EEEE, MMM d, yyyy 'at' h:mm a"
            return f.string(from: date)
        }
    }

    private func formatDuration(from start: Date, to end: Date) -> String {
        let mins = Int(end.timeIntervalSince(start) / 60)
        if mins < 60 { return "\(mins) min" }
        let h = mins / 60
        let m = mins % 60
        return m == 0 ? "\(h) hr" : "\(h) hr \(m) min"
    }

    private func eventTypeBadge(_ eventType: String?) -> String {
        switch eventType {
        case "assignment":    return "Assignment"
        case "exam":          return "Exam"
        case "class_session": return "Class"
        default:              return "Event"
        }
    }

    // MARK: - Header metadata

    private var headerTitle: String {
        switch payload {
        case .create:                return "Add to Calendar?"
        case .createWithConflict:    return "Scheduling Conflict"
        case .delete:                return "Remove Event?"
        case .update:                return "Update Event?"
        case .bulkCreate(let e):     return "Add \(e.count) Events?"
        }
    }

    private var headerIcon: String {
        switch payload {
        case .create:              return "calendar.badge.plus"
        case .createWithConflict:  return "exclamationmark.triangle"
        case .delete:              return "calendar.badge.minus"
        case .update:              return "calendar.badge.clock"
        case .bulkCreate:          return "doc.badge.plus"
        }
    }

    private var headerIconColor: Color {
        switch payload {
        case .create:              return Color.accentColor
        case .createWithConflict:  return .yellow
        case .delete:              return .red
        case .update:              return .orange
        case .bulkCreate:          return .purple
        }
    }
}
