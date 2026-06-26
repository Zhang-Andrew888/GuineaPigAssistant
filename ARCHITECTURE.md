## Data flow

User input (text or file)
  → InputBarView
  → AssistantService.process(input:)
  → IntentRouter decides: chat / calendar / parse
      → CalendarService (if calendar intent)
      → SyllabusParser → CalendarService (if file upload)
      → ModelProvider.complete() (always, for response generation)
  → ConversationManager stores result
  → ChatView re-renders via @Published

## Model switching flow

App launch
  → ModelConfiguration.load()
  → CoreMLProvider.isAvailable() check
  → AssistantService.currentProvider = whichever is configured

User changes in Settings
  → ModelConfiguration.save()
  → AssistantService.currentProvider updated live

## Key boundaries
- Views are dumb: they display state and forward actions, nothing else
- ModelProvider is the only path to any LLM
- CalendarService owns all OAuth token refresh logic
- Parsers are pure functions: input data in, structured output out