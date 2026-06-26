# GuineaPigAssistant - Dev Log

A running log of major feature changes.
Reference this file when resuming work after a context reset.

---

## [2026-06-25] Claude API integration + chat UI wired up

**ClaudeProvider** (`Models/ClaudeProvider.swift`) - implements `ModelProvider` via URLSession to `api.anthropic.com/v1/messages` using `claude-sonnet-4-6`.
Sends full message history, decodes the first `text` content block.

**SecretsManager** (`Models/SecretsManager.swift`) - Keychain wrapper for named secret keys.
Claude API key is stored under `Key.claudeAPIKey`; never written to disk or UserDefaults.

**AssistantService** (`Assistant/AssistantService.swift`) - `updateProvider()` now instantiates `ClaudeProvider` from Keychain.
`send()` routes through the active provider and appends the assistant reply or an inline error message.
Added `isLoading: Bool` published state.

**ContentView** (`UI/ContentView.swift`) - chat area renders `MessageBubble` views (user = right/accent, assistant = left/secondary).
`sendMessage()` calls `assistantService.send()`.
Header shows active provider name and a spinner while loading.
Auto-scrolls to the bottom on new messages.

**SettingsView** (`UI/SettingsView.swift`) - added `SecureField` + Save button for the Claude API key.
Save writes to Keychain and re-initialises the active provider.

---

## [2026-06-25] Bug fix - SettingsView had no dismiss button

Added `@Environment(\.dismiss)` and a "Done" button to the header of `SettingsView`.
Without it, users were trapped on the settings sheet with no way to close it.

---

## [Earlier] Foundation: model abstraction + CoreML provider

**ModelProvider** (`Models/ModelProvider.swift`) - protocol with `name: String` and `complete(messages:) async throws -> String`.
`ChatMessage` struct with `Role` enum (user/assistant/system).

**ModelConfiguration** (`Models/ModelConfiguration.swift`) - `@Observable` class; `activeProvider` enum (`.claude` / `.coreML`) persisted to UserDefaults.
`ModelConfiguration.shared` is the singleton used everywhere.

**CoreMLProvider** (`Models/CoreMLProvider.swift`) - loads `Gemma2B.mlpackage` from app bundle or `~/Library/Application Support/GuineaPigAssistant/CoreML/Models/`.
`isAvailable()` returns `false` gracefully if no `.mlpackage` is present.
`complete()` stubs out with `ModelError.inferenceNotConfigured` until tokenizer integration is done.

**AssistantService** (`Assistant/AssistantService.swift`) - `@MainActor` service; owns the active `ModelProvider` and `messages` array.
`updateProvider()` switches provider based on `ModelConfiguration.shared.activeProvider`.

**SettingsView** (`UI/SettingsView.swift`) - toggle to switch between Claude and local Gemma 2B.
Toggle is disabled when no `.mlpackage` is detected.

---

## [2026-06-25] Tasks 1.3 + 2.1 + 3.1 + 1.4 - CalendarService + IntentRouter

**CalendarService** (`Integrations/CalendarService.swift`) - all Google Calendar read/write/list operations.
`fetchCalendarList()` - fetches user's calendars; populates `calendarNames` cache for display in events.
`selectedCalendarIds` - persisted in UserDefaults; defaults to `["primary"]`; user can expand in CalendarPickerView.
`fetchEvents(from:to:calendarIds:)` - fetches from all selected calendars in parallel, merges and sorts by start time. Skips 404 calendars gracefully.
`fetchUpcoming(days:)` and `fetchEvents(on:)` - convenience wrappers.
`createEvent(_:in:)` - POST to Google Calendar API; returns the server-created event.
`updateEvent(_:)` - PATCH with changed fields.
`deleteEvent(id:calendarId:)` - DELETE.
`findEvents(titled:near:)` - fuzzy title match for delete/update flows.
Calendar IDs with `@` are correctly percent-encoded in URL paths.

**IntentRouter** (`Assistant/IntentRouter.swift`) - classifies user messages into typed `Intent` values.
Sends a compact JSON-classification prompt to the active ModelProvider.
Extracts the first balanced `{...}` block from the response (handles models that wrap output in prose).
Intent cases: `.chat`, `.calendarRead(.upcomingEvents/eventsOnDate/searchEvents)`, `.calendarWrite(.create/deleteByTitle/updateByTitle)`, `.pdfUpload`.
Falls back to `.chat` on any parse failure.

**Unit test target added** (`GuineaPigAssistantTests/`).
`CalendarModelsTests` - 6 tests: timed event decode, all-day decode, missing summary fallback, API body round-trip for timed/all-day events, CalendarInfo conversion.
`IntentRouterTests` - 9 tests: all intent types including JSON-surrounded-by-prose extraction and chat fallback.
**All 15 tests pass.**

---

## [2026-06-25] Task 1.1 + 1.2 - OAuth2 and Calendar data models

**OAuthManager** (`Integrations/OAuthManager.swift`) - Google OAuth2 authorization code flow via `ASWebAuthenticationSession` (no third-party SDKs).
`authorize()` opens the browser, exchanges the code for tokens, stores access/refresh token and expiry in Keychain.
`validAccessToken()` returns a fresh token, auto-refreshing via the refresh token if within 60s of expiry.
`isAuthorized` checks for presence of a refresh token.
`signOut()` clears all Google tokens from Keychain.

**CalendarModels** (`Integrations/CalendarModels.swift`) - all shared data types for the calendar feature.
`CalendarEvent` - domain model (id, title, start, end, isAllDay, calendarId, calendarName, location?, notes?). Includes `init(from:calendarId:calendarName:)` to decode from Google API JSON and `googleAPIBody()` to encode for create/update.
`CalendarInfo` - represents one of the user's calendars (id, summary, backgroundColor, isSelected).
`GoogleEventsResponse`, `GoogleAPIEvent`, `GoogleDateTime`, `GoogleCalendarListResponse`, `GoogleCalendarListEntry` - internal API response decodables.
`CalendarError` - typed errors (notAuthorized, networkError, notFound, encodingFailed, apiError).

**SecretsManager** - added new keys: `.googleClientID`, `.googleClientSecret`, `.googleAccessToken`, `.googleRefreshToken`, `.googleTokenExpiry`.

New `Integrations/` group added to Xcode project.

---

## [2026-06-25] Apple Intelligence + Core AI providers; deployment target bump

**FoundationModelsProvider** (`Models/FoundationModelsProvider.swift`) - uses the built-in `FoundationModels` framework.
No model download required; works out-of-the-box on Apple Silicon macOS 26 with Apple Intelligence enabled.
Holds a stateful `LanguageModelSession` (conversation history tracked by the session internally).
`isAvailable()` / `unavailabilityReason` surface granular status to the UI.

**CoreAIProvider** (`Models/CoreAIProvider.swift`) - shell for the Core AI framework (WWDC 2026, successor to CoreML).
Detects `.aimodel` files in `CoreAI/Models/`.
Inference not yet wired (requires `CoreAILanguageModel` once the stable SDK ships and a converted model is present).

**ModelConfiguration** - added `.foundationModels` and `.coreAI` provider cases.
First-launch default is now Apple Intelligence if available, otherwise Claude.

**AssistantService** - handles all three provider cases with appropriate hint messages when unconfigured.

**SettingsView** - replaced binary Toggle with a `radioGroup` Picker for all three providers.
Shows Apple Intelligence availability status inline.
Claude API key field is conditionally shown only when Claude is selected.

**Deployment target** - raised from macOS 14.0 to macOS 26.0 (required by `FoundationModels`).

---

## [2026-06-25] Bug fix - SettingsView had no dismiss button

Added `@Environment(\.dismiss)` and a "Done" button to the header of `SettingsView`.
Without it, users were trapped on the settings sheet with no way to close it.

---

## [2026-06-25] Tasks 3.2, 4.1-4.5 + UI polish - PDF parser, calendar picker, typing indicator

**SyllabusParser** (`Assistant/SyllabusParser.swift`) - new file.
`extractText(from:)` uses PDFKit to iterate pages and join text, handles encrypted and image-only PDFs with typed errors.
`extractEvents(from:using:)` sends a structured JSON prompt to the active AI, extracts events from the response with brace-balanced JSON parsing, converts to `CalendarEvent` with multi-format date fallbacks.

**CalendarPickerView** (`UI/CalendarPickerView.swift`) - new file.
Fetches the user's full Google Calendar list, shows colored dot + name + checkmark per calendar.
All/None convenience buttons. Saves selection to `calendarService.selectedCalendarIds` on Done.
Opened from a "Choose Calendars" row in SettingsView when Google Calendar is connected.

**AssistantService** - added `importPDF(url:)` public entry point (adds user message + loading) and `handlePDF(url:)` (extracts text, calls AI, sets `pendingConfirmation = .bulkCreate`).
`confirmBulkCreate(_ events:)` calls `calendarService.createEvent` for each approved event, reports success/failure count in the chat.
`ConfirmationPayload` enum extended with `.bulkCreate([CalendarEvent])`.

**EventConfirmationView** - added `.bulkCreate` mode: scrollable checklist of extracted events, each with a checkbox, title, and date. Select/deselect individually or use All/None. "Add X Events" button disabled until at least one is checked.

**ContentView** (`UI/ContentView.swift`) - major UI overhaul:
- PDF drop zone: drag a PDF anywhere on the window, a blue overlay confirms the target, dropping calls `assistantService.importPDF`.
- Paperclip button in input bar opens `NSOpenPanel` filtered to PDFs.
- Typing indicator: three-dot pulsing animation appears below last message while AI is responding.
- Empty state redesign: app icon, "What can I help with?" heading, suggestion chips that pre-fill the input.
- Calendar status badge (green calendar icon) in header when Google Calendar is connected.

**SettingsView** - "Choose Calendars" row appears below the Connected badge, opening `CalendarPickerView` as a sheet.

---

## [2026-06-25] Tasks 1.5, 1.6, 2.2, 2.3 - IntentRouter wired + Google Calendar UI + Event confirmation

**AssistantService** (`Assistant/AssistantService.swift`) - full rewrite to orchestrate calendar and chat flows.
`send()` now classifies every message via `IntentRouter` before routing it.
Calendar read intents fetch events, format them, and pass them to the AI for a natural-language response.
Calendar write intents show a confirmation sheet before touching any data.
`calendarService: CalendarService` exposed publicly so SettingsView can access OAuth state.
`pendingConfirmation: ConfirmationPayload?` is `@Published` - ContentView binds to it for the confirmation sheet.
`confirmCreate/confirmDelete/confirmUpdate` called by EventConfirmationView after user approves.

**ConfirmationPayload** (defined in AssistantService.swift) - `Identifiable` enum with `.create(CalendarEvent)`, `.delete(CalendarEvent)`, `.update(original:updated:)`.
`id` is stable so SwiftUI `.sheet(item:)` works correctly.

**EventConfirmationView** (`UI/EventConfirmationView.swift`) - new file.
Three display modes: create (shows title, date/time, duration, calendar), delete (shows event to be removed with red Remove button), update (shows before/after diff).
Calls `assistantService.confirmCreate/Delete/Update` on approval or clears `pendingConfirmation` on cancel.
Registered in project.pbxproj.

**SettingsView** (`UI/SettingsView.swift`) - added Google Calendar section below AI provider picker.
Fields: Client ID (TextField) and Client Secret (SecureField) - both saved to Keychain on connect.
"Connect Google Calendar" button triggers `ASWebAuthenticationSession` OAuth flow.
Shows green "Connected" badge + Sign Out button when authorized.
Shows setup instructions including the required redirect URI.
Switched from fixed-height VStack to `ScrollView` to accommodate all sections (frame: 380×500).

**ContentView** (`UI/ContentView.swift`) - added `.sheet(item: $assistantService.pendingConfirmation)` for EventConfirmationView.
Now has two independent sheets: settings and event confirmation.

---

## [2026-06-25] System prompting improvements + direct calendar event creation

**AssistantService - systemMessage()** - new private method returns a `ChatMessage(role: .system)` injected into every AI call.
Contains: today's full date (weekday + month + day + year), Google Calendar connection status, capabilities summary, and a conciseness directive.
Calendar read responses now also get the system message prepended so the AI always knows today's date when summarising events.

**IntentRouter - dateReference()** - new private helper generates an explicit 14-day date table injected into every classification prompt.
Maps "today", "tomorrow", and each weekday name (this Monday, this Tuesday, ...) to absolute ISO8601 dates.
Also computes next-Monday date for "next week" references.
Eliminates hallucinated dates: the model resolves "this Friday" or "tomorrow" against the table, not training-data assumptions.
Added explicit 12h-to-24h conversion examples (3pm→15:00, noon→12:00) and duration extraction rules ("for 30 min" → duration_minutes: 30).

**FoundationModelsProvider** - `complete(messages:)` now extracts any `.system` role message and prepends its content as `[context]` to the user message.
Works around `LanguageModelSession` limitation where instructions cannot be updated mid-session.

**End-to-end calendar event creation flow:**
1. User types "add dentist tomorrow at 2pm"
2. IntentRouter classifies → `cal_create` with absolute date + 14:00 time
3. AssistantService builds a `CalendarEvent` and sets `pendingConfirmation = .create(event)`
4. EventConfirmationView shows the event details; user taps "Add Event"
5. `confirmCreate()` POSTs to Google Calendar API, reports success in chat

**CalendarRead responses improved:**
Calendar read handler now passes both the system message and a user message that includes today's date string, so the AI can say "you have 2 events today" accurately without guessing the date.

---

## What's next (phase checklist)

- [ ] Google Calendar integration (CalendarService + OAuth2)
- [ ] IntentRouter to classify messages (chat vs calendar query vs PDF upload)
- [ ] SyllabusParser (PDFKit) + confirmation flow before creating events
- [ ] CoreMLProvider.complete() - tokenizer + generation loop (blocked on .mlpackage)
- [ ] Chat history persistence across launches
