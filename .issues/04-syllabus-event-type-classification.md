# Issue 04 - Syllabus Event Type Classification + Time Defaults

## What to build

Upgrade the syllabus parser so it classifies each extracted event as one of: `assignment`, `exam`, `class_session`, or `other`, then applies the correct time default based on that type.

Currently every event without an explicit time gets a default time (or hallucinates one).
After this change, time defaulting is deterministic and type-driven:
- `assignment` with no time specified -> set time to 23:59 (11:59 PM), timed event
- `exam`, `class_session`, `other` with no time specified -> `isAllDay = true`, no time set

**`SyllabusParser`** internal `RawExtractedEvent` struct gains:
`eventType: String?` with expected values `"assignment"`, `"exam"`, `"class_session"`, `"other"`.

The AI extraction prompt is updated to always output `event_type` as part of its JSON schema.
The prompt should include explicit examples showing correct classification ("HW 1 due" -> assignment, "Midterm Exam" -> exam, "Class meets MWF" -> class_session).

The conversion from `RawExtractedEvent` to `CalendarEvent` applies the defaulting rules above based on `eventType`.
If `eventType` is missing or unrecognised, fall back to `other` behaviour (all-day).

The bulk confirmation checklist in `EventConfirmationView` should show a small type badge on each row: "Assignment", "Exam", or "Other" in muted text next to the event title.

## Acceptance criteria

- [ ] An assignment with no listed time is created at 11:59 PM on the due date, not as an all-day event
- [ ] An exam with no listed time is created as an all-day event
- [ ] An assignment with an explicit time (e.g. "HW 1 due at 5pm") uses that time, not 11:59 PM
- [ ] The bulk confirmation checklist shows a type badge next to each event
- [ ] Events with unrecognised or missing `event_type` default to all-day (safe fallback)
- [ ] Existing unit tests in `CalendarModelsTests` and `IntentRouterTests` still pass

## Blocked by

None - can start immediately
