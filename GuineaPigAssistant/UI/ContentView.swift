import SwiftUI
import UniformTypeIdentifiers

struct ContentView: View {
    @EnvironmentObject private var assistantService: AssistantService
    @State private var inputText = ""
    @State private var showSettings = false
    @State private var isPDFTargeted = false

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            chatArea
            Divider()
            inputBar
        }
        .frame(width: 380, height: 600)
        .background(.regularMaterial)
        .clipShape(RoundedRectangle(cornerRadius: 12))
        .overlay(pdfDropOverlay)
        .onDrop(of: [UTType.pdf], isTargeted: $isPDFTargeted, perform: handleDrop)
        .sheet(isPresented: $showSettings) {
            SettingsView()
                .environmentObject(assistantService)
        }
        .sheet(item: $assistantService.pendingConfirmation) { payload in
            EventConfirmationView(payload: payload)
                .environmentObject(assistantService)
        }
    }

    // MARK: - PDF drop overlay

    @ViewBuilder
    private var pdfDropOverlay: some View {
        if isPDFTargeted {
            RoundedRectangle(cornerRadius: 12)
                .stroke(Color.accentColor, lineWidth: 2)
                .background(
                    RoundedRectangle(cornerRadius: 12)
                        .fill(Color.accentColor.opacity(0.08))
                )
                .overlay(
                    VStack(spacing: 8) {
                        Image(systemName: "doc.badge.plus")
                            .font(.largeTitle)
                            .foregroundStyle(Color.accentColor)
                        Text("Drop PDF to parse events")
                            .font(.callout)
                            .fontWeight(.medium)
                            .foregroundStyle(Color.accentColor)
                    }
                )
                .allowsHitTesting(false)
        }
    }

    // MARK: - Header

    private var header: some View {
        HStack(spacing: 8) {
            Image(systemName: "brain.head.profile")
                .font(.title3)
                .foregroundStyle(Color.accentColor)
            VStack(alignment: .leading, spacing: 1) {
                Text("Guinea Pig Assistant")
                    .font(.headline)
                Text(assistantService.currentProviderName)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            if assistantService.isLoading {
                ProgressView()
                    .scaleEffect(0.6)
                    .padding(.trailing, 4)
            }
            if assistantService.calendarService.isAuthorized {
                Image(systemName: "calendar.badge.checkmark")
                    .font(.callout)
                    .foregroundStyle(.green)
                    .help("Google Calendar connected")
            }
            Button {
                showSettings = true
            } label: {
                Image(systemName: "gearshape")
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }

    // MARK: - Chat area

    private var chatArea: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 12) {
                    if assistantService.messages.isEmpty {
                        emptyState
                    } else {
                        ForEach(Array(assistantService.messages.enumerated()), id: \.offset) { index, message in
                            MessageBubble(message: message)
                            if index == assistantService.messages.indices.last,
                               message.role == .assistant,
                               let events = assistantService.pendingEventList {
                                EventCardList(
                                    events: events,
                                    calendarColors: assistantService.calendarService.calendarColors
                                )
                            }
                        }
                        if assistantService.isLoading {
                            HStack {
                                TypingIndicator()
                                Spacer(minLength: 40)
                            }
                            .id("typing")
                        }
                        Color.clear.frame(height: 1).id("bottom")
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 12)
            }
            .onChange(of: assistantService.messages.count) {
                withAnimation { proxy.scrollTo("bottom") }
            }
            .onChange(of: assistantService.isLoading) {
                if assistantService.isLoading {
                    withAnimation { proxy.scrollTo("typing") }
                }
            }
        }
    }

    // MARK: - Empty state

    private var emptyState: some View {
        VStack(spacing: 20) {
            Spacer().frame(height: 60)

            Image(systemName: "brain.head.profile")
                .font(.system(size: 44))
                .foregroundStyle(Color.accentColor.opacity(0.6))

            Text("What can I help with?")
                .font(.title3)
                .fontWeight(.medium)
                .foregroundStyle(.secondary)

            VStack(spacing: 8) {
                ForEach(suggestions, id: \.self) { suggestion in
                    Button(suggestion) {
                        inputText = suggestion
                    }
                    .buttonStyle(.plain)
                    .font(.callout)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .background(Color.secondary.opacity(0.08))
                    .clipShape(Capsule())
                    .foregroundStyle(.primary)
                }
            }

            Spacer().frame(height: 20)

            HStack(spacing: 6) {
                Image(systemName: "doc.badge.plus")
                    .font(.caption)
                Text("Or drop a PDF syllabus to import events")
                    .font(.caption)
            }
            .foregroundStyle(.tertiary)

            Spacer()
        }
        .frame(maxWidth: .infinity)
    }

    private var suggestions: [String] {
        var s = ["What's on my calendar today?", "What do I have this week?"]
        if !assistantService.calendarService.isAuthorized {
            s.append("Connect Google Calendar")
        } else {
            s.append("Add a meeting tomorrow at 3pm")
        }
        return s
    }

    // MARK: - Input bar

    private var inputBar: some View {
        HStack(spacing: 8) {
            Button(action: openFilePicker) {
                Image(systemName: "paperclip")
                    .font(.title3)
                    .foregroundStyle(assistantService.isLoading ? .tertiary : .secondary)
            }
            .buttonStyle(.plain)
            .disabled(assistantService.isLoading)
            .help("Attach a PDF syllabus")

            TextField("Message...", text: $inputText)
                .textFieldStyle(.plain)
                .onSubmit(sendMessage)

            Button(action: sendMessage) {
                Image(systemName: "arrow.up.circle.fill")
                    .font(.title2)
                    .foregroundStyle(inputText.isEmpty || assistantService.isLoading
                        ? AnyShapeStyle(.tertiary)
                        : AnyShapeStyle(Color.accentColor))
            }
            .buttonStyle(.plain)
            .disabled(inputText.isEmpty || assistantService.isLoading)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }

    // MARK: - Actions

    private func sendMessage() {
        let text = inputText
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              !assistantService.isLoading else { return }
        inputText = ""
        Task { await assistantService.send(text) }
    }

    private func openFilePicker() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.pdf]
        panel.allowsMultipleSelection = false
        panel.message = "Choose a PDF syllabus to import events from"
        panel.prompt = "Import"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        processPDF(url: url)
    }

    private func handleDrop(providers: [NSItemProvider]) -> Bool {
        guard let item = providers.first else { return false }
        item.loadFileRepresentation(forTypeIdentifier: UTType.pdf.identifier) { url, _ in
            guard let url else { return }
            let tmp = FileManager.default.temporaryDirectory
                .appendingPathComponent(url.lastPathComponent)
            try? FileManager.default.removeItem(at: tmp)
            try? FileManager.default.copyItem(at: url, to: tmp)
            Task { @MainActor in processPDF(url: tmp) }
        }
        return true
    }

    private func processPDF(url: URL) {
        Task { await assistantService.importPDF(url: url) }
    }
}

// MARK: - Typing indicator

struct TypingIndicator: View {
    @State private var phase = 0

    var body: some View {
        HStack(spacing: 5) {
            ForEach(0..<3, id: \.self) { i in
                Circle()
                    .frame(width: 7, height: 7)
                    .foregroundStyle(Color.secondary.opacity(phase == i ? 1 : 0.3))
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(Color.secondary.opacity(0.15))
        .clipShape(RoundedRectangle(cornerRadius: 16))
        .onAppear { animate() }
    }

    private func animate() {
        Timer.scheduledTimer(withTimeInterval: 0.35, repeats: true) { t in
            withAnimation(.easeInOut(duration: 0.2)) {
                phase = (phase + 1) % 3
            }
        }
    }
}

// MARK: - Message bubble

struct MessageBubble: View {
    let message: ChatMessage

    var body: some View {
        HStack(alignment: .bottom, spacing: 6) {
            if message.role == .user {
                Spacer(minLength: 40)
            } else {
                Image(systemName: "brain.head.profile")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(width: 20, height: 20)
                    .padding(.bottom, 2)
            }

            Text(message.content)
                .font(.body)
                .lineSpacing(2)
                .padding(.horizontal, 12)
                .padding(.vertical, 9)
                .background {
                    if message.role == .user {
                        RoundedRectangle(cornerRadius: 16)
                            .fill(Color.accentColor)
                    } else {
                        RoundedRectangle(cornerRadius: 16)
                            .fill(Color.secondary.opacity(0.1))
                            .overlay(
                                RoundedRectangle(cornerRadius: 16)
                                    .strokeBorder(Color.secondary.opacity(0.2), lineWidth: 1)
                            )
                    }
                }
                .foregroundStyle(message.role == .user ? .white : .primary)

            if message.role != .user {
                Spacer(minLength: 40)
            }
        }
    }
}

#Preview {
    ContentView()
        .environmentObject(AssistantService())
}
