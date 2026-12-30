//! The two on-disk encodings Devel::Cover::DB::IO reads (JSON and
//! Sereal) for the small tree of hashes, arrays, strings and numbers
//! a coverage database is made of, plus MD5 for the file digests.

pub enum V {
    Null,
    Int(u64),
    Float(f64),
    Str(Vec<u8>),
    Arr(Vec<V>),
    Map(Vec<(Vec<u8>, V)>),
}

impl V {
    pub fn str(s: impl AsRef<[u8]>) -> V {
        V::Str(s.as_ref().to_vec())
    }
    pub fn ints(it: impl IntoIterator<Item = u64>) -> V {
        V::Arr(it.into_iter().map(V::Int).collect())
    }
}

pub fn map<const N: usize>(items: [(&str, V); N]) -> V {
    V::Map(items.into_iter().map(|(k, v)| (k.as_bytes().to_vec(), v)).collect())
}

// ---- JSON ---------------------------------------------------------

/// Perl strings here are byte strings. Devel::Cover's JSON writer
/// treats each byte as a character, so a byte >= 0x80 has to come
/// back as that one character: write it as \u00XX.
fn json_str(b: &[u8], out: &mut Vec<u8>) {
    out.push(b'"');
    for &c in b {
        match c {
            b'"' => out.extend_from_slice(b"\\\""),
            b'\\' => out.extend_from_slice(b"\\\\"),
            0x20..=0x7e => out.push(c),
            _ => out.extend_from_slice(format!("\\u{:04x}", c).as_bytes()),
        }
    }
    out.push(b'"');
}

pub fn json(v: &V, out: &mut Vec<u8>) {
    match v {
        V::Null => out.extend_from_slice(b"null"),
        V::Int(n) => out.extend_from_slice(n.to_string().as_bytes()),
        V::Float(f) => out.extend_from_slice(format!("{f:.5}").as_bytes()),
        V::Str(s) => json_str(s, out),
        V::Arr(a) => {
            out.push(b'[');
            for (i, x) in a.iter().enumerate() {
                if i > 0 {
                    out.push(b',');
                }
                json(x, out);
            }
            out.push(b']');
        }
        V::Map(m) => {
            out.push(b'{');
            for (i, (k, x)) in m.iter().enumerate() {
                if i > 0 {
                    out.push(b',');
                }
                json_str(k, out);
                out.push(b':');
                json(x, out);
            }
            out.push(b'}');
        }
    }
}

// ---- Sereal (protocol version 1, uncompressed) ---------------------

fn varint(mut n: u64, out: &mut Vec<u8>) {
    while n >= 0x80 {
        out.push((n as u8 & 0x7f) | 0x80);
        n >>= 7;
    }
    out.push(n as u8);
}

fn srl_str(b: &[u8], out: &mut Vec<u8>) {
    if b.len() < 32 {
        out.push(0x60 | b.len() as u8); // SHORT_BINARY_n
    } else {
        out.push(0x26); // BINARY
        varint(b.len() as u64, out);
    }
    out.extend_from_slice(b);
}

fn srl(v: &V, out: &mut Vec<u8>) {
    match v {
        V::Null => out.push(0x25), // UNDEF
        V::Int(n) if *n < 16 => out.push(*n as u8), // POS_n
        V::Int(n) => {
            out.push(0x20); // VARINT
            varint(*n, out);
        }
        V::Float(f) => {
            out.push(0x23); // DOUBLE
            out.extend_from_slice(&f.to_le_bytes());
        }
        V::Str(s) => srl_str(s, out),
        V::Arr(a) => {
            out.extend_from_slice(&[0x28, 0x2b]); // REFN ARRAY
            varint(a.len() as u64, out);
            for x in a {
                srl(x, out);
            }
        }
        V::Map(m) => {
            out.extend_from_slice(&[0x28, 0x2a]); // REFN HASH
            varint(m.len() as u64, out);
            for (k, x) in m {
                srl_str(k, out);
                srl(x, out);
            }
        }
    }
}

pub fn sereal(v: &V, out: &mut Vec<u8>) {
    // magic, version 1 + raw body, empty header suffix
    out.extend_from_slice(b"=srl\x01\x00");
    srl(v, out);
}

// ---- MD5 ------------------------------------------------------------

pub fn md5_hex(data: &[u8]) -> String {
    const S: [u32; 16] = [7, 12, 17, 22, 5, 9, 14, 20, 4, 11, 16, 23, 6, 10, 15, 21];
    let mut k = [0u32; 64];
    for (i, k) in k.iter_mut().enumerate() {
        *k = (((i + 1) as f64).sin().abs() * 4294967296.0) as u32;
    }
    let mut h: [u32; 4] = [0x67452301, 0xefcdab89, 0x98badcfe, 0x10325476];

    let mut msg = data.to_vec();
    msg.push(0x80);
    while msg.len() % 64 != 56 {
        msg.push(0);
    }
    msg.extend_from_slice(&((data.len() as u64).wrapping_mul(8)).to_le_bytes());

    for block in msg.chunks_exact(64) {
        let mut m = [0u32; 16];
        for (i, w) in m.iter_mut().enumerate() {
            *w = u32::from_le_bytes(block[i * 4..i * 4 + 4].try_into().unwrap());
        }
        let [mut a, mut b, mut c, mut d] = h;
        for i in 0..64 {
            let (f, g) = match i / 16 {
                0 => ((b & c) | (!b & d), i),
                1 => ((d & b) | (!d & c), (5 * i + 1) % 16),
                2 => (b ^ c ^ d, (3 * i + 5) % 16),
                _ => (c ^ (b | !d), (7 * i) % 16),
            };
            let f = f.wrapping_add(a).wrapping_add(k[i]).wrapping_add(m[g]);
            a = d;
            d = c;
            c = b;
            b = b.wrapping_add(f.rotate_left(S[(i / 16) * 4 + i % 4]));
        }
        h[0] = h[0].wrapping_add(a);
        h[1] = h[1].wrapping_add(b);
        h[2] = h[2].wrapping_add(c);
        h[3] = h[3].wrapping_add(d);
    }
    h.iter().flat_map(|x| x.to_le_bytes()).map(|b| format!("{b:02x}")).collect()
}
