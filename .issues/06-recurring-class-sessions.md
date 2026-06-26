# Issue 06 - Recurring Class Session Inference

## What to build

When a syllabus is imported, the parser should attempt to extract the recurring class meeting schedule (days of week, start/end time, semester end date) and offer to create recurring Google Calendar events for every class session.

**`SyllabusParser`** gains a new method:
`extractRecurringSchedule(from text: String, using provider: ModelProvider) async throws -> RecurringSchedule?`

`RecurringSchedule` is a new struct:
```swift
struct RecurringSchedule {
    let weekdays: [Int]         // Calendar.Weekday raw values (2=Mon, 3=Tue, 4=Wed, 5=Thu, 6=Fri)
    let startTime: DateComponents
    let endTime: DateComponents
    let semesterEnd: Date
    let courseName: String
}
```

The AI prompt asks the model to extract the meeting pattern from the syllabus header (e.g. "MWF 10:10-11:00am", "TR 2:30-3:45pm").
If the model returns a schedule with all required fields, `AssistantService` generates individual `CalendarEvent` instances for each occurrence from today through `semesterEnd` on the specified weekdays and times.
These are added to `pendingConfirmation = .bulkCreate(events)` alongside the other extracted events, tagged with `eventType = "class_session"`.

If the model cannot confidently extract the schedule (missing weekdays, missing time, or missing semester end), `AssistantService` sends a chat message: "I couldn't find your class meeting times in the syllabus. When does this class meet, and when does the semester end?" and waits for the user's reply before generating recurring events.
The reply is parsed with a second short AI call to extract the schedule.

`semesterEnd` default: if neither the syllabus nor the user specifies an end date, default to the last Friday of December of the current year for fall semester, or the last Friday of April for spring semester (inferred from the current month at import time).

Recurring class session events should use the course-prefixed title from Issue 05: e.g. "CS 1110 - Lecture".

## Acceptance criteria

- [ ] A syllabus that states "Meets MWF 10:10-11:00am" produces recurring Mon/Wed/Fri events at that time through the semester end
- [ ] A syllabus with no meeting time triggers an in-chat question before any events are created
- [ ] The user's chat reply (e.g. "TTh 2:30-3:45pm, ends December 12") is parsed and used correctly
- [ ] Recurring events use the course-prefixed title ("CS 1110 - Lecture")
- [ ] Recurring events appear in the bulk confirmation checklist alongside assignment events
- [ ] If the semester end date is not found in the syllabus or the user's reply, a sensible default is used (last Friday of December or April)
- [ ] No recurring events are created before today's date

## Blocked by

- Issue 04 (Syllabus Event Type Classification) - `class_session` event type must exist in the pipeline
