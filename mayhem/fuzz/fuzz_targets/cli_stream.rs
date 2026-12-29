//! Fuzzes the CLI's streaming `decode`/`encode` (bin/src/main.rs): input is read in blocks of a
//! chosen size, with ignored symbols, so block boundaries and compaction are exercised. The result
//! is compared with the one-shot library API on the same bytes.
#![no_main]

#[allow(dead_code, unused_macros)]
#[path = "../../../bin/src/main.rs"]
mod cli;

use data_encoding::{Encoding, BASE32, BASE32HEX, BASE64, BASE64URL, HEXLOWER};
use libfuzzer_sys::{fuzz_target, Corpus};

fn base(sel: u8) -> Encoding {
    match sel % 6 {
        0 => HEXLOWER,
        1 => BASE32,
        2 => BASE32HEX,
        3 => BASE64,
        4 => BASE64URL,
        _ => {
            // BASE64 where newlines and spaces are ignored (as when decoding wrapped text).
            let mut spec = BASE64.specification();
            spec.ignore.push_str("\r\n ");
            spec.encoding().unwrap()
        }
    }
}

fuzz_target!(|data: &[u8]| -> Corpus {
    // Layout: base selector, 2-byte size, payload.
    let [sel, s0, s1, payload @ ..] = data else { return Corpus::Reject };
    let base = base(*sel);
    // The CLI requires size >= 2 * block (documented in `decode`'s size_error); pick above it.
    let size = 16 + u16::from_le_bytes([*s0, *s1]) as usize % 4096;

    let mut out = Vec::new();
    let streamed = cli::decode(&base, payload, &mut out, size);
    let oneshot = base.decode(payload);
    match (streamed, oneshot) {
        (Ok(()), Ok(expected)) => assert_eq!(out, expected),
        (Err(_), Err(_)) => (),
        (a, b) => panic!("decode mismatch: streaming {a:?} vs one-shot {b:?}"),
    }

    let mut enc = Vec::new();
    cli::encode(&base, 0, payload, &mut enc, size).unwrap();
    assert_eq!(enc, base.encode(payload).into_bytes());
    Corpus::Keep
});
