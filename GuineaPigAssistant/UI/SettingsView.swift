import SwiftUI

struct SettingsView: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var assistantService: AssistantService

    // AI provider
    @State private var selectedProvider = ModelConfiguration.shared.activeProvider
    @State private var apiKey: String = SecretsManager.get(.claudeAPIKey) ?? ""
    @State private var apiKeySaved = false

    // Google Calendar
    @State private var isCalendarConnected = false
    @State private var hasTasksScope = false
    @State private var isConnecting = false
    @State private var connectError: String? = nil
    @State private var showCalendarPicker = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {

                // Header
                HStack {
                    Text("Settings")
                        .font(.headline)
                    Spacer()
                    Button("Done") { dismiss() }
                        .buttonStyle(.plain)
                        .foregroundStyle(Color.accentColor)
                }

                Divider()

                // AI Provider
                VStack(alignment: .leading, spacing: 8) {
                    Label("AI Provider", systemImage: "cpu")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)

                    Picker("Provider", selection: $selectedProvider) {
                        ForEach(ModelConfiguration.Provider.allCases, id: \.self) { p in
                            Text(p.displayName).tag(p)
                        }
                    }
                    .pickerStyle(.radioGroup)
                    .onChange(of: selectedProvider) { _, newValue in
                        ModelConfiguration.shared.activeProvider = newValue
                        Task { await assistantService.updateProvider() }
                    }

                    providerStatusText
                }

                // Claude API key (conditional)
                if selectedProvider == .claude {
                    Divider()

                    VStack(alignment: .leading, spacing: 8) {
                        Label("Claude API Key", systemImage: "key")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)

                        HStack {
                            SecureField("sk-ant-...", text: $apiKey)
                                .textFieldStyle(.roundedBorder)
                                .onChange(of: apiKey) { apiKeySaved = false }

                            Button(apiKeySaved ? "Saved" : "Save") {
                                saveAPIKey()
                            }
                            .disabled(apiKey.isEmpty || apiKeySaved)
                        }

                        Text("Stored in Keychain - never written to disk.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }

                Divider()

                // Google Calendar
                VStack(alignment: .leading, spacing: 10) {
                    Label("Calendars", systemImage: "calendar")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)

                    calendarRow
                }

                // Google Tasks (only visible when Calendar is connected)
                if isCalendarConnected {
                    Divider()

                    VStack(alignment: .leading, spacing: 10) {
                        Label("Tasks", systemImage: "checkmark.circle")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)

                        tasksRow
                    }
                }

                Spacer(minLength: 8)
            }
            .padding()
        }
        .frame(width: 380, height: 460)
        .task {
            isCalendarConnected = assistantService.calendarService.isAuthorized
            hasTasksScope = UserDefaults.standard.bool(forKey: TasksService.tasksScopeKey)
        }
    }

    // MARK: - Calendar row

    @ViewBuilder
    private var calendarRow: some View {
        if isCalendarConnected {
            // Connected state
            VStack(spacing: 8) {
                HStack(spacing: 14) {
                    calendarIcon(connected: true)

                    VStack(alignment: .leading, spacing: 2) {
                        Text("Google Calendar")
                            .font(.callout)
                            .fontWeight(.medium)
                        Text("Connected")
                            .font(.caption)
                            .foregroundStyle(.green)
                    }

                    Spacer()

                    Button("Sign Out") {
                        assistantService.calendarService.signOut()
                        isCalendarConnected = false
                        hasTasksScope = false
                        connectError = nil
                    }
                    .font(.callout)
                    .foregroundStyle(.red)
                    .buttonStyle(.plain)
                }
                .padding(12)
                .background(Color.green.opacity(0.07))
                .clipShape(RoundedRectangle(cornerRadius: 10))
                .overlay(
                    RoundedRectangle(cornerRadius: 10)
                        .stroke(Color.green.opacity(0.25), lineWidth: 1)
                )

                Button {
                    showCalendarPicker = true
                } label: {
                    HStack {
                        Image(systemName: "checklist")
                        Text("Choose Calendars")
                        Spacer()
                        Image(systemName: "chevron.right")
                            .font(.caption)
                            .foregroundStyle(.tertiary)
                    }
                    .font(.callout)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .padding(.horizontal, 12)
                .padding(.vertical, 9)
                .background(Color.secondary.opacity(0.07))
                .clipShape(RoundedRectangle(cornerRadius: 10))
                .sheet(isPresented: $showCalendarPicker) {
                    CalendarPickerView()
                        .environmentObject(assistantService)
                }
            }

        } else if isConnecting {
            // Connecting state
            HStack(spacing: 14) {
                calendarIcon(connected: false)

                VStack(alignment: .leading, spacing: 2) {
                    Text("Google Calendar")
                        .font(.callout)
                        .fontWeight(.medium)
                    Text("Connecting...")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Spacer()

                ProgressView()
                    .scaleEffect(0.75)
            }
            .padding(12)
            .background(Color.secondary.opacity(0.07))
            .clipShape(RoundedRectangle(cornerRadius: 10))

        } else {
            // Not connected — tappable button
            VStack(alignment: .leading, spacing: 6) {
                Button(action: connectCalendar) {
                    HStack(spacing: 14) {
                        calendarIcon(connected: false)

                        VStack(alignment: .leading, spacing: 2) {
                            Text("Google Calendar")
                                .font(.callout)
                                .fontWeight(.medium)
                            Text("Tap to connect your calendar")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }

                        Spacer()

                        Image(systemName: "chevron.right")
                            .font(.caption)
                            .foregroundStyle(.tertiary)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .padding(12)
                .background(Color.secondary.opacity(0.07))
                .clipShape(RoundedRectangle(cornerRadius: 10))

                if let error = connectError {
                    Text(error)
                        .font(.caption)
                        .foregroundStyle(.red)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.horizontal, 4)
                }
            }
        }
    }

    // MARK: - Tasks row

    @ViewBuilder
    private var tasksRow: some View {
        if hasTasksScope {
            HStack(spacing: 14) {
                tasksIcon(connected: true)

                VStack(alignment: .leading, spacing: 2) {
                    Text("Google Tasks")
                        .font(.callout)
                        .fontWeight(.medium)
                    Text("Connected")
                        .font(.caption)
                        .foregroundStyle(.green)
                }

                Spacer()
            }
            .padding(12)
            .background(Color.green.opacity(0.07))
            .clipShape(RoundedRectangle(cornerRadius: 10))
            .overlay(
                RoundedRectangle(cornerRadius: 10)
                    .stroke(Color.green.opacity(0.25), lineWidth: 1)
            )
        } else {
            VStack(alignment: .leading, spacing: 6) {
                Button(action: connectCalendar) {
                    HStack(spacing: 14) {
                        tasksIcon(connected: false)

                        VStack(alignment: .leading, spacing: 2) {
                            Text("Google Tasks")
                                .font(.callout)
                                .fontWeight(.medium)
                            Text("Reconnect to enable Tasks")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }

                        Spacer()

                        Image(systemName: "chevron.right")
                            .font(.caption)
                            .foregroundStyle(.tertiary)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .padding(12)
                .background(Color.secondary.opacity(0.07))
                .clipShape(RoundedRectangle(cornerRadius: 10))

                if let error = connectError {
                    Text(error)
                        .font(.caption)
                        .foregroundStyle(.red)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.horizontal, 4)
                }
            }
        }
    }

    private func tasksIcon(connected: Bool) -> some View {
        ZStack {
            RoundedRectangle(cornerRadius: 8)
                .fill(connected ? Color.green.gradient : Color.blue.gradient)
                .frame(width: 36, height: 36)
            Image(systemName: connected ? "checkmark.circle.fill" : "checkmark.circle")
                .font(.system(size: 17, weight: .medium))
                .foregroundStyle(.white)
        }
    }

    // MARK: - Calendar icon

    private func calendarIcon(connected: Bool) -> some View {
        ZStack {
            RoundedRectangle(cornerRadius: 8)
                .fill(connected ? Color.green.gradient : Color.blue.gradient)
                .frame(width: 36, height: 36)
            Image(systemName: connected ? "calendar.badge.checkmark" : "calendar")
                .font(.system(size: 17, weight: .medium))
                .foregroundStyle(.white)
        }
    }

    // MARK: - Provider status text

    @ViewBuilder
    private var providerStatusText: some View {
        switch selectedProvider {
        case .foundationModels:
            if FoundationModelsProvider.isAvailable() {
                Label("Apple Intelligence is ready.", systemImage: "checkmark.circle.fill")
                    .font(.caption)
                    .foregroundStyle(.green)
            } else {
                Text(FoundationModelsProvider.unavailabilityReason)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        case .coreAI:
            Text("Place a .aimodel file in CoreAI/Models/ to enable.")
                .font(.caption)
                .foregroundStyle(.secondary)
        case .claude:
            EmptyView()
        }
    }

    // MARK: - Actions

    private func saveAPIKey() {
        try? SecretsManager.set(apiKey, for: .claudeAPIKey)
        apiKeySaved = true
        Task { await assistantService.updateProvider() }
    }

    private func connectCalendar() {
        guard OAuthManager.areCredentialsBundled else {
            connectError = "Google credentials not set up yet. Fill in GoogleCredentials.swift and rebuild."
            return
        }
        isConnecting = true
        connectError = nil
        Task {
            do {
                try await assistantService.calendarService.authorize()
                isCalendarConnected = true
                hasTasksScope = UserDefaults.standard.bool(forKey: TasksService.tasksScopeKey)
            } catch {
                connectError = error.localizedDescription
            }
            isConnecting = false
        }
    }
}

#Preview {
    SettingsView()
        .environmentObject(AssistantService())
}
