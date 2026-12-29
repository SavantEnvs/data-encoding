// Disables LeakSanitizer at build time (ASan/UBSan stay on). Linked into every fuzz binary
// through RUSTFLAGS (-Clink-arg) by mayhem/build.sh.
extern "C" int __lsan_is_turned_off() { return 1; }
