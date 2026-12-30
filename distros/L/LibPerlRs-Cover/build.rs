use libperl_config::*;

fn main() {
    // Reads the configuration of the perl named by the PERL environment
    // variable, which builder/cargo-build.pl sets to the perl running the build.
    let cfg = PerlConfig::default();
    cfg.emit_cargo_ldopts();
    cfg.emit_features(&["useithreads"]);
}
