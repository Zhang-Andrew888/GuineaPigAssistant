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

        // If we're waiting for the user to name the course, that takes priority.
        if let pending = pendingCourseNameRequest {
            pendingCourseNameRequest = nil
            var prefixed = pending.events.map { event in
                var e = event
                e.title = "\(trimmed) - \(event.title)"
                return e
            }
            if let provider {
                prefixed = await markDuplicateSuspects(in: prefixed, using: provider)
            }
            messages.append(ChatMessage(role: .assistant, content: "Found \(prefixed.count) event\(prefixed.count == 1 ? "" : "s") in \(pending.fileName). Review them below before adding to your calendar."))
            pendingConfirmation = .bulkCreate(prefixed)
            return
        }

        // If we're waiting for the user to supply their class meeting schedule, use this reply.
        if pendingRecurringScheduleText != nil {
            await handleRecurringScheduleReply(trimmed)
            return
        }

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
        try await processSyllabusText(text, fileName: url.lastPathComponent)
    }

    /// Internal entry point for syllabus text processing (also used in tests).
    func processSyllabusText(_ text: String, fileName: String) async throws {
        guard let provider else { return }

        // Strip the "Reading..." message if it was added before this call.
        let readingMsg = "Reading \(fileName)..."
        let hadReadingMsg = messages.last?.content == readingMsg

        async let courseNameTask = SyllabusParser.extractCourseName(from: text, using: provider)
        async let extractedEventsTask = SyllabusParser.extractEvents(from: text, using: provider)
        async let recurringScheduleTask = SyllabusParser.extractRecurringSchedule(from: text, using: provider)

        let courseName = try await courseNameTask
        var events = try await extractedEventsTask
        let schedule = try await recurringScheduleTask

        if hadReadingMsg { messages.removeLast() }

        // Generate recurring class session events if a schedule was found.
        var recurringEvents: [CalendarEvent] = []
        if let schedule {
            recurringEvents = SyllabusParser.generateEvents(from: schedule)
        } else {
            pendingRecurringScheduleText = text
            messages.append(ChatMessage(role: .assistant, content: "I couldn't find your class meeting times in the syllabus. When does this class meet, and when does the semester end?"))
        }

        if events.isEmpty && recurringEvents.isEmpty {
            messages.append(ChatMessage(role: .assistant, content: "No dates or events found in that document."))
            return
        }

        if let name = courseName {
            // Prefix all event titles with the course name.
            events = events.map { event in
                var e = event
                e.title = "\(name) - \(event.title)"
                return e
            }
            events = await markDuplicateSuspects(in: events, using: provider)
            let allEvents = events + recurringEvents
            var summary = "Found \(allEvents.count) event\(allEvents.count == 1 ? "" : "s") in \(fileName)"
            if !recurringEvents.isEmpty {
                summary += " (including \(recurringEvents.count) recurring class session\(recurringEvents.count == 1 ? "" : "s"))"
            }
            summary += ". Review them below before adding to your calendar."
            messages.append(ChatMessage(role: .assistant, content: summary))
            pendingConfirmation = .bulkCreate(allEvents)
        } else {
            // Course name unknown — ask the user before proceeding.
            pendingCourseNameRequest = PendingCourseNameRequest(text: text, events: events, fileName: fileName)
            messages.append(ChatMessage(role: .assistant, content: "What course is this syllabus for?"))
        }
    }

    // MARK: - Semantic duplicate detection (Issue 05)

    /// Groups proposed events by calendar date, fetches existing events per date,
    /// and makes ONE AI call per date to detect semantic duplicates.
    /// Returns events with `isDuplicateSuspect` set appropriately.
    private func markDuplicateSuspects(in events: [CalendarEvent], using provider: any ModelProvider) async -> [CalendarEvent] {
        let dateFmt = DateFormatter()
        dateFmt.dateFormat = "yyyy-MM-dd"
        dateFmt.locale = Locale(identifier: "en_US_POSIX")

        // Group proposed events by calendar day.
        var byDay: [String: [Int]] = [:]  // dateKey -> indices into events
        for (index, event) in events.enumerated() {
            let key = dateFmt.string(from: event.start)
            byDay[key, default: []].append(index)
        }

        var result = events

        for (dateKey, indices) in byDay {
            guard let date = dateFmt.date(from: dateKey) else { continue }

            let existing = (try? await calendarService.fetchEvents(on: date)) ?? []
            guard !existing.isEmpty else { continue }

            let proposed = indices.map { events[$0] }
            let existingList = existing.map { "- \($0.title)" }.joined(separator: "\n")
            let proposedList = proposed.map { "- \($0.title)" }.joined(separator: "\n")

            let prompt = """
            Existing events on \(dateKey):
            \(existingList)

            Proposed events:
            \(proposedList)

            For each proposed event, reply YES if a semantically similar event already exists, NO if not.
            Reply as a JSON array in the same order as proposed events: [true, false, ...]
            """

            let raw = (try? await provider.complete(messages: [ChatMessage(role: .user, content: prompt)])) ?? "[]"
            let flags = parseBoolArray(raw)

            for (i, idx) in indices.enumerated() {
                if i < flags.count && flags[i] {
                    result[idx].isDuplicateSuspect = true
                }
            }
        }

        return result
    }

    private func parseBoolArray(_ raw: String) -> [Bool] {
        guard let start = raw.firstIndex(of: "["),
              let end = raw.lastIndex(of: "]") else { return [] }
        let jsonStr = String(raw[start...end])
        guard let data = jsonStr.data(using: .utf8),
              let arr = try? JSONDecoder().decode([Bool].self, from: data)
        else { return [] }
        return arr
    }

    // MARK: - Pending course name state (Issue 05)

    struct PendingCourseNameRequest {
        let text: String
        let events: [CalendarEvent]
        let fileName: String
    }

    private(set) var pendingCourseNameRequest: PendingCourseNameRequest?

    // MARK: - Recurring schedule follow-up (Issue 06)

    private var pendingRecurringScheduleText: String?

    func handleRecurringScheduleReply(_ userText: String) async {
        guard let syllabusText = pendingRecurringScheduleText, let provider else { return }
        pendingRecurringScheduleText = nil

        let prompt = """
        The user was asked when their class meets. They replied: "\(userText)"

        Also, the syllabus text (for context):
        \(String(syllabusText.prefix(2000)))

        Extract the meeting schedule and return JSON (same format as before):
        {
          "weekdays": [array of ints, 2=Mon 3=Tue 4=Wed 5=Thu 6=Fri],
          "start_time": {"hour": int, "minute": int},
          "end_time": {"hour": int, "minute": int},
          "semester_end": "YYYY-MM-DD" or null,
          "course_name": "string or empty"
        }
        If you cannot parse it, return: {"error": "not_found"}
        """

        do {
            let raw = try await provider.complete(messages: [ChatMessage(role: .user, content: prompt)])
            if let schedule = SyllabusParser.parseRecurringScheduleFromReply(raw) {
                let events = SyllabusParser.generateEvents(from: schedule)
                if events.isEmpty {
                    messages.append(ChatMessage(role: .assistant, content: "I couldn't generate any upcoming class sessions from that schedule."))
                } else {
                    messages.append(ChatMessage(role: .assistant, content: "Got it - I found \(events.count) class session\(events.count == 1 ? "" : "s") to add. Review them below."))
                    if case .bulkCreate(let existing) = pendingConfirmation {
                        pendingConfirmation = .bulkCreate(existing + events)
                    } else {
                        pendingConfirmation = .bulkCreate(events)
                    }
                }
            } else {
                messages.append(ChatMessage(role: .assistant, content: "I still couldn't parse that schedule. Please use a format like \"MWF 10:10-11:00am, ends December 15\"."))
            }
        } catch {
            messages.append(ChatMessage(role: .assistant, content: "Error: \(error.localizedDescription)"))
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
