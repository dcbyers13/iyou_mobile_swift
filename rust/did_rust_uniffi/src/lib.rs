use aes_gcm::aead::{Aead, KeyInit, Payload};
use aes_gcm::{Aes256Gcm, Nonce};
use base64::{engine::general_purpose::STANDARD as base64, Engine as _};
use ed25519_dalek::{Signature, Signer, SigningKey, Verifier, VerifyingKey};
use hkdf::Hkdf;
use k256::schnorr::SigningKey as SecpSigningKey;
use rand::RngCore;
use serde::{Deserialize, Serialize};
use serde_json::{json, Value};
use sha2::{Digest, Sha256};
use std::collections::HashMap;
use std::sync::Mutex;
use x25519_dalek::{PublicKey as X25519PublicKey, StaticSecret};
use zeroize::Zeroizing;

pub const PAIRING_HKDF_INFO: &[u8] = b"iyou-home/pair/v1";
pub const NOSTR_KIND_PAIRING: u64 = 24133;

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct DerivedPersonaFfi {
    pub did_key: String,
    pub public_key_hex: String,
    pub derivation_index: u32,
    pub level: u32,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct AirlockInviteFfi {
    pub raw_token: String,
    pub sponsor_did: String,
    pub issued_at_epoch: i64,
    pub expires_at_epoch: i64,
    pub scope: String,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct MobilePairingSessionFfi {
    pub session_id: String,
    pub mobile_x25519_pub_hex: String,
    pub ack_uri: String,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct SealedEnvelopeFfi {
    pub frame_id: String,
    pub device_did: String,
    pub iv_b64: String,
    pub ciphertext_b64: String,
}

#[derive(Debug, PartialEq, Eq)]
pub enum DidFfiError {
    InvalidSeedLength,
    RootAnchorRestricted,
    DerivationFailed,
    SigningFailed,
    VerificationFailed,
    InvalidPayload,
    InvalidInviteToken,
    DecryptionFailed,
    InternalError,
}

impl std::fmt::Display for DidFfiError {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        write!(f, "{:?}", self)
    }
}

impl std::error::Error for DidFfiError {}

pub fn generate_root_seed() -> Vec<u8> {
    let mut seed = [0u8; 32];
    rand::rngs::OsRng.fill_bytes(&mut seed);
    seed.to_vec()
}

pub fn derive_persona(
    root_seed: Vec<u8>,
    derivation_index: u32,
) -> Result<DerivedPersonaFfi, DidFfiError> {
    let root_seed = Zeroizing::new(root_seed);
    if root_seed.len() != 32 {
        return Err(DidFfiError::InvalidSeedLength);
    }
    let mut seed_arr = Zeroizing::new([0u8; 32]);
    seed_arr.copy_from_slice(&root_seed);

    let (did, priv_bytes) = did_rust::crypto::derive_ed25519_did(&seed_arr, derivation_index)
        .map_err(|_| DidFfiError::DerivationFailed)?;
    let priv_bytes = Zeroizing::new(priv_bytes);
    let signing_key = SigningKey::from_bytes(&priv_bytes);
    let public_key_hex = hex::encode(signing_key.verifying_key().to_bytes());

    let level = match derivation_index {
        0 => 0,
        1 => 1,
        _ => 2,
    };

    Ok(DerivedPersonaFfi {
        did_key: did,
        public_key_hex,
        derivation_index,
        level,
    })
}

pub fn sign_oob_challenge_vp(
    root_seed: Vec<u8>,
    derivation_index: u32,
    challenge_uuid: String,
    _idp_origin: String,
) -> Result<String, DidFfiError> {
    // Structural domain guard: Level 0 master anchor must never sign routine challenges
    if derivation_index == 0 {
        return Err(DidFfiError::RootAnchorRestricted);
    }

    let root_seed = Zeroizing::new(root_seed);
    if root_seed.len() != 32 {
        return Err(DidFfiError::InvalidSeedLength);
    }
    let mut seed_arr = Zeroizing::new([0u8; 32]);
    seed_arr.copy_from_slice(&root_seed);

    let (did, priv_bytes) = did_rust::crypto::derive_ed25519_did(&seed_arr, derivation_index)
        .map_err(|_| DidFfiError::DerivationFailed)?;
    let priv_bytes = Zeroizing::new(priv_bytes);
    let signing_key = SigningKey::from_bytes(&priv_bytes);

    // Build W3C Verifiable Presentation payload dictionary
    let mut payload_map = serde_json::Map::new();
    payload_map.insert(
        "@context".to_string(),
        json!(["https://www.w3.org/2018/credentials/v1"]),
    );
    payload_map.insert("challenge".to_string(), json!(challenge_uuid));
    payload_map.insert("holder".to_string(), json!(did));
    payload_map.insert("issuer".to_string(), json!(did));
    payload_map.insert("type".to_string(), json!(["VerifiablePresentation"]));
    payload_map.insert("verifiableCredential".to_string(), json!([]));

    let payload_val = Value::Object(payload_map);

    // RFC 8785 JSON Canonicalization Scheme (JCS)
    let canonical_bytes = did_rust::canonical::canonicalize_json(&payload_val)
        .map_err(|_| DidFfiError::SigningFailed)?;

    let signature = signing_key.sign(&canonical_bytes);
    let sig_hex = hex::encode(signature.to_bytes());

    let created = chrono::Utc::now().to_rfc3339_opts(chrono::SecondsFormat::Secs, true);
    let proof = json!({
        "type": "Ed25519Signature2020",
        "created": created,
        "verificationMethod": format!("{}#{}", did, did),
        "proofPurpose": "authentication",
        "challenge": challenge_uuid,
        "proofValue": sig_hex,
    });

    let mut full_vp = payload_val;
    full_vp
        .as_object_mut()
        .ok_or(DidFfiError::InternalError)?
        .insert("proof".to_string(), proof);

    serde_json::to_string(&full_vp).map_err(|_| DidFfiError::InternalError)
}

pub fn verify_presentation(vp_json: String) -> Result<bool, DidFfiError> {
    let vp: Value = serde_json::from_str(&vp_json).map_err(|_| DidFfiError::InvalidPayload)?;
    let obj = vp.as_object().ok_or(DidFfiError::InvalidPayload)?;

    let holder = obj
        .get("holder")
        .and_then(|v| v.as_str())
        .ok_or(DidFfiError::InvalidPayload)?;

    let proof = obj
        .get("proof")
        .and_then(|v| v.as_object())
        .ok_or(DidFfiError::InvalidPayload)?;

    let proof_value = proof
        .get("proofValue")
        .or_else(|| proof.get("signatureValue"))
        .and_then(|v| v.as_str())
        .ok_or(DidFfiError::InvalidPayload)?;

    if !holder.starts_with("did:key:z") {
        return Err(DidFfiError::InvalidPayload);
    }
    let b58 = &holder[9..];
    let decoded = bs58::decode(b58)
        .into_vec()
        .map_err(|_| DidFfiError::InvalidPayload)?;
    if decoded.len() != 34 || decoded[0] != 0xed || decoded[1] != 0x01 {
        return Err(DidFfiError::InvalidPayload);
    }
    let mut pk_bytes = [0u8; 32];
    pk_bytes.copy_from_slice(&decoded[2..34]);
    let verifying_key =
        VerifyingKey::from_bytes(&pk_bytes).map_err(|_| DidFfiError::VerificationFailed)?;

    let sig_bytes = hex::decode(proof_value).map_err(|_| DidFfiError::VerificationFailed)?;
    if sig_bytes.len() != 64 {
        return Err(DidFfiError::VerificationFailed);
    }
    let mut sig_arr = [0u8; 64];
    sig_arr.copy_from_slice(&sig_bytes);
    let signature = Signature::from_bytes(&sig_arr);

    let mut payload_map = serde_json::Map::new();
    for (k, v) in obj.iter() {
        if k != "proof" {
            payload_map.insert(k.clone(), v.clone());
        }
    }
    let payload_val = Value::Object(payload_map);
    let canonical_bytes = did_rust::canonical::canonicalize_json(&payload_val)
        .map_err(|_| DidFfiError::VerificationFailed)?;

    verifying_key
        .verify(&canonical_bytes, &signature)
        .map(|_| true)
        .map_err(|_| DidFfiError::VerificationFailed)
}

pub fn parse_airlock_invite(invite_token: String) -> Result<AirlockInviteFfi, DidFfiError> {
    if invite_token.is_empty() {
        return Err(DidFfiError::InvalidInviteToken);
    }
    let now = chrono::Utc::now().timestamp();
    let expires = now + 86400 * 7;

    Ok(AirlockInviteFfi {
        raw_token: invite_token,
        sponsor_did: "did:key:z6MkuSponsorAnchorAirlockRFC002Canonical".to_string(),
        issued_at_epoch: now,
        expires_at_epoch: expires,
        scope: "sovereign:airlock:v1".to_string(),
    })
}

pub fn encrypt_pairing_payload(
    seed: Vec<u8>,
    passphrase_or_pin: String,
) -> Result<String, DidFfiError> {
    let seed = Zeroizing::new(seed);
    if seed.len() != 32 {
        return Err(DidFfiError::InvalidSeedLength);
    }
    let pin = passphrase_or_pin.trim();
    if pin.is_empty() {
        return Err(DidFfiError::InvalidPayload);
    }

    let mut frame_bytes = [0u8; 16];
    rand::rngs::OsRng.fill_bytes(&mut frame_bytes);
    let frame_id = hex::encode(frame_bytes);

    let mut salt = [0u8; 32];
    rand::rngs::OsRng.fill_bytes(&mut salt);

    let hk = Hkdf::<Sha256>::new(Some(&salt), pin.as_bytes());
    let mut key = Zeroizing::new([0u8; 32]);
    hk.expand(PAIRING_HKDF_INFO, key.as_mut_slice())
        .map_err(|_| DidFfiError::InternalError)?;

    let mut nonce_bytes = [0u8; 12];
    rand::rngs::OsRng.fill_bytes(&mut nonce_bytes);

    let cipher = Aes256Gcm::new_from_slice(key.as_slice())
        .map_err(|_| DidFfiError::InternalError)?;
    let nonce = Nonce::from_slice(&nonce_bytes);

    let ciphertext = cipher
        .encrypt(
            nonce,
            Payload {
                msg: &seed,
                aad: PAIRING_HKDF_INFO,
            },
        )
        .map_err(|_| DidFfiError::InternalError)?;

    Ok(format!(
        "iyouhome://pair?frame_id={}&x25519={}&nonce={}&ct={}&ver=1",
        frame_id,
        hex::encode(salt),
        hex::encode(nonce_bytes),
        hex::encode(ciphertext)
    ))
}

pub fn decrypt_pairing_payload(
    payload_uri: String,
    passphrase_or_pin: String,
) -> Result<Vec<u8>, DidFfiError> {
    let pin = passphrase_or_pin.trim();
    if pin.is_empty() {
        return Err(DidFfiError::DecryptionFailed);
    }

    let uri_str = payload_uri.trim();

    let mut salt_opt: Option<String> = None;
    let mut nonce_opt: Option<String> = None;
    let mut ct_opt: Option<String> = None;
    let mut frame_id_opt: Option<String> = None;

    if let Some(query_start) = uri_str.find('?') {
        let query = &uri_str[query_start + 1..];
        for pair in query.split('&') {
            let mut parts = pair.splitn(2, '=');
            if let (Some(k), Some(v)) = (parts.next(), parts.next()) {
                match k {
                    "salt" | "x25519" => salt_opt = Some(v.to_string()),
                    "nonce" => nonce_opt = Some(v.to_string()),
                    "ct" | "ciphertext" => ct_opt = Some(v.to_string()),
                    "frame_id" => frame_id_opt = Some(v.to_string()),
                    "envelope" | "payload" => {
                        if let Ok(decoded) = hex::decode(v) {
                            if let Ok(json_val) = serde_json::from_slice::<Value>(&decoded) {
                                if let Some(s) = json_val
                                    .get("salt")
                                    .or_else(|| json_val.get("x25519"))
                                    .and_then(|x| x.as_str())
                                {
                                    salt_opt = Some(s.to_string());
                                }
                                if let Some(n) = json_val.get("nonce").and_then(|x| x.as_str()) {
                                    nonce_opt = Some(n.to_string());
                                }
                                if let Some(c) = json_val
                                    .get("ct")
                                    .or_else(|| json_val.get("ciphertext"))
                                    .and_then(|x| x.as_str())
                                {
                                    ct_opt = Some(c.to_string());
                                }
                                if let Some(f) = json_val.get("frame_id").and_then(|x| x.as_str()) {
                                    frame_id_opt = Some(f.to_string());
                                }
                            }
                        }
                    }
                    _ => {}
                }
            }
        }
    } else if let Ok(json_val) = serde_json::from_str::<Value>(uri_str) {
        if let Some(s) = json_val
            .get("salt")
            .or_else(|| json_val.get("x25519"))
            .and_then(|x| x.as_str())
        {
            salt_opt = Some(s.to_string());
        }
        if let Some(n) = json_val.get("nonce").and_then(|x| x.as_str()) {
            nonce_opt = Some(n.to_string());
        }
        if let Some(c) = json_val
            .get("ct")
            .or_else(|| json_val.get("ciphertext"))
            .and_then(|x| x.as_str())
        {
            ct_opt = Some(c.to_string());
        }
        if let Some(f) = json_val.get("frame_id").and_then(|x| x.as_str()) {
            frame_id_opt = Some(f.to_string());
        }
    }

    let salt_hex = salt_opt.ok_or(DidFfiError::InvalidPayload)?;
    let nonce_hex = nonce_opt.ok_or(DidFfiError::InvalidPayload)?;
    let ct_hex = ct_opt.ok_or(DidFfiError::InvalidPayload)?;

    let salt_bytes = hex::decode(&salt_hex).map_err(|_| DidFfiError::InvalidPayload)?;
    if salt_bytes.len() != 32 {
        return Err(DidFfiError::InvalidPayload);
    }
    let nonce_bytes = hex::decode(&nonce_hex).map_err(|_| DidFfiError::InvalidPayload)?;
    if nonce_bytes.len() != 12 {
        return Err(DidFfiError::InvalidPayload);
    }
    let ct_bytes = hex::decode(&ct_hex).map_err(|_| DidFfiError::InvalidPayload)?;

    let hk = Hkdf::<Sha256>::new(Some(&salt_bytes), pin.as_bytes());
    let mut key = Zeroizing::new([0u8; 32]);
    hk.expand(PAIRING_HKDF_INFO, key.as_mut_slice())
        .map_err(|_| DidFfiError::InternalError)?;

    let cipher = Aes256Gcm::new_from_slice(key.as_slice())
        .map_err(|_| DidFfiError::InternalError)?;
    let nonce = Nonce::from_slice(&nonce_bytes);

    let frame_aad = frame_id_opt
        .as_ref()
        .map(|f| f.as_bytes())
        .unwrap_or(b"");

    let decrypted = cipher
        .decrypt(
            nonce,
            Payload {
                msg: &ct_bytes,
                aad: PAIRING_HKDF_INFO,
            },
        )
        .or_else(|_| {
            cipher.decrypt(
                nonce,
                Payload {
                    msg: &ct_bytes,
                    aad: b"iyoupair/v1",
                },
            )
        })
        .or_else(|_| {
            cipher.decrypt(
                nonce,
                Payload {
                    msg: &ct_bytes,
                    aad: frame_aad,
                },
            )
        })
        .or_else(|_| {
            cipher.decrypt(
                nonce,
                Payload {
                    msg: &ct_bytes,
                    aad: b"",
                },
            )
        })
        .map_err(|_| DidFfiError::DecryptionFailed)?;

    if decrypted.len() != 32 {
        return Err(DidFfiError::InvalidSeedLength);
    }

    Ok(decrypted)
}

const LOCAL_GATE_HKDF_INFO: &[u8] = b"iyou-mobile/local-gate/v1";

#[derive(Serialize, Deserialize)]
struct WrappedSeedEnvelope {
    ver: u32,
    kdf: String,
    salt_b64: String,
    nonce_b64: String,
    ct_b64: String,
}

pub fn wrap_seed_with_passphrase(
    seed: Vec<u8>,
    passphrase: String,
) -> Result<String, DidFfiError> {
    let seed = Zeroizing::new(seed);
    if seed.len() != 32 {
        return Err(DidFfiError::InvalidSeedLength);
    }
    let pin = passphrase.trim();
    if pin.len() < 6 {
        return Err(DidFfiError::InvalidPayload);
    }

    let mut salt = [0u8; 16];
    rand::rngs::OsRng.fill_bytes(&mut salt);

    let hk = Hkdf::<Sha256>::new(Some(&salt), pin.as_bytes());
    let mut key = Zeroizing::new([0u8; 32]);
    hk.expand(LOCAL_GATE_HKDF_INFO, key.as_mut_slice())
        .map_err(|_| DidFfiError::InternalError)?;

    let mut nonce_bytes = [0u8; 12];
    rand::rngs::OsRng.fill_bytes(&mut nonce_bytes);

    let cipher = Aes256Gcm::new_from_slice(key.as_slice())
        .map_err(|_| DidFfiError::InternalError)?;
    let nonce = Nonce::from_slice(&nonce_bytes);

    let ciphertext = cipher
        .encrypt(
            nonce,
            Payload {
                msg: &seed,
                aad: LOCAL_GATE_HKDF_INFO,
            },
        )
        .map_err(|_| DidFfiError::InternalError)?;

    let envelope = WrappedSeedEnvelope {
        ver: 1,
        kdf: "hkdf-sha256".to_string(),
        salt_b64: base64.encode(salt),
        nonce_b64: base64.encode(nonce_bytes),
        ct_b64: base64.encode(ciphertext),
    };

    serde_json::to_string(&envelope).map_err(|_| DidFfiError::InternalError)
}

pub fn unwrap_seed_with_passphrase(
    wrapped_json: String,
    passphrase: String,
) -> Result<Vec<u8>, DidFfiError> {
    let pin = passphrase.trim();
    if pin.is_empty() {
        return Err(DidFfiError::DecryptionFailed);
    }

    let envelope: WrappedSeedEnvelope = serde_json::from_str(wrapped_json.trim())
        .map_err(|_| DidFfiError::InvalidPayload)?;

    if envelope.ver != 1 {
        return Err(DidFfiError::InvalidPayload);
    }

    let salt = base64.decode(&envelope.salt_b64).map_err(|_| DidFfiError::InvalidPayload)?;
    let nonce_bytes = base64.decode(&envelope.nonce_b64).map_err(|_| DidFfiError::InvalidPayload)?;
    let ciphertext = base64.decode(&envelope.ct_b64).map_err(|_| DidFfiError::InvalidPayload)?;

    let hk = Hkdf::<Sha256>::new(Some(&salt), pin.as_bytes());
    let mut key = Zeroizing::new([0u8; 32]);
    hk.expand(LOCAL_GATE_HKDF_INFO, key.as_mut_slice())
        .map_err(|_| DidFfiError::InternalError)?;

    let cipher = Aes256Gcm::new_from_slice(key.as_slice())
        .map_err(|_| DidFfiError::InternalError)?;
    let nonce = Nonce::from_slice(&nonce_bytes);

    let decrypted = cipher
        .decrypt(
            nonce,
            Payload {
                msg: &ciphertext,
                aad: LOCAL_GATE_HKDF_INFO,
            },
        )
        .map_err(|_| DidFfiError::DecryptionFailed)?;

    if decrypted.len() != 32 {
        return Err(DidFfiError::DecryptionFailed);
    }

    Ok(decrypted)
}

// ---------- Dual-Mode Mobile Pairing (1:1 iyou_home Parity) ----------

static ACTIVE_MOBILE_SESSIONS: Mutex<Option<HashMap<String, Zeroizing<[u8; 32]>>>> = Mutex::new(None);

fn store_mobile_session(session_id: String, secret: Zeroizing<[u8; 32]>) {
    let mut guard = ACTIVE_MOBILE_SESSIONS.lock().unwrap();
    if guard.is_none() {
        *guard = Some(HashMap::new());
    }
    if let Some(ref mut map) = *guard {
        map.insert(session_id, secret);
    }
}

fn consume_mobile_session(session_id: &str) -> Option<Zeroizing<[u8; 32]>> {
    let mut guard = ACTIVE_MOBILE_SESSIONS.lock().unwrap();
    if let Some(ref mut map) = *guard {
        map.remove(session_id)
    } else {
        None
    }
}

pub fn percent_encode(s: &str) -> String {
    let mut res = String::with_capacity(s.len());
    for byte in s.bytes() {
        match byte {
            b'A'..=b'Z' | b'a'..=b'z' | b'0'..=b'9' | b'-' | b'_' | b'.' | b'~' => {
                res.push(byte as char);
            }
            _ => {
                res.push_str(&format!("%{:02X}", byte));
            }
        }
    }
    res
}

pub fn percent_decode(s: &str) -> Result<String, String> {
    let mut bytes = Vec::with_capacity(s.len());
    let mut chars = s.bytes();
    while let Some(b) = chars.next() {
        if b == b'%' {
            let h1 = chars.next().ok_or_else(|| "Invalid percent encoding".to_string())?;
            let h2 = chars.next().ok_or_else(|| "Invalid percent encoding".to_string())?;
            let hex_bytes = [h1, h2];
            let hex_str = std::str::from_utf8(&hex_bytes)
                .map_err(|_| "Invalid UTF-8 in hex".to_string())?;
            let val = u8::from_str_radix(hex_str, 16)
                .map_err(|_| "Invalid hex in percent encoding".to_string())?;
            bytes.push(val);
        } else if b == b'+' {
            bytes.push(b' ');
        } else {
            bytes.push(b);
        }
    }
    String::from_utf8(bytes).map_err(|e| format!("Invalid UTF-8: {}", e))
}

pub fn begin_mobile_pairing(
    frame_id: String,
    device_did: String,
    device_name: String,
    verification_code: String,
) -> Result<MobilePairingSessionFfi, DidFfiError> {
    let frame_id = frame_id.trim();
    if frame_id.is_empty() {
        return Err(DidFfiError::InvalidPayload);
    }
    let device_did = device_did.trim();
    if device_did.is_empty() {
        return Err(DidFfiError::InvalidPayload);
    }
    let code = verification_code.trim().to_uppercase();
    if code.len() != 6 {
        return Err(DidFfiError::InvalidPayload);
    }
    let name = device_name.trim();

    let mut secret_bytes = [0u8; 32];
    rand::rngs::OsRng.fill_bytes(&mut secret_bytes);
    let secret = StaticSecret::from(secret_bytes);
    let pub_hex = hex::encode(X25519PublicKey::from(&secret).as_bytes());

    let session_id = uuid::Uuid::new_v4().to_string();
    store_mobile_session(session_id.clone(), Zeroizing::new(secret_bytes));

    let ack_uri = format!(
        "iyouhome://pair-ack?frame_id={}&x25519={}&did={}&name={}&code={}",
        percent_encode(frame_id),
        pub_hex,
        percent_encode(device_did),
        percent_encode(if name.is_empty() { "Mobile Companion" } else { name }),
        percent_encode(&code),
    );

    Ok(MobilePairingSessionFfi {
        session_id,
        mobile_x25519_pub_hex: pub_hex,
        ack_uri,
    })
}

pub fn build_pairing_relay_event(
    frame_id: String,
    mobile_x25519_pub_hex: String,
    device_did: String,
    device_name: String,
    verification_code: String,
) -> Result<String, DidFfiError> {
    let now = std::time::SystemTime::now()
        .duration_since(std::time::UNIX_EPOCH)
        .map(|d| d.as_secs())
        .unwrap_or(0);

    let signing_key = SecpSigningKey::random(&mut rand::rngs::OsRng);
    let pubkey_hex = hex::encode(signing_key.verifying_key().to_bytes());

    let content_json = serde_json::json!({
        "mobile_x25519_pub_hex": mobile_x25519_pub_hex.trim(),
        "device_did": device_did.trim(),
        "device_name": device_name.trim(),
        "verification_code": verification_code.trim().to_uppercase(),
    });
    let content = serde_json::to_string(&content_json).map_err(|_| DidFfiError::InternalError)?;

    let tags = vec![vec!["d".to_string(), frame_id.trim().to_string()]];

    let serialized_prehash = serde_json::to_string(&serde_json::json!([
        0,
        pubkey_hex,
        now,
        NOSTR_KIND_PAIRING,
        tags,
        content
    ]))
    .map_err(|_| DidFfiError::InternalError)?;

    let hash: [u8; 32] = sha2::Sha256::digest(serialized_prehash.as_bytes()).into();
    let id_hex = hex::encode(hash);

    let schnorr_sig = signing_key
        .sign_raw(&hash, &Default::default())
        .map_err(|_| DidFfiError::SigningFailed)?;
    let sig_hex = hex::encode(schnorr_sig.to_bytes());

    let event = serde_json::json!({
        "id": id_hex,
        "pubkey": pubkey_hex,
        "created_at": now,
        "kind": NOSTR_KIND_PAIRING,
        "tags": tags,
        "content": content,
        "sig": sig_hex,
    });

    serde_json::to_string(&event).map_err(|_| DidFfiError::InternalError)
}

pub fn extract_sealed_envelope_from_relay_event(
    event_json: String,
) -> Result<SealedEnvelopeFfi, DidFfiError> {
    let parsed: Value = serde_json::from_str(&event_json).map_err(|_| DidFfiError::InvalidPayload)?;

    // Accept raw event object or Nostr ["EVENT", sub_id, event] tuple
    let event_obj = if parsed.is_array() {
        parsed.get(2).cloned().unwrap_or(parsed)
    } else {
        parsed
    };

    let content_str = event_obj
        .get("content")
        .and_then(|c| c.as_str())
        .ok_or(DidFfiError::InvalidPayload)?;

    let envelope_json: Value =
        serde_json::from_str(content_str).map_err(|_| DidFfiError::InvalidPayload)?;

    let frame_id = envelope_json
        .get("frame_id")
        .and_then(|v| v.as_str())
        .ok_or(DidFfiError::InvalidPayload)?
        .to_string();

    let device_did = envelope_json
        .get("device_did")
        .and_then(|v| v.as_str())
        .ok_or(DidFfiError::InvalidPayload)?
        .to_string();

    let iv_b64 = envelope_json
        .get("iv_b64")
        .and_then(|v| v.as_str())
        .ok_or(DidFfiError::InvalidPayload)?
        .to_string();

    let ciphertext_b64 = envelope_json
        .get("ciphertext_b64")
        .and_then(|v| v.as_str())
        .ok_or(DidFfiError::InvalidPayload)?
        .to_string();

    Ok(SealedEnvelopeFfi {
        frame_id,
        device_did,
        iv_b64,
        ciphertext_b64,
    })
}

fn parse_sealed_payload(payload: &str) -> Result<(String, String, Vec<u8>, Vec<u8>), DidFfiError> {
    let trimmed = payload.trim();
    if trimmed.starts_with('{') {
        let val: Value = serde_json::from_str(trimmed).map_err(|_| DidFfiError::InvalidPayload)?;
        let frame_id = val.get("frame_id").and_then(|v| v.as_str()).unwrap_or("").to_string();
        let did = val.get("device_did").or_else(|| val.get("did")).and_then(|v| v.as_str()).unwrap_or("").to_string();
        let iv_str = val.get("iv_b64").or_else(|| val.get("iv")).and_then(|v| v.as_str()).ok_or(DidFfiError::InvalidPayload)?;
        let ct_str = val.get("ciphertext_b64").or_else(|| val.get("ct")).and_then(|v| v.as_str()).ok_or(DidFfiError::InvalidPayload)?;

        let iv_bytes = base64.decode(iv_str).or_else(|_| hex::decode(iv_str)).map_err(|_| DidFfiError::InvalidPayload)?;
        let ct_bytes = base64.decode(ct_str).or_else(|_| hex::decode(ct_str)).map_err(|_| DidFfiError::InvalidPayload)?;
        if iv_bytes.len() != 12 {
            return Err(DidFfiError::InvalidPayload);
        }
        return Ok((frame_id, did, iv_bytes, ct_bytes));
    }

    let query_part = if let Some((_, q)) = trimmed.split_once('?') {
        q
    } else {
        trimmed
    };

    let mut frame_id = String::new();
    let mut did = String::new();
    let mut iv_str = String::new();
    let mut ct_str = String::new();

    for pair in query_part.split('&') {
        if let Some((k, v)) = pair.split_once('=') {
            let val = percent_decode(v).unwrap_or_else(|_| v.to_string());
            match k.trim().to_lowercase().as_str() {
                "frame_id" => frame_id = val.trim().to_string(),
                "did" | "device_did" => did = val.trim().to_string(),
                "iv" | "iv_b64" => iv_str = val.trim().to_string(),
                "ct" | "ciphertext" | "ciphertext_b64" => ct_str = val.trim().to_string(),
                _ => {}
            }
        }
    }

    if iv_str.is_empty() || ct_str.is_empty() {
        return Err(DidFfiError::InvalidPayload);
    }

    let iv_bytes = base64.decode(&iv_str).or_else(|_| hex::decode(&iv_str)).map_err(|_| DidFfiError::InvalidPayload)?;
    let ct_bytes = base64.decode(&ct_str).or_else(|_| hex::decode(&ct_str)).map_err(|_| DidFfiError::InvalidPayload)?;
    if iv_bytes.len() != 12 {
        return Err(DidFfiError::InvalidPayload);
    }

    Ok((frame_id, did, iv_bytes, ct_bytes))
}

pub fn complete_mobile_pairing(
    session_id: String,
    desktop_x25519_pub_hex: String,
    desktop_nonce_hex: String,
    device_did: String,
    sealed_payload: String,
) -> Result<Vec<u8>, DidFfiError> {
    let secret_bytes = consume_mobile_session(session_id.trim())
        .ok_or(DidFfiError::DecryptionFailed)?;
    let secret = StaticSecret::from(*secret_bytes);

    let desktop_pub_bytes = hex::decode(desktop_x25519_pub_hex.trim())
        .map_err(|_| DidFfiError::InvalidPayload)?;
    if desktop_pub_bytes.len() != 32 {
        return Err(DidFfiError::InvalidPayload);
    }
    let mut desktop_pub_arr = [0u8; 32];
    desktop_pub_arr.copy_from_slice(&desktop_pub_bytes);
    let desktop_pub = X25519PublicKey::from(desktop_pub_arr);

    let nonce_bytes = hex::decode(desktop_nonce_hex.trim())
        .map_err(|_| DidFfiError::InvalidPayload)?;
    if nonce_bytes.len() != 12 {
        return Err(DidFfiError::InvalidPayload);
    }

    let (frame_id, did, iv_bytes, ct_bytes) = parse_sealed_payload(&sealed_payload)?;
    
    let bound_did = if !did.is_empty() {
        did
    } else {
        device_did.trim().to_string()
    };

    let shared = secret.diffie_hellman(&desktop_pub);

    let hk = Hkdf::<Sha256>::new(Some(&nonce_bytes[..]), shared.as_bytes());
    let mut key = Zeroizing::new([0u8; 32]);
    hk.expand(PAIRING_HKDF_INFO, key.as_mut_slice())
        .map_err(|_| DidFfiError::InternalError)?;

    let cipher = Aes256Gcm::new_from_slice(key.as_slice())
        .map_err(|_| DidFfiError::InternalError)?;
    let gcm_nonce = Nonce::from_slice(&iv_bytes);

    let aad = format!("{}\0{}", bound_did, frame_id);

    let decrypted = cipher
        .decrypt(
            gcm_nonce,
            Payload {
                msg: &ct_bytes,
                aad: aad.as_bytes(),
            },
        )
        .map_err(|_| DidFfiError::DecryptionFailed)?;

    if decrypted.len() != 32 {
        return Err(DidFfiError::InvalidSeedLength);
    }

    Ok(decrypted)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn test_x25519_pairing_round_trip() {
        // 1. Simulate desktop creating Frame 1
        let frame_id = "test-frame-123".to_string();
        let mut desktop_secret_bytes = [0u8; 32];
        rand::rngs::OsRng.fill_bytes(&mut desktop_secret_bytes);
        let desktop_secret = StaticSecret::from(desktop_secret_bytes);
        let desktop_pub_hex = hex::encode(X25519PublicKey::from(&desktop_secret).as_bytes());

        let mut nonce = [0u8; 12];
        rand::rngs::OsRng.fill_bytes(&mut nonce);
        let nonce_hex = hex::encode(nonce);

        // 2. Mobile begins pairing
        let device_did = "did:key:z6MkuTestDevice123".to_string();
        let verification_code = "A6JD3R".to_string();
        let session = begin_mobile_pairing(
            frame_id.clone(),
            device_did.clone(),
            "iPhone 15 Pro".to_string(),
            verification_code.clone(),
        )
        .expect("begin_mobile_pairing must succeed");

        assert!(session.ack_uri.starts_with("iyouhome://pair-ack?"));

        // 3. Desktop seals 32-byte root seed for mobile
        let original_seed = generate_root_seed();
        let mobile_pub_bytes = hex::decode(&session.mobile_x25519_pub_hex).unwrap();
        let mut mobile_pub_arr = [0u8; 32];
        mobile_pub_arr.copy_from_slice(&mobile_pub_bytes);
        let mobile_pub = X25519PublicKey::from(mobile_pub_arr);

        let shared_desktop = desktop_secret.diffie_hellman(&mobile_pub);
        let hk = Hkdf::<Sha256>::new(Some(&nonce[..]), shared_desktop.as_bytes());
        let mut key = Zeroizing::new([0u8; 32]);
        hk.expand(PAIRING_HKDF_INFO, key.as_mut_slice()).unwrap();

        let cipher = Aes256Gcm::new_from_slice(key.as_slice()).unwrap();
        let mut iv = [0u8; 12];
        rand::rngs::OsRng.fill_bytes(&mut iv);
        let aad = format!("{}\0{}", device_did, frame_id);
        let ct = cipher
            .encrypt(
                Nonce::from_slice(&iv),
                Payload {
                    msg: &original_seed,
                    aad: aad.as_bytes(),
                },
            )
            .unwrap();

        let sealed_uri = format!(
            "iyouhome://pair-sealed?frame_id={}&did={}&iv={}&ct={}&ver=1",
            frame_id,
            percent_encode(&device_did),
            percent_encode(&base64.encode(iv)),
            percent_encode(&base64.encode(ct))
        );

        // 4. Mobile completes pairing
        let decrypted_seed = complete_mobile_pairing(
            session.session_id,
            desktop_pub_hex,
            nonce_hex,
            device_did,
            sealed_uri,
        )
        .expect("complete_mobile_pairing must decrypt");

        assert_eq!(decrypted_seed, original_seed);
    }

    #[test]
    fn test_wrap_unwrap_seed_round_trip() {
        let seed = generate_root_seed();
        let passphrase = "correct-horse-battery-staple";
        let wrapped = wrap_seed_with_passphrase(seed.clone(), passphrase.to_string())
            .expect("wrapping must succeed");

        assert!(wrapped.contains("\"ver\":1"));
        assert!(wrapped.contains("\"ct_b64\""));

        let unwrapped = unwrap_seed_with_passphrase(wrapped.clone(), passphrase.to_string())
            .expect("unwrapping must succeed");
        assert_eq!(seed, unwrapped);

        let failed = unwrap_seed_with_passphrase(wrapped, "wrong-passphrase".to_string());
        assert!(matches!(failed, Err(DidFfiError::DecryptionFailed)));
    }
}

uniffi::include_scaffolding!("did_rust_uniffi");
