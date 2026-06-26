# Issue 07 - Google Tasks Integration

## What to build

Assignment events extracted from syllabuses should be created in both Google Calendar and Google Tasks simultaneously.
This requires a new `TasksService`, an additional OAuth scope, and updates to the bulk create confirmation flow.

**`TasksService`** is a new `@MainActor` class mirroring the structure of `CalendarService`.
It uses the same `OAuthManager` for token management.
Key method: `createTask(title: String, dueDate: Date, notes: String?) async throws`
This POSTs to `https://tasks.googleapis.com/tasks/v1/lists/@default/tasks` with the task title, due date (RFC 3339), and optional notes.
`TasksService.isAvailable: Bool` returns true when Google is authorized AND the Tasks scope is present.

**OAuth scope extension:**
`OAuthManager` currently requests `https://www.googleapis.com/auth/calendar`.
The scope list is extended to also include `https://www.googleapis.com/auth/tasks`.
Existing authorized users will not have the Tasks scope - detect this by attempting a Tasks API call and catching the 403, then surfacing a "Reconnect Google to enable Tasks" banner in Settings.
Users who reconnect get both scopes in one auth flow.

**`AssistantService.confirmBulkCreate()`** is updated:
For each approved event where `eventType == "assignment"`:
1. Create the Calendar event (existing behavior)
2. If `tasksService.isAvailable`, also call `tasksService.createTask(title: event.title, dueDate: event.start, notes: event.notes)`

The summary message at the end reports both counts:
"Added 8 events to Calendar and 8 tasks to Google Tasks. 1 event skipped (duplicate)."
If Tasks is not available: "Added 8 events to Calendar. Connect Google Tasks in Settings to also create tasks."

**`SettingsView`** shows a "Google Tasks" status row below the Google Calendar section:
- If Calendar not connected: row is hidden (Tasks requires Calendar auth)
- If Calendar connected but Tasks scope missing: "Reconnect to enable Tasks" button
- If both scopes present: green "Connected" badge

**Due date defaulting for Tasks:**
Tasks created from assignments with no explicit time use 23:59 (11:59 PM) as the due time, consistent with Calendar event defaulting from Issue 04.

## Acceptance criteria

- [ ] After reconnecting Google with the new scopes, importing a syllabus creates both Calendar events and Tasks for every assignment
- [ ] Exams and other non-assignment events are added to Calendar only, not Tasks
- [ ] Tasks due dates default to 11:59 PM when the assignment has no explicit time
- [ ] Tasks due dates use the explicit time when one is provided
- [ ] The post-import summary message correctly counts Calendar events and Tasks created
- [ ] If the Tasks scope is missing, the app still creates Calendar events and shows a "Connect Google Tasks in Settings" note
- [ ] SettingsView shows the Tasks connection status and a reconnect prompt when the scope is missing
- [ ] A Tasks API 403 (scope missing) does not crash the app or block Calendar event creation

## Blocked by

- Issue 04 (Syllabus Event Type Classification) - `eventType == "assignment"` must be available to know which events to send to Tasks
