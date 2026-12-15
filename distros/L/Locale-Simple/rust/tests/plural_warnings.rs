//! The one-time Plural-Forms fallback warning. The counter is process-wide, so
//! this file holds the only test that reads it: every test file is its own
//! process, and no other test here may load a `.mo` file that warns.
#![deny(warnings)]

mod support;

use locale_simple::internal::*;
use locale_simple::Translator;
use support::*;

fn check_plural(tag: &str, header: Option<&str>, cases: &serde_json::Value) {
    let nplurals = header
        .and_then(|h| h.split("nplurals=").nth(1))
        .and_then(|r| r.split(|c: char| !c.is_ascii_digit()).next())
        .and_then(|d| d.parse::<usize>().ok())
        .unwrap_or(2);
    let forms: Vec<String> = (0..nplurals).map(|k| format!("form{}", k)).collect();
    let mut entries = map(&[]);
    entries.insert("one".into(), forms.join("\0"));
    if let Some(h) = header {
        entries.insert("".into(), format!("{}\n", h));
    }
    let dir = temp_dir();
    write_mo(&dir, "xx", "pf", &build_mo(false, &entries, &map(&[("one", "many")])));
    let t = Translator::new();
    t.l_dir(&dir);
    t.ltd("pf");
    t.l_lang("xx");
    for c in cases.as_array().unwrap() {
        let (n, idx) = (c[0].as_i64().unwrap(), c[1].as_i64().unwrap());
        assert_eq!(t.ln("one", "many", n, &[]), format!("form{}", idx), "{}: n={}", tag, n);
    }
}

// The one-time warning is a process-wide flag, so all warning checks live in
// this one test.
#[test]
fn plural_vectors_and_warnings() {
    let v = vectors();
    for r in v["plural_forms"].as_array().unwrap() {
        reset_warning();
        let before = warning_count();
        let lang = r["lang"].as_str().unwrap();
        check_plural(lang, r["header"].as_str(), &r["cases"]);
        assert_eq!(warning_count(), before, "{} must not warn", lang);
    }
    for r in v["plural_edge_cases"].as_array().unwrap() {
        reset_warning();
        let before = warning_count();
        let name = r["name"].as_str().unwrap();
        check_plural(name, r["header"].as_str(), &r["cases"]);
        let want = usize::from(r["warns"].as_bool().unwrap());
        assert_eq!(warning_count() - before, want, "{}: warnings", name);
    }

    // warns once per process, not per file or lookup
    reset_warning();
    let before = warning_count();
    let dir = temp_dir();
    write_mo(&dir, "aa", "w", &build_mo(false, &map(&[("x", "y")]), &map(&[])));
    write_mo(
        &dir,
        "bb",
        "w",
        &build_mo(false, &map(&[("", "Plural-Forms: nplurals=2; plural=n ** 2;\n"), ("x", "z")]), &map(&[])),
    );
    let t = Translator::new();
    t.l_dir(&dir);
    t.ltd("w");
    for lang in ["aa", "bb", "aa", "nothing"] {
        t.l_lang(lang);
        t.l("x", &[]);
        t.ln("x", "xs", 3, &[]);
    }
    assert_eq!(warning_count() - before, 1);
}
