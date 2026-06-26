# Issue 01 - Structured Event Cards

## What to build

When a user asks about their calendar ("what's on my calendar today?", "what do I have this week?"), replace the current AI-prose-only response with a structured card list rendered inline in the chat scroll view.

The AI still generates a one-line summary sentence (e.g. "You have 3 events today, back-to-back from 10am-1pm") displayed as a normal assistant bubble above the cards.
Below that bubble, a new `EventCardList` view renders one `EventCard` per event.
Each card shows: a colored dot (using the calendar's `backgroundColor`), the event title, formatted time ("All day" for all-day events), and the calendar name.
The card list disappears when the user sends a new message.

`AssistantService.handleCalendarRead()` is extended to populate a new `@Published var pendingEventList: [CalendarEvent]?` alongside the existing summary message.
`CalendarService` should expose the calendar color map (already cached from `fetchCalendarList()`) so `EventCard` can resolve a color without an additional network call.
`ContentView`'s chat scroll view renders `EventCardList` below the most recent assistant bubble when `pendingEventList` is non-nil.

## Acceptance criteria

- [ ] Asking "what's on my calendar today?" produces a one-line AI summary bubble followed by one card per event
- [ ] Each card shows calendar color dot, event title, formatted time, and calendar name
- [ ] All-day events show "All day" instead of a time
- [ ] Sending a new message clears the event card list
- [ ] If there are no events, only the AI summary bubble is shown ("You have nothing scheduled")
- [ ] Cards render correctly for both light and dark macOS appearances

## Blocked by

None - can start immediately
