import SwiftUI
import iyou_enclave_core

public struct ContactsListView: View {
    @Environment(AppEnvironment.self) private var env
    @Environment(\.dismiss) private var dismiss
    
    @State private var contacts: [PeerContact] = []
    @State private var searchQuery: String = ""
    @State private var isShowingAddSheet: Bool = false
    @State private var isShowingShareCardSheet: Bool = false
    @State private var isShowingExportAlert: Bool = false
    @State private var exportedJsonString: String = ""
    
    public init() {}
    
    public var body: some View {
        NavigationStack {
            ZStack {
                EcosystemTheme.canvasBackground
                    .ignoresSafeArea()
                
                VStack(spacing: 16) {
                    // Search Bar
                    HStack {
                        Image(systemName: "magnifyingglass")
                            .foregroundStyle(EcosystemTheme.slate300)
                        TextField("Search contacts by name or DID...", text: $searchQuery)
                            .textFieldStyle(.plain)
                            .foregroundStyle(EcosystemTheme.textPrimary)
                    }
                    .padding(12)
                    .background(EcosystemTheme.cardBackground)
                    .clipShape(RoundedRectangle(cornerRadius: 10))
                    .overlay(
                        RoundedRectangle(cornerRadius: 10)
                            .stroke(EcosystemTheme.cardBorder, lineWidth: 1)
                    )
                    .padding(.horizontal)
                    
                    if filteredContacts.isEmpty {
                        VStack(spacing: 12) {
                            Spacer()
                            Image(systemName: "person.2.slash")
                                .font(.system(size: 48))
                                .foregroundStyle(EcosystemTheme.slate300)
                            Text(searchQuery.isEmpty ? "No Contacts in Sovereign Enclave" : "No contacts match search")
                                .font(.subheadline)
                                .fontWeight(.semibold)
                                .foregroundStyle(EcosystemTheme.slate100)
                            Text("Add trusted peer contacts or import from iyou_home.")
                                .font(.caption)
                                .foregroundStyle(EcosystemTheme.slate300)
                            Spacer()
                        }
                    } else {
                        List {
                            ForEach(filteredContacts) { contact in
                                ContactRowView(contact: contact, onRevoke: {
                                    Task {
                                        try? await env.contactStore.revokeContact(peerId: contact.peerId)
                                        await loadContacts()
                                    }
                                })
                                    .listRowBackground(EcosystemTheme.cardBackground)
                                    .listRowSeparatorTint(EcosystemTheme.cardBorder)
                            }
                            .onDelete(perform: deleteContact)
                        }
                        .listStyle(.plain)
                        .background(EcosystemTheme.canvasBackground)
                        .scrollContentBackground(.hidden)
                    }
                }
                .padding(.top, 8)
            }
            .navigationTitle("Peer Contacts (\(contacts.count))")
            .navigationBarTitleDisplayMode(.inline)
            .toolbarColorScheme(.dark, for: .navigationBar)
            .toolbarBackground(EcosystemTheme.background, for: .navigationBar)
            .toolbarBackground(.visible, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") { dismiss() }
                        .foregroundStyle(env.accentColor)
                        .keyboardShortcut(.cancelAction)
                }
                ToolbarItem(placement: .primaryAction) {
                    HStack(spacing: 16) {
                        Button {
                            onShareIdentityCardTapped()
                        } label: {
                            Image(systemName: "person.text.rectangle")
                        }
                        .foregroundStyle(env.accentColor)
                        .accessibilityLabel("Share Identity Card")

                        Button {
                            exportContacts()
                        } label: {
                            Image(systemName: "square.and.arrow.up")
                        }
                        .foregroundStyle(env.accentColor)
                        
                        Button {
                            isShowingAddSheet = true
                        } label: {
                            Image(systemName: "person.badge.plus")
                        }
                        .foregroundStyle(env.accentColor)
                    }
                }
            }
            .tint(env.accentColor)
            .task {
                await loadContacts()
            }
            .sheet(isPresented: $isShowingShareCardSheet) {
                ShareIdentityCardSheet()
                    .environment(env)
                    .preferredColorScheme(.dark)
            }
            .sheet(isPresented: $isShowingAddSheet) {
                AddContactSheet(onContactAdded: {
                    Task { await loadContacts() }
                })
                .environment(env)
                .preferredColorScheme(.dark)
            }
            .alert("Exported contacts.json", isPresented: $isShowingExportAlert) {
                Button("OK") {}
            } message: {
                Text(exportedJsonString)
            }
        }
    }
    
    private var filteredContacts: [PeerContact] {
        if searchQuery.isEmpty { return contacts }
        return contacts.filter {
            $0.displayName.localizedCaseInsensitiveContains(searchQuery) ||
            $0.peerId.localizedCaseInsensitiveContains(searchQuery)
        }
    }
    
    private func loadContacts() async {
        contacts = await env.contactStore.listContacts()
    }
    
    private func deleteContact(at offsets: IndexSet) {
        for index in offsets {
            let contact = filteredContacts[index]
            Task {
                try? await env.contactStore.removeContact(peerId: contact.peerId)
                await loadContacts()
            }
        }
    }
    
    private func exportContacts() {
        Task {
            if let data = try? await env.contactStore.exportContactsJson(),
               let str = String(data: data, encoding: .utf8) {
                exportedJsonString = "\(contacts.count) contact(s) exported in contacts.json format."
                isShowingExportAlert = true
                #if os(iOS)
                UIPasteboard.general.string = str
                #endif
            }
        }
    }
    
    private func onShareIdentityCardTapped() {
        Task {
            if !env.state.isUnlocked {
                await env.handleIntent(.unlockEnclave)
            }
            if env.state.isUnlocked {
                isShowingShareCardSheet = true
            }
        }
    }
}

private struct ContactRowView: View {
    @Environment(AppEnvironment.self) private var env
    let contact: PeerContact
    var onRevoke: (() -> Void)? = nil
    
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(contact.displayName)
                    .font(.subheadline)
                    .fontWeight(.semibold)
                    .foregroundStyle(EcosystemTheme.textPrimary)
                
                Spacer()
                
                if contact.isRevoked {
                    Text("Revoked")
                        .font(.system(size: 9, weight: .bold))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(EcosystemTheme.enclaveRose.opacity(0.2))
                        .foregroundStyle(EcosystemTheme.enclaveRose)
                        .clipShape(Capsule())
                } else {
                    // Trust Tier Badge
                    Text(contact.trustLevel.badge)
                        .font(.system(size: 9, weight: .bold))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(trustBadgeColor.opacity(0.2))
                        .foregroundStyle(trustBadgeColor)
                        .clipShape(Capsule())
                }
                
                if contact.isMutual {
                    Image(systemName: "arrow.left.arrow.right.circle.fill")
                        .font(.caption)
                        .foregroundStyle(EcosystemTheme.enclaveEmerald)
                }
            }
            
            Text(contact.peerId)
                .font(.system(.caption2, design: .monospaced))
                .foregroundStyle(EcosystemTheme.textSecondary)
                .lineLimit(1)
            
            // Subtle caption noting offline trust anchor
            Text("Level 0 is an offline trust anchor while messaging routes to Level 1.")
                .font(.system(size: 9))
                .foregroundStyle(EcosystemTheme.textMuted)
                .padding(.top, 1)
        }
        .padding(.vertical, 4)
        .contextMenu {
            if !contact.isRevoked {
                Button(role: .destructive) {
                    onRevoke?()
                } label: {
                    Label("Revoke Trust", systemImage: "xmark.shield")
                }
            }
        }
    }
    
    private var trustBadgeColor: Color {
        switch contact.trustLevel {
        case .level0: return EcosystemTheme.enclaveRose
        case .level0_5: return EcosystemTheme.enclaveAmber
        case .level1: return env.accentColor
        }
    }
}

private struct AddContactSheet: View {
    @Environment(AppEnvironment.self) private var env
    @Environment(\.dismiss) private var dismiss
    
    @State private var peerId: String = ""
    @State private var displayName: String = ""
    @State private var trustLevel: PeerTrustLevel = .level1
    @State private var isMutual: Bool = false
    
    let onContactAdded: () -> Void
    
    var body: some View {
        NavigationStack {
            ZStack {
                EnclaveCanvasBackground(themeMode: env.state.themeMode, wallpaperURL: env.state.backgroundImageURL)
                
                VStack(spacing: 20) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("PEER IDENTITY (DID)")
                            .font(.caption2)
                            .fontWeight(.bold)
                            .foregroundStyle(EcosystemTheme.slate300)
                        
                        TextField("did:key:z6Mk...", text: $peerId)
                            .font(.system(.footnote, design: .monospaced))
                            .padding(10)
                            .background(EcosystemTheme.cardBackground)
                            .clipShape(RoundedRectangle(cornerRadius: 8))
                            .foregroundStyle(EcosystemTheme.textPrimary)
                    }
                    
                    VStack(alignment: .leading, spacing: 6) {
                        Text("PETNAME / DISPLAY NAME")
                            .font(.caption2)
                            .fontWeight(.bold)
                            .foregroundStyle(EcosystemTheme.slate300)
                        
                        TextField("e.g. Alice Workstation", text: $displayName)
                            .padding(10)
                            .background(EcosystemTheme.cardBackground)
                            .clipShape(RoundedRectangle(cornerRadius: 8))
                            .foregroundStyle(EcosystemTheme.textPrimary)
                    }
                    
                    VStack(alignment: .leading, spacing: 6) {
                        Text("TRUST TIER")
                            .font(.caption2)
                            .fontWeight(.bold)
                            .foregroundStyle(EcosystemTheme.slate300)
                        
                        Picker("Trust Tier", selection: $trustLevel) {
                            ForEach(PeerTrustLevel.allCases, id: \.self) { level in
                                Text(level.badge).tag(level)
                            }
                        }
                        .pickerStyle(.segmented)
                    }
                    
                    Toggle(isOn: $isMutual) {
                        Text("Mutual Relationship")
                            .font(.footnote)
                            .foregroundStyle(EcosystemTheme.textPrimary)
                    }
                    .tint(env.accentColor)
                    .padding(.top, 4)
                    
                    Spacer()
                    
                    Button {
                        let contact = PeerContact(
                            peerId: peerId.trimmingCharacters(in: .whitespacesAndNewlines),
                            displayName: displayName.isEmpty ? "Peer" : displayName,
                            trustLevel: trustLevel,
                            isMutual: isMutual
                        )
                        Task {
                            try? await env.contactStore.addContact(contact)
                            onContactAdded()
                            dismiss()
                        }
                    } label: {
                        Text("Save Peer Contact")
                            .fontWeight(.semibold)
                            .frame(maxWidth: .infinity)
                            .padding()
                            .background(env.accentColor)
                            .foregroundStyle(.white)
                            .clipShape(RoundedRectangle(cornerRadius: 12))
                    }
                    .disabled(peerId.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
                .padding()
            }
            .navigationTitle("Add Contact")
            .tint(env.accentColor)
            .navigationBarTitleDisplayMode(.inline)
            .toolbarColorScheme(.dark, for: .navigationBar)
            .toolbarBackground(EcosystemTheme.background, for: .navigationBar)
            .toolbarBackground(.visible, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                        .foregroundStyle(EcosystemTheme.slate300)
                }
            }
        }
    }
}
