# Issue 02 - Message Bubble + Confirmation Sheet Polish

## What to build

Polish the two most user-facing surfaces so the app feels like a real product rather than a prototype.

**Message bubbles** (`MessageBubble` in `ContentView.swift`):
- Improve typography: use `.body` weight for readability, ensure line spacing is comfortable at the 380pt window width
- Assistant bubbles should have a slightly more distinct background - consider a subtle border or adjusted opacity rather than a flat gray fill
- User bubbles should retain the accent color but ensure white text contrast is sufficient
- Add a small avatar or icon indicator on the leading edge of assistant bubbles (e.g. the `brain.head.profile` SF Symbol at caption size) so the two sides are visually distinct at a glance

**Event confirmation sheet** (`EventConfirmationView.swift`):
- The delete path should feel appropriately serious: use a red-tinted background or warning banner in the detail area, not just a red button at the bottom
- The update path's diff rows (strikethrough old, arrow, new) need more breathing room - the current layout is cramped
- The bulk create checklist rows should show the event type badge (assignment vs exam vs other) once Issue 04 lands; stub a neutral badge for now
- The sheet title and icon should align vertically - currently the icon and text are baseline-misaligned on some macOS versions

## Acceptance criteria

- [ ] User and assistant message bubbles are visually distinct at a glance without reading the content
- [ ] Assistant bubbles have an icon indicator on the leading edge
- [ ] The delete confirmation sheet communicates danger clearly before the user reaches the red button
- [ ] The update diff rows have sufficient spacing to read before/after values comfortably
- [ ] The bulk create checklist rows have comfortable tap targets (minimum 44pt height)
- [ ] All polish holds in both light and dark macOS appearances

## Blocked by

None - can start immediately
