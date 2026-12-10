use strict;
use warnings;

use Test::More tests => 6;

use Test::CodeAudit
    'code_audit_ok',
    code_audit_ok => { -as => 'test_file_audit_ok', paths => [ 't', 'xt' ], include_exts => ['t'] };

# Dist audits own code

code_audit_ok(
    name    => 'no debugger breakpoints in lib/',
    pattern => qr/\$DB::single\b/,
    paths   => 'lib',
    )
    or diag 'Remove the breakpoint before committing.';

code_audit_ok(
    name         => 'no Data::Dumper in lib/',
    pattern      => qr/\bData::Dumper\b/,
    paths        => 'lib',
    include_exts => ['pm'],
    )
    or diag 'Data::Dumper is for debugging; it does not belong in shipped code.';

test_file_audit_ok(
    name  => 'every test file uses strict and warnings',
    rules => [
        { name => 'missing use strict',   pattern => qr/\A (?! .* ^use[ ]strict; )/xs },
        { name => 'missing use warnings', pattern => qr/\A (?! .* ^use[ ]warnings; )/xs },
    ],
    )
    or diag 'Start every test file with use strict; and use warnings;';

test_file_audit_ok(
    name  => 'every test file declares its plan',
    rules => [
        { name => 'no tests => N plan', pattern => qr/\A (?! .* \b tests \s* => \s* \d )/xs },
        { name => 'uses done_testing',  pattern => qr/^ \s* done_testing \b/x },
    ],
    )
    or diag 'Declare the plan with tests => N, so a test file that stops early fails.';

test_file_audit_ok(
    name                => 'tests use only the public interface',
    pattern             => qr/ \b Test::CodeAudit:: _ \w /x,
    unless_line_matches => qr/ \#\# [ ] no [ ] critic [ ] \( Subroutines::ProtectPrivateSubs \) /x,
    )
    or diag 'Test behavior through code_audit_ok and what it reports, not through private subs. '
    . 'A shared list, such as _ROOT_MARKERS, is the exception: mark its line ## no critic (Subroutines::ProtectPrivateSubs).';

code_audit_ok(
    name         => 'test helpers in t/lib are under Local::',
    paths        => 't/lib',
    include_exts => ['pm'],
    pattern      => qr/^ \s* package \s+ (?! Local:: ) \w/x,
    )
    or diag 'Put test helpers under Local::, which CPAN never uses, so they cannot hide a CPAN module.';
