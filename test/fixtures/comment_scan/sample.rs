#![allow(dead_code)]
//! crate doc
/// item doc
#[allow(clippy::all)]
fn f<'a>(x: &'a str) -> char {
    let _s = "not // a comment";
    let _r = r#"also /* not */ a comment"#;
    let _c = '"';
    let _q = '\'';
    let _n = 1; // trailing
    /* block
       spans */
    'x'
}
// SPDX-License-Identifier: Apache-2.0
