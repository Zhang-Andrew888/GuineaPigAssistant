# PRD: Guinea Pig Assistant - Usability Improvements

## Problem Statement

The app is functionally complete at the infrastructure level but feels like a prototype in daily use.
When asking about calendar events, the response is a wall of AI-generated prose that is hard to scan in a small menu bar popup.
The PDF syllabus parser hallucinates times when none are specified in the document, and treats every event the same regardless of whether it is an assignment or an exam.
There is no class-name context prefixed to extracted events, making it impossible to distinguish "CS 1110 - HW 1" from "MATH 2210 - HW 1".
The app will happily create duplicate events or schedule over existing ones without warning.
Assignments extracted from syllabuses never appear in Google Tasks, only in Google Calendar, missing the checkable to-do workflow students actually use.
Recurring class session events (e.g. "meets MWF 10-11am through December") are not inferred from syllabuses, so the student's actual class schedule never makes it onto the calendar.

## Solution

Ship four targeted improvements that together make the app genuinely useful as a daily student assistant:

1. Replace AI prose responses to calendar queries with structured event cards, and polish message bubbles and the event confirmation sheet.
2. Add hard-block conflict detection before any event is written to Google Calendar.
3. Upgrade the syllabus parser to classify event types, prefix events with the course name, infer recurring class sessions, use AI semantic duplicate detection, and apply correct time defaults per event type.
4. Integrate Google Tasks so assignment due dates are written to both Calendar and Tasks simultaneously.

## User Stories

1. As a student, I want calendar event responses to show structured cards with title, time, and calendar color, so that I can scan my schedule at a glance without reading a paragraph.
2. As a student, I want a one-line AI summary above the event card list ("You have 3 events today, back-to-back from 10am-1pm"), so that I get the big picture before drilling into details.
3. As a student, I want message bubbles to be visually polished and readable, so that the chat window feels like a real product rather than a prototype.
4. As a student, I want the event confirmation sheet to clearly show what is about to be added, so that I feel confident tapping "Add to Calendar."
5. As a student, I want the app to block scheduling a new event when it conflicts with an existing one, so that I never accidentally double-book myself.
6. As a student, I want to see which existing event conflicts with my new one before I confirm, so that I can make an informed decision.
7. As a student, I want to explicitly confirm a conflict override before the event is created, so that I always have control over my calendar.
8. As a student, I want assignment due dates from my syllabus to default to 11:59 PM when no time is specified, so that they appear at the correct position in my calendar.
9. As a student, I want exams and other non-assignment events from my syllabus to be created as all-day events when no time is specified, so that they do not clutter my time grid with a fake time.
10. As a student, I want every event extracted from a syllabus to be prefixed with the course name ("CS 1110 - HW 1"), so that I can tell which class each event belongs to.
11. As a student, I want the parser to try to extract my recurring class meeting schedule from the syllabus header automatically, so that my actual class times appear on the calendar without manual entry.
12. As a student, I want the app to ask me for the class meeting schedule if it cannot parse it from the syllabus, so that I can fill in what the AI missed.
13. As a student, I want recurring class sessions to be added as Google Calendar recurring events ending in December of the current academic year, so that I do not have to create them one by one.
14. As a student, I want the app to perform an AI semantic duplicate check before adding any event from a syllabus, so that re-parsing the same PDF never creates duplicate events.
15. As a student, I want duplicate detection to match on both title and date (not title alone), so that "CS 1110 - HW 1" and "MATH 2210 - HW 1" are never confused with each other.
16. As a student, I want the app to warn me if a semantically similar event already exists on that date, so that I can choose to skip or override it.
17. As a student, I want assignment due dates from my syllabus to be added to Google Tasks as well as Google Calendar, so that I can check them off as I complete them.
18. As a student, I want Tasks created from syllabuses to use the same 11:59 PM default as Calendar events when no due time is specified, so that both systems stay in sync.
19. As a student, I want to authorize Google Tasks access once through the existing Settings OAuth flow, so that I do not have to go through a separate setup process.
20. As a student, I want the app to confirm how many Calendar events and Tasks were created after a syllabus import, so that I know the full result at a glance.

## Implementation Decisions

### Event card rendering

Calendar read responses currently produce a `ChatMessage` with plain text.
The `AssistantService.handleCalendarRead()` method should be extended to also populate a new `@Published var pendingEventList: [CalendarEvent]?` property alongside the AI summary message.
`ContentView` renders this list as a `EventCardList` view injected directly into the chat scroll view below the AI summary bubble, not as a separate sheet.
Each card shows: calendar color dot, event title, formatted time (or "All day"), and calendar name.
The AI summary message is still generated and shown above the cards.
When `pendingEventList` is cleared (new message sent), the cards disappear.

### Message bubble and confirmation sheet polish

`MessageBubble` in `ContentView.swift` is the only component to modify for bubble polish.
The existing `EventConfirmationView` structure (header / detail area / action bar) is sound; the focus is visual refinement (spacing, typography, color usage for the destructive delete path), not structural change.

### Conflict detection

A new method `CalendarService.fetchConflicts(at start: Date, end: Date) async throws -> [CalendarEvent]` fetches events in the given time window across all selected calendars and returns any that overlap.
`AssistantService.handleCalendarWrite(.create(...))` calls this before setting `pendingConfirmation`.
If conflicts exist, it sets a new `ConfirmationPayload` case: `.createWithConflict(proposed: CalendarEvent, conflicts: [CalendarEvent])`.
`EventConfirmationView` adds a `.createWithConflict` branch that shows the conflicting events in a warning section above the normal "Add to Calendar?" layout.
The user must explicitly tap "Add Anyway" (distinct from the normal "Add to Calendar" label) to proceed.
All-day events are excluded from conflict checks (they do not block time).

### Syllabus event type classification

`SyllabusParser.extractEvents()` currently returns `[CalendarEvent]`.
The internal `RawExtractedEvent` decodable struct gains a new `eventType: String?` field (`"assignment"`, `"exam"`, `"class_session"`, `"other"`).
The AI extraction prompt is updated to instruct the model to always output `event_type`.
Time defaulting logic:
- `assignment` with no time -> set time to 23:59 (11:59 PM)
- all other types with no time -> `isAllDay = true`, no time set

### Course name prefixing

The syllabus import flow in `AssistantService.importPDF(url:)` gains a `courseName: String?` parameter path.
Before calling `SyllabusParser.extractEvents()`, the parser (or a pre-pass prompt) extracts the course name/code from the document header.
If found, all extracted event titles are prefixed: `"\(courseCode) - \(originalTitle)"`.
If not found, the app asks in chat: "What course is this syllabus for?" and waits for the reply before continuing extraction.

### Recurring class session inference

`SyllabusParser` gains a new method `extractRecurringSchedule(from text: String, using provider: ModelProvider) async throws -> RecurringSchedule?` where `RecurringSchedule` is a new struct:

```swift
struct RecurringSchedule {
    let weekdays: [Int]       // Calendar.Weekday raw values, e.g. [2, 4] for Mon/Wed
    let startTime: DateComponents
    let endTime: DateComponents
    let semesterEnd: Date
}
```

If the model returns a schedule with high confidence, `AssistantService` creates Google Calendar recurring events (RRULE-based) for each class session from today through `semesterEnd`.
If the model cannot find the schedule or confidence is low, the app asks in chat: "I couldn't find your class meeting times. When does this class meet, and when does the semester end?"

### AI semantic duplicate detection

Before adding each event from a syllabus bulk import, `CalendarService` fetches events on the same date and passes the list plus the proposed event title to the active `ModelProvider` with a short classification prompt: "Does any of these events refer to the same thing as '\(title)'? Reply YES or NO."
If YES, the event is flagged as a likely duplicate and shown with a warning badge in `EventConfirmationView`'s bulk checklist.
The user can still choose to include it via the checkbox.

### Google Tasks integration

A new `TasksService` class mirrors the structure of `CalendarService`.
It uses the same `OAuthManager` but requires an additional OAuth scope: `https://www.googleapis.com/auth/tasks`.
The OAuth scope list in `OAuthManager` is extended; existing authorized users will be prompted to re-authorize when they next open Settings (show a "Calendar + Tasks permissions needed" banner).
`TasksService.createTask(title: String, dueDate: Date, notes: String?) async throws` - POST to `https://tasks.googleapis.com/tasks/v1/lists/@default/tasks`.
`AssistantService.confirmBulkCreate()` is updated to call both `calendarService.createEvent()` and `tasksService.createTask()` for every event with `eventType == "assignment"`.
The summary message reports both: "Added 8 events to Calendar and 8 tasks to Google Tasks. 1 event skipped (duplicate)."
`TasksService.isAvailable: Bool` returns true only when Google is authorized and the Tasks scope is present.
If Tasks scope is missing, the bulk create still succeeds for Calendar only, and the summary notes "Connect Google Tasks in Settings to also add tasks."

## Testing Decisions

A good test verifies observable behavior at the highest seam available - what flows in and what comes out - without asserting on internal implementation.
Tests should use `MockModelProvider` (already established in `IntentRouterTests`) and never call real APIs.

Modules to test:

- `SyllabusParser` - the richest pure-function seam in the app. New tests should cover: `assignment` type produces 23:59 time when no time given; `exam` type with no time produces `isAllDay = true`; course code prefix is correctly prepended; `extractRecurringSchedule` returns a valid `RecurringSchedule` when the model outputs the expected JSON; returns `nil` when the model output is ambiguous. Prior art: `CalendarModelsTests` shows how to test decodable structs and transformation logic.

- `CalendarService` conflict detection - unit-test `fetchConflicts` using a mock URLSession that returns a canned events list, verify it returns the right overlap events and excludes all-day events. Prior art: existing `CalendarModelsTests` pattern for testing service-layer data transforms.

- `IntentRouter` - no new intent types are added, but existing tests in `IntentRouterTests` should be extended to verify that the date reference block still resolves correctly for edge cases introduced by the new date-defaulting rules.

- `TasksService` - unit-test `createTask` using a mock URLSession, verify the correct JSON body is produced for an assignment with no time (23:59 due date), and for one with an explicit time. Mirror the pattern used for `CalendarService` write tests.

- `EventConfirmationView` (UI test) - the main chat flow UI test should be extended to cover the conflict path: given a pre-seeded calendar event, asserting that the "Add Anyway" button appears when a conflicting event exists.

## Out of Scope

- CoreML and Core AI local model inference (blocked on stable SDK and model availability).
- Chat history persistence across app launches.
- Google Calendar recurring event editing or deletion after creation.
- Support for multiple Google accounts.
- Reminder notifications or push alerts.
- Any UI changes to the menu bar icon or floating panel behavior.
- iCloud Calendar or any non-Google calendar provider.

## Further Notes

- The Google Tasks re-authorization prompt should be non-blocking: the app continues to work for Calendar-only users who decline Tasks access.
- The `semesterEnd` date for recurring class sessions should default to the last day of the current semester (December for fall, May for spring) if the syllabus does not state one explicitly - the AI should infer this from context clues like "Final Exam: December 12."
- The conflict check window should use the proposed event's start and end time exactly. A 1-minute event at 2:00 PM should not block a meeting at 2:01 PM.
- Event card color dots should use the `CalendarInfo.backgroundColor` hex string already stored on each `CalendarEvent.calendarName` - `CalendarService` should cache the color map from `fetchCalendarList()` so it is available at render time without an additional network call.
- The semantic duplicate check prompt should be kept under 200 tokens to avoid adding significant latency to bulk imports. Batch the check: send all events-on-that-day plus all proposed titles in a single prompt rather than one call per event.
