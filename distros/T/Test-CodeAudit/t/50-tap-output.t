use strict;
use warnings;

use Test::More tests => 4;

use Carp qw(confess);
use FindBin ();
use Test::Builder::Tester;

use Test::CodeAudit;
use Test::CodeAudit code_audit_ok => { -as => 'lib_audit_ok', root => "$FindBin::Bin/fixtures/repo", paths => 'lib' };

# Exact TAP code_audit_ok prints, and what it returns.

my @repo = ( root => "$FindBin::Bin/fixtures/repo" );

# Call code_audit_ok with args, check TAP: "ok - expected_name" if no
# expected_diag, else "not ok", failure file and line, expected_diag lines.
# Then returns true if passed, false if not.
sub code_audit_ok_tap {
    my %args = @_;

    my $test_name     = delete $args{test_name}     or confess 'test_name is required';
    my $args          = delete $args{args}          or confess 'args is required';
    my $expected_name = delete $args{expected_name} or confess 'expected_name is required';
    my $expected_diag = delete $args{expected_diag} || [];

    confess "Unrecognized parameters: @{[ keys %args ]}" if keys %args;

    my $fails = @$expected_diag > 0;

    # Call must stay on line after test_fail(+1), the reported failure line
    test_out( ( $fails ? 'not ok' : 'ok' ) . " 1 - $expected_name" );
    test_fail(+1) if $fails;
    my $returned = code_audit_ok(@$args);
    test_diag(@$expected_diag) if $fails;
    test_test("$test_name: prints");

    if ($fails) {
        ok( !$returned, "$test_name: returns false" );
    } else {
        ok( $returned, "$test_name: returns true" );
    }

    return;
}

subtest 'code_audit_ok(...) that passes prints only ok' => sub {
    my @cases = (
        {   test_name     => 'named by the name argument',
            args          => [ @repo, name => 'clean', pattern => qr/never appears anywhere/, paths => 'lib' ],
            expected_name => 'clean',
        },
        {   test_name     => 'without a name, named for the pattern',
            args          => [ @repo, pattern => qr/never appears anywhere/, paths => 'lib' ],
            expected_name => "code_audit_ok: ${\ qr/never appears anywhere/ }",
        },
        {   test_name => 'without a name, a rules audit is named for its rules, in order',
            args      => [
                @repo,
                rules => [
                    { name => 'never appears', pattern => qr/never appears/ },
                    { name => 'nor does this', pattern => qr/nor does this/ }
                ],
                paths => 'lib',
            ],
            expected_name => 'code_audit_ok: never appears, nor does this',
        },
        {   test_name => 'without a name, an unnamed rule is named for its pattern, the pattern first',
            args      => [
                @repo,
                pattern => qr/never appears anywhere/,
                rules   => [ { name => 'nor does this', pattern => qr/nor does this/ } ],
                paths   => 'lib',
            ],
            expected_name => "code_audit_ok: ${\ qr/never appears anywhere/ }, nor does this",
        },
    );

    plan tests => 2 * @cases;

    code_audit_ok_tap(%$_) for @cases;
};

subtest 'code_audit_ok(...) that fails prints not ok, where it was called, and what matched' => sub {
    my @cases = (
        {   test_name => 'a pattern lists the matching files',
            args      => [ @repo, name => 'no File::Temp', pattern => qr/File::Temp/, paths => 'lib', include_exts => ['pm'] ],
            expected_name => 'no File::Temp',
            expected_diag =>
                [ "  2 of 3 files in lib match ${\ qr/File::Temp/ }:", map {"    $_"} qw(lib/Dirty.pm:2 lib/Legacy/Old.pm:2), ],
        },
        {   test_name => 'rules name what each file broke',
            args      => [
                @repo,
                name         => 'temp dirs',
                paths        => 'lib',
                include_exts => ['pm'],
                rules        =>
                    [ { name => 'File::Temp', pattern => qr/File::Temp/ }, { name => 'debugger', pattern => qr/\$DB::single/ } ],
            ],
            expected_name => 'temp dirs',
            expected_diag => [
                '  2 of 3 files in lib match 1 or more of 2 rules:',
                '    lib/Dirty.pm:2: File::Temp',
                '    lib/Dirty.pm:3: debugger',
                '    lib/Legacy/Old.pm:2: File::Temp',
            ],
        },
    );

    plan tests => 2 * @cases;

    code_audit_ok_tap(%$_) for @cases;
};

subtest 'code_audit_ok(...) through a helper that raises $Test::Builder::Level' => sub {
    plan tests => 1;

    # Failure reported at line calling helper, not inside it
    test_out('not ok 1 - through a helper');
    test_fail(+1);
    code_audit_ok_with_raised_level( @repo, name => 'through a helper', pattern => qr/\$DB::single/, paths => 'lib' );
    test_diag( "  1 of 4 files in lib match ${\ qr/\$DB::single/ }:", '    lib/Dirty.pm:3' );
    test_test('reports the line that called the helper');
};

subtest 'code_audit_ok(...) imported with defaults' => sub {
    plan tests => 1;

    # Failure reported at line calling it, as for the plain code_audit_ok
    test_out('not ok 1 - imported with defaults');
    test_fail(+1);
    lib_audit_ok( name => 'imported with defaults', pattern => qr/\$DB::single/ );
    test_diag( "  1 of 4 files in lib match ${\ qr/\$DB::single/ }:", '    lib/Dirty.pm:3' );
    test_test('reports the line that called it');
};

# Custom tester, as a suite might write: raises $Test::Builder::Level, so
# failures reported at its caller
sub code_audit_ok_with_raised_level {
    my @args = @_;
    local $Test::Builder::Level = $Test::Builder::Level + 1;
    return code_audit_ok(@args);
}
