//! Port of the legacy `round_trip` target: any valid Specification must round-trip through
//! Encoding -> Specification, and encode then decode must give back the input.
#![no_main]

use data_encoding_fuzz::gen;
use libfuzzer_sys::{fuzz_target, Corpus};

fuzz_target!(|data: &[u8]| -> Corpus {
    let mut data = data;
    let Some(spec) = gen::any_spec(&mut data) else { return Corpus::Reject };
    let Ok(base) = spec.encoding() else { return Corpus::Reject };
    assert_eq!(base.specification().encoding().unwrap(), base);
    assert_eq!(base.decode(base.encode(data).as_bytes()).unwrap(), data);
    Corpus::Keep
});
