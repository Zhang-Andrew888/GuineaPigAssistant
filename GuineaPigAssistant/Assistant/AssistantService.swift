import Foundation

@MainActor
final class AssistantService: ObservableObject {
    @Published private(set) var messages: [ChatMessage] = []
    @Published private(set) var isLoading = false
    @Published private(set) var currentProviderName: String = ""
    @Published var pendingConfirmation: ConfirmationPayload?
    @Published private(set) var pendingEventList: [CalendarEvent]?

    let calendarService: any CalendarServiceProtocol
    var tasksService: (any TasksServiceProtocol)?
    private var provider: (any ModelProvider)?

    init() {
        let cal = CalendarService()
        self.calendarService = cal
        self.tasksService = TasksService(oauth: cal.oauth)
        Task { await updateProvider() }
    }

    init(calendarService: any CalendarServiceProtocol) {
        self.calendarService = calendarService
        Task { await updateProvider() }
    }

    init(calendarService: any CalendarServiceProtocol, tasksService: (any TasksServiceProtocol)?) {
        self.calendarService = calendarService
        self.tasksService = tasksService
        Task { await updateProvider() }
    }

    // MARK: - Provider management

    func updateProvider() async {
        switch ModelConfiguration.shared.activeProvider {
        case .claude:
            if let key = SecretsManager.get(.claudeAPIKey), !key.isEmpty {
                provider = ClaudeProvider(apiKey: key)
                currentProviderName = "Claude (Cloud)"
            } else {
                provider = nil
                currentProviderName = "Claude (no API key)"
            }
        case .foundationModels:
            if FoundationModelsProvider.isAvailable() {
                provider = FoundationModelsProvider()
                currentProviderName = "Apple Intelligence"
            } else {
                provider = nil
                currentProviderName = FoundationModelsProvider.unavailabilityReason
            }
        case .coreAI:
            provider = nil
            currentProviderName = "Custom Model (not configured)"
        }
    }

    func setProvider(_ provider: any ModelProvider) {
        self.provider = provider
        currentProviderName = provider.name
    }

    // MARK: - Send (Task 1.5)

    func send(_ text: String) async {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }

        pendingEventList = nil
        messages.append(ChatMessage(role: .user, content: trimmed))

        guard let provider else {
            let hint: String
            switch ModelConfiguration.shared.activeProvider {
            case .claude:   hint = "Add your Claude API key in Settings to start chatting."
            case .foundationModels: hint = FoundationModelsProvider.unavailabilityReason
            case .coreAI:   hint = "Place a .aimodel file in CoreAI/Models/ to use a custom model."
            }
            messages.append(ChatMessage(role: .assistant, content: hint))
            return
        }

        isLoading = true
        defer { isLoading = false }

        do {
            let intent = await IntentRouter.classify(message: trimmed, using: provider)
            switch intent {
            case .chat:
                let reply = try await provider.complete(messages: [systemMessage()] + messages)
                messages.append(ChatMessage(role: .assistant, content: reply))
            case .calendarRead(let readIntent):
                try await handleCalendarRead(readIntent, originalMessage: trimmed, provider: provider)
            case .calendarWrite(let writeIntent):
                try await handleCalendarWrite(writeIntent)
            case .pdfUpload(let url):
                try await handlePDF(url: url)
            }
        } catch {
            messages.append(ChatMessage(role: .assistant, content: "Error: \(error.localizedDescription)"))
        }
    }

    // MARK: - System message

    private func systemMessage() -> ChatMessage {
        let dayFmt = DateFormatter()
        dayFmt.dateFormat = "EEEE, MMMM d, yyyy"
        dayFmt.locale = Locale(identifier: "en_US_POSIX")
        let dateStr = dayFmt.string(from: Date())

        let calStatus = calendarService.isAuthorized
            ? "Google Calendar is connected. You can read and write the user's events."
            : "Google Calendar is not connected. If the user asks about calendar, suggest they connect it in Settings."

        return ChatMessage(role: .system, content: """
        You are a helpful personal assistant in a macOS menu bar app called Guinea Pig Assistant.
        Today is \(dateStr).
        \(calStatus)

        You can: answer questions, manage calendar events, and parse PDF syllabuses for dates.
        Keep replies concise and conversational — this is a compact popup window.
        Never refuse a scheduling or calendar request. For calendar actions, confirm before executing.
        """
        )
    }

    // MARK: - Calendar read

    private func handleCalendarRead(
        _ intent: CalendarReadIntent,
        originalMessage: String,
        provider: any ModelProvider
    ) async throws {
        guard calendarService.isAuthorized else {
            messages.append(ChatMessage(role: .assistant, content: "Connect Google Calendar in Settings to use calendar features."))
            return
        }

        let events: [CalendarEvent]
        switch intent {
        case .upcomingEvents(let days):
            events = try await calendarService.fetchUpcoming(days: days)
        case .eventsOnDate(let date):
            events = try await calendarService.fetchEvents(on: date)
        case .searchEvents(let query):
            let all = try await calendarService.fetchUpcoming(days: 30)
            let lower = query.lowercased()
            events = all.filter { $0.title.lowercased().contains(lower) }
        }

        if events.isEmpty {
            messages.append(ChatMessage(role: .assistant, content: "You have nothing scheduled for that time."))
            return
        }

        let eventList = formatEvents(events)
        let dayFmt = DateFormatter()
        dayFmt.dateFormat = "EEEE, MMMM d"
        dayFmt.locale = Locale(identifier: "en_US_POSIX")
        let todayStr = dayFmt.string(from: Date())

        let calPrompt = ChatMessage(role: .user, content: """
        Today is \(todayStr). The user asked: "\(originalMessage)"

        Their calendar events:
        \(eventList)

        Reply naturally and briefly. List events clearly with time and title. Answer any specific question they had.
        """)
        let reply = try await provider.complete(messages: [systemMessage(), calPrompt])
        messages.append(ChatMessage(role: .assistant, content: reply))
        pendingEventList = events
    }

    // MARK: - Calendar write (Task 2.3)

    private func handleCalendarWrite(_ intent: CalendarWriteIntent) async throws {
        guard calendarService.isAuthorized else {
            messages.append(ChatMessage(role: .assistant, content: "Connect Google Calendar in Settings before adding or changing events."))
            return
        }

        switch intent {
        case .create(let title, let start, let end, let notes, let calendarId):
            let targetId = calendarId ?? calendarService.selectedCalendarIds.first ?? "primary"
            let event = CalendarEvent(
                id: UUID().uuidString,
                title: title,
                start: start,
                end: end,
                isAllDay: false,
                calendarId: targetId,
                calendarName: "My Calendar",
                location: nil,
                notes: notes
            )
            let conflicts = (try? await calendarService.fetchConflicts(from: start, to: end)) ?? []
            if conflicts.isEmpty {
                pendingConfirmation = .create(event)
            } else {
                pendingConfirmation = .createWithConflict(proposed: event, conflicts: conflicts)
            }

        case .deleteByTitle(let title, let approximateDate):
            let matches = try await calendarService.findEvents(titled: title, near: approximateDate)
            if matches.isEmpty {
                messages.append(ChatMessage(role: .assistant, content: "I couldn't find an event called \"\(title)\" to remove."))
            } else {
                pendingConfirmation = .delete(matches[0])
            }

        case .updateByTitle(let title, let approximateDate, let newStart, let newTitle):
            let matches = try await calendarService.findEvents(titled: title, near: approximateDate)
            if matches.isEmpty {
                messages.append(ChatMessage(role: .assistant, content: "I couldn't find an event called \"\(title)\" to update."))
            } else {
                var updated = matches[0]
                if let newStart { updated.start = newStart }
                if let newTitle { updated.title = newTitle }
                pendingConfirmation = .update(original: matches[0], updated: updated)
            }
        }
    }

    // MARK: - Confirmation callbacks (called by EventConfirmationView)

    func confirmCreate(_ event: CalendarEvent) async {
        pendingConfirmation = nil
        isLoading = true
        defer { isLoading = false }
        do {
            let created = try await calendarService.createEvent(event, in: event.calendarId)
            messages.append(ChatMessage(role: .assistant, content: "Done - added \"\(created.title)\" to your calendar."))
        } catch {
            messages.append(ChatMessage(role: .assistant, content: "Failed to add event: \(error.localizedDescription)"))
        }
    }

    func confirmDelete(_ event: CalendarEvent) async {
        pendingConfirmation = nil
        isLoading = true
        defer { isLoading = false }
        do {
            try await calendarService.deleteEvent(id: event.id, calendarId: event.calendarId)
            messages.append(ChatMessage(role: .assistant, content: "Removed \"\(event.title)\" from your calendar."))
        } catch {
            messages.append(ChatMessage(role: .assistant, content: "Failed to remove event: \(error.localizedDescription)"))
        }
    }

    func confirmUpdate(_ event: CalendarEvent) async {
        pendingConfirmation = nil
        isLoading = true
        defer { isLoading = false }
        do {
            let updated = try await calendarService.updateEvent(event)
            messages.append(ChatMessage(role: .assistant, content: "Updated \"\(updated.title)\" on your calendar."))
        } catch {
            messages.append(ChatMessage(role: .assistant, content: "Failed to update event: \(error.localizedDescription)"))
        }
    }

    // MARK: - PDF (Tasks 4.1 - 4.5)

    func importPDF(url: URL) async {
        messages.append(ChatMessage(role: .user, content: "📄 \(url.lastPathComponent)"))
        isLoading = true
        defer { isLoading = false }
        do {
            try await handlePDF(url: url)
        } catch {
            messages.append(ChatMessage(role: .assistant, content: "Error: \(error.localizedDescription)"))
        }
    }

    func handlePDF(url: URL) async throws {
        guard let provider else {
            messages.append(ChatMessage(role: .assistant, content: "Set up an AI provider in Settings to parse PDFs."))
            return
        }

        let text: String
        do {
            text = try SyllabusParser.extractText(from: url)
        } catch {
            messages.append(ChatMessage(role: .assistant, content: "Couldn't read that PDF: \(error.localizedDescription)"))
            return
        }

        messages.append(ChatMessage(role: .assistant, content: "Reading \(url.lastPathComponent)..."))
        let events = try await SyllabusParser.extractEvents(from: text, using: provider)

        messages.removeLast()

        if events.isEmpty {
            messages.append(ChatMessage(role: .assistant, content: "No dates or events found in that document."))
        } else {
            messages.append(ChatMessage(role: .assistant, content: "Found \(events.count) event\(events.count == 1 ? "" : "s") in \(url.lastPathComponent). Review them below before adding to your calendar."))
            pendingConfirmation = .bulkCreate(events)
        }
    }

    func confirmBulkCreate(_ events: [CalendarEvent]) async {
        pendingConfirmation = nil
        guard !events.isEmpty else { return }
        isLoading = true
        defer { isLoading = false }

        let tasksAvailable = tasksService?.isAvailable == true

        var calendarCreated = 0
        var calendarFailed  = 0
        var tasksCreated    = 0

        for event in events {
            do {
                _ = try await calendarService.createEvent(event, in: event.calendarId)
                calendarCreated += 1
            } catch {
                calendarFailed += 1
            }

            if event.eventType == "assignment" && tasksAvailable {
                do {
                    try await tasksService?.createTask(
                        title: event.title,
                        dueDate: event.start,
                        notes: event.notes
                    )
                    tasksCreated += 1
                } catch {
                    // Tasks failures do not block calendar event creation.
                }
            }
        }

        let calendarWord = calendarCreated == 1 ? "event" : "events"
        var msg: String
        if tasksAvailable && tasksCreated > 0 {
            let taskWord = tasksCreated == 1 ? "task" : "tasks"
            msg = "Added \(calendarCreated) \(calendarWord) to Calendar and \(tasksCreated) \(taskWord) to Google Tasks."
        } else if !tasksAvailable {
            msg = "Added \(calendarCreated) \(calendarWord) to Calendar. Connect Google Tasks in Settings to also create tasks."
        } else {
            msg = "Added \(calendarCreated) \(calendarWord) to Calendar."
        }
        if calendarFailed > 0 { msg += " \(calendarFailed) could not be added." }
        messages.append(ChatMessage(role: .assistant, content: msg))
    }

    // MARK: - Helpers

    private func formatEvents(_ events: [CalendarEvent]) -> String {
        let dtFmt = DateFormatter()
        dtFmt.dateFormat = "EEE MMM d 'at' h:mm a"
        let dFmt = DateFormatter()
        dFmt.dateFormat = "EEE MMM d"

        return events.map { e in
            let time = e.isAllDay ? dFmt.string(from: e.start) : dtFmt.string(from: e.start)
            var line = "• \(e.title) [\(e.calendarName)]: \(time)"
            if let loc = e.location { line += " @ \(loc)" }
            return line
        }.joined(separator: "\n")
    }
}

// MARK: - Confirmation payload (Task 2.2 / 2.3)

enum ConfirmationPayload: Identifiable {
    case create(CalendarEvent)
    case createWithConflict(proposed: CalendarEvent, conflicts: [CalendarEvent])
    case delete(CalendarEvent)
    case update(original: CalendarEvent, updated: CalendarEvent)
    case bulkCreate([CalendarEvent])

    var id: String {
        switch self {
        case .create(let e):                    return "create-\(e.id)"
        case .createWithConflict(let e, _):     return "conflict-\(e.id)"
        case .delete(let e):                    return "delete-\(e.id)"
        case .update(_, let e):                 return "update-\(e.id)"
        case .bulkCreate(let evs):              return "bulk-\(evs.first?.id ?? "empty")"
        }
    }
}
