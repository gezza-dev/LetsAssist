use secp256k1::{Keypair, Secp256k1, XOnlyPublicKey, schnorr::Signature};
use serde_json::{Value, json};
use sha2::{Digest, Sha256};
use std::str::FromStr;
use zeroize::Zeroizing;

fn hex(bytes: &[u8]) -> String {
    bytes.iter().map(|b| format!("{b:02x}")).collect()
}
fn unhex(s: &str) -> Result<Vec<u8>, ()> {
    if s.len() & 1 != 0
        || !s
            .bytes()
            .all(|b| b.is_ascii_hexdigit() && !b.is_ascii_uppercase())
    {
        return Err(());
    }
    (0..s.len())
        .step_by(2)
        .map(|i| u8::from_str_radix(&s[i..i + 2], 16).map_err(|_| ()))
        .collect()
}
fn string<'a>(v: &'a Value, k: &str) -> Result<&'a str, ()> {
    v[k].as_str().ok_or(())
}
fn digest(v: &Value) -> Result<Vec<u8>, ()> {
    let canonical = json!([
        0,
        v["pubkey"],
        v["created_at"],
        v["kind"],
        v["tags"],
        v["content"]
    ]);
    Ok(Sha256::digest(serde_json::to_vec(&canonical).map_err(|_| ())?).to_vec())
}
pub fn transform(input: &[u8]) -> Result<String, ()> {
    let v: Value = serde_json::from_slice(input).map_err(|_| ())?;
    let result = match string(&v, "op")? {
        "hash" => json!({"hex":hex(&Sha256::digest(string(&v,"text")?.as_bytes()))}),
        "identity" => {
            let public = unhex(string(&v, "public")?)?;
            if public.len() != 32 {
                return Err(());
            }
            let mut h = Sha256::new();
            h.update(b"LetsAssist/public-rendezvous/device-id/v1\0");
            h.update(public);
            let n = h
                .finalize()
                .iter()
                .fold(0u64, |n, b| (n * 256 + u64::from(*b)) % 1_000_000_000_000);
            json!({"id":format!("{n:012}")})
        }
        "sign" => {
            let bytes = Zeroizing::new(unhex(string(&v, "secret")?)?);
            let secret: [u8; 32] = bytes.as_slice().try_into().map_err(|_| ())?;
            let secp = Secp256k1::new();
            let key = Keypair::from_seckey_byte_array(&secp, secret).map_err(|_| ())?;
            let topic = string(&v, "topic")?;
            let content = string(&v, "content")?;
            let now = v["now"].as_u64().ok_or(())?;
            let expiry = v["expires"].as_u64().ok_or(())?;
            if topic.len() != 64
                || unhex(topic).is_err()
                || content.len() > 8192
                || expiry <= now
                || expiry > now + 120
            {
                return Err(());
            }
            let mut event = json!({"pubkey":key.x_only_public_key().0.to_string(),"created_at":now,"kind":29382,
                "tags":[["t",topic],["expiration",expiry.to_string()]],"content":content});
            let d = digest(&event)?;
            let signature = secp.sign_schnorr_no_aux_rand(&d, &key);
            event["id"] = json!(hex(&d));
            event["sig"] = json!(signature.to_string());
            event
        }
        "verify" => {
            let event = &v["event"];
            let topic = string(&v, "topic")?;
            let now = v["now"].as_u64().ok_or(())?;
            let created = event["created_at"].as_u64().ok_or(())?;
            if event["kind"] != 29382
                || created > now + 10
                || created + 120 < now
                || string(event, "content")?.len() > 8192
            {
                return Err(());
            }
            let tags = event["tags"].as_array().ok_or(())?;
            if tags.len() > 4 || !tags.contains(&json!(["t", topic])) {
                return Err(());
            }
            let exp = tags
                .iter()
                .find(|t| t[0] == "expiration")
                .and_then(|t| t[1].as_str())
                .ok_or(())?
                .parse::<u64>()
                .map_err(|_| ())?;
            if exp <= now || exp > created + 120 {
                return Err(());
            }
            let d = digest(event)?;
            if string(event, "id")? != hex(&d) {
                return Err(());
            }
            let public = XOnlyPublicKey::from_str(string(event, "pubkey")?).map_err(|_| ())?;
            let signature = Signature::from_str(string(event, "sig")?).map_err(|_| ())?;
            Secp256k1::verification_only()
                .verify_schnorr(&signature, &d, &public)
                .map_err(|_| ())?;
            json!({"content":event["content"]})
        }
        _ => return Err(()),
    };
    serde_json::to_string(&result).map_err(|_| ())
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn event_roundtrip_and_tamper() {
        let topic = "ab".repeat(32);
        let input = json!({"op":"sign","secret":"01".repeat(32),"topic":topic,"content":"test","now":1000,"expires":1090});
        let event: Value =
            serde_json::from_str(&transform(input.to_string().as_bytes()).unwrap()).unwrap();
        let mut check = json!({"op":"verify","topic":topic,"now":1001,"event":event});
        assert!(transform(check.to_string().as_bytes()).is_ok());
        check["event"]["content"] = json!("tampered");
        assert!(transform(check.to_string().as_bytes()).is_err());
    }
    #[test]
    fn identity_is_stable_numeric_and_key_bound() {
        let a = transform(
            json!({"op":"identity","public":"00".repeat(32)})
                .to_string()
                .as_bytes(),
        )
        .unwrap();
        let b = transform(
            json!({"op":"identity","public":"01".repeat(32)})
                .to_string()
                .as_bytes(),
        )
        .unwrap();
        assert_ne!(a, b);
        let v: Value = serde_json::from_str(&a).unwrap();
        assert_eq!(v["id"].as_str().unwrap().len(), 12);
    }
}
