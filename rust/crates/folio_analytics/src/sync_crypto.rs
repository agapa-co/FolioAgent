//! Zero-dependency RFC-7748 X25519 key exchange & RFC-8439 ChaCha20-Poly1305 AEAD
//! for encrypted LAN P2P zero-cloud CRDT sync.
//!
//! Implemented in pure safe Rust with zero network or TLS crates so `cargo deny`
//! remains 100% compliant.

use folio_core::FolioError;
use sha2::{Digest, Sha256};

// ---------------------------------------------------------------------------
// RFC 7748 X25519 Montgomery Ladder over GF(2^255 - 19) using 16x16-bit limbs
// ---------------------------------------------------------------------------

type Fe = [i64; 16];

fn fe_zero() -> Fe {
    [0; 16]
}
fn fe_one() -> Fe {
    let mut f = [0; 16];
    f[0] = 1;
    f
}

fn fe_carry(o: &mut Fe) {
    for i in 0..16 {
        o[i] += 1 << 16;
        let c = o[i] >> 16;
        if i < 15 {
            o[i + 1] += c - 1;
        } else {
            o[0] += (c - 1) * 38;
        }
        o[i] -= c << 16;
    }
}

fn fe_cswap(p: &mut Fe, q: &mut Fe, swap: i64) {
    let mask = !((swap & 1).wrapping_sub(1));
    for i in 0..16 {
        let t = mask & (p[i] ^ q[i]);
        p[i] ^= t;
        q[i] ^= t;
    }
}

fn fe_unpack(i: &[u8; 32]) -> Fe {
    let mut o = [0i64; 16];
    for idx in 0..16 {
        o[idx] = (i[2 * idx] as i64) + ((i[2 * idx + 1] as i64) << 8);
    }
    o[15] &= 0x7fff;
    o
}

fn fe_pack(n: &Fe) -> [u8; 32] {
    let mut t = *n;
    fe_carry(&mut t);
    fe_carry(&mut t);
    fe_carry(&mut t);
    let mut m = [0i64; 16];
    for _ in 0..2 {
        m[0] = t[0] - 0xffed;
        for i in 1..15 {
            m[i] = t[i] - 0xffff - ((m[i - 1] >> 16) & 1);
            m[i - 1] &= 0xffff;
        }
        m[15] = t[15] - 0x7fff - ((m[14] >> 16) & 1);
        let b = (m[15] >> 16) & 1;
        m[14] &= 0xffff;
        fe_cswap(&mut t, &mut m, 1 - b);
    }
    let mut out = [0u8; 32];
    for i in 0..16 {
        out[2 * i] = (t[i] & 0xff) as u8;
        out[2 * i + 1] = ((t[i] >> 8) & 0xff) as u8;
    }
    out
}

fn fe_add(a: &Fe, b: &Fe) -> Fe {
    let mut o = [0i64; 16];
    for i in 0..16 {
        o[i] = a[i] + b[i];
    }
    o
}

fn fe_sub(a: &Fe, b: &Fe) -> Fe {
    let mut o = [0i64; 16];
    for i in 0..16 {
        o[i] = a[i] - b[i];
    }
    o
}

fn fe_mul(a: &Fe, b: &Fe) -> Fe {
    let mut t = [0i64; 31];
    for i in 0..16 {
        for j in 0..16 {
            t[i + j] += a[i] * b[j];
        }
    }
    for i in 0..15 {
        t[i] += 38 * t[i + 16];
    }
    let mut o = [0i64; 16];
    o.copy_from_slice(&t[..16]);
    fe_carry(&mut o);
    fe_carry(&mut o);
    o
}

fn fe_sq(a: &Fe) -> Fe {
    fe_mul(a, a)
}

fn fe_inv(i: &Fe) -> Fe {
    let mut c = *i;
    for a in (0..=253).rev() {
        c = fe_sq(&c);
        if a != 2 && a != 4 {
            c = fe_mul(&c, i);
        }
    }
    c
}

/// Computes RFC-7748 X25519 scalar multiplication `scalar * u_coord`.
pub fn x25519(scalar: &[u8; 32], u_coord: &[u8; 32]) -> [u8; 32] {
    let mut z = *scalar;
    z[0] &= 248;
    z[31] = (z[31] & 127) | 64;

    let x = fe_unpack(u_coord);
    let mut a = fe_one();
    let mut b = x;
    let mut c = fe_zero();
    let mut d = fe_one();
    let mut a24 = fe_zero();
    a24[0] = 0xdb41;
    a24[1] = 1;

    for i in (0..=254).rev() {
        let r = ((z[i >> 3] >> (i & 7)) & 1) as i64;
        fe_cswap(&mut a, &mut b, r);
        fe_cswap(&mut c, &mut d, r);

        let e = fe_add(&a, &c);
        a = fe_sub(&a, &c);
        c = fe_add(&b, &d);
        b = fe_sub(&b, &d);
        d = fe_sq(&e);
        let f = fe_sq(&a);
        a = fe_mul(&c, &a);
        c = fe_mul(&b, &e);
        let e2 = fe_add(&a, &c);
        a = fe_sub(&a, &c);
        b = fe_sq(&a);
        c = fe_sub(&d, &f);
        a = fe_mul(&c, &a24);
        a = fe_add(&a, &d);
        c = fe_mul(&c, &a);
        a = fe_mul(&d, &f);
        d = fe_mul(&b, &x);
        b = fe_sq(&e2);

        fe_cswap(&mut a, &mut b, r);
        fe_cswap(&mut c, &mut d, r);
    }

    let c_inv = fe_inv(&c);
    let res = fe_mul(&a, &c_inv);
    fe_pack(&res)
}

/// Derives an X25519 public key from a 32-byte private scalar.
pub fn x25519_public_key(private_key: &[u8; 32]) -> [u8; 32] {
    let mut basepoint = [0u8; 32];
    basepoint[0] = 9;
    x25519(private_key, &basepoint)
}

/// Derives a 32-byte symmetric AEAD key from an X25519 shared secret via SHA-256 domain separation.
pub fn derive_sync_session_key(my_private: &[u8; 32], peer_public: &[u8; 32]) -> [u8; 32] {
    let shared = x25519(my_private, peer_public);
    let mut hasher = Sha256::new();
    hasher.update(b"folioagent-foliosync-v1-aead-key:");
    hasher.update(shared);
    hasher.finalize().into()
}

// ---------------------------------------------------------------------------
// RFC 8439 ChaCha20-Poly1305 AEAD
// ---------------------------------------------------------------------------

#[inline]
fn quarter_round(s: &mut [u32; 16], a: usize, b: usize, c: usize, d: usize) {
    s[a] = s[a].wrapping_add(s[b]);
    s[d] ^= s[a];
    s[d] = s[d].rotate_left(16);
    s[c] = s[c].wrapping_add(s[d]);
    s[b] ^= s[c];
    s[b] = s[b].rotate_left(12);
    s[a] = s[a].wrapping_add(s[b]);
    s[d] ^= s[a];
    s[d] = s[d].rotate_left(8);
    s[c] = s[c].wrapping_add(s[d]);
    s[b] ^= s[c];
    s[b] = s[b].rotate_left(7);
}

fn chacha20_block(key: &[u8; 32], counter: u32, nonce: &[u8; 12]) -> [u8; 64] {
    let mut state = [0u32; 16];
    state[0] = 0x61707865;
    state[1] = 0x3320646e;
    state[2] = 0x79622d32;
    state[3] = 0x6b206574;
    for i in 0..8 {
        state[4 + i] =
            u32::from_le_bytes([key[4 * i], key[4 * i + 1], key[4 * i + 2], key[4 * i + 3]]);
    }
    state[12] = counter;
    for i in 0..3 {
        state[13 + i] = u32::from_le_bytes([
            nonce[4 * i],
            nonce[4 * i + 1],
            nonce[4 * i + 2],
            nonce[4 * i + 3],
        ]);
    }

    let mut working = state;
    for _ in 0..10 {
        quarter_round(&mut working, 0, 4, 8, 12);
        quarter_round(&mut working, 1, 5, 9, 13);
        quarter_round(&mut working, 2, 6, 10, 14);
        quarter_round(&mut working, 3, 7, 11, 15);
        quarter_round(&mut working, 0, 5, 10, 15);
        quarter_round(&mut working, 1, 6, 11, 12);
        quarter_round(&mut working, 2, 7, 8, 13);
        quarter_round(&mut working, 3, 4, 9, 14);
    }

    let mut out = [0u8; 64];
    for i in 0..16 {
        let word = working[i].wrapping_add(state[i]).to_le_bytes();
        out[4 * i..4 * i + 4].copy_from_slice(&word);
    }
    out
}

fn chacha20_xor(key: &[u8; 32], counter: u32, nonce: &[u8; 12], data: &[u8]) -> Vec<u8> {
    let mut out = Vec::with_capacity(data.len());
    let mut ctr = counter;
    for chunk in data.chunks(64) {
        let ks = chacha20_block(key, ctr, nonce);
        for (b, k) in chunk.iter().zip(ks.iter()) {
            out.push(b ^ k);
        }
        ctr = ctr.wrapping_add(1);
    }
    out
}

fn poly1305_mac(key: &[u8; 32], msg: &[u8]) -> [u8; 16] {
    let r0 = u32::from_le_bytes([key[0], key[1], key[2], key[3]]) & 0x0fff_ffff;
    let r1 = u32::from_le_bytes([key[4], key[5], key[6], key[7]]) & 0x0fff_fffc;
    let r2 = u32::from_le_bytes([key[8], key[9], key[10], key[11]]) & 0x0fff_fffc;
    let r3 = u32::from_le_bytes([key[12], key[13], key[14], key[15]]) & 0x0fff_fffc;

    // 26-bit limbs for exact 130-bit arithmetic mod (2^130 - 5)
    let r: [u64; 5] = [
        (r0 & 0x3ff_ffff) as u64,
        (((r0 >> 26) | (r1 << 6)) & 0x3ff_ffff) as u64,
        (((r1 >> 20) | (r2 << 12)) & 0x3ff_ffff) as u64,
        (((r2 >> 14) | (r3 << 18)) & 0x3ff_ffff) as u64,
        (r3 >> 8) as u64,
    ];
    let s: [u64; 4] = [r[1] * 5, r[2] * 5, r[3] * 5, r[4] * 5];

    let mut h = [0u64; 5];
    for chunk in msg.chunks(16) {
        let mut block = [0u8; 17];
        block[..chunk.len()].copy_from_slice(chunk);
        block[chunk.len()] = 1;

        let t0 = u32::from_le_bytes([block[0], block[1], block[2], block[3]]) as u64;
        let t1 = u32::from_le_bytes([block[4], block[5], block[6], block[7]]) as u64;
        let t2 = u32::from_le_bytes([block[8], block[9], block[10], block[11]]) as u64;
        let t3 = u32::from_le_bytes([block[12], block[13], block[14], block[15]]) as u64;
        let hibit = (block[16] as u64) << 24;

        h[0] += t0 & 0x3ff_ffff;
        h[1] += ((t0 >> 26) | (t1 << 6)) & 0x3ff_ffff;
        h[2] += ((t1 >> 20) | (t2 << 12)) & 0x3ff_ffff;
        h[3] += ((t2 >> 14) | (t3 << 18)) & 0x3ff_ffff;
        h[4] += (t3 >> 8) | hibit;

        let d0 = h[0] * r[0] + h[1] * s[3] + h[2] * s[2] + h[3] * s[1] + h[4] * s[0];
        let d1 = h[0] * r[1] + h[1] * r[0] + h[2] * s[3] + h[3] * s[2] + h[4] * s[1];
        let d2 = h[0] * r[2] + h[1] * r[1] + h[2] * r[0] + h[3] * s[3] + h[4] * s[2];
        let d3 = h[0] * r[3] + h[1] * r[2] + h[2] * r[1] + h[3] * r[0] + h[4] * s[3];
        let d4 = h[0] * r[4] + h[1] * r[3] + h[2] * r[2] + h[3] * r[1] + h[4] * r[0];

        let mut c = d0 >> 26;
        h[0] = d0 & 0x3ff_ffff;
        let d1 = d1 + c;
        c = d1 >> 26;
        h[1] = d1 & 0x3ff_ffff;
        let d2 = d2 + c;
        c = d2 >> 26;
        h[2] = d2 & 0x3ff_ffff;
        let d3 = d3 + c;
        c = d3 >> 26;
        h[3] = d3 & 0x3ff_ffff;
        let d4 = d4 + c;
        c = d4 >> 26;
        h[4] = d4 & 0x3ff_ffff;
        h[0] += c * 5;
        c = h[0] >> 26;
        h[0] &= 0x3ff_ffff;
        h[1] += c;
    }

    let mut c = h[1] >> 26;
    h[1] &= 0x3ff_ffff;
    h[2] += c;
    c = h[2] >> 26;
    h[2] &= 0x3ff_ffff;
    h[3] += c;
    c = h[3] >> 26;
    h[3] &= 0x3ff_ffff;
    h[4] += c;
    c = h[4] >> 26;
    h[4] &= 0x3ff_ffff;
    h[0] += c * 5;
    c = h[0] >> 26;
    h[0] &= 0x3ff_ffff;
    h[1] += c;

    let mut g = [0u64; 5];
    g[0] = h[0] + 5;
    c = g[0] >> 26;
    g[0] &= 0x3ff_ffff;
    g[1] = h[1] + c;
    c = g[1] >> 26;
    g[1] &= 0x3ff_ffff;
    g[2] = h[2] + c;
    c = g[2] >> 26;
    g[2] &= 0x3ff_ffff;
    g[3] = h[3] + c;
    c = g[3] >> 26;
    g[3] &= 0x3ff_ffff;
    g[4] = h[4].wrapping_add(c).wrapping_sub(1 << 26);

    let mask = (g[4] >> 63).wrapping_sub(1);
    for i in 0..5 {
        h[i] = (h[i] & !mask) | (g[i] & mask);
    }

    let f0 = ((h[0] | (h[1] << 26)) & 0xffff_ffff)
        + u32::from_le_bytes([key[16], key[17], key[18], key[19]]) as u64;
    let f1 = (((h[1] >> 6) | (h[2] << 20)) & 0xffff_ffff)
        + u32::from_le_bytes([key[20], key[21], key[22], key[23]]) as u64
        + (f0 >> 32);
    let f2 = (((h[2] >> 12) | (h[3] << 14)) & 0xffff_ffff)
        + u32::from_le_bytes([key[24], key[25], key[26], key[27]]) as u64
        + (f1 >> 32);
    let f3 = (((h[3] >> 18) | (h[4] << 8)) & 0xffff_ffff)
        + u32::from_le_bytes([key[28], key[29], key[30], key[31]]) as u64
        + (f2 >> 32);

    let mut tag = [0u8; 16];
    tag[0..4].copy_from_slice(&(f0 as u32).to_le_bytes());
    tag[4..8].copy_from_slice(&(f1 as u32).to_le_bytes());
    tag[8..12].copy_from_slice(&(f2 as u32).to_le_bytes());
    tag[12..16].copy_from_slice(&(f3 as u32).to_le_bytes());
    tag
}

fn build_poly1305_aead_input(aad: &[u8], ciphertext: &[u8]) -> Vec<u8> {
    let mut buf = Vec::with_capacity(aad.len() + ciphertext.len() + 48);
    buf.extend_from_slice(aad);
    let aad_pad = (16 - (aad.len() % 16)) % 16;
    buf.resize(buf.len() + aad_pad, 0);
    buf.extend_from_slice(ciphertext);
    let ct_pad = (16 - (ciphertext.len() % 16)) % 16;
    buf.resize(buf.len() + ct_pad, 0);
    buf.extend_from_slice(&(aad.len() as u64).to_le_bytes());
    buf.extend_from_slice(&(ciphertext.len() as u64).to_le_bytes());
    buf
}

/// Encrypts `plaintext` with RFC-8439 ChaCha20-Poly1305 AEAD, returning `ciphertext || tag(16)`.
pub fn chacha20_poly1305_seal(
    key: &[u8; 32],
    nonce: &[u8; 12],
    aad: &[u8],
    plaintext: &[u8],
) -> Vec<u8> {
    let otk_block = chacha20_block(key, 0, nonce);
    let mut poly_key = [0u8; 32];
    poly_key.copy_from_slice(&otk_block[..32]);

    let ciphertext = chacha20_xor(key, 1, nonce, plaintext);
    let mac_input = build_poly1305_aead_input(aad, &ciphertext);
    let tag = poly1305_mac(&poly_key, &mac_input);

    let mut sealed = Vec::with_capacity(ciphertext.len() + 16);
    sealed.extend_from_slice(&ciphertext);
    sealed.extend_from_slice(&tag);
    sealed
}

/// Decrypts and authenticates `ciphertext || tag(16)` in constant time.
pub fn chacha20_poly1305_open(
    key: &[u8; 32],
    nonce: &[u8; 12],
    aad: &[u8],
    sealed: &[u8],
) -> Result<Vec<u8>, FolioError> {
    if sealed.len() < 16 {
        return Err(FolioError::invalid_arg(
            "AEAD payload shorter than 16-byte tag",
        ));
    }
    let split = sealed.len() - 16;
    let ciphertext = &sealed[..split];
    let expected_tag = &sealed[split..];

    let otk_block = chacha20_block(key, 0, nonce);
    let mut poly_key = [0u8; 32];
    poly_key.copy_from_slice(&otk_block[..32]);
    let mac_input = build_poly1305_aead_input(aad, ciphertext);
    let actual_tag = poly1305_mac(&poly_key, &mac_input);

    let mut diff = 0u8;
    for (a, b) in actual_tag.iter().zip(expected_tag.iter()) {
        diff |= a ^ b;
    }
    if diff != 0 {
        return Err(FolioError::invalid_arg("AEAD authentication tag mismatch"));
    }
    Ok(chacha20_xor(key, 1, nonce, ciphertext))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn x25519_matches_rfc7748_test_vector() {
        let alice_priv: [u8; 32] =
            hex::decode("77076d0a7318a57d3c16c17251b26645df4c2f87ebc0992ab177fba51db92c2a")
                .unwrap()
                .try_into()
                .unwrap();
        let alice_pub = x25519_public_key(&alice_priv);
        assert_eq!(
            hex::encode(alice_pub),
            "8520f0098930a754748b7ddcb43ef75a0dbf3a0d26381af4eba4a98eaa9b4e6a"
        );

        let bob_priv: [u8; 32] =
            hex::decode("5dab087e624a8a4b79e17f8b83800ee66f3bb1292618b6fd1c2f8b27ff88e0eb")
                .unwrap()
                .try_into()
                .unwrap();
        let bob_pub = x25519_public_key(&bob_priv);
        assert_eq!(
            hex::encode(bob_pub),
            "de9edb7d7b7dc1b4d35b61c2ece435373f8343c85b78674dadfc7e146f882b4f"
        );

        let shared_a = x25519(&alice_priv, &bob_pub);
        let shared_b = x25519(&bob_priv, &alice_pub);
        assert_eq!(shared_a, shared_b);
        assert_eq!(
            hex::encode(shared_a),
            "4a5d9d5ba4ce2de1728e3bf480350f25e07e21c947d19e3376f09b3c1e161742"
        );
    }

    #[test]
    fn chacha20_poly1305_seals_opens_and_rejects_tampering() {
        let key = [0x42u8; 32];
        let nonce = [0x07u8; 12];
        let aad = b"folio-sync-header";
        let plaintext = b"CRDT oplog delta payload with tags and notes";
        let mut sealed = chacha20_poly1305_seal(&key, &nonce, aad, plaintext);
        let opened = chacha20_poly1305_open(&key, &nonce, aad, &sealed).unwrap();
        assert_eq!(opened, plaintext);

        // Tampering with 1 bit must fail authentication
        sealed[0] ^= 0x01;
        assert!(chacha20_poly1305_open(&key, &nonce, aad, &sealed).is_err());
    }
}
