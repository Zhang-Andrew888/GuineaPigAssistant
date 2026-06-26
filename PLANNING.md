# Feature Planning - GuineaPigAssistant

Reference DEVLOG.md for what's already built before starting any task.
Reference CLAUDE.md for architecture rules (especially: all UI goes through AssistantService, no direct API calls from views, structs for data models, async/await everywhere).

---

## Architecture shared across all features

```
User message
  └─> IntentRouter          classifies intent (chat | cal-read | cal-write | pdf)
        └─> AssistantService  orchestrates the right handler
              ├─> ModelProvider      for freeform AI replies
              ├─> CalendarService    for all Google Calendar operations
              └─> SyllabusParser     for PDF-to-events extraction
```

New files this plan introduces:

| File | Purpose |
|---|---|
| `Integrations/CalendarService.swift` | All Google Calendar API calls + OAuth2 |
| `Integrations/CalendarModels.swift` | Structs: CalendarEvent, CalendarList, etc. |
| `Integrations/OAuthManager.swift` | Token fetch, refresh, Keychain storage |
| `Assistant/IntentRouter.swift` | Classifies user message into an Intent enum |
| `Integrations/SyllabusParser.swift` | PDFKit extraction + date parsing |
| `UI/EventConfirmationView.swift` | Shows proposed events before adding to calendar |
| `UI/CalendarPickerView.swift` | Checkbox list of the user's calendars |

---

## Feature 1 - Read upcoming calendar events

**Goal:** User asks "what's on my calendar this week?" and the AI replies with a formatted list pulled live from Google Calendar.

### Task 1.1 - Google OAuth2 setup and token management

**Agent scope:** Create `Integrations/OAuthManager.swift`.

What to build:
- Implement the Google OAuth2 authorization code flow using `ASWebAuthenticationSession` (no third-party SDK - URLSession only).
- Scopes needed: `https://www.googleapis.com/auth/calendar`.
- Store `access_token` and `refresh_token` in Keychain via `SecretsManager` (add new keys: `.googleAccessToken`, `.googleRefreshToken`, `.googleTokenExpiry`).
- `OAuthManager.authorize() async throws` - opens the browser flow, exchanges the code for tokens, stores them.
- `OAuthManager.validAccessToken() async throws -> String` - returns a fresh token, auto-refreshing if expired (check expiry timestamp in Keychain).
- `OAuthManager.isAuthorized -> Bool` - true if a refresh token is present.
- `OAuthManager.signOut()` - clears all Google tokens from Keychain.

Files to create: `Integrations/OAuthManager.swift`
Files to modify: `Models/SecretsManager.swift` (add the new Key cases)

Dependencies: None. This task is standalone.

Context for agent:
- `SecretsManager.swift` is at `GuineaPigAssistant/Models/SecretsManager.swift`. It has a `Key` enum - add cases there.
- Use `ASWebAuthenticationSession` from the `AuthenticationServices` framework.
- The Google client ID and client secret will be added by the user to Keychain via a Settings field (do not hardcode). Add `SecretsManager.Key` cases: `.googleClientID`, `.googleClientSecret`.
- Redirect URI: `com.andrewz.GuineaPigAssistant:/oauth2callback` (custom scheme).

---

### Task 1.2 - CalendarModels data structs

**Agent scope:** Create `Integrations/CalendarModels.swift` with all shared data types.

What to build:
```swift
struct CalendarEvent: Identifiable, Codable { ... }  // id, title, start, end, calendarId, calendarName, location?, notes?
struct CalendarList: Codable { ... }                  // wraps [CalendarInfo]
struct CalendarInfo: Identifiable, Codable { ... }   // id, summary, backgroundColor, selected
```

Also define `CalendarError: LocalizedError` with cases for network, auth, notFound, encodingFailed.

Files to create: `Integrations/CalendarModels.swift`
Dependencies: None.

---

### Task 1.3 - CalendarService fetch events

**Agent scope:** Create `Integrations/CalendarService.swift` with read operations.

What to build:
- `CalendarService` is a `@MainActor` class that owns an `OAuthManager`.
- `fetchEvents(from: Date, to: Date, calendarIds: [String]) async throws -> [CalendarEvent]` - calls `https://www.googleapis.com/calendar/v3/calendars/{calendarId}/events` for each calendar ID, merges results, sorts by start time.
- `fetchUpcoming(days: Int = 7) async throws -> [CalendarEvent]` - convenience wrapper using today + N days.
- Parse the Google Calendar JSON response into `CalendarEvent` structs (handle both `dateTime` and `date` fields for all-day events).

Files to create: `Integrations/CalendarService.swift`
Files to modify: None yet.
Dependencies: Task 1.1 (OAuthManager), Task 1.2 (CalendarModels).

---

### Task 1.4 - IntentRouter

**Agent scope:** Create `Assistant/IntentRouter.swift`.

What to build:
- `enum Intent`: `.chat(String)`, `.calendarRead(CalendarReadIntent)`, `.calendarWrite(CalendarWriteIntent)`, `.pdfUpload(URL)`.
- `enum CalendarReadIntent`: `.upcomingEvents(days: Int)`, `.eventsOnDate(Date)`, `.searchEvents(query: String)`.
- `enum CalendarWriteIntent`: `.create(title: String, start: Date, end: Date, calendarId: String?)`, `.update(eventId: String, changes: EventChanges)`, `.delete(eventId: String)`.
- `IntentRouter.classify(message: String) async -> Intent` - uses the active `ModelProvider` to classify the message via a short system prompt. Falls back to `.chat` if uncertain.

The classification prompt should be a short system message asking the model to output a JSON tag like `{"intent":"calendar_read","days":7}` so it can be parsed reliably.

Files to create: `Assistant/IntentRouter.swift`
Dependencies: `ModelProvider.swift` (already exists), Task 1.2 (for intent types).

---

### Task 1.5 - Wire IntentRouter into AssistantService

**Agent scope:** Modify `Assistant/AssistantService.swift` and `Integrations/CalendarService.swift`.

What to build:
- Add `calendarService: CalendarService` property to `AssistantService`.
- In `send()`, call `IntentRouter.classify(message:)` before routing.
- For `.calendarRead` intents: fetch events from `CalendarService`, format them as a readable string (e.g. "Tuesday June 30 - 2:00 PM: Team standup"), pass the formatted list into a ModelProvider prompt so the AI can answer naturally, append the reply.
- For `.chat` intents: existing behavior (call `provider.complete(messages:)`).

Files to modify: `Assistant/AssistantService.swift`
Dependencies: Task 1.3, Task 1.4.

---

### Task 1.6 - Google OAuth Settings UI

**Agent scope:** Modify `UI/SettingsView.swift`.

What to build:
- Add a "Google Calendar" section below the AI Provider section.
- If not authorized: show "Connect Google Calendar" button that calls `OAuthManager.authorize()`.
- If authorized: show a green "Connected" label and a "Sign out" button.
- Show an error message if auth fails.

Files to modify: `UI/SettingsView.swift`
Dependencies: Task 1.1.

---

## Feature 2 - Add, remove, and modify calendar events

**Goal:** User says "add a meeting with John tomorrow at 3pm for 1 hour" or "cancel my dentist appointment on Friday" and the AI confirms then executes.

### Task 2.1 - CalendarService write operations

**Agent scope:** Extend `Integrations/CalendarService.swift`.

What to build:
- `createEvent(_ event: CalendarEvent, in calendarId: String) async throws -> CalendarEvent` - POST to `https://www.googleapis.com/calendar/v3/calendars/{calendarId}/events`.
- `updateEvent(_ event: CalendarEvent) async throws -> CalendarEvent` - PATCH to the event URL with only the changed fields.
- `deleteEvent(id: String, calendarId: String) async throws` - DELETE to the event URL.

Files to modify: `Integrations/CalendarService.swift`
Dependencies: Task 1.1, Task 1.2.

---

### Task 2.2 - EventConfirmationView

**Agent scope:** Create `UI/EventConfirmationView.swift`.

What to build:
- A sheet that shows the proposed action before executing it.
- For create: shows title, date/time, duration, calendar name. Two buttons: "Add to Calendar" and "Cancel".
- For update: shows what's changing (before/after for changed fields).
- For delete: shows the event name and a red "Delete" confirmation button.
- Calls back into `AssistantService` via a completion handler on confirm.

Files to create: `UI/EventConfirmationView.swift`
Files to modify: `UI/ContentView.swift` (add `.sheet` for confirmation view)
Dependencies: Task 1.2 (CalendarEvent struct).

---

### Task 2.3 - Wire write intents into AssistantService

**Agent scope:** Modify `Assistant/AssistantService.swift`.

What to build:
- For `.calendarWrite(.create(...))`: use ModelProvider to extract event details from natural language (title, start time, duration, calendar), then surface `EventConfirmationView` with the proposed event. On confirm, call `CalendarService.createEvent()` and reply "Done - added [title] to your calendar."
- For `.calendarWrite(.update(...))`: fetch the matching event, apply changes, show confirmation, call `CalendarService.updateEvent()`.
- For `.calendarWrite(.delete(...))`: find the event by title/date, show confirmation, call `CalendarService.deleteEvent()`.
- Add `@Published var pendingConfirmation: ConfirmationPayload?` to `AssistantService` so `ContentView` can present the sheet.

Files to modify: `Assistant/AssistantService.swift`
Dependencies: Task 2.1, Task 2.2, Task 1.4.

---

## Feature 3 - Multi-calendar support

**Goal:** User has personal, school, and professional Google Calendars. The app fetches from all selected ones and lets them manage which are shown.

### Task 3.1 - Fetch calendar list

**Agent scope:** Extend `Integrations/CalendarService.swift`.

What to build:
- `fetchCalendarList() async throws -> [CalendarInfo]` - GET `https://www.googleapis.com/calendar/v3/users/me/calendarList`, decode into `[CalendarInfo]`.
- Store the user's selected calendar IDs in `UserDefaults` as `[String]` under key `"selectedCalendarIds"`.
- `CalendarService.selectedCalendarIds: [String]` - computed property that reads from UserDefaults, defaults to `["primary"]` if nothing stored.

Files to modify: `Integrations/CalendarService.swift`, `Integrations/CalendarModels.swift`
Dependencies: Task 1.1, Task 1.2.

---

### Task 3.2 - CalendarPickerView

**Agent scope:** Create `UI/CalendarPickerView.swift`.

What to build:
- A list of the user's calendars fetched from `CalendarService.fetchCalendarList()`.
- Each row: a colored dot (using `CalendarInfo.backgroundColor`), the calendar name, and a checkmark toggle.
- Toggling a calendar updates `CalendarService.selectedCalendarIds` in UserDefaults immediately.
- Accessible from Settings under a "Calendars" section.

Files to create: `UI/CalendarPickerView.swift`
Files to modify: `UI/SettingsView.swift` (add "Manage Calendars" navigation link)
Dependencies: Task 3.1.

---

### Task 3.3 - Multi-calendar fetch in all read paths

**Agent scope:** Modify `Integrations/CalendarService.swift`.

What to build:
- Update `fetchEvents(from:to:calendarIds:)` so the default `calendarIds` parameter pulls from `CalendarService.selectedCalendarIds` instead of hardcoding `["primary"]`.
- Events from different calendars should include `calendarName` in the formatted output so the AI can say "from your School calendar."

Files to modify: `Integrations/CalendarService.swift`
Dependencies: Task 3.1.

---

## Feature 4 - PDF syllabus parser

**Goal:** User drops in a PDF syllabus. The app extracts due dates, class times, and exam dates, shows a confirmation list, then adds approved items to Google Calendar.

### Task 4.1 - PDFParser text extraction

**Agent scope:** Create `Integrations/SyllabusParser.swift` (extraction layer only).

What to build:
- `PDFParser.extractText(from url: URL) throws -> String` - uses `PDFKit.PDFDocument` to iterate pages and concatenate text.
- Handle encrypted PDFs gracefully (throw a descriptive error).
- Strip excessive whitespace/newlines but preserve sentence boundaries.

Files to create: `Integrations/SyllabusParser.swift`
Dependencies: None. PDFKit is a system framework, no imports needed beyond `import PDFKit`.

---

### Task 4.2 - Date and event extraction from text

**Agent scope:** Extend `Integrations/SyllabusParser.swift`.

What to build:
- `SyllabusParser.extractEvents(from text: String, using provider: any ModelProvider) async throws -> [CalendarEvent]` - sends a structured prompt to the AI model asking it to return a JSON array of events from the text. The prompt should specify the output schema explicitly.
- Define a `RawExtractedEvent` decodable struct for the AI's JSON output (title, dateString, timeString?, durationMinutes?, calendarHint?).
- Convert `RawExtractedEvent` → `CalendarEvent` using `DateFormatter` with multiple format fallbacks (handles "October 5", "10/5/2026", "Mon Oct 5 at 11:59pm", etc.).
- Filter out events with unparseable dates rather than crashing.

Files to modify: `Integrations/SyllabusParser.swift`
Dependencies: Task 4.1, `ModelProvider.swift` (already exists).

---

### Task 4.3 - EventConfirmationView bulk mode

**Agent scope:** Extend `UI/EventConfirmationView.swift`.

What to build:
- A second mode for bulk review: a scrollable list of extracted events, each with a checkmark (checked by default), an editable title, and an editable date/time.
- "Add X events" button at the bottom adds all checked events.
- "Deselect All" / "Select All" convenience buttons.
- Reuses the single-event confirmation sheet from Task 2.2 by adding a `mode` enum (`.single` vs `.bulk([CalendarEvent])`).

Files to modify: `UI/EventConfirmationView.swift`
Dependencies: Task 2.2, Task 1.2.

---

### Task 4.4 - PDF drop and file picker in ContentView

**Agent scope:** Modify `UI/ContentView.swift`.

What to build:
- Add a paperclip button in the input bar that opens `NSOpenPanel` filtered to `.pdf` files.
- Also support drag-and-drop of a PDF onto the chat window (`.onDrop(of: [.pdf])`).
- On file selection, call `AssistantService.handlePDF(url:)` which runs the parser and triggers the bulk confirmation sheet.
- Show a "Parsing PDF..." loading state while extraction runs.

Files to modify: `UI/ContentView.swift`, `Assistant/AssistantService.swift`
Dependencies: Task 4.2, Task 4.3.

---

### Task 4.5 - Wire parser into AssistantService + CalendarService batch add

**Agent scope:** Modify `Assistant/AssistantService.swift`.

What to build:
- `AssistantService.handlePDF(url: URL) async` - calls `SyllabusParser.extractEvents()`, sets `pendingConfirmation = .bulkEvents([...])`.
- On user confirmation, call `CalendarService.createEvent()` for each approved event, collecting successes and failures.
- Append a summary message: "Added 12 events to your School calendar. 1 event had an unreadable date and was skipped."

Files to modify: `Assistant/AssistantService.swift`
Dependencies: Task 4.3, Task 4.4, Task 2.1.

---

## Task dependency map

```
1.1 OAuthManager
 └─> 1.3 CalendarService (read)
       └─> 1.5 Wire into AssistantService (read)
 └─> 2.1 CalendarService (write)
       └─> 2.3 Wire into AssistantService (write)
 └─> 3.1 Fetch calendar list
       └─> 3.2 CalendarPickerView
       └─> 3.3 Multi-calendar fetch

1.2 CalendarModels ─> feeds into everything

1.4 IntentRouter ─> 1.5, 2.3

1.6 OAuth Settings UI (can be done after 1.1, independent of 1.3+)

4.1 PDF text extraction
 └─> 4.2 Date extraction
       └─> 4.3 Bulk confirmation UI
             └─> 4.4 PDF drop in ContentView
                   └─> 4.5 Wire parser into AssistantService
```

## Recommended build order

| Step | Tasks | Can parallelize? |
|---|---|---|
| 1 | 1.1, 1.2, 4.1 | Yes - all independent |
| 2 | 1.3, 1.4, 2.1, 3.1 | Yes - all depend only on step 1 |
| 3 | 1.5, 2.2, 3.2, 4.2 | Mostly yes |
| 4 | 1.6, 2.3, 3.3, 4.3 | Yes |
| 5 | 4.4, 4.5 | Sequential (4.5 needs 4.4) |

## Notes for agents

- Never store OAuth tokens in UserDefaults. Use `SecretsManager` (Keychain).
- Never call `CalendarService` directly from a view. Route through `AssistantService`.
- All new data types should be structs.
- Use `async/await` everywhere. No completion handlers.
- The confirmation step before any calendar mutation is non-negotiable.
- Google Calendar API base URL: `https://www.googleapis.com/calendar/v3`
- The user has three calendars: personal, school, and professional. Default selected = all three after first fetch.
- PDFKit is already available - no package import needed.
- `ASWebAuthenticationSession` requires the `AuthenticationServices` framework.
