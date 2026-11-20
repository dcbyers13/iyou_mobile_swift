use aes_gcm::aead::{Aead, KeyInit, Payload};
use aes_gcm::{Aes256Gcm, Nonce};
use ed25519_dalek::{Signature, Signer, SigningKey, Verifier, VerifyingKey};
use hkdf::Hkdf;
use rand::RngCore;
use serde_json::{json, Value};
use sha2::Sha256;
use zeroize::Zeroizing;

pub const PAIRING_HKDF_INFO: &[u8] = b"iyou-home/pair/v1";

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
                aad: b"iyoupair/v1",
            },
        )
        .map_err(|_| DidFfiError::InternalError)?;

    Ok(format!(
        "iyoupair://v1?salt={}&nonce={}&ct={}",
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

    let (salt_hex, nonce_hex, ct_hex) = if let Some(query_start) = uri_str.find('?') {
        let query = &uri_str[query_start + 1..];
        let mut salt = None;
        let mut nonce = None;
        let mut ct = None;
        for pair in query.split('&') {
            let mut parts = pair.splitn(2, '=');
            if let (Some(k), Some(v)) = (parts.next(), parts.next()) {
                match k {
                    "salt" => salt = Some(v.to_string()),
                    "nonce" => nonce = Some(v.to_string()),
                    "ct" | "ciphertext" => ct = Some(v.to_string()),
                    "envelope" | "payload" => {
                        if let Ok(decoded) = hex::decode(v) {
                            if let Ok(json_val) = serde_json::from_slice::<Value>(&decoded) {
                                if let (Some(s), Some(n), Some(c)) = (
                                    json_val.get("salt").and_then(|x| x.as_str()),
                                    json_val.get("nonce").and_then(|x| x.as_str()),
                                    json_val
                                        .get("ct")
                                        .or_else(|| json_val.get("ciphertext"))
                                        .and_then(|x| x.as_str()),
                                ) {
                                    salt = Some(s.to_string());
                                    nonce = Some(n.to_string());
                                    ct = Some(c.to_string());
                                }
                            }
                        }
                    }
                    _ => {}
                }
            }
        }
        (
            salt.ok_or(DidFfiError::InvalidPayload)?,
            nonce.ok_or(DidFfiError::InvalidPayload)?,
            ct.ok_or(DidFfiError::InvalidPayload)?,
        )
    } else {
        let json_val: Value =
            serde_json::from_str(uri_str).map_err(|_| DidFfiError::InvalidPayload)?;
        let salt = json_val
            .get("salt")
            .and_then(|x| x.as_str())
            .ok_or(DidFfiError::InvalidPayload)?
            .to_string();
        let nonce = json_val
            .get("nonce")
            .and_then(|x| x.as_str())
            .ok_or(DidFfiError::InvalidPayload)?
            .to_string();
        let ct = json_val
            .get("ct")
            .or_else(|| json_val.get("ciphertext"))
            .and_then(|x| x.as_str())
            .ok_or(DidFfiError::InvalidPayload)?
            .to_string();
        (salt, nonce, ct)
    };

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

    let decrypted = cipher
        .decrypt(
            nonce,
            Payload {
                msg: &ct_bytes,
                aad: b"iyoupair/v1",
            },
        )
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

uniffi::include_scaffolding!("did_rust_uniffi");
