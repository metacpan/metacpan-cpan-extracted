use strict;
use warnings;

use Test::Tester tests => 9;

use Carp qw(confess);
use FindBin ();
use Test::More;

use Test::CodeAudit;

use lib "$FindBin::Bin/lib";
use Local::Diag qw(files_listed_in_diag);

my $fixture_repo = "$FindBin::Bin/fixtures/repo";

# Patterns written as a test file would write them
## no critic (RegularExpressions::RequireExtendedFormatting RegularExpressions::ProhibitFixedStringMatches)

# What pattern matches; how result is named and reported.
#
# Fixture tree, t/fixtures/repo:
#   bin/README         "Scripts here may use File::Temp."
#   bin/tool.pl        #! script with use strict and File::Temp, no warnings
#   lib/Clean.pm       strict and warnings, nothing else
#   lib/Dirty.pm       use File::Temp qw(tempdir) on line 2; $DB::single and
#                      tempdir() on line 3
#   lib/Legacy/Old.pm  use File::Temp on line 2
#   lib/Notes.txt      mentions File::Temp
#   marked/all_marked.pl    $DB::single on lines 1 and 3, both marked # audit-ok, no my
#   marked/one_unmarked.pl  $DB::single on line 1, marked; on line 2, not,
#                           with no newline at the end
#   marked/spanning.pl      my on line 1, marked; my and $DB::single on line 2

# Call code_audit_ok on fixture tree with args. expected_diag: exact diag.
# expected_files: files listed. Fails, or passes if nothing expected.
sub code_audit_ok_matching {
    my %args = @_;

    my $test_name      = delete $args{test_name} or confess 'test_name is required';
    my $args           = delete $args{args}      or confess 'args is required';
    my $expected_diag  = delete $args{expected_diag};
    my $expected_files = delete $args{expected_files};

    confess "Unrecognized parameters: @{[ keys %args ]}" if keys %args;

    my ( undef, $result ) = run_tests( sub { code_audit_ok( root => $fixture_repo, @$args ) } );

    my $expects_matches  = defined $expected_diag ? $expected_diag ne '' : @$expected_files > 0;
    my $expected_outcome = $expects_matches       ? 'fails'              : 'passes';
    my $outcome          = $result->{ok}          ? 'passes'             : 'fails';
    is( $outcome, $expected_outcome, "$test_name: $expected_outcome" );

    if ( defined $expected_diag ) {
        is( $result->{diag}, $expected_diag, "$test_name: diagnostics" );
    } else {
        my @listed = files_listed_in_diag( $result->{diag} );
        is_deeply( \@listed, $expected_files, "$test_name: lists the matching files" );
    }

    return;
}

subtest 'code_audit_ok(pattern => ?, ...) matches each file whole, with /m added' => sub {
    my @cases = (
        {   test_name      => '^ matches at any line, not only the first',
            args           => [ pattern => qr/^use File::Temp/, paths => 'lib', include_exts => ['pm'] ],
            expected_files => [ 'lib/Dirty.pm', 'lib/Legacy/Old.pm' ],
        },
        {   test_name      => 'a pattern that already has /m behaves the same',
            args           => [ pattern => qr/^use File::Temp/m, paths => 'lib', include_exts => ['pm'] ],
            expected_files => [ 'lib/Dirty.pm', 'lib/Legacy/Old.pm' ],
        },
        {   test_name      => '$ matches at the end of any line',
            args           => [ pattern => qr/^1;$/, paths => 'lib', include_exts => ['pm'] ],
            expected_files => [ 'lib/Clean.pm', 'lib/Dirty.pm', 'lib/Legacy/Old.pm' ],
        },
    );

    plan tests => 2 * @cases;

    code_audit_ok_matching(%$_) for @cases;
};

subtest "code_audit_ok(pattern => ?, ...) keeps the pattern's own modifiers" => sub {
    my @cases = (
        {   test_name      => '/s: . crosses lines',
            args           => [ pattern => qr/package Dirty;.*\$DB::single/s, paths => 'lib' ],
            expected_files => ['lib/Dirty.pm'],
        },
        {   test_name      => 'without /s, . does not cross lines',
            args           => [ pattern => qr/package Dirty;.*\$DB::single/, paths => 'lib' ],
            expected_files => [],
        },
        {   test_name      => '/x',
            args           => [ pattern => qr/ \$DB :: single /x, paths => 'lib' ],
            expected_files => ['lib/Dirty.pm'],
        },
        {   test_name      => '/i',
            args           => [ pattern => qr/file::temp/i, paths => 'bin' ],
            expected_files => [ 'bin/README', 'bin/tool.pl' ],
        },
        {   test_name      => '/i, /s and /x together',
            args           => [ pattern => qr/ package \s dirty; .* \$db::single /isx, paths => 'lib' ],
            expected_files => ['lib/Dirty.pm'],
        },
        {   test_name      => 'without /i, case matters',
            args           => [ pattern => qr/file::temp/, paths => 'bin' ],
            expected_files => [],
        },
    );

    plan tests => 2 * @cases;

    code_audit_ok_matching(%$_) for @cases;
};

subtest 'code_audit_ok(pattern => ?, ...) with code blocks, which need no use re "eval"' => sub {
    my @cases = (
        {   test_name      => 'a pattern with (?{ })',
            args           => [ pattern => qr/\$DB::single(?{ 1 })/, paths => 'lib' ],
            expected_files => ['lib/Dirty.pm'],
        },
        {   test_name      => 'a pattern with (??{ })',
            args           => [ pattern => qr/\$DB::(??{ 'single' })/, paths => 'lib' ],
            expected_files => ['lib/Dirty.pm'],
        },
        {   test_name      => 'unless_line_matches with (?{ })',
            args           => [ pattern => qr/\$DB::single/, unless_line_matches => qr/# audit-ok(?{ 1 })/, paths => 'marked' ],
            expected_files => [ 'marked/one_unmarked.pl', 'marked/spanning.pl' ],
        },
        {   test_name => 'unless_file_matches with (?{ })',
            args      => [
                pattern             => qr/File::Temp/,
                unless_file_matches => qr/\$DB::single(?{ 1 })/,
                paths               => 'lib',
                include_exts        => ['pm']
            ],
            expected_files => ['lib/Legacy/Old.pm'],
        },
    );

    plan tests => 2 * @cases;

    code_audit_ok_matching(%$_) for @cases;
};

subtest 'code_audit_ok(pattern => ?, ...) over the whole file' => sub {
    my @cases = (
        {   test_name      => '\A anchors at the start of the file',
            args           => [ pattern => qr/\A#!/, paths => 'bin' ],
            expected_files => ['bin/tool.pl'],
        },
        {   test_name      => 'a requirement written as lookaheads: scripts without warnings',
            args           => [ pattern => qr/\A (?= \#! .* perl ) (?! .* use \s+ warnings )/xs, paths => 'bin' ],
            expected_files => ['bin/tool.pl'],
        },
    );

    plan tests => 2 * @cases;

    code_audit_ok_matching(%$_) for @cases;
};

subtest 'code_audit_ok(pattern => ?, unless_file_matches => ?, ...) and rules with it' => sub {
    my @cases = (
        {   test_name => 'a file matching pattern but not unless_file_matches breaks the rule',
            args      => [
                pattern             => qr/File::Temp/,
                unless_file_matches => qr/\$DB::single/,
                paths               => 'lib',
                include_exts        => ['pm']
            ],
            expected_files => ['lib/Legacy/Old.pm'],
        },
        {   test_name => 'a file matching both is excused',
            args => [ pattern => qr/File::Temp/, unless_file_matches => qr/File::Temp/, paths => 'lib', include_exts => ['pm'] ],
            expected_files => [],
        },
        {   test_name      => 'a file not matching pattern passes, whatever unless_file_matches matches',
            args           => [ pattern => qr/never appears anywhere/, unless_file_matches => qr/strict/, paths => 'lib' ],
            expected_files => [],
        },
        {   test_name => 'unless_file_matches gets /m, so ^ matches at any line',
            args => [ pattern => qr/File::Temp/, unless_file_matches => qr/^sub debug/, paths => 'lib', include_exts => ['pm'] ],
            expected_files => ['lib/Legacy/Old.pm'],
        },
        {   test_name => 'in rules, unless_file_matches covers only its own rule',
            args      => [
                rules =>
                    [ { pattern => qr/File::Temp/, unless_file_matches => qr/\$DB::single/ }, { pattern => qr/\$DB::single/ }, ],
                paths        => 'lib',
                include_exts => ['pm'],
            ],
            expected_files => [ 'lib/Dirty.pm', 'lib/Legacy/Old.pm' ],
        },
    );

    plan tests => 2 * @cases;

    code_audit_ok_matching(%$_) for @cases;
};

subtest 'code_audit_ok(pattern => ?, unless_line_matches => ?, ...) and rules with it' => sub {
    my @cases = (
        {   test_name      => 'a match on a marked line does not count; one on an unmarked line does',
            args           => [ pattern => qr/\$DB::single/, unless_line_matches => qr/# audit-ok/, paths => 'marked' ],
            expected_files => [ 'marked/one_unmarked.pl', 'marked/spanning.pl' ],
        },
        {   test_name      => 'without unless_line_matches, every match counts',
            args           => [ pattern => qr/\$DB::single/, paths => 'marked' ],
            expected_files => [ 'marked/all_marked.pl', 'marked/one_unmarked.pl', 'marked/spanning.pl' ],
        },
        {   test_name      => 'a match belongs to the line it starts on',
            args           => [ pattern => qr/\bmy\b.*?\$DB::single/s, unless_line_matches => qr/# audit-ok/, paths => 'marked' ],
            expected_files => ['marked/spanning.pl'],
        },
        {   test_name => 'with unless_file_matches, a file it matches passes, whatever its lines',
            args      => [
                pattern             => qr/\$DB::single/,
                unless_file_matches => qr/^my \$y/,
                unless_line_matches => qr/# audit-ok/,
                paths               => 'marked',
            ],
            expected_files => ['marked/one_unmarked.pl'],
        },
        {   test_name => 'in rules, unless_line_matches covers only its own rule',
            args      => [
                rules =>
                    [ { pattern => qr/\$DB::single/, unless_line_matches => qr/# audit-ok/ }, { pattern => qr/\$DB::single/ } ],
                paths => 'marked',
            ],
            expected_files => [ 'marked/all_marked.pl', 'marked/one_unmarked.pl', 'marked/spanning.pl' ],
        },
    );

    plan tests => 2 * @cases;

    code_audit_ok_matching(%$_) for @cases;
};

subtest 'code_audit_ok(pattern => ?, ...) diagnostics' => sub {
    my @cases = (
        {   test_name     => 'without a name, a match shows the pattern as written and lists the files',
            args          => [ pattern => qr/File::Temp/, paths => 'lib', include_exts => ['pm'] ],
            expected_diag => join( "\n",
                "  2 of 3 files in lib match ${\ qr/File::Temp/ }:",
                ( map {"    $_"} qw(lib/Dirty.pm:2 lib/Legacy/Old.pm:2) ),
                '' ),
        },

        {   test_name     => 'with a name, a match still shows the pattern',
            args          => [ name => 'no File::Temp', pattern => qr/\bFile::Temp\b/, paths => 'lib', include_exts => ['pm'] ],
            expected_diag => join( "\n",
                "  2 of 3 files in lib match ${\ qr/\bFile::Temp\b/ }:",
                ( map {"    $_"} qw(lib/Dirty.pm:2 lib/Legacy/Old.pm:2) ),
                '' ),
        },
        {   test_name     => 'no match has no diagnostics',
            args          => [ pattern => qr/never appears anywhere/, paths => 'lib' ],
            expected_diag => '',
        },
    );

    plan tests => 2 * @cases;

    code_audit_ok_matching(%$_) for @cases;
};

subtest 'code_audit_ok(rules => ?, ...) diagnostics' => sub {
    my @rules = (
        { name    => 'File::Temp', pattern => qr/\bFile::Temp\b/ },
        { name    => 'debugger',   pattern => qr/\$DB::single/ },
        { pattern => qr/never appears anywhere/ },
    );

    my @cases = (
        {   test_name     => 'each file has a line per rule it broke, in rule order',
            args          => [ rules => \@rules, paths => 'lib', include_exts => ['pm'] ],
            expected_diag => join( "\n",
                '  2 of 3 files in lib match 1 or more of 3 rules:',
                '    lib/Dirty.pm:2: File::Temp',
                '    lib/Dirty.pm:3: debugger',
                '    lib/Legacy/Old.pm:2: File::Temp',
                '' ),
        },
        {   test_name     => 'one unnamed rule reports as a pattern does, and matches with /m',
            args          => [ rules => [ { pattern => qr/^use File::Temp;/ } ], paths => 'lib' ],
            expected_diag =>
                join( "\n", "  1 of 4 files in lib match ${\ qr/^use File::Temp;/ }:", '    lib/Legacy/Old.pm:2', '' ),
        },
        {   test_name     => 'no rule matching passes',
            args          => [ rules => [ $rules[2] ], paths => 'lib' ],
            expected_diag => '',
        },

        {   test_name => 'with a name, unnamed rules, pattern first, are shown as their patterns',
            args      => [
                name         => 'no debugging or File::Temp',
                pattern      => qr/\$DB::single/,
                rules        => [ { pattern => qr/never appears anywhere/ }, { pattern => qr/\bFile::Temp\b/ } ],
                paths        => 'lib',
                include_exts => ['pm'],
            ],
            expected_diag => join( "\n",
                '  2 of 3 files in lib match 1 or more of 3 rules:',
                "    lib/Dirty.pm:3: ${\ qr/\$DB::single/ }",
                "    lib/Dirty.pm:2: ${\ qr/\bFile::Temp\b/ }",
                "    lib/Legacy/Old.pm:2: ${\ qr/\bFile::Temp\b/ }",
                '' ),
        },
        {   test_name => 'with a name, named rules keep their names beside unnamed ones',
            args      => [
                name         => 'debugging left in',
                rules        => [ $rules[1], { pattern => qr/\bFile::Temp\b/ } ],
                paths        => 'lib',
                include_exts => ['pm']
            ],
            expected_diag => join( "\n",
                '  2 of 3 files in lib match 1 or more of 2 rules:',
                '    lib/Dirty.pm:3: debugger',
                "    lib/Dirty.pm:2: ${\ qr/\bFile::Temp\b/ }",
                "    lib/Legacy/Old.pm:2: ${\ qr/\bFile::Temp\b/ }",
                '' ),
        },

        # A pattern may hold a secret, such as a password it bans: named as
        # a rule, the name is shown in its place
        {   test_name     => 'one named rule is shown by its name, not its pattern',
            args          => [ rules => [ $rules[0] ], paths => 'lib', include_exts => ['pm'] ],
            expected_diag => join( "\n",
                '  2 of 3 files in lib match File::Temp:',
                ( map {"    $_"} qw(lib/Dirty.pm:2 lib/Legacy/Old.pm:2) ), '' ),
        },
    );

    plan tests => 2 * @cases;

    code_audit_ok_matching(%$_) for @cases;
};

subtest 'code_audit_ok(pattern => ?, ...) reports the line of the first match' => sub {
    my @cases = (
        {   test_name     => 'a pattern matching several lines reports the first',
            args          => [ name => 'tempdir', pattern => qr/tempdir/, paths => 'lib', include_exts => ['pm'] ],
            expected_diag => join( "\n", "  1 of 3 files in lib match ${\ qr/tempdir/ }:", '    lib/Dirty.pm:2', '' ),
        },
        {   test_name => 'a match across lines reports the line it starts on',
            args      => [
                name         => 'File::Temp, then the debugger',
                pattern      => qr/File::Temp.*\n.*\$DB::single/,
                paths        => 'lib',
                include_exts => ['pm'],
            ],
            expected_diag =>
                join( "\n", "  1 of 3 files in lib match ${\ qr/File::Temp.*\n.*\$DB::single/ }:", '    lib/Dirty.pm:2', '' ),
        },
        {   test_name => 'a requirement written as a lookahead over the whole file reports line 1',
            args      => [
                name         => 'no debugger',
                pattern      => qr/\A (?! .* \$DB::single )/xs,
                paths        => 'lib',
                include_exts => ['pm'],
            ],
            expected_diag => join( "\n",
                "  2 of 3 files in lib match ${\ qr/\A (?! .* \$DB::single )/xs }:",
                '    lib/Clean.pm:1',
                '    lib/Legacy/Old.pm:1', '' ),
        },
        {   test_name => 'with unless_line_matches, the first match not excused',
            args      => [
                name                => 'no debugger',
                pattern             => qr/\$DB::single/,
                unless_line_matches => qr/# audit-ok/,
                paths               => 'marked',
            ],
            expected_diag => join( "\n",
                "  2 of 3 files in marked match ${\ qr/\$DB::single/ }:",
                '    marked/one_unmarked.pl:2',
                '    marked/spanning.pl:2', '' ),
        },
        {   test_name => 'with unless_line_matches, a match across lines from the first unmarked line',
            args      => [
                name                => 'my, then the debugger',
                pattern             => qr/\bmy\b.*?\$DB::single/s,
                unless_line_matches => qr/# audit-ok/,
                paths               => 'marked',
            ],
            expected_diag =>
                join( "\n", "  1 of 3 files in marked match ${\ qr/\bmy\b.*?\$DB::single/s }:", '    marked/spanning.pl:2', '' ),
        },
    );

    plan tests => 2 * @cases;

    code_audit_ok_matching(%$_) for @cases;
};
