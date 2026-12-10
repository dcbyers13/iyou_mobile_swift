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
pub const RECOVERY_HKDF_INFO: &[u8] = b"iyou-inner-circle-recovery/v1";

/// Minimal GF(2^8) Shamir arithmetic for 2-of-3 Inner Circle social recovery.
///
/// The field is the AES irreducible polynomial x^8 + x^4 + x^3 + x + 1 (0x11B),
/// i.e. the same construction used by the audited `gf256` / `sharks` crates.
/// All secret-sharing arithmetic is confined to Rust; Swift only transports
/// opaque hex share strings and never performs field or polynomial math.
mod recovery_gf256 {
    pub const SHARE_COUNT: u8 = 3;
    pub const SHARE_BYTES: usize = 33; // 1 byte x-coordinate + 32 byte ordinate

    #[inline]
    pub fn mul(mut a: u8, mut b: u8) -> u8 {
        let mut out = 0u8;
        for _ in 0..8 {
            if b & 1 == 1 {
                out ^= a;
            }
            let carry = a & 0x80 != 0;
            a <<= 1;
            if carry {
                a ^= 0x1b; // reduce modulo 0x11B
            }
            b >>= 1;
        }
        out
    }

    pub fn pow(mut base: u8, mut exp: u16) -> u8 {
        let mut out = 1u8;
        while exp > 0 {
            if exp & 1 == 1 {
                out = mul(out, base);
            }
            base = mul(base, base);
            exp >>= 1;
        }
        out
    }

    pub fn inv(a: u8) -> Option<u8> {
        if a == 0 {
            None
        } else {
            Some(pow(a, 254))
        }
    }

    /// Evaluate f(x) = c0 + c1*x + c2*x^2 (Horner form) in GF(2^8).
    #[inline]
    pub fn eval(coeffs: [u8; 3], x: u8) -> u8 {
        mul(mul(coeffs[2], x) ^ coeffs[1], x) ^ coeffs[0]
    }

    pub fn encode(x: u8, share: &[u8; 32]) -> String {
        let mut raw = Vec::with_capacity(SHARE_BYTES);
        raw.push(x);
        raw.extend_from_slice(share);
        hex::encode(raw)
    }

    pub fn decode(share_hex: &str) -> Option<(u8, [u8; 32])> {
        let raw = hex::decode(share_hex).ok()?;
        if raw.len() != SHARE_BYTES {
            return None;
        }
        let x = raw[0];
        if x == 0 || x > SHARE_COUNT {
            return None;
        }
        let mut share = [0u8; 32];
        share.copy_from_slice(&raw[1..]);
        Some((x, share))
    }
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct DerivedPersonaFfi {
    pub did_key: String,
    pub public_key_hex: String,
    pub nostr_pubkey_hex: String,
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

#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub struct SignedSyncDeltaFfi {
    pub device_did: String,
    pub payload_json: String,
    pub signature_b58: String,
}

#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub struct PairingManifestPersonaFfi {
    pub profile_id: String,
    pub name: String,
    pub level: u32,
    pub derivation_index: u32,
    pub active: bool,
    pub handle: Option<String>,
    pub nip05: Option<String>,
}

#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub struct PairedVaultManifestFfi {
    pub root_seed: Vec<u8>,
    pub personas: Vec<PairingManifestPersonaFfi>,
    pub contacts_json: Vec<String>,
    pub credentials_json: Vec<String>,
}

#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub struct VerifiedDisclosureCardFfi {
    pub issuer_did: String,
    pub trust_tier: String,
    pub disclosed_aliases: Vec<String>,
    pub recipient_did: String,
    pub issued_at_epoch: i64,
    pub is_valid: bool,
}

pub const BACKUP_HKDF_INFO: &[u8] = b"iyou-mobile/backup-vault/v1";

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
    AirGapViolation,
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

    // RFC-007 §2.2: Derive genuine BIP-340 Secp256k1 x-only pubkey via did_rust;
    // never reuse Ed25519 did:key bytes for nostr_pubkey_hex.
    let (nostr_pubkey_hex, secp_priv_bytes) =
        did_rust::crypto::derive_nostr_keypair(&seed_arr, derivation_index)
            .map_err(|_| DidFfiError::DerivationFailed)?;
    let _secp_priv_bytes = Zeroizing::new(secp_priv_bytes);

    let level = match derivation_index {
        0 => 0,
        1 => 1,
        _ => 2,
    };

    Ok(DerivedPersonaFfi {
        did_key: did,
        public_key_hex,
        nostr_pubkey_hex,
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
        if let Ok(manifest_val) = serde_json::from_slice::<Value>(&decrypted) {
            if let Some(seed_hex) = manifest_val.get("root_seed_hex").and_then(|v| v.as_str()) {
                if let Ok(seed_bytes) = hex::decode(seed_hex) {
                    if seed_bytes.len() == 32 {
                        return Ok(seed_bytes);
                    }
                }
            }
        }
        return Err(DidFfiError::InvalidSeedLength);
    }

    Ok(decrypted)
}

const LOCAL_GATE_HKDF_INFO: &[u8] = b"iyou-mobile/local-gate/v1";

#[derive(Serialize, Deserialize)]
struct Argon2Params {
    m_cost: u32,
    t_cost: u32,
    p_cost: u32,
}

#[derive(Serialize, Deserialize)]
struct WrappedSeedEnvelopeV2 {
    ver: u32,
    kdf: String,
    params: Argon2Params,
    salt_hex: String,
    nonce_hex: String,
    ciphertext_b64: String,
    tag_b64: String,
}

#[derive(Serialize, Deserialize)]
struct LegacyWrappedSeedEnvelopeV1 {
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

    let m_cost = 65536;
    let t_cost = 3;
    let p_cost = 1;
    let params = argon2::Params::new(m_cost, t_cost, p_cost, Some(32))
        .map_err(|_| DidFfiError::InternalError)?;
    let argon2_inst = argon2::Argon2::new(
        argon2::Algorithm::Argon2id,
        argon2::Version::V0x13,
        params,
    );
    let mut pre_key = Zeroizing::new([0u8; 32]);
    argon2_inst
        .hash_password_into(pin.as_bytes(), &salt, pre_key.as_mut_slice())
        .map_err(|_| DidFfiError::InternalError)?;

    let hk = Hkdf::<Sha256>::new(Some(&salt), pre_key.as_slice());
    let mut key = Zeroizing::new([0u8; 32]);
    hk.expand(LOCAL_GATE_HKDF_INFO, key.as_mut_slice())
        .map_err(|_| DidFfiError::InternalError)?;

    let mut nonce_bytes = [0u8; 12];
    rand::rngs::OsRng.fill_bytes(&mut nonce_bytes);

    let cipher = Aes256Gcm::new_from_slice(key.as_slice())
        .map_err(|_| DidFfiError::InternalError)?;
    let nonce = Nonce::from_slice(&nonce_bytes);

    let encrypted_bytes = cipher
        .encrypt(
            nonce,
            Payload {
                msg: &seed,
                aad: LOCAL_GATE_HKDF_INFO,
            },
        )
        .map_err(|_| DidFfiError::InternalError)?;

    if encrypted_bytes.len() < 16 {
        return Err(DidFfiError::InternalError);
    }
    let ct_len = encrypted_bytes.len() - 16;
    let ct_slice = &encrypted_bytes[..ct_len];
    let tag_slice = &encrypted_bytes[ct_len..];

    let envelope = WrappedSeedEnvelopeV2 {
        ver: 2,
        kdf: "argon2id".to_string(),
        params: Argon2Params {
            m_cost,
            t_cost,
            p_cost,
        },
        salt_hex: hex::encode(salt),
        nonce_hex: hex::encode(nonce_bytes),
        ciphertext_b64: base64.encode(ct_slice),
        tag_b64: base64.encode(tag_slice),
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

    let val: serde_json::Value = serde_json::from_str(wrapped_json.trim())
        .map_err(|_| DidFfiError::InvalidPayload)?;

    let ver = val.get("ver").and_then(|v| v.as_u64()).unwrap_or(1);

    if ver == 2 {
        let envelope: WrappedSeedEnvelopeV2 = serde_json::from_value(val)
            .map_err(|_| DidFfiError::InvalidPayload)?;

        let salt = hex::decode(&envelope.salt_hex).map_err(|_| DidFfiError::InvalidPayload)?;
        let nonce_bytes = hex::decode(&envelope.nonce_hex).map_err(|_| DidFfiError::InvalidPayload)?;
        let ct = base64.decode(&envelope.ciphertext_b64).map_err(|_| DidFfiError::InvalidPayload)?;
        let tag = base64.decode(&envelope.tag_b64).map_err(|_| DidFfiError::InvalidPayload)?;

        let params = argon2::Params::new(
            envelope.params.m_cost,
            envelope.params.t_cost,
            envelope.params.p_cost,
            Some(32),
        )
        .map_err(|_| DidFfiError::InternalError)?;
        let argon2_inst = argon2::Argon2::new(
            argon2::Algorithm::Argon2id,
            argon2::Version::V0x13,
            params,
        );
        let mut pre_key = Zeroizing::new([0u8; 32]);
        argon2_inst
            .hash_password_into(pin.as_bytes(), &salt, pre_key.as_mut_slice())
            .map_err(|_| DidFfiError::InternalError)?;

        let hk = Hkdf::<Sha256>::new(Some(&salt), pre_key.as_slice());
        let mut key = Zeroizing::new([0u8; 32]);
        hk.expand(LOCAL_GATE_HKDF_INFO, key.as_mut_slice())
            .map_err(|_| DidFfiError::InternalError)?;

        let cipher = Aes256Gcm::new_from_slice(key.as_slice())
            .map_err(|_| DidFfiError::InternalError)?;
        let nonce = Nonce::from_slice(&nonce_bytes);

        let mut full_ciphertext = ct;
        full_ciphertext.extend_from_slice(&tag);

        let decrypted = cipher
            .decrypt(
                nonce,
                Payload {
                    msg: &full_ciphertext,
                    aad: LOCAL_GATE_HKDF_INFO,
                },
            )
            .map_err(|_| DidFfiError::DecryptionFailed)?;

        if decrypted.len() != 32 {
            return Err(DidFfiError::DecryptionFailed);
        }
        return Ok(decrypted);
    } else if ver == 1 {
        let envelope: LegacyWrappedSeedEnvelopeV1 = serde_json::from_value(val)
            .map_err(|_| DidFfiError::InvalidPayload)?;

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
        return Ok(decrypted);
    }

    Err(DidFfiError::InvalidPayload)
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
) -> Result<PairedVaultManifestFfi, DidFfiError> {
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

    // Detect whether decrypted plaintext is a PairingManifestV2 JSON or legacy raw 32-byte seed
    if let Ok(manifest_val) = serde_json::from_slice::<Value>(&decrypted) {
        if manifest_val.get("ver").and_then(|v| v.as_u64()) == Some(2) || manifest_val.get("root_seed_hex").is_some() {
            let seed_hex = manifest_val
                .get("root_seed_hex")
                .and_then(|v| v.as_str())
                .ok_or(DidFfiError::InvalidPayload)?;
            let seed_bytes = hex::decode(seed_hex).map_err(|_| DidFfiError::InvalidPayload)?;
            if seed_bytes.len() != 32 {
                return Err(DidFfiError::InvalidSeedLength);
            }

            let mut personas = Vec::new();
            if let Some(arr) = manifest_val.get("personas").and_then(|v| v.as_array()) {
                for item in arr {
                    let profile_id = item.get("profile_id").or_else(|| item.get("id")).and_then(|v| v.as_str()).unwrap_or("").to_string();
                    let name = item.get("name").or_else(|| item.get("label")).or_else(|| item.get("profile_name")).and_then(|v| v.as_str()).unwrap_or("").to_string();
                    let level = item.get("level").and_then(|v| v.as_u64()).unwrap_or(2) as u32;
                    let derivation_index = item.get("derivation_index").or_else(|| item.get("index")).and_then(|v| v.as_u64()).unwrap_or(2) as u32;
                    let active = item.get("active").and_then(|v| v.as_bool()).unwrap_or(false);
                    let handle = item.get("handle").and_then(|v| v.as_str()).map(|s| s.to_string());
                    let nip05 = item.get("nip05").and_then(|v| v.as_str()).map(|s| s.to_string());
                    personas.push(PairingManifestPersonaFfi {
                        profile_id,
                        name,
                        level,
                        derivation_index,
                        active,
                        handle,
                        nip05,
                    });
                }
            }

            let mut contacts_json = Vec::new();
            if let Some(arr) = manifest_val.get("contacts").and_then(|v| v.as_array()) {
                for item in arr {
                    if let Ok(s) = serde_json::to_string(item) {
                        contacts_json.push(s);
                    }
                }
            }

            let mut credentials_json = Vec::new();
            if let Some(arr) = manifest_val.get("credentials").and_then(|v| v.as_array()) {
                for item in arr {
                    if let Ok(s) = serde_json::to_string(item) {
                        credentials_json.push(s);
                    }
                }
            }

            return Ok(PairedVaultManifestFfi {
                root_seed: seed_bytes,
                personas,
                contacts_json,
                credentials_json,
            });
        }
    }

    if decrypted.len() != 32 {
        return Err(DidFfiError::InvalidSeedLength);
    }

    Ok(PairedVaultManifestFfi {
        root_seed: decrypted,
        personas: Vec::new(),
        contacts_json: Vec::new(),
        credentials_json: Vec::new(),
    })
}

pub fn sign_disclosure_card(
    root_seed: Vec<u8>,
    trust_tier: String,
    disclosed_indices: Vec<u32>,
    recipient_did: Option<String>,
) -> Result<String, DidFfiError> {
    let root_seed = Zeroizing::new(root_seed);
    if root_seed.len() != 32 {
        return Err(DidFfiError::InvalidSeedLength);
    }
    let mut seed_arr = Zeroizing::new([0u8; 32]);
    seed_arr.copy_from_slice(&root_seed);

    let norm_tier = trust_tier.trim();
    let signing_index = match norm_tier {
        "Level0" => 0u32,
        "Level0_5" => 1u32,
        _ => return Err(DidFfiError::InvalidPayload),
    };

    // Derive the signing key and issuer DID
    let (issuer_did, priv_bytes) = did_rust::crypto::derive_ed25519_did(&seed_arr, signing_index)
        .map_err(|_| DidFfiError::DerivationFailed)?;
    let priv_bytes = Zeroizing::new(priv_bytes);
    let signing_key = SigningKey::from_bytes(&priv_bytes);

    // Derive the disclosed personas (aliases)
    let mut disclosed_aliases = Vec::new();
    for &idx in &disclosed_indices {
        if norm_tier == "Level0_5" && idx == 0 {
            // Level 0.5 must NEVER disclose Level 0
            continue;
        }
        let (alias_did, _) = did_rust::crypto::derive_ed25519_did(&seed_arr, idx)
            .map_err(|_| DidFfiError::DerivationFailed)?;
        disclosed_aliases.push(alias_did);
    }

    let now_epoch = chrono::Utc::now().timestamp();
    let now_str = chrono::Utc::now().to_rfc3339_opts(chrono::SecondsFormat::Secs, true);
    let card_id = format!("urn:uuid:{}", uuid::Uuid::new_v4());

    let recipient = recipient_did.as_deref().unwrap_or("").trim().to_string();

    let mut payload_map = serde_json::Map::new();
    payload_map.insert(
        "@context".to_string(),
        json!(["https://www.w3.org/2018/credentials/v1"]),
    );
    payload_map.insert("id".to_string(), json!(card_id));
    payload_map.insert(
        "type".to_string(),
        json!(["VerifiableCredential", "ProjectZeroDisclosureCard"]),
    );
    payload_map.insert("issuer".to_string(), json!(issuer_did));
    payload_map.insert("issuanceDate".to_string(), json!(now_str));
    payload_map.insert("issuedAtEpoch".to_string(), json!(now_epoch));
    payload_map.insert("trustTier".to_string(), json!(norm_tier));

    let mut subject_map = serde_json::Map::new();
    subject_map.insert("id".to_string(), json!(issuer_did));
    subject_map.insert("disclosedAliases".to_string(), json!(disclosed_aliases));
    if !recipient.is_empty() {
        subject_map.insert("recipientDid".to_string(), json!(recipient));
    }
    payload_map.insert("credentialSubject".to_string(), Value::Object(subject_map));

    let payload_val = Value::Object(payload_map);
    let canonical_bytes = did_rust::canonical::canonicalize_json(&payload_val)
        .map_err(|_| DidFfiError::SigningFailed)?;

    let signature = signing_key.sign(&canonical_bytes);
    let sig_hex = hex::encode(signature.to_bytes());

    let proof = json!({
        "type": "Ed25519Signature2020",
        "created": now_str,
        "verificationMethod": format!("{}#{}", issuer_did, issuer_did),
        "proofPurpose": "assertionMethod",
        "proofValue": sig_hex,
    });

    let mut full_card = payload_val;
    full_card
        .as_object_mut()
        .ok_or(DidFfiError::InternalError)?
        .insert("proof".to_string(), proof);

    serde_json::to_string(&full_card).map_err(|_| DidFfiError::InternalError)
}

pub fn verify_disclosure_card(card_json: String) -> Result<VerifiedDisclosureCardFfi, DidFfiError> {
    let trimmed = card_json.trim();
    let raw_json = if let Some(q_idx) = trimmed.find('?') {
        let query = &trimmed[q_idx + 1..];
        let mut card_str = String::new();
        for pair in query.split('&') {
            if let Some((k, v)) = pair.split_once('=') {
                if k == "card" || k == "data" {
                    if let Ok(decoded) = percent_decode(v) {
                        card_str = decoded;
                    } else {
                        card_str = v.to_string();
                    }
                }
            }
        }
        if card_str.is_empty() {
            trimmed.to_string()
        } else {
            card_str
        }
    } else {
        trimmed.to_string()
    };

    let card_val: Value = serde_json::from_str(&raw_json).map_err(|_| DidFfiError::InvalidPayload)?;
    let obj = card_val.as_object().ok_or(DidFfiError::InvalidPayload)?;

    let issuer = obj
        .get("issuer")
        .and_then(|v| v.as_str())
        .ok_or(DidFfiError::InvalidPayload)?;

    let trust_tier = obj
        .get("trustTier")
        .or_else(|| obj.get("trust_tier"))
        .and_then(|v| v.as_str())
        .unwrap_or("Level1")
        .to_string();

    let issued_at_epoch = obj
        .get("issuedAtEpoch")
        .or_else(|| obj.get("issued_at_epoch"))
        .and_then(|v| v.as_i64())
        .unwrap_or_else(|| chrono::Utc::now().timestamp());

    let subject = obj
        .get("credentialSubject")
        .and_then(|v| v.as_object())
        .ok_or(DidFfiError::InvalidPayload)?;

    let mut disclosed_aliases = Vec::new();
    if let Some(arr) = subject
        .get("disclosedAliases")
        .or_else(|| subject.get("disclosed_aliases"))
        .and_then(|v| v.as_array())
    {
        for item in arr {
            if let Some(s) = item.as_str() {
                disclosed_aliases.push(s.to_string());
            }
        }
    }

    let recipient_did = subject
        .get("recipientDid")
        .or_else(|| subject.get("recipient_did"))
        .and_then(|v| v.as_str())
        .unwrap_or("")
        .to_string();

    let proof = obj
        .get("proof")
        .and_then(|v| v.as_object())
        .ok_or(DidFfiError::InvalidPayload)?;

    let proof_value = proof
        .get("proofValue")
        .or_else(|| proof.get("signatureValue"))
        .and_then(|v| v.as_str())
        .ok_or(DidFfiError::InvalidPayload)?;

    if !issuer.starts_with("did:key:z") {
        return Err(DidFfiError::InvalidPayload);
    }
    let b58 = &issuer[9..];
    let decoded = bs58::decode(b58)
        .into_vec()
        .map_err(|_| DidFfiError::InvalidPayload)?;
    if decoded.len() != 34 || decoded[0] != 0xed || decoded[1] != 0x01 {
        return Err(DidFfiError::InvalidPayload);
    }
    let mut pk_bytes = [0u8; 32];
    pk_bytes.copy_from_slice(&decoded[2..34]);
    let verifying_key = VerifyingKey::from_bytes(&pk_bytes)
        .map_err(|_| DidFfiError::VerificationFailed)?;

    let sig_bytes = hex::decode(proof_value).map_err(|_| DidFfiError::VerificationFailed)?;
    if sig_bytes.len() != 64 {
        return Err(DidFfiError::VerificationFailed);
    }
    let mut sig_arr = [0u8; 64];
    sig_arr.copy_from_slice(&sig_bytes);
    let signature = Signature::from_bytes(&sig_arr);

    // Canonicalize payload without proof
    let mut payload_map = serde_json::Map::new();
    for (k, v) in obj.iter() {
        if k != "proof" {
            payload_map.insert(k.clone(), v.clone());
        }
    }
    let canonical_bytes = did_rust::canonical::canonicalize_json(&Value::Object(payload_map))
        .map_err(|_| DidFfiError::VerificationFailed)?;

    verifying_key
        .verify(&canonical_bytes, &signature)
        .map_err(|_| DidFfiError::VerificationFailed)?;

    Ok(VerifiedDisclosureCardFfi {
        issuer_did: issuer.to_string(),
        trust_tier,
        disclosed_aliases,
        recipient_did,
        issued_at_epoch,
        is_valid: true,
    })
}

pub fn export_vault_backup(
    root_seed: Vec<u8>,
    personas_json: String,
    contacts_json: String,
    passphrase: String,
) -> Result<String, DidFfiError> {
    let root_seed = Zeroizing::new(root_seed);
    if root_seed.len() != 32 {
        return Err(DidFfiError::InvalidSeedLength);
    }
    let pin = passphrase.trim();
    if pin.len() < 6 {
        return Err(DidFfiError::InvalidPayload);
    }

    let personas_val: Value = serde_json::from_str(personas_json.trim()).unwrap_or(json!([]));
    let contacts_val: Value = serde_json::from_str(contacts_json.trim()).unwrap_or(json!([]));

    let manifest = json!({
        "ver": 2,
        "type": "iyou-vault-backup/v1",
        "root_seed_hex": hex::encode(&*root_seed),
        "personas": personas_val,
        "contacts": contacts_val,
        "exported_at": chrono::Utc::now().timestamp(),
    });

    let manifest_bytes = serde_json::to_vec(&manifest).map_err(|_| DidFfiError::InternalError)?;

    let mut salt = [0u8; 16];
    rand::rngs::OsRng.fill_bytes(&mut salt);

    let hk = Hkdf::<Sha256>::new(Some(&salt), pin.as_bytes());
    let mut key = Zeroizing::new([0u8; 32]);
    hk.expand(BACKUP_HKDF_INFO, key.as_mut_slice())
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
                msg: &manifest_bytes,
                aad: BACKUP_HKDF_INFO,
            },
        )
        .map_err(|_| DidFfiError::InternalError)?;

    let envelope = json!({
        "format": "iyoubackup",
        "ver": 1,
        "kdf": "hkdf-sha256",
        "salt_b64": base64.encode(salt),
        "nonce_b64": base64.encode(nonce_bytes),
        "ct_b64": base64.encode(ciphertext),
    });

    serde_json::to_string(&envelope).map_err(|_| DidFfiError::InternalError)
}

pub fn import_vault_backup(
    backup_payload: String,
    passphrase: String,
) -> Result<PairedVaultManifestFfi, DidFfiError> {
    let pin = passphrase.trim();
    if pin.is_empty() {
        return Err(DidFfiError::DecryptionFailed);
    }

    let envelope: Value = serde_json::from_str(backup_payload.trim())
        .map_err(|_| DidFfiError::InvalidPayload)?;

    let salt_str = envelope.get("salt_b64").and_then(|v| v.as_str()).ok_or(DidFfiError::InvalidPayload)?;
    let nonce_str = envelope.get("nonce_b64").and_then(|v| v.as_str()).ok_or(DidFfiError::InvalidPayload)?;
    let ct_str = envelope.get("ct_b64").and_then(|v| v.as_str()).ok_or(DidFfiError::InvalidPayload)?;

    let salt = base64.decode(salt_str).map_err(|_| DidFfiError::InvalidPayload)?;
    let nonce_bytes = base64.decode(nonce_str).map_err(|_| DidFfiError::InvalidPayload)?;
    let ciphertext = base64.decode(ct_str).map_err(|_| DidFfiError::InvalidPayload)?;

    let hk = Hkdf::<Sha256>::new(Some(&salt), pin.as_bytes());
    let mut key = Zeroizing::new([0u8; 32]);
    hk.expand(BACKUP_HKDF_INFO, key.as_mut_slice())
        .map_err(|_| DidFfiError::InternalError)?;

    let cipher = Aes256Gcm::new_from_slice(key.as_slice())
        .map_err(|_| DidFfiError::InternalError)?;
    let nonce = Nonce::from_slice(&nonce_bytes);

    let decrypted = cipher
        .decrypt(
            nonce,
            Payload {
                msg: &ciphertext,
                aad: BACKUP_HKDF_INFO,
            },
        )
        .map_err(|_| DidFfiError::DecryptionFailed)?;

    let manifest_val: Value = serde_json::from_slice(&decrypted)
        .map_err(|_| DidFfiError::InvalidPayload)?;

    let seed_hex = manifest_val.get("root_seed_hex").and_then(|v| v.as_str()).ok_or(DidFfiError::InvalidPayload)?;
    let seed_bytes = hex::decode(seed_hex).map_err(|_| DidFfiError::InvalidPayload)?;
    if seed_bytes.len() != 32 {
        return Err(DidFfiError::InvalidSeedLength);
    }

    let mut personas = Vec::new();
    if let Some(arr) = manifest_val.get("personas").and_then(|v| v.as_array()) {
        for item in arr {
            let profile_id = item.get("profile_id").or_else(|| item.get("id")).and_then(|v| v.as_str()).unwrap_or("").to_string();
            let name = item.get("name").or_else(|| item.get("label")).and_then(|v| v.as_str()).unwrap_or("").to_string();
            let level = item.get("level").and_then(|v| v.as_u64()).unwrap_or(2) as u32;
            let derivation_index = item.get("derivation_index").or_else(|| item.get("index")).and_then(|v| v.as_u64()).unwrap_or(2) as u32;
            let active = item.get("active").and_then(|v| v.as_bool()).unwrap_or(false);
            let handle = item.get("handle").and_then(|v| v.as_str()).map(|s| s.to_string());
            let nip05 = item.get("nip05").and_then(|v| v.as_str()).map(|s| s.to_string());
            personas.push(PairingManifestPersonaFfi {
                profile_id,
                name,
                level,
                derivation_index,
                active,
                handle,
                nip05,
            });
        }
    }

    let mut contacts_json = Vec::new();
    if let Some(arr) = manifest_val.get("contacts").and_then(|v| v.as_array()) {
        for item in arr {
            if let Ok(s) = serde_json::to_string(item) {
                contacts_json.push(s);
            }
        }
    }

    let mut credentials_json = Vec::new();
    if let Some(arr) = manifest_val.get("credentials").and_then(|v| v.as_array()) {
        for item in arr {
            if let Ok(s) = serde_json::to_string(item) {
                credentials_json.push(s);
            }
        }
    }

    Ok(PairedVaultManifestFfi {
        root_seed: seed_bytes,
        personas,
        contacts_json,
        credentials_json,
    })
}

pub fn sign_sync_delta(
    root_seed: Vec<u8>,
    device_derivation_index: u32,
    payload_json: String,
) -> Result<SignedSyncDeltaFfi, DidFfiError> {
    let root_seed = Zeroizing::new(root_seed);
    if root_seed.len() != 32 {
        return Err(DidFfiError::InvalidSeedLength);
    }
    let mut seed_arr = Zeroizing::new([0u8; 32]);
    seed_arr.copy_from_slice(&root_seed);

    let (did, priv_bytes) = did_rust::crypto::derive_ed25519_did(&seed_arr, device_derivation_index)
        .map_err(|_| DidFfiError::DerivationFailed)?;
    let priv_bytes = Zeroizing::new(priv_bytes);
    let signing_key = SigningKey::from_bytes(&priv_bytes);

    let signature = signing_key.sign(payload_json.trim().as_bytes());
    let signature_b58 = bs58::encode(signature.to_bytes()).into_string();

    Ok(SignedSyncDeltaFfi {
        device_did: did,
        payload_json: payload_json.trim().to_string(),
        signature_b58,
    })
}

pub fn build_sync_delta_relay_event(
    root_seed: Vec<u8>,
    device_derivation_index: u32,
    target_home_did: String,
    signed_delta_json: String,
) -> Result<String, DidFfiError> {
    let root_seed = Zeroizing::new(root_seed);
    if root_seed.len() != 32 {
        return Err(DidFfiError::InvalidSeedLength);
    }

    let hk = Hkdf::<Sha256>::new(Some(b"iyou-sync-nostr-event/v1"), &root_seed);
    let mut secp_bytes = Zeroizing::new([0u8; 32]);
    let info = format!("device-index:{}", device_derivation_index);
    hk.expand(info.as_bytes(), secp_bytes.as_mut_slice())
        .map_err(|_| DidFfiError::InternalError)?;
    let signing_key = SecpSigningKey::from_bytes(secp_bytes.as_slice())
        .unwrap_or_else(|_| SecpSigningKey::random(&mut rand::rngs::OsRng));

    let now = std::time::SystemTime::now()
        .duration_since(std::time::UNIX_EPOCH)
        .map(|d| d.as_secs())
        .unwrap_or(0);

    let pubkey_hex = hex::encode(signing_key.verifying_key().to_bytes());
    let content = signed_delta_json.trim().to_string();

    let tags = vec![
        vec!["t".to_string(), "iyou-sync-delta".to_string()],
        vec!["p".to_string(), target_home_did.trim().to_string()],
    ];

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

pub fn sign_credential_presentation(
    root_seed: Vec<u8>,
    derivation_index: u32,
    vc_json: String,
    challenge: String,
    audience: String,
) -> Result<String, DidFfiError> {
    if derivation_index == 0 {
        return Err(DidFfiError::AirGapViolation);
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

    let vc_val: Value = serde_json::from_str(&vc_json).map_err(|_| DidFfiError::InvalidPayload)?;

    let mut payload_map = serde_json::Map::new();
    payload_map.insert(
        "@context".to_string(),
        json!(["https://www.w3.org/2018/credentials/v1"]),
    );
    payload_map.insert("type".to_string(), json!(["VerifiablePresentation"]));
    payload_map.insert("holder".to_string(), json!(did));
    let vc_arr = match vc_val {
        Value::Array(arr) => Value::Array(arr),
        other => Value::Array(vec![other]),
    };
    payload_map.insert("verifiableCredential".to_string(), vc_arr);
    payload_map.insert("challenge".to_string(), json!(challenge));
    payload_map.insert("audience".to_string(), json!(audience));

    let payload_val = Value::Object(payload_map);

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
        "challenge": challenge,
        "domain": audience,
        "proofValue": sig_hex,
    });

    let mut full_vp = payload_val;
    full_vp
        .as_object_mut()
        .ok_or(DidFfiError::InternalError)?
        .insert("proof".to_string(), proof);

    serde_json::to_string(&full_vp).map_err(|_| DidFfiError::InternalError)
}

pub fn build_session_kill_switch_event(
    root_seed: Vec<u8>,
    derivation_indices: Vec<u32>,
) -> Result<String, DidFfiError> {
    let root_seed = Zeroizing::new(root_seed);
    if root_seed.len() != 32 {
        return Err(DidFfiError::InvalidSeedLength);
    }
    if derivation_indices.is_empty() {
        return Err(DidFfiError::InvalidPayload);
    }
    for &idx in &derivation_indices {
        if idx == 0 {
            return Err(DidFfiError::AirGapViolation);
        }
    }

    let mut seed_arr = Zeroizing::new([0u8; 32]);
    seed_arr.copy_from_slice(&root_seed);

    let mut affected_dids = Vec::new();
    for &idx in &derivation_indices {
        let (did, _) = did_rust::crypto::derive_ed25519_did(&seed_arr, idx)
            .map_err(|_| DidFfiError::DerivationFailed)?;
        affected_dids.push(did);
    }

    let hk = Hkdf::<Sha256>::new(Some(b"iyou-session-revoke/v1"), &root_seed);
    let mut secp_bytes = Zeroizing::new([0u8; 32]);
    let info = format!("session-revoke-index:{}", derivation_indices[0]);
    hk.expand(info.as_bytes(), secp_bytes.as_mut_slice())
        .map_err(|_| DidFfiError::InternalError)?;
    let signing_key = SecpSigningKey::from_bytes(secp_bytes.as_slice())
        .unwrap_or_else(|_| SecpSigningKey::random(&mut rand::rngs::OsRng));

    let now = std::time::SystemTime::now()
        .duration_since(std::time::UNIX_EPOCH)
        .map(|d| d.as_secs())
        .unwrap_or(0);

    let pubkey_hex = hex::encode(signing_key.verifying_key().to_bytes());

    let mut tags = vec![
        vec!["t".to_string(), "iyou-session-revoke".to_string()],
    ];
    for did in &affected_dids {
        tags.push(vec!["p".to_string(), did.clone()]);
        tags.push(vec!["did".to_string(), did.clone()]);
    }

    let content = serde_json::to_string(&serde_json::json!({
        "action": "revoke_sessions",
        "revoked_dids": affected_dids,
        "revoked_at": now,
    }))
    .map_err(|_| DidFfiError::InternalError)?;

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

/// Decode an Ed25519 `did:key:z6Mk...` into the X25519 public key used to seal
/// guardian recovery shards (Montgomery conversion of the Ed25519 public key).
fn did_key_to_x25519(guardian_did: &str) -> Result<X25519PublicKey, DidFfiError> {
    let encoded = guardian_did
        .strip_prefix("did:key:z")
        .ok_or(DidFfiError::InvalidPayload)?;
    let multicodec = bs58::decode(encoded)
        .into_vec()
        .map_err(|_| DidFfiError::InvalidPayload)?;
    if multicodec.len() != 34 || multicodec[0] != 0xed || multicodec[1] != 0x01 {
        return Err(DidFfiError::InvalidPayload);
    }
    let mut pub_bytes = [0u8; 32];
    pub_bytes.copy_from_slice(&multicodec[2..]);
    let verifying = VerifyingKey::from_bytes(&pub_bytes).map_err(|_| DidFfiError::InvalidPayload)?;
    Ok(X25519PublicKey::from(verifying.to_montgomery().to_bytes()))
}

/// Split the 32-byte root seed into 3 Shamir GF(256) shares with threshold 2.
/// Each share is a hex string: 1 byte share index (1..3) + 32 byte ordinate.
pub fn split_root_seed_shards(root_seed: Vec<u8>) -> Result<Vec<String>, DidFfiError> {
    let root_seed = Zeroizing::new(root_seed);
    if root_seed.len() != 32 {
        return Err(DidFfiError::InvalidSeedLength);
    }

    // Threshold 2 ⇒ degree 1 polynomial f(x) = secret + slope*x. Any two of
    // the three shares interpolate f(0); the third provides tamper detection.
    let mut slope = Zeroizing::new([0u8; 32]);
    rand::rngs::OsRng.fill_bytes(slope.as_mut());

    let mut shares = Vec::with_capacity(recovery_gf256::SHARE_COUNT as usize);
    for x in 1..=recovery_gf256::SHARE_COUNT {
        let mut share = Zeroizing::new([0u8; 32]);
        for i in 0..32 {
            share[i] = recovery_gf256::eval([root_seed[i], slope[i], 0], x);
        }
        shares.push(recovery_gf256::encode(x, &share));
    }
    Ok(shares)
}

/// Reconstruct the 32-byte root seed from any 2 (or 3) guardian shares.
/// When 3 shares are supplied every pair is cross-checked, so a tampered share
/// is rejected with `VerificationFailed` instead of silently yielding a seed.
pub fn reconstruct_root_seed_from_shards(shards: Vec<String>) -> Result<Vec<u8>, DidFfiError> {
    if shards.len() < 2 || shards.len() > recovery_gf256::SHARE_COUNT as usize {
        return Err(DidFfiError::InvalidPayload);
    }

    let mut decoded: Vec<(u8, [u8; 32])> = Vec::with_capacity(shards.len());
    for share_hex in &shards {
        // Wipe the intermediate share buffer on early error via Zeroizing.
        let share = Zeroizing::new(share_hex.clone());
        let parsed = recovery_gf256::decode(&share).ok_or(DidFfiError::InvalidPayload)?;
        decoded.push(parsed);
    }
    for i in 0..decoded.len() {
        for j in (i + 1)..decoded.len() {
            if decoded[i].0 == decoded[j].0 {
                return Err(DidFfiError::InvalidPayload);
            }
        }
    }

    let mut reconstructed: Option<Zeroizing<[u8; 32]>> = None;
    for i in 0..decoded.len() {
        for j in (i + 1)..decoded.len() {
            let (x1, y1) = decoded[i];
            let (x2, y2) = decoded[j];
            let inv_denom =
                recovery_gf256::inv(x1 ^ x2).ok_or(DidFfiError::InvalidPayload)?;
            let lambda1 = recovery_gf256::mul(x2, inv_denom);
            let lambda2 = recovery_gf256::mul(x1, inv_denom);
            let mut pair_seed = Zeroizing::new([0u8; 32]);
            for k in 0..32 {
                pair_seed[k] =
                    recovery_gf256::mul(y1[k], lambda1) ^ recovery_gf256::mul(y2[k], lambda2);
            }
            match &reconstructed {
                Some(previous) if previous.as_ref() != pair_seed.as_ref() => {
                    return Err(DidFfiError::VerificationFailed);
                }
                None => reconstructed = Some(pair_seed),
                _ => {}
            }
        }
    }

    Ok(reconstructed.ok_or(DidFfiError::InvalidPayload)?.to_vec())
}

/// Seal one Shamir share to a Level 0 guardian's Ed25519 did:key public key.
/// Returns a base64 JSON bundle with an ephemeral X25519 public key, AES-GCM
/// nonce, and ciphertext (AAD-bound to the guardian DID).
pub fn encrypt_recovery_shard(
    share_hex: String,
    guardian_did: String,
) -> Result<String, DidFfiError> {
    let recipient = did_key_to_x25519(&guardian_did)?;
    let share = Zeroizing::new(share_hex);

    let mut ephemeral_bytes = Zeroizing::new([0u8; 32]);
    rand::rngs::OsRng.fill_bytes(ephemeral_bytes.as_mut());
    let ephemeral_secret = StaticSecret::from(*ephemeral_bytes);
    let ephemeral_public = X25519PublicKey::from(&ephemeral_secret);
    let shared = ephemeral_secret.diffie_hellman(&recipient);

    let hk = Hkdf::<Sha256>::new(Some(ephemeral_public.as_bytes()), shared.as_bytes());
    let mut key = Zeroizing::new([0u8; 32]);
    hk.expand(RECOVERY_HKDF_INFO, key.as_mut_slice())
        .map_err(|_| DidFfiError::InternalError)?;
    let cipher = Aes256Gcm::new_from_slice(key.as_slice())
        .map_err(|_| DidFfiError::InternalError)?;

    let mut nonce_bytes = [0u8; 12];
    rand::rngs::OsRng.fill_bytes(&mut nonce_bytes);
    let ciphertext = cipher
        .encrypt(
            Nonce::from_slice(&nonce_bytes),
            Payload {
                msg: share.as_bytes(),
                aad: guardian_did.as_bytes(),
            },
        )
        .map_err(|_| DidFfiError::InternalError)?;

    let bundle = serde_json::json!({
        "v": 1,
        "guardian_did": guardian_did,
        "ephemeral_pub_hex": hex::encode(ephemeral_public.as_bytes()),
        "nonce_hex": hex::encode(nonce_bytes),
        "ciphertext_b64": base64.encode(ciphertext),
    });
    serde_json::to_string(&bundle).map_err(|_| DidFfiError::InternalError)
}

/// Build the signed Nostr `kind: 24133` self-revocation event for an unpair.
/// The `device_sig` tag is an Ed25519 signature by the mobile device_did key
/// over SHA-256("iyou-device-unpair:<device_did>:<created_at>"), matching
/// iyou_home's wire contract (commit 05d9763).
pub fn build_device_unpair_event(
    root_seed: Vec<u8>,
    device_did: String,
) -> Result<String, DidFfiError> {
    let root_seed = Zeroizing::new(root_seed);
    if root_seed.len() != 32 {
        return Err(DidFfiError::InvalidSeedLength);
    }
    let mut seed_arr = Zeroizing::new([0u8; 32]);
    seed_arr.copy_from_slice(&root_seed);

    // Locate the derivation index whose Ed25519 did:key equals the active device DID.
    let mut matching_priv: Option<Zeroizing<[u8; 32]>> = None;
    for index in 0..=1024u32 {
        if let Ok((did, priv_bytes)) = did_rust::crypto::derive_ed25519_did(&seed_arr, index) {
            if did == device_did {
                matching_priv = Some(Zeroizing::new(priv_bytes));
                break;
            }
        }
    }
    let device_priv = matching_priv.ok_or(DidFfiError::InvalidPayload)?;
    let device_signing_key = SigningKey::from_bytes(&device_priv);

    let now = std::time::SystemTime::now()
        .duration_since(std::time::UNIX_EPOCH)
        .map(|d| d.as_secs() as i64)
        .unwrap_or(0);

    let signing_payload = format!("iyou-device-unpair:{}:{}", device_did, now);
    let signing_hash: [u8; 32] = Sha256::digest(signing_payload.as_bytes()).into();
    let device_sig = hex::encode(device_signing_key.sign(&signing_hash).to_bytes());

    // Nostr event id/signature use the companion secp256k1 relay key.
    let hk = Hkdf::<Sha256>::new(Some(b"iyou-device-unpair/v1"), &root_seed);
    let mut secp_bytes = Zeroizing::new([0u8; 32]);
    hk.expand(device_did.as_bytes(), secp_bytes.as_mut_slice())
        .map_err(|_| DidFfiError::InternalError)?;
    let nostr_key = SecpSigningKey::from_bytes(secp_bytes.as_slice())
        .unwrap_or_else(|_| SecpSigningKey::random(&mut rand::rngs::OsRng));
    let nostr_pubkey_hex = hex::encode(nostr_key.verifying_key().to_bytes());

    let tags: Vec<Vec<String>> = vec![
        vec!["t".to_string(), "iyou-device-unpair".to_string()],
        vec!["d".to_string(), device_did.clone()],
        vec!["device_sig".to_string(), device_sig],
    ];
    let content = serde_json::to_string(&serde_json::json!({
        "action": "unpair_device",
        "device_did": device_did,
        "unpaired_at": now,
    }))
    .map_err(|_| DidFfiError::InternalError)?;

    let serialized_prehash = serde_json::to_string(&serde_json::json!([
        0,
        nostr_pubkey_hex,
        now,
        NOSTR_KIND_PAIRING,
        tags,
        content
    ]))
    .map_err(|_| DidFfiError::InternalError)?;
    let event_hash: [u8; 32] = Sha256::digest(serialized_prehash.as_bytes()).into();
    let event_sig = nostr_key
        .sign_raw(&event_hash, &Default::default())
        .map_err(|_| DidFfiError::SigningFailed)?;

    let event = serde_json::json!({
        "id": hex::encode(event_hash),
        "pubkey": nostr_pubkey_hex,
        "created_at": now,
        "kind": NOSTR_KIND_PAIRING,
        "tags": tags,
        "content": content,
        "sig": hex::encode(event_sig.to_bytes()),
    });
    serde_json::to_string(&event).map_err(|_| DidFfiError::InternalError)
}

/// Verify a `device_sig` tag against the device DID's public key (no seed needed).
pub fn verify_device_unpair_signature(
    device_did: String,
    created_at: i64,
    sig_hex: String,
) -> Result<bool, DidFfiError> {
    let encoded = device_did
        .strip_prefix("did:key:z")
        .ok_or(DidFfiError::InvalidPayload)?;
    let multicodec = bs58::decode(encoded)
        .into_vec()
        .map_err(|_| DidFfiError::InvalidPayload)?;
    if multicodec.len() != 34 || multicodec[0] != 0xed || multicodec[1] != 0x01 {
        return Ok(false);
    }
    let mut pub_bytes = [0u8; 32];
    pub_bytes.copy_from_slice(&multicodec[2..]);
    let verifying = match VerifyingKey::from_bytes(&pub_bytes) {
        Ok(key) => key,
        Err(_) => return Ok(false),
    };
    let sig_bytes = match hex::decode(&sig_hex) {
        Ok(bytes) => bytes,
        Err(_) => return Ok(false),
    };
    let signature = match Signature::from_slice(&sig_bytes) {
        Ok(sig) => sig,
        Err(_) => return Ok(false),
    };
    let payload = format!("iyou-device-unpair:{}:{}", device_did, created_at);
    let hash: [u8; 32] = Sha256::digest(payload.as_bytes()).into();
    Ok(verifying.verify(&hash, &signature).is_ok())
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
        let manifest = complete_mobile_pairing(
            session.session_id,
            desktop_pub_hex,
            nonce_hex,
            device_did,
            sealed_uri,
        )
        .expect("complete_mobile_pairing must decrypt");

        assert_eq!(manifest.root_seed, original_seed);
    }

    #[test]
    fn test_disclosure_card_level0_and_level0_5() {
        let seed = generate_root_seed();
        // Level 0: Root Anchor signing binding L1 and L2
        let card_l0 = sign_disclosure_card(
            seed.clone(),
            "Level0".to_string(),
            vec![1, 2],
            Some("did:key:z6MkRecipient".to_string()),
        )
        .expect("sign_disclosure_card Level0 must succeed");

        let verified_l0 = verify_disclosure_card(card_l0).expect("verification must succeed");
        assert_eq!(verified_l0.trust_tier, "Level0");
        assert_eq!(verified_l0.disclosed_aliases.len(), 2);
        assert_eq!(verified_l0.recipient_did, "did:key:z6MkRecipient");
        assert!(verified_l0.is_valid);

        // Level 0.5: Trusted Alliance (L1 Public Persona signing binding L2+)
        let card_l0_5 = sign_disclosure_card(
            seed.clone(),
            "Level0_5".to_string(),
            vec![2, 3],
            None,
        )
        .expect("sign_disclosure_card Level0_5 must succeed");

        let verified_l0_5 = verify_disclosure_card(card_l0_5).expect("verification must succeed");
        assert_eq!(verified_l0_5.trust_tier, "Level0_5");
        assert_eq!(verified_l0_5.disclosed_aliases.len(), 2);
        assert!(verified_l0_5.is_valid);
    }

    #[test]
    fn test_vault_backup_round_trip() {
        let seed = generate_root_seed();
        let personas_json = r#"[{"id":"p1","label":"Main","level":1,"derivation_index":1,"active":true}]"#;
        let contacts_json = r#"[{"peer_id":"did:key:z6MkPeer","display_name":"Alice","trust_level":"Level1"}]"#;
        let passphrase = "backup-pin-secure-passphrase";

        let encrypted = export_vault_backup(
            seed.clone(),
            personas_json.to_string(),
            contacts_json.to_string(),
            passphrase.to_string(),
        )
        .expect("export must succeed");

        assert!(encrypted.contains("\"format\":\"iyoubackup\""));

        let restored = import_vault_backup(encrypted.clone(), passphrase.to_string())
            .expect("import must succeed");
        assert_eq!(restored.root_seed, seed);
        assert_eq!(restored.personas.len(), 1);
        assert_eq!(restored.contacts_json.len(), 1);

        let wrong_pw = import_vault_backup(encrypted, "wrong-passphrase".to_string());
        assert!(matches!(wrong_pw, Err(DidFfiError::DecryptionFailed)));
    }

    #[test]
    fn test_wrap_unwrap_seed_round_trip() {
        let seed = generate_root_seed();
        let passphrase = "correct-horse-battery-staple";
        let wrapped = wrap_seed_with_passphrase(seed.clone(), passphrase.to_string())
            .expect("wrapping must succeed");

        assert!(wrapped.contains("\"ver\":2"));
        assert!(wrapped.contains("\"argon2id\""));
        assert!(wrapped.contains("\"ciphertext_b64\""));
        assert!(wrapped.contains("\"tag_b64\""));

        let unwrapped = unwrap_seed_with_passphrase(wrapped.clone(), passphrase.to_string())
            .expect("unwrapping must succeed");
        assert_eq!(seed, unwrapped);

        let failed = unwrap_seed_with_passphrase(wrapped, "wrong-passphrase".to_string());
        assert!(matches!(failed, Err(DidFfiError::DecryptionFailed)));
    }

    #[test]
    fn test_sign_sync_delta_and_relay_event() {
        let seed = generate_root_seed();
        let payload = r#"{"kind":"persona_update","label":"Gaming"}"#;
        let signed = sign_sync_delta(seed.clone(), 1, payload.to_string())
            .expect("sign_sync_delta must succeed");

        assert!(signed.device_did.starts_with("did:key:z6Mk"));
        assert_eq!(signed.payload_json, payload);
        assert!(!signed.signature_b58.is_empty());

        let signed_json = serde_json::to_string(&signed).unwrap();
        let event_json = build_sync_delta_relay_event(
            seed,
            1,
            "did:key:z6MkTargetHome".to_string(),
            signed_json,
        )
        .expect("build_sync_delta_relay_event must succeed");

        assert!(event_json.contains("\"kind\":24133"));
        assert!(event_json.contains("\"iyou-sync-delta\""));
        assert!(event_json.contains("did:key:z6MkTargetHome"));
    }

    #[test]
    fn test_sign_credential_presentation_and_air_gap_violation() {
        let seed = generate_root_seed();
        let sample_vc = r#"{
            "@context": ["https://www.w3.org/2018/credentials/v1"],
            "id": "urn:uuid:test-cred-123",
            "type": ["VerifiableCredential", "civic.poly.voter"],
            "issuer": "did:key:z6MkuIssuer",
            "issuanceDate": "2026-11-22T00:00:00Z",
            "credentialSubject": {
                "id": "did:key:z6MkuSubject",
                "title": "Civic Voter Badge"
            }
        }"#;

        // Level 0 (master anchor) must fail with AirGapViolation
        let err = sign_credential_presentation(
            seed.clone(),
            0,
            sample_vc.to_string(),
            "challenge-nonce-123".to_string(),
            "https://poly.iyou.me".to_string(),
        );
        assert_eq!(err, Err(DidFfiError::AirGapViolation));

        // Level 1 / index 1 must succeed
        let vp_json = sign_credential_presentation(
            seed,
            1,
            sample_vc.to_string(),
            "challenge-nonce-123".to_string(),
            "https://poly.iyou.me".to_string(),
        )
        .expect("sign_credential_presentation should succeed for index >= 1");

        assert!(vp_json.contains("VerifiablePresentation"));
        assert!(vp_json.contains("civic.poly.voter"));
        assert!(vp_json.contains("challenge-nonce-123"));
        assert!(vp_json.contains("https://poly.iyou.me"));
        assert!(vp_json.contains("Ed25519Signature2020"));

        let verified = verify_presentation(vp_json).expect("verify_presentation must succeed");
        assert!(verified);
    }

    #[test]
    fn test_build_session_kill_switch_event() {
        let seed = generate_root_seed();

        // Air gap check: if index 0 is present, must reject with AirGapViolation
        let err = build_session_kill_switch_event(seed.clone(), vec![0, 1]);
        assert_eq!(err, Err(DidFfiError::AirGapViolation));

        // Empty indices check: must reject with InvalidPayload
        let empty_err = build_session_kill_switch_event(seed.clone(), vec![]);
        assert_eq!(empty_err, Err(DidFfiError::InvalidPayload));

        // Valid non-zero indices
        let event_json = build_session_kill_switch_event(seed, vec![1, 2])
            .expect("build_session_kill_switch_event must succeed");

        assert!(event_json.contains("\"kind\":24133"));
        assert!(event_json.contains("\"iyou-session-revoke\""));
        assert!(event_json.contains("revoke_sessions"));
        assert!(event_json.contains("revoked_dids"));
    }

    #[test]
    fn test_shamir_2_of_3_round_trip_and_tamper_rejection() {
        let seed = generate_root_seed();
        let shards = split_root_seed_shards(seed.clone()).expect("split must succeed");
        assert_eq!(shards.len(), 3);

        // Any two shards reconstruct the identical 32-byte seed.
        for pair in [[0usize, 1], [1, 2], [0, 2]] {
            let restored = reconstruct_root_seed_from_shards(vec![
                shards[pair[0]].clone(),
                shards[pair[1]].clone(),
            ])
            .expect("reconstruct from any 2 shares must succeed");
            assert_eq!(restored, seed);
        }

        // All three shards also reconstruct and cross-check consistently.
        let restored_all =
            reconstruct_root_seed_from_shards(shards.clone()).expect("3-shard reconstruct");
        assert_eq!(restored_all, seed);

        // Too few shares are rejected.
        assert!(matches!(
            reconstruct_root_seed_from_shards(vec![shards[0].clone()]),
            Err(DidFfiError::InvalidPayload)
        ));

        // A tampered share is detected when the full set is cross-checked.
        let mut tampered = shards.clone();
        let mut bytes = hex::decode(&tampered[1]).expect("valid hex share");
        bytes[10] ^= 0xff;
        tampered[1] = hex::encode(bytes);
        assert!(matches!(
            reconstruct_root_seed_from_shards(tampered),
            Err(DidFfiError::VerificationFailed)
        ));
    }

    #[test]
    fn test_device_unpair_event_device_sig_tag_and_verification() {
        let seed = generate_root_seed();
        let device = derive_persona(seed.clone(), 1).expect("derive L1 device persona");

        let event_json =
            build_device_unpair_event(seed, device.did_key.clone()).expect("build unpair event");
        let event: Value = serde_json::from_str(&event_json).expect("valid event JSON");
        assert_eq!(event["kind"], NOSTR_KIND_PAIRING);

        let tags = event["tags"].as_array().expect("tags array");
        assert!(tags.contains(&serde_json::json!(["t", "iyou-device-unpair"])));
        assert!(tags.contains(&serde_json::json!(["d", device.did_key])));

        let device_sig_tag = tags
            .iter()
            .find(|tag| tag[0] == "device_sig")
            .expect("device_sig tag present");
        let sig_hex = device_sig_tag[1].as_str().expect("signature hex");
        assert_eq!(sig_hex.len(), 128); // 64-byte Ed25519 signature

        let created_at = event["created_at"].as_i64().expect("created_at");
        assert!(verify_device_unpair_signature(
            device.did_key.clone(),
            created_at,
            sig_hex.to_string()
        )
        .expect("verification succeeds"));

        // Wrong timestamp must not verify against the same signature.
        assert!(!verify_device_unpair_signature(
            device.did_key.clone(),
            created_at + 1,
            sig_hex.to_string()
        )
        .expect("verification returns result"));
    }

    #[test]
    fn test_derive_persona_returns_genuine_secp256k1_nostr_pubkey_hex() {
        let seed_arr = [0x42u8; 32];
        let persona = derive_persona(seed_arr.to_vec(), 1).expect("derive L1 persona");
        let (expected_nostr_hex, expected_secp_priv) =
            did_rust::crypto::derive_nostr_keypair(&seed_arr, 1).expect("derive nostr keypair");
        let _expected_secp_priv = Zeroizing::new(expected_secp_priv);

        assert_eq!(persona.nostr_pubkey_hex, expected_nostr_hex);
        assert_eq!(persona.nostr_pubkey_hex.len(), 64);
        assert!(persona
            .nostr_pubkey_hex
            .chars()
            .all(|c| c.is_ascii_digit() || ('a'..='f').contains(&c)));
        // RFC-007 §2.2: Secp256k1 x-only key must never equal Ed25519 public key bytes.
        assert_ne!(persona.nostr_pubkey_hex, persona.public_key_hex);
    }
}

uniffi::include_scaffolding!("did_rust_uniffi");
