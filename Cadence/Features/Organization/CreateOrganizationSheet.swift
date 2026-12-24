import SwiftData
import SwiftUI

/// Create organization with optional service branch (or Not Applicable).
struct CreateOrganizationSheet: View {
    @Environment(\.modelContext) private var modelContext

    var initialBranch: ServiceBranch = ServiceBranchStore.current
    var onCancel: () -> Void
    var onCreated: (Organization) -> Void
    var onError: (String) -> Void

    @State private var name = ""
    /// nil = Not Applicable
    @State private var selectedBranch: ServiceBranch?
    @State private var isCreating = false

    init(
        initialBranch: ServiceBranch = ServiceBranchStore.current,
        onCancel: @escaping () -> Void,
        onCreated: @escaping (Organization) -> Void,
        onError: @escaping (String) -> Void
    ) {
        self.initialBranch = initialBranch
        self.onCancel = onCancel
        self.onCreated = onCreated
        self.onError = onError
        _selectedBranch = State(initialValue: initialBranch)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Organization name", text: $name)
                }

                Section {
                    Picker("Service", selection: $selectedBranch) {
                        Text("Not Applicable").tag(ServiceBranch?.none)
                        ForEach(ServiceBranch.allCases) { branch in
                            Text(branch.displayName).tag(ServiceBranch?.some(branch))
                        }
                    }
                    .pickerStyle(.menu)
                }
            }
            .foregroundStyle(CadenceTheme.primaryText)
            .tint(CadenceTheme.borderAccent)
            .scrollContentBackground(.hidden)
            .background(CadenceTheme.backgroundGradient)
            .navigationTitle("Create Organization")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { onCancel() }
                        .foregroundStyle(CadenceTheme.primaryText)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Create") {
                        Task { await create() }
                    }
                    .fontWeight(.semibold)
                    .foregroundStyle(CadenceTheme.gold)
                    .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).count < 2 || isCreating)
                }
            }
        }
        .presentationDetents([.medium])
    }

    private func create() async {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count >= 2 else { return }
        isCreating = true
        defer { isCreating = false }
        do {
            let org = try await OrganizationRepository.shared.createOrganization(
                name: trimmed,
                serviceBranch: selectedBranch,
                context: modelContext
            )
            onCreated(org)
        } catch {
            onError(error.localizedDescription)
        }
    }
}

/// Join organization by invite code (shared from Profile and Org tab).
struct JoinOrganizationSheet: View {
    @Environment(\.modelContext) private var modelContext

    var onCancel: () -> Void
    var onJoined: (Organization) -> Void
    var onError: (String) -> Void

    @State private var joinCode = ""
    @State private var isJoining = false

    var body: some View {
        NavigationStack {
            Form {
                TextField("Invite code", text: $joinCode)
                    .textInputAutocapitalization(.characters)
                    .autocorrectionDisabled()
            }
            .foregroundStyle(CadenceTheme.primaryText)
            .tint(CadenceTheme.borderAccent)
            .scrollContentBackground(.hidden)
            .background(CadenceTheme.backgroundGradient)
            .navigationTitle("Join Organization")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { onCancel() }
                        .foregroundStyle(CadenceTheme.primaryText)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Join") {
                        Task { await join() }
                    }
                    .fontWeight(.semibold)
                    .foregroundStyle(CadenceTheme.gold)
                    .disabled(joinCode.trimmingCharacters(in: .whitespacesAndNewlines).count < 4 || isJoining)
                }
            }
        }
        .presentationDetents([.medium])
    }

    private func join() async {
        let code = joinCode.trimmingCharacters(in: .whitespacesAndNewlines)
        isJoining = true
        defer { isJoining = false }
        do {
            let org = try await OrganizationRepository.shared.joinOrganization(code: code, context: modelContext)
            onJoined(org)
        } catch {
            onError(error.localizedDescription)
        }
    }
}
