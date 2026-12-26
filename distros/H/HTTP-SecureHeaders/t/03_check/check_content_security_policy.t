use Test2::V0;

use HTTP::SecureHeaders;

# TODO more test cases

my @OK = (
    "default-src 'self'",
    "default-src 'self' https:",

    # default case
    "default-src 'self' https:; font-src 'self' https: data:; img-src 'self' https: data:; object-src 'none'; script-src https:; style-src 'self' https: 'unsafe-inline'",

    "img-src *",
    "report-to 0",
    "default-src 'self'; img-src *; script-src https:",

    "webrtc 'allow'",
    "webrtc 'block'",
    "webrtc 'allow' ; img-src *",

    "sandbox",
    "sandbox allow-forms allow-scripts",
    "default-src 'self'; sandbox; img-src *",

    "upgrade-insecure-requests",
    "default-src https:; upgrade-insecure-requests",
    "upgrade-insecure-requests; default-src https:",
    "block-all-mixed-content",
    "fenced-frame-src https:",
    "require-trusted-types-for 'script'",
    "trusted-types",
    "trusted-types 'none'",
    "trusted-types foo bar 'allow-duplicates'; require-trusted-types-for 'script'",

    "default-src 'self';",
    "default-src 'self'; ",
    "default-src 'self';; img-src *",
    "; default-src 'self'",
);

my @NG_for_simplicity = (
);

my @NG = (
    "hoge-src 'self'",
    "default_src 'self'",
    "default-src'self'",
    "default-src  'self'",
    "default-src",
    "default-src ",

    "webrtc 'hoge'",

    "upgrade-insecure-requests 1",
    "block-all-mixed-content 'self'",
    "fenced-frame-src",
    "require-trusted-types-for",
    "require-trusted-types-for script",
    "require-trusted-types-for 'scripts'",

    "default-src 'self'\r\nSet-Cookie: a=b",
    "default-src 'self'\n",
    "default-src 'self';\nimg-src 'self'",
    "default-src 'self', script-src 'self'",
    "!default-src 'self'",

    "",
    " ",
    ";;",
    "default-src 'self'; img-src",
);

subtest 'OK cases' => sub {
    ok HTTP::SecureHeaders::check_content_security_policy($_), $_ for @OK;
};

subtest 'NG cases' => sub {
    ok !HTTP::SecureHeaders::check_content_security_policy($_), $_ for @NG_for_simplicity, @NG;
};

done_testing;
