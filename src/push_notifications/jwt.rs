//! Compact RS256 (Google FCM OAuth2) and ES256 (Apple APNs) JWT signing via OpenSSL.

use base64::{engine::general_purpose::URL_SAFE_NO_PAD, Engine as _};
use chrono::Utc;
use openssl::{
    ecdsa::EcdsaSig,
    hash::MessageDigest,
    pkey::{PKey, Private},
    sign::Signer,
};
use serde_json::json;

pub(crate) fn sign_rs256_jwt(
    key: &PKey<Private>,
    issuer: &str,
    audience: &str,
    scope: &str,
) -> anyhow::Result<String> {
    let now = Utc::now().timestamp();
    let header = URL_SAFE_NO_PAD.encode(r#"{"alg":"RS256","typ":"JWT"}"#);
    let claims = URL_SAFE_NO_PAD.encode(
        json!({
            "iss": issuer,
            "scope": scope,
            "aud": audience,
            "iat": now,
            "exp": now + 3600,
        })
        .to_string(),
    );
    let signing_input = format!("{header}.{claims}");
    let mut signer = Signer::new(MessageDigest::sha256(), key)?;
    signer.update(signing_input.as_bytes())?;
    let signature = signer.sign_to_vec()?;
    Ok(format!(
        "{signing_input}.{}",
        URL_SAFE_NO_PAD.encode(signature)
    ))
}

pub(crate) fn sign_es256_apns_jwt(
    key: &PKey<Private>,
    team_id: &str,
    key_id: &str,
) -> anyhow::Result<String> {
    let now = Utc::now().timestamp();
    let header = URL_SAFE_NO_PAD.encode(json!({ "alg": "ES256", "kid": key_id }).to_string());
    let claims = URL_SAFE_NO_PAD.encode(json!({ "iss": team_id, "iat": now }).to_string());
    let signing_input = format!("{header}.{claims}");
    let mut signer = Signer::new(MessageDigest::sha256(), key)?;
    signer.update(signing_input.as_bytes())?;
    let der_sig = signer.sign_to_vec()?;
    let raw_sig = der_ecdsa_to_jose(&der_sig)?;
    Ok(format!(
        "{signing_input}.{}",
        URL_SAFE_NO_PAD.encode(raw_sig)
    ))
}

fn der_ecdsa_to_jose(der: &[u8]) -> anyhow::Result<[u8; 64]> {
    let sig = EcdsaSig::from_der(der)?;
    let mut out = [0u8; 64];
    let r = sig.r().to_vec_padded(32)?;
    let s = sig.s().to_vec_padded(32)?;
    out[..32].copy_from_slice(&r);
    out[32..].copy_from_slice(&s);
    Ok(out)
}

#[cfg(test)]
mod tests {
    use super::*;
    use openssl::{
        ec::{EcGroup, EcKey},
        nid::Nid,
        rsa::Rsa,
    };

    #[test]
    fn signs_valid_es256_and_rs256_jwts() {
        let group = EcGroup::from_curve_name(Nid::X9_62_PRIME256V1).unwrap();
        let ec_key = PKey::from_ec_key(EcKey::generate(&group).unwrap()).unwrap();
        let apns = sign_es256_apns_jwt(&ec_key, "TEAM123", "KEY456").unwrap();
        let parts: Vec<_> = apns.split('.').collect();
        assert_eq!(parts.len(), 3);
        assert_eq!(URL_SAFE_NO_PAD.decode(parts[2]).unwrap().len(), 64);

        let rsa_key = PKey::from_rsa(Rsa::generate(2048).unwrap()).unwrap();
        let fcm = sign_rs256_jwt(&rsa_key, "svc@proj.iam", "https://oauth2", "scope").unwrap();
        assert_eq!(fcm.split('.').count(), 3);
    }
}
