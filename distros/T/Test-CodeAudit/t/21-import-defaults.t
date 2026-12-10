use strict;
use warnings;

use Test::Tester tests => 5;

use Carp qw(confess);
use FindBin ();
use Path::Tiny qw(path);
use Test::More;

use Test::CodeAudit ();

use lib "$FindBin::Bin/lib";
use Local::Diag qw(files_listed_in_diag);

# Long literal messages, clearer without /x
## no critic (RegularExpressions::RequireExtendedFormatting RegularExpressions::ProhibitComplexRegexes)

# Defaults given with the import of code_audit_ok, as in
# use Test::CodeAudit code_audit_ok => { paths => 'lib' }. Each case imports
# into a hash of its own, with Exporter::Tiny's into option, so no case's
# defaults reach another.
#
# Fixture tree, t/fixtures/repo:
#   bin/README  bin/tool.pl  docs/guide.md
#   lib/Clean.pm  lib/Dirty.pm  lib/Legacy/Old.pm  lib/Notes.txt
#
# All but docs/guide.md and lib/Clean.pm mention File::Temp: failing audit
# lists files searched, minus those two.

my $fixture_repo = path($FindBin::Bin)->child('fixtures/repo')->realpath;
my $file_temp    = qr/File::Temp/;

my %root = ( root => $fixture_repo );

subtest 'code_audit_ok => { ? }' => sub {
    my @cases = (
        {   test_name      => 'paths',
            imports        => [ code_audit_ok => { %root, paths => 'lib' } ],
            args           => [],
            expected_files => [ 'lib/Dirty.pm', 'lib/Legacy/Old.pm', 'lib/Notes.txt' ],
        },
        {   test_name      => "the call's paths replace them",
            imports        => [ code_audit_ok => { %root, paths => 'lib' } ],
            args           => [ paths         => 'bin' ],
            expected_files => [ 'bin/README', 'bin/tool.pl' ],
        },
        {   test_name      => 'exclude_paths',
            imports        => [ code_audit_ok => { %root, paths => 'lib', exclude_paths => ['lib/Legacy'] } ],
            args           => [],
            expected_files => [ 'lib/Dirty.pm', 'lib/Notes.txt' ],
        },
        {   test_name      => "the call's exclude_paths replace them, not add to them",
            imports        => [ code_audit_ok => { %root, paths => 'lib', exclude_paths => ['lib/Legacy'] } ],
            args           => [ exclude_paths => ['lib/Notes.txt'] ],
            expected_files => [ 'lib/Dirty.pm', 'lib/Legacy/Old.pm' ],
        },
        {   test_name      => 'skip_named',
            imports        => [ code_audit_ok => { %root, paths => 'lib', skip_named => ['Legacy'] } ],
            args           => [],
            expected_files => [ 'lib/Dirty.pm', 'lib/Notes.txt' ],
        },
        {   test_name      => 'include_exts',
            imports        => [ code_audit_ok => { %root, paths => [ 'lib', 'bin' ], include_exts => ['pm'] } ],
            args           => [],
            expected_files => [ 'lib/Dirty.pm', 'lib/Legacy/Old.pm' ],
        },
        {   test_name      => 'exclude_exts',
            imports        => [ code_audit_ok => { %root, paths => 'lib', exclude_exts => ['txt'] } ],
            args           => [],
            expected_files => [ 'lib/Dirty.pm', 'lib/Legacy/Old.pm' ],
        },
        {   test_name      => 'root, listing files relative to it',
            imports        => [ code_audit_ok => { root => $fixture_repo->child('lib'), paths => 'Legacy' } ],
            args           => [],
            expected_files => ['Legacy/Old.pm'],
        },
        {   test_name      => "the call's root replaces it",
            imports        => [ code_audit_ok => { root => $fixture_repo->child('lib'), paths => 'lib' } ],
            args           => [%root],
            expected_files => [ 'lib/Dirty.pm', 'lib/Legacy/Old.pm', 'lib/Notes.txt' ],
        },
        {   test_name => 'two configurations, each with its own name',
            imports   => [
                code_audit_ok => { -as => 'lib_audit_ok', %root, paths => 'lib' },
                code_audit_ok => { -as => 'bin_audit_ok', %root, paths => 'bin' },
            ],
            function       => 'bin_audit_ok',
            args           => [],
            expected_files => [ 'bin/README', 'bin/tool.pl' ],
        },
        {   test_name      => 'none, in the default export',
            imports        => [],
            args           => [ %root,        paths => 'bin' ],
            expected_files => [ 'bin/README', 'bin/tool.pl' ],
        },
    );

    plan tests => 2 * @cases;

    for my $case (@cases) {
        my $test_name      = delete $case->{test_name} or confess 'test_name is required';
        my $imports        = delete $case->{imports}   or confess 'imports is required';
        my $function       = delete $case->{function} || 'code_audit_ok';
        my $args           = delete $case->{args}           or confess 'args is required';
        my $expected_files = delete $case->{expected_files} or confess 'expected_files is required';

        confess "Unrecognized keys: @{[ keys %$case ]}" if keys %$case;

        my %imported;
        Test::CodeAudit->import( { into => \%imported }, @$imports );

        my ( undef, $result ) = run_tests( sub { $imported{$function}->( pattern => $file_temp, @$args ) } );

        ok( !$result->{ok}, "$test_name: fails" );
        is_deeply( [ files_listed_in_diag( $result->{diag} ) ], $expected_files, "$test_name: lists the files searched" );
    }
};

subtest 'code_audit_ok => { ? } dies at the import' => sub {
    my @cases = (
        {   test_name          => 'an argument that says what to look for',
            imports            => [ code_audit_ok => { pattern => $file_temp } ],
            expected_exception =>
                qr/\AUnrecognized defaults for code_audit_ok: pattern; defaults are only for root, find_root, paths, exclude_paths, skip_named, include_exts, exclude_exts at /,
        },
        {   test_name          => 'an unrecognized argument',
            imports            => [ code_audit_ok => { path => 'lib' } ],
            expected_exception => qr/\AUnrecognized defaults for code_audit_ok: path; defaults are only for /,
        },
        {   test_name          => 'an empty paths list',
            imports            => [ code_audit_ok => { paths => [] } ],
            expected_exception => qr/\Apaths must not be an empty list at /,
        },
        {   test_name          => 'a path in skip_named',
            imports            => [ code_audit_ok => { skip_named => ['lib/Legacy'] } ],
            expected_exception => qr/\Askip_named entry 'lib\/Legacy' is a path, not a name; use exclude_paths for a path at /,
        },
        {   test_name          => 'the removed -find_root option',
            imports            => [ -find_root => 1 ],
            expected_exception => qr/\AUnrecognized import tag: find_root at /,
        },
        {   test_name          => 'a function it does not export',
            imports            => [ code_audit => { paths => 'lib' } ],
            expected_exception => qr/\ACould not find sub 'code_audit' exported by Test::CodeAudit at /,
        },
    );

    plan tests => 2 * @cases;

    for my $case (@cases) {
        my $test_name          = delete $case->{test_name}          or confess 'test_name is required';
        my $imports            = delete $case->{imports}            or confess 'imports is required';
        my $expected_exception = delete $case->{expected_exception} or confess 'expected_exception is required';

        confess "Unrecognized keys: @{[ keys %$case ]}" if keys %$case;

        my %imported;

        my $lived = eval {
            Test::CodeAudit->import( { into => \%imported }, @$imports );
            1;
        };
        my $exception = $@;

        ok( !$lived, "$test_name: dies" );

        # First line only: stack trace repeats callers' args
        my ($message) = split /\n/, $exception;
        like( $message, $expected_exception, "$test_name: says why" );
    }
};

subtest 'code_audit_ok(...) without paths, in the call or the import' => sub {
    plan tests => 2;

    my %imported;
    Test::CodeAudit->import( { into => \%imported }, code_audit_ok => { %root, skip_named => ['Legacy'] } );

    my $lived = eval {
        run_tests( sub { $imported{code_audit_ok}->( pattern => $file_temp ) } );
        1;
    };
    my $exception = $@;

    ok( !$lived, 'dies' );

    my ($message) = split /\n/, $exception;
    like( $message, qr/\Apaths is required, in the call or the defaults given with the import at /, 'says where to give it' );
};

subtest 'code_audit_ok => { ? } reaches only the function it was imported with' => sub {
    plan tests => 2;

    my %imported_with_defaults;
    Test::CodeAudit->import( { into => \%imported_with_defaults }, code_audit_ok => { %root, paths => 'lib' } );

    my %imported_plain;
    Test::CodeAudit->import( { into => \%imported_plain }, 'code_audit_ok' );

    my $lived = eval {
        run_tests( sub { $imported_plain{code_audit_ok}->( pattern => $file_temp ) } );
        1;
    };
    my $exception = $@;

    ok( !$lived, 'a later plain import has no defaults' );

    my ($message) = split /\n/, $exception;
    like( $message, qr/\Apaths is required/, 'so needs paths' );
};

subtest 'code_audit_ok => { ? } imported with -lexical' => sub {
    if ( my $skip_reason = skip_reason_for_lexical_subs() ) {
        plan skip_all => $skip_reason;
    }

    plan tests => 3;

    # Compiled only after the skip check, by string eval, so the lexical sub
    # is in its scope
    my $lexical_import = <<'END_CODE';
use Test::CodeAudit -lexical, code_audit_ok => { %root, paths => 'lib' };

my ( undef, $lexical_result ) = run_tests( sub { code_audit_ok( pattern => $file_temp ) } );

$lexical_result;
END_CODE

    my $result = eval $lexical_import    ## no critic (BuiltinFunctions::ProhibitStringyEval) use line compiled only after the skip check
        or die $@;

    ok( !$result->{ok}, 'fails' );
    is_deeply(
        [ files_listed_in_diag( $result->{diag} ) ],
        [ 'lib/Dirty.pm', 'lib/Legacy/Old.pm', 'lib/Notes.txt' ],
        'lists the files searched'
    );
    ok( !defined &main::code_audit_ok, 'imports no package sub' );
};

# Why lexical imports can't be tested here, or undef if they can
sub skip_reason_for_lexical_subs {
    my $skip_reason
        = $] < 5.037002                                 ? 'lexical subs are exported only on Perl 5.37.2 and later'
        : !eval { Exporter::Tiny->VERSION('1.006'); 1 } ? 'Exporter::Tiny before 1.006 has no -lexical'
        :                                                 undef;

    return $skip_reason;
}
