use strict;
use warnings;

use Test::More;

# Dist audits own code, so authors and CI only
if ( my $skip_reason = skip_reason_for_code_audit() ) {
    plan skip_all => $skip_reason;
} else {
    plan tests => 5;
}

code_audit_ok(
    name    => 'no debugger breakpoints in lib/',
    pattern => qr/\$DB::single\b/,
    paths   => 'lib',
    )
    or diag 'Remove the breakpoint before committing.';

code_audit_ok(
    name         => 'every test file uses strict and warnings',
    paths        => [ 't', 'xt' ],
    include_exts => [ 't', 'pl' ],
    rules        => [
        { name => 'missing use strict',   pattern => qr/\A (?! .* ^use[ ]strict; )/xs },
        { name => 'missing use warnings', pattern => qr/\A (?! .* ^use[ ]warnings; )/xs },
    ],
    )
    or diag 'Start every test file with use strict; and use warnings;';

code_audit_ok(
    name         => 'every test file declares its plan',
    paths        => [ 't', 'xt' ],
    include_exts => [ 't', 'pl' ],
    rules        => [
        # unless it execs a shared test script, which declares the plan
        { name => 'no tests => N plan', pattern => qr/\A (?! .* (?: \b tests \s* => \s* \d | ^ \s* exec \b ) )/xms },
        { name => 'uses done_testing',  pattern => qr/^ \s* done_testing \b/x },
    ],
    )
    or diag 'Declare the plan with tests => N, so a test file that stops early fails.';

code_audit_ok(
    name         => 'tests use only the public interface',
    paths        => [ 't', 'xt' ],
    include_exts => [ 't', 'pl' ],
    pattern      => qr/ \b Data::Dig:: _ \w /x,
    )
    or diag 'Test behavior through dig, dig_m and what they return, not through private subs.';

code_audit_ok(
    name         => q{test helpers in t/lib are under Local::},
    paths        => q{t/lib},
    include_exts => [q{pm}],
    pattern      => qr/^ \s* package \s+ (?! Local:: ) \w/x,
    )
    or diag q{perlmodlib reserves Local:: for modules never uploaded to CPAN, so a helper can't hide a real module.};

# CI sets AUTHOR_TESTING, so a missing Test::CodeAudit fails there
sub skip_reason_for_code_audit {
    my $loaded = eval { require Test::CodeAudit; Test::CodeAudit->import; 1 };
    die "Test::CodeAudit is not installed, and AUTHOR_TESTING is set: $@"
        if !$loaded && $ENV{AUTHOR_TESTING};

    my $skip_reason = $loaded ? '' : 'Test::CodeAudit is not installed';

    return $skip_reason;
}
