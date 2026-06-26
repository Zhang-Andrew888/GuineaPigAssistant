import SwiftUI

struct CalendarPickerView: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var assistantService: AssistantService

    @State private var calendars: [CalendarInfo] = []
    @State private var selectedIDs: Set<String> = []
    @State private var isLoading = true
    @State private var loadError: String? = nil

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            content
        }
        .frame(width: 320, height: 380)
        .task { await load() }
    }

    // MARK: - Header

    private var header: some View {
        HStack {
            Text("Choose Calendars")
                .font(.headline)
            Spacer()
            Button("Done") {
                assistantService.calendarService.selectedCalendarIds = Array(selectedIDs)
                dismiss()
            }
            .buttonStyle(.plain)
            .foregroundStyle(.tint)
            .disabled(selectedIDs.isEmpty)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }

    // MARK: - Content

    @ViewBuilder
    private var content: some View {
        if isLoading {
            VStack(spacing: 10) {
                ProgressView()
                Text("Loading your calendars...")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

        } else if let error = loadError {
            VStack(spacing: 12) {
                Image(systemName: "exclamationmark.triangle")
                    .font(.largeTitle)
                    .foregroundStyle(.orange)
                Text(error)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                Button("Retry") { Task { await load() } }
            }
            .padding()
            .frame(maxWidth: .infinity, maxHeight: .infinity)

        } else {
            VStack(spacing: 0) {
                List(calendars) { cal in
                    calendarRow(cal)
                        .listRowInsets(EdgeInsets(top: 6, leading: 16, bottom: 6, trailing: 16))
                }
                .listStyle(.plain)

                Divider()

                HStack {
                    Text("\(selectedIDs.count) of \(calendars.count) selected")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("All") {
                        selectedIDs = Set(calendars.map { $0.id })
                    }
                    .buttonStyle(.plain)
                    .font(.caption)
                    .foregroundStyle(Color.accentColor)

                    Text("·").foregroundStyle(.secondary)

                    Button("None") {
                        selectedIDs = []
                    }
                    .buttonStyle(.plain)
                    .font(.caption)
                    .foregroundStyle(Color.accentColor)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
            }
        }
    }

    private func calendarRow(_ cal: CalendarInfo) -> some View {
        HStack(spacing: 10) {
            Circle()
                .fill(Color(hex: cal.backgroundColor ?? "#4285F4"))
                .frame(width: 10, height: 10)

            Text(cal.summary)
                .font(.callout)

            Spacer()

            if selectedIDs.contains(cal.id) {
                Image(systemName: "checkmark")
                    .font(.callout)
                    .fontWeight(.semibold)
                    .foregroundStyle(Color.accentColor)
            }
        }
        .contentShape(Rectangle())
        .onTapGesture { toggle(cal) }
    }

    // MARK: - Actions

    private func load() async {
        isLoading = true
        loadError = nil
        do {
            calendars = try await assistantService.calendarService.fetchCalendarList()
            let saved = Set(assistantService.calendarService.selectedCalendarIds)
            selectedIDs = saved.isEmpty ? Set(calendars.map { $0.id }) : saved
        } catch {
            loadError = error.localizedDescription
        }
        isLoading = false
    }

    private func toggle(_ cal: CalendarInfo) {
        if selectedIDs.contains(cal.id) {
            if selectedIDs.count > 1 { selectedIDs.remove(cal.id) }
        } else {
            selectedIDs.insert(cal.id)
        }
    }
}

// MARK: - Hex color helper

extension Color {
    init(hex: String) {
        let hex = hex.trimmingCharacters(in: .alphanumerics.inverted)
        var int: UInt64 = 0
        Scanner(string: hex).scanHexInt64(&int)
        let r = Double((int >> 16) & 0xFF) / 255
        let g = Double((int >> 8)  & 0xFF) / 255
        let b = Double(int         & 0xFF) / 255
        self.init(red: r, green: g, blue: b)
    }
}
