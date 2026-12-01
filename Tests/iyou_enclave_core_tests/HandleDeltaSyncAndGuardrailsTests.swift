import Testing
import Foundation
@testable import iyou_enclave_core

@Suite("Handle/NIP-05 Delta Sync, In-Place Manifest Refresh & Standalone Guardrails Tests")
struct HandleDeltaSyncAndGuardrailsTests {
    
    private func makeStore(tempDir: URL) -> (
        store: EnclaveStore,
        prefs: EnclavePreferencesStore,
        personaCache: PersonaCacheStore,
        outbox: HomeSyncOutboxStore,
        bridge: DeterministicMockDidRustBridge
    ) {
        let prefs = EnclavePreferencesStore(fileUrl: tempDir.appendingPathComponent("prefs.json"))
        let personaCache = PersonaCacheStore(fileUrl: tempDir.appendingPathComponent("persona_cache.json"))
        let contactStore = ContactStore(fileUrl: tempDir.appendingPathComponent("contacts.json"))
        let outbox = HomeSyncOutboxStore(fileUrl: tempDir.appendingPathComponent("outbox.json"))
        let credentialStore = CredentialStore(fileUrl: tempDir.appendingPathComponent("credentials.json"))
        let seedStore = MockMultiModeSeedStore()
        let authenticator = MockBiometricAuthenticator()
        let bridge = DeterministicMockDidRustBridge()
        let idpClient = HandshakeMockIdpClient()
        
        let store = EnclaveStore(
            seedStore: seedStore,
            authenticator: authenticator,
            cryptoBridge: bridge,
            idpClient: idpClient,
            contactStore: contactStore,
            personaCacheStore: personaCache,
            preferencesStore: prefs,
            homeSyncOutboxStore: outbox,
            credentialStore: credentialStore
        )
        return (store, prefs, personaCache, outbox, bridge)
    }
    
    @Test("Persona.normalizeHandle validates regex, strips leading @, and derives nip05")
    func testHandleNormalizationAndValidation() throws {
        let withAt = try Persona.normalizeHandle("  @Alice_Work-01  ")
        #expect(withAt.handle == "Alice_Work-01")
        #expect(withAt.nip05 == "Alice_Work-01@iyou.me")
        
        let withoutAt = try Persona.normalizeHandle("dcbyers13")
        #expect(withoutAt.handle == "dcbyers13")
        #expect(withoutAt.nip05 == "dcbyers13@iyou.me")
        
        let empty = try Persona.normalizeHandle("   ")
        #expect(empty.handle == nil)
        #expect(empty.nip05 == nil)
        
        let nilResult = try Persona.normalizeHandle(nil)
        #expect(nilResult.handle == nil)
        #expect(nilResult.nip05 == nil)
        
        // Too short (< 3 chars)
        #expect(throws: EnclaveError.self) {
            _ = try Persona.normalizeHandle("@ab")
        }
        
        // Too long (> 30 chars)
        #expect(throws: EnclaveError.self) {
            _ = try Persona.normalizeHandle(String(repeating: "a", count: 31))
        }
        
        // Disallowed punctuation / spaces
        #expect(throws: EnclaveError.self) {
            _ = try Persona.normalizeHandle("alice.smith")
        }
        #expect(throws: EnclaveError.self) {
            _ = try Persona.normalizeHandle("bad handle")
        }
    }
    
    @Test("PendingSyncItem serializes @handle and nip05 for L2+ creation and updates, rejecting L0")
    func testHandleAndNip05OutboxDeltaSerialization() async throws {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }
        
        // Direct Level 0 rejection on PendingSyncItem.personaUpdate
        #expect(throws: EnclaveError.rootAnchorRestricted) {
            _ = try PendingSyncItem.personaUpdate(
                derivationIndex: 0,
                level: 0,
                did: "did:key:z6MkRoot",
                label: "Root",
                handle: "root_handle"
            )
        }
        
        let (store, _, personaCache, outbox, bridge) = makeStore(tempDir: tempDir)
        try await store.createNewEnclave()
        
        // 1. Create a Level 2+ persona with @handle (with leading @)
        await store.dispatch(.createContextualPersona(label: "Work Profile", handle: "@work_alice"))
        var state = await store.getState()
        #expect(state.error == nil)
        
        let createdL2 = try #require(state.availablePersonas.first(where: { $0.label == "Work Profile" }))
        #expect(createdL2.index >= 2)
        #expect(createdL2.handle == "work_alice")
        #expect(createdL2.nip05 == "work_alice@iyou.me")
        
        // Verify outbox contains persona_update carrying handle & nip05
        var pending = await outbox.listPendingItems()
        #expect(pending.count == 1)
        let createDelta = try #require(pending.last)
        #expect(createDelta.kind == .personaUpdate)
        let createJson = try #require(JSONSerialization.jsonObject(with: Data(createDelta.payloadJson.utf8)) as? [String: Any])
        #expect(createJson["handle"] as? String == "work_alice")
        #expect(createJson["nip05"] as? String == "work_alice@iyou.me")
        #expect(createJson["label"] as? String == "Work Profile")
        #expect(createJson["derivation_index"] as? Int == Int(createdL2.index))
        
        // 2. Update that L2+ persona's label and @handle -> must enqueue another delta
        await store.dispatch(.updatePersonaProfile(didKey: createdL2.didKey, newLabel: "Work Studio", handle: "studio_alice"))
        state = await store.getState()
        #expect(state.error == nil)
        
        let updatedL2 = try #require(state.availablePersonas.first(where: { $0.didKey == createdL2.didKey }))
        #expect(updatedL2.label == "Work Studio")
        #expect(updatedL2.handle == "studio_alice")
        #expect(updatedL2.nip05 == "studio_alice@iyou.me")
        
        pending = await outbox.listPendingItems()
        #expect(pending.count == 2)
        let updateDelta = try #require(pending.last)
        #expect(updateDelta.kind == .personaUpdate)
        let updateJson = try #require(JSONSerialization.jsonObject(with: Data(updateDelta.payloadJson.utf8)) as? [String: Any])
        #expect(updateJson["handle"] as? String == "studio_alice")
        #expect(updateJson["nip05"] as? String == "studio_alice@iyou.me")
        #expect(updateJson["label"] as? String == "Work Studio")
        
        // 3. Updating label alone via .updatePersonaLabel preserves handle & nip05 and enqueues delta
        await store.dispatch(.updatePersonaLabel(didKey: createdL2.didKey, newLabel: "Work Studio Pro"))
        let cachedAfterRename = try await personaCache.loadCachedPersonas()
        let renamedL2 = try #require(cachedAfterRename.first(where: { $0.didKey == createdL2.didKey }))
        #expect(renamedL2.label == "Work Studio Pro")
        #expect(renamedL2.handle == "studio_alice")
        #expect(renamedL2.nip05 == "studio_alice@iyou.me")
        
        pending = await outbox.listPendingItems()
        #expect(pending.count == 3)
        let renameJson = try #require(JSONSerialization.jsonObject(with: Data(pending.last!.payloadJson.utf8)) as? [String: Any])
        #expect(renameJson["handle"] as? String == "studio_alice")
        #expect(renameJson["nip05"] as? String == "studio_alice@iyou.me")
        
        // 4. Attempting to edit derived Level 0 DID via updatePersonaProfile must fail with rootAnchorRestricted
        let seed = try await store.sessionManager.getUnlockedSeed()
        let l0 = try bridge.derivePersona(rootSeed: seed, index: 0)
        await store.dispatch(.updatePersonaProfile(didKey: l0.didKey, newLabel: "Bad Root", handle: "root_bad"))
        state = await store.getState()
        #expect(state.error == .rootAnchorRestricted)
    }
    
    @Test("In-place PersonaCacheStore refresh on manifest re-import & sync ack (strictly excluding L0)")
    func testInPlaceManifestRefresh() async throws {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }
        
        let (store, prefs, personaCache, _, bridge) = makeStore(tempDir: tempDir)
        let rootSeed = Data(bridge.generateRootSeed())
        
        // Initial PairingManifestV2 (including a Level 0 entry that MUST be ignored)
        let manifestV1 = PairedVaultManifestFfi(
            rootSeed: rootSeed,
            personas: [
                PairingManifestPersonaFfi(profileId: "root", name: "Root Anchor", level: 0, derivationIndex: 0, active: false, handle: "root_should_ignore", nip05: "root@iyou.me"),
                PairingManifestPersonaFfi(profileId: "default-persona", name: "Alice Initial", level: 1, derivationIndex: 1, active: true, handle: "@alice_v1", nip05: nil),
                PairingManifestPersonaFfi(profileId: "persona-2", name: "Gamer Old", level: 2, derivationIndex: 2, active: false, handle: "gamer_old", nip05: "gamer_old@iyou.me")
            ],
            contactsJson: [],
            credentialsJson: []
        )
        
        try await store.importManifest(manifestV1, pairedHomeDeviceDid: "did:key:z6MkDesktopHomeNode")
        var state = await store.getState()
        #expect(state.pairedHomeDeviceDid == "did:key:z6MkDesktopHomeNode")
        #expect(await prefs.loadPairedHomeDeviceDid() == "did:key:z6MkDesktopHomeNode")
        
        // Strictly excludes Level 0
        #expect(state.availablePersonas.allSatisfy { !$0.isRootAnchor && $0.index > 0 })
        #expect(state.activePersona.label == "Alice Initial")
        #expect(state.activePersona.handle == "alice_v1")
        #expect(state.activePersona.nip05 == "alice_v1@iyou.me")
        
        // Create an extra local L2 persona (index 3) before newer manifest arrives
        await store.dispatch(.createContextualPersona(label: "Local Burner", handle: "burner_3"))
        state = await store.getState()
        #expect(state.availablePersonas.count == 3)
        
        // Newer PairingManifestV2 arrives with updated name, handle, and nip05 for L1 and L2
        let manifestV2 = PairedVaultManifestFfi(
            rootSeed: rootSeed,
            personas: [
                PairingManifestPersonaFfi(profileId: "root", name: "Root Anchor", level: 0, derivationIndex: 0, active: false, handle: "still_ignored", nip05: "ignored@iyou.me"),
                PairingManifestPersonaFfi(profileId: "default-persona", name: "Alice Sovereign", level: 1, derivationIndex: 1, active: true, handle: "alice_v2", nip05: "alice_v2@iyou.me"),
                PairingManifestPersonaFfi(profileId: "persona-2", name: "Gamer Pro", level: 2, derivationIndex: 2, active: false, handle: "gamer_pro", nip05: "gamer_pro@iyou.me")
            ],
            contactsJson: [],
            credentialsJson: []
        )
        
        try await store.importManifest(manifestV2, pairedHomeDeviceDid: "did:key:z6MkDesktopHomeNode")
        state = await store.getState()
        
        // Active persona and cache refreshed in place without losing local index 3
        #expect(state.availablePersonas.allSatisfy { !$0.isRootAnchor })
        #expect(state.activePersona.label == "Alice Sovereign")
        #expect(state.activePersona.handle == "alice_v2")
        #expect(state.activePersona.nip05 == "alice_v2@iyou.me")
        
        let refreshedL2 = try #require(state.availablePersonas.first(where: { $0.index == 2 }))
        #expect(refreshedL2.label == "Gamer Pro")
        #expect(refreshedL2.handle == "gamer_pro")
        #expect(refreshedL2.nip05 == "gamer_pro@iyou.me")
        
        let preservedL3 = try #require(state.availablePersonas.first(where: { $0.index == 3 }))
        #expect(preservedL3.label == "Local Burner")
        #expect(preservedL3.handle == "burner_3")
        
        // Verify disk PersonaCacheStore matches immediately
        let onDisk = try await personaCache.loadCachedPersonas()
        #expect(onDisk.allSatisfy { !$0.isRootAnchor })
        #expect(onDisk.first(where: { $0.index == 1 })?.handle == "alice_v2")
        #expect(onDisk.first(where: { $0.index == 2 })?.handle == "gamer_pro")
        
        // Also test incremental sync acknowledgment refresh via .refreshPersonasFromManifest
        await store.dispatch(.refreshPersonasFromManifest([
            PairingManifestPersonaFfi(profileId: "default-persona", name: "Alice Final", level: 1, derivationIndex: 1, active: true, handle: "alice_final", nip05: "alice_final@iyou.me")
        ]))
        state = await store.getState()
        #expect(state.activePersona.label == "Alice Final")
        #expect(state.activePersona.handle == "alice_final")
        #expect(state.activePersona.nip05 == "alice_final@iyou.me")
    }
    
    @Test("Unpaired mobile-first vault allows local Level 1 display_name and handle editing")
    func testUnpairedLevel1HandleEditingAndGuardrails() async throws {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }
        
        let (store, _, personaCache, outbox, _) = makeStore(tempDir: tempDir)
        try await store.createNewEnclave()
        
        var state = await store.getState()
        #expect(state.pairedHomeDeviceDid == nil)
        #expect(state.isBackedUp == false)
        
        let l1 = try #require(state.availablePersonas.first(where: { $0.isPublicPersona }))
        #expect(l1.index == 1)
        
        // Edit Level 1 display_name and @handle locally while unpaired
        await store.dispatch(.updatePersonaProfile(didKey: l1.didKey, newLabel: "David Mobile", handle: "@dcbyers_mobile"))
        state = await store.getState()
        #expect(state.error == nil)
        #expect(state.activePersona.label == "David Mobile")
        #expect(state.activePersona.handle == "dcbyers_mobile")
        #expect(state.activePersona.nip05 == "dcbyers_mobile@iyou.me")
        
        // Persisted in PersonaCacheStore
        let cached = try await personaCache.loadCachedPersonas()
        let cachedL1 = try #require(cached.first(where: { $0.index == 1 }))
        #expect(cachedL1.label == "David Mobile")
        #expect(cachedL1.handle == "dcbyers_mobile")
        #expect(cachedL1.nip05 == "dcbyers_mobile@iyou.me")
        
        // L1 standalone edit does not enqueue an L2 outbox delta
        let pending = await outbox.listPendingItems()
        #expect(pending.isEmpty)
        
        // Unpair clears pairedHomeDeviceDid when previously paired
        await store.dispatch(.unpairAndWipeCompanion)
        state = await store.getState()
        #expect(state.pairedHomeDeviceDid == nil)
        #expect(state.status == .uninitialized)
    }
}
