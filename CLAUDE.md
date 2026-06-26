# Personal Assistant Widget — Agent Instructions

## What this is
A native macOS menu bar widget built in SwiftUI.
It's a personal assistant chatbox that manages Google Calendar
and parses syllabuses to create events. It supports switching
between Claude API (cloud) and a local Core ML model (Gemma 2B).

## Stack (do not change without asking)
- UI: SwiftUI, macOS 14+, no UIKit
- LLM abstraction: ModelProvider protocol (see Models/)
- Cloud model: Anthropic Claude API via URLSession (no third-party SDKs)
- Local model: Core ML via CoreMLProvider — .mlpackage in CoreML/Models/
- Calendar: Google Calendar REST API + OAuth2
- PDF parsing: PDFKit (built-in, no third-party)

## Architecture rules
- UI layer (UI/) must never import or call Assistant/, Models/, or Integrations/ directly
  Use @EnvironmentObject or passed ViewModels only
- All LLM calls go through ModelProvider protocol — never call Claude or CoreML directly
- AssistantService orchestrates everything; views only call AssistantService
- CalendarService handles all Google Calendar — nothing else touches calendar auth
- Structs for data models, classes only for services
- Async/await everywhere, no completion handlers or Combine for new code

## Model switching
- User preference stored in ModelConfiguration (UserDefaults)
- App checks CoreMLProvider.isAvailable() on launch
- If local model not downloaded/converted yet, default to Claude
- Never hardcode which model to use — always read from ModelConfiguration

## File handling rules
- API keys in Keychain only, never in UserDefaults or plist
- .env files are not a thing in Swift — use Keychain + a SecretsManager.swift
- Never commit .mlpackage files to git (add to .gitignore) — they're large

## Testing
- Unit test IntentRouter, SyllabusParser, CalendarModels heavily
- Mock ModelProvider in tests — never make real API calls in tests
- UI tests for the main chat flow only

## What done looks like (phases)
1. Widget window floats above other apps, menu bar icon toggles it
2. Type a message → Claude responds in the chat
3. "What's on my calendar today" → pulls real Google Calendar data
4. Upload a syllabus PDF → events appear with confirmation before adding
5. Settings toggle switches to local Gemma model seamlessly