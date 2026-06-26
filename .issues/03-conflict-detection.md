# Issue 03 - Conflict Detection Hard Block

## What to build

Before any event is written to Google Calendar via a manual chat request (e.g. "add dentist tomorrow at 2pm"), check whether the proposed time window overlaps an existing event.
If a conflict exists, present a hard-block confirmation that shows the conflicting event and requires explicit override to proceed.

**`CalendarService`** gains a new method:
`fetchConflicts(from start: Date, to end: Date) async throws -> [CalendarEvent]`
This fetches events across all selected calendars in the given window and returns any that overlap.
All-day events are excluded from conflict checks (they do not block time).

**`AssistantService.handleCalendarWrite(.create(...))`** calls `fetchConflicts` before setting `pendingConfirmation`.
- If no conflicts: existing behavior - set `pendingConfirmation = .create(event)`.
- If conflicts exist: set `pendingConfirmation = .createWithConflict(proposed: event, conflicts: [CalendarEvent])`.

**`ConfirmationPayload`** gains a new case: `.createWithConflict(proposed: CalendarEvent, conflicts: [CalendarEvent])`.

**`EventConfirmationView`** adds a `.createWithConflict` branch:
- Shows a yellow warning banner listing the conflicting event(s) by name and time
- Shows the proposed event details below, same layout as the `.create` case
- Action bar has "Add Anyway" (accent color) and "Cancel" - NOT the standard "Add to Calendar" label, to force the user to acknowledge the conflict
- Tapping "Add Anyway" calls `assistantService.confirmCreate(proposed)` and dismisses

## Acceptance criteria

- [ ] "Add dentist at 2pm" when a 2pm meeting already exists shows the conflict warning before any write
- [ ] The warning names the conflicting event and its time
- [ ] Tapping "Add Anyway" creates the event and reports success in chat
- [ ] Tapping "Cancel" clears the pending confirmation and does nothing to the calendar
- [ ] Scheduling at a time with no conflict proceeds to the normal "Add to Calendar?" sheet without any conflict UI
- [ ] All-day events on the same day do not trigger a conflict warning
- [ ] Conflict check runs across all currently selected calendars, not just primary

## Blocked by

None - can start immediately
