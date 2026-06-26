# Issue 05 - Course Name Prefixing + Semantic Duplicate Detection

## What to build

Every event extracted from a syllabus should be prefixed with the course name ("CS 1110 - HW 1", not "HW 1").
Before any event is added to the calendar, an AI semantic check should detect if a similar event already exists on that date, flagging likely duplicates in the bulk confirmation UI.

**Course name extraction:**
`SyllabusParser` gains a pre-pass method `extractCourseName(from text: String, using provider: ModelProvider) async throws -> String?` that sends a short prompt asking for the course code and name from the document header (e.g. "CS 1110 - Introduction to Computing").
If found, `AssistantService.handlePDF()` prefixes all extracted event titles: `"\(courseCode) - \(originalTitle)"`.
If not found, `AssistantService` sends a chat message asking "What course is this syllabus for?" and waits for the user's reply before proceeding with extraction.
The reply is then used as the prefix.

**Semantic duplicate detection:**
After extraction and prefixing, before populating `pendingConfirmation = .bulkCreate(events)`, `AssistantService` groups the proposed events by date.
For each date that has proposed events, it calls `CalendarService.fetchEvents(on: date)` to get existing events on that day, then sends a single AI prompt:

"Existing events on [date]: [list]. Proposed events: [list]. For each proposed event, reply YES if a semantically similar event already exists, NO if not. Reply as a JSON array in the same order as proposed events: [true, false, ...]."

Events flagged as duplicates are marked with a `isDuplicateSuspect: Bool` field.
`EventConfirmationView`'s bulk checklist shows a warning badge ("Possible duplicate") on flagged rows.
The checkbox for flagged rows defaults to unchecked (the user must actively choose to include them).
Non-flagged rows remain checked by default.

The duplicate check is batched per date (one AI call per date, not per event) to keep latency acceptable.

## Acceptance criteria

- [ ] Every event title extracted from a syllabus is prefixed with the course code ("CS 1110 - HW 1")
- [ ] If the parser cannot find the course name, the app asks in chat before continuing
- [ ] Re-importing the same syllabus flags previously-created events as likely duplicates
- [ ] Duplicate-suspect events appear unchecked by default in the bulk confirmation list
- [ ] A "Possible duplicate" badge is visible on flagged rows
- [ ] Non-duplicate events remain checked by default
- [ ] Two different courses with the same assignment name (e.g. CS 1110 HW 1 vs MATH 2210 HW 1) are NOT flagged as duplicates of each other
- [ ] The duplicate check makes at most one AI call per unique date, not one per event

## Blocked by

- Issue 04 (Syllabus Event Type Classification) - the `eventType` field and updated extraction pipeline must exist before prefixing and duplicate detection are layered on top
