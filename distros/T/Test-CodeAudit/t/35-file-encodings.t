use strict;
use warnings;
use utf8;

use Test::Tester tests => 2;

use Carp qw(confess);
use Encode qw(encode);
use FindBin    ();
use Path::Tiny ();
use Test::More;
use Test::Script;

use Test::CodeAudit;

use lib "$FindBin::Bin/lib";
use Local::Diag qw(files_listed_in_diag);
use Local::Script qw(script_fails_in_dir);

# Long literal messages, clearer without /x
## no critic (RegularExpressions::RequireExtendedFormatting)

# File contents are exact bytes and code points, clearest as escapes
## no critic (ValuesAndExpressions::ProhibitEscapedCharacters)

# Each file is decoded to characters before matching: in the encoding its
# BOM names, else as UTF-8 if valid, else as Latin-1. Files are written to a
# temp dir byte by byte:
#
#   files/crlf.txt              "crlf line" with a CRLF line ending
#   files/latin1.txt            Latin-1 "café", not valid UTF-8, and FORBIDDEN
#   files/utf16be-bom.txt       UTF-16BE with a BOM: FORBIDDEN
#   files/utf16le-bom.txt       UTF-16LE with a BOM: FORBIDDEN
#   files/utf16le-no-bom.txt    UTF-16LE with no BOM: FORBIDDEN
#   files/utf32be-bom.txt       UTF-32BE with a BOM: FORBIDDEN
#   files/utf32le-bom.txt       UTF-32LE with a BOM: FORBIDDEN
#   files/utf8-a-grave.txt      UTF-8 "voilà": à is C3 A0
#   files/utf8-bom.txt          UTF-8 with a BOM
#   files/utf8-em-dash.txt      UTF-8 em dash, E2 80 94
#   files/utf8-quote.txt        UTF-8 right single quote, E2 80 99
#
#   whitespace/a-grave.txt      UTF-8 "voilà", no whitespace, no newline
#   whitespace/nbsp.txt         Latin-1 no-break space, A0, no newline
#
# A failing audit lists the files matching.

my $temp     = Path::Tiny->tempdir;
my $temp_dir = $temp->realpath;

my %contents = (
    'files/crlf.txt'           => "crlf line\r\n",
    'files/latin1.txt'         => "caf\xE9 FORBIDDEN\n",
    'files/utf16be-bom.txt'    => encode( 'UTF-16BE', "\x{FEFF}FORBIDDEN\n" ),
    'files/utf16le-bom.txt'    => encode( 'UTF-16LE', "\x{FEFF}FORBIDDEN\n" ),
    'files/utf16le-no-bom.txt' => encode( 'UTF-16LE', "FORBIDDEN\n" ),
    'files/utf32be-bom.txt'    => encode( 'UTF-32BE', "\x{FEFF}FORBIDDEN\n" ),
    'files/utf32le-bom.txt'    => encode( 'UTF-32LE', "\x{FEFF}FORBIDDEN\n" ),
    'files/utf8-a-grave.txt'   => encode( 'UTF-8',    "voil\x{E0}\n" ),
    'files/utf8-bom.txt'       => encode( 'UTF-8',    "\x{FEFF}UTF-8 with BOM\n" ),
    'files/utf8-em-dash.txt'   => encode( 'UTF-8',    "wait \x{2014} what\n" ),
    'files/utf8-quote.txt'     => encode( 'UTF-8',    "don\x{2019}t\n" ),
    'whitespace/a-grave.txt'   => encode( 'UTF-8',    "voil\x{E0}" ),
    'whitespace/nbsp.txt'      => "no\xA0break",
);

for my $file ( sort keys %contents ) {
    my $path = $temp_dir->child($file);
    $path->parent->mkpath;
    $path->spew_raw( $contents{$file} );
}

subtest 'code_audit_ok(pattern => ?, ...) matches decoded characters' => sub {
    my @cases = (
        {   test_name      => 'a \x{...} escape matches UTF-8 text',
            pattern        => qr/\x{2019}/,
            expected_files => ['files/utf8-quote.txt'],
        },
        {   test_name      => 'a literal character under use utf8 matches UTF-8 text',
            pattern        => qr/’/,
            expected_files => ['files/utf8-quote.txt'],
        },
        {   test_name      => 'a class of characters matches only those, not characters sharing bytes',
            pattern        => qr/[‘’]/,
            expected_files => ['files/utf8-quote.txt'],
        },
        {   test_name      => 'a character does not match a byte of another: \x{A0} is not in a-grave',
            pattern        => qr/\x{A0}/,
            expected_files => [],
        },
        {   test_name      => '/i folds accented letters',
            pattern        => qr/VOILÀ/i,
            expected_files => ['files/utf8-a-grave.txt'],
        },
        {   test_name      => 'an ASCII pattern matches UTF-16 and UTF-32 with a BOM, and Latin-1, not UTF-16 without',
            pattern        => qr/FORBIDDEN/,
            expected_files => [
                qw(
                    files/latin1.txt
                    files/utf16be-bom.txt
                    files/utf16le-bom.txt
                    files/utf32be-bom.txt
                    files/utf32le-bom.txt
                )
            ],
        },
        {   test_name      => 'a file that is not UTF-8 is Latin-1, a character per byte',
            pattern        => qr/caf\x{E9}/,
            expected_files => ['files/latin1.txt'],
        },
        {   test_name      => 'a BOM is kept, as \x{FEFF}',
            pattern        => qr/\A\x{FEFF}/,
            expected_files => [
                qw(
                    files/utf16be-bom.txt
                    files/utf16le-bom.txt
                    files/utf32be-bom.txt
                    files/utf32le-bom.txt
                    files/utf8-bom.txt
                )
            ],
        },
        {   test_name      => '\A\x{FEFF}? allows a BOM',
            pattern        => qr/\A\x{FEFF}?UTF-8 with BOM$/,
            expected_files => ['files/utf8-bom.txt'],
        },
        {   test_name      => 'CRLF is kept',
            pattern        => qr/\r\n/,
            expected_files => ['files/crlf.txt'],
        },
        {   test_name      => '$ does not match before \r',
            pattern        => qr/line$/,
            expected_files => [],
        },
        {   test_name      => '\r?$ matches before \r\n',
            pattern        => qr/line\r?$/,
            expected_files => ['files/crlf.txt'],
        },
    );

    plan tests => 2 * @cases;

    for my $case (@cases) {
        my $test_name      = delete $case->{test_name}      or confess 'test_name is required';
        my $pattern        = delete $case->{pattern}        or confess 'pattern is required';
        my $expected_files = delete $case->{expected_files} or confess 'expected_files is required';

        confess "Unrecognized keys: @{[ keys %$case ]}" if keys %$case;

        my ( undef, $result )
            = run_tests( sub { code_audit_ok( root => $temp_dir, paths => 'files', pattern => $pattern ) } );

        is( $result->{ok} ? 1 : 0, @$expected_files ? 0 : 1, "$test_name: fails only when files are listed" );

        my @listed = files_listed_in_diag( $result->{diag} );
        is_deeply( \@listed, $expected_files, "$test_name: lists the files" );
    }
};

# use v5.12 or later turns on Unicode rules for \s in the calling file's
# patterns. Matching decoded characters, the result is the same either way:
# \s matches a Latin-1 no-break space, and never the A0 byte inside à.
subtest 'code_audit_ok(...) from a calling file with and without use v5.12' => sub {
    if ( $] < 5.012 ) {
        plan skip_all => 'use v5.12 needs Perl 5.12 or later';
    }

    my @cases = (
        {   test_name => 'without use v5.12',
            preamble  => '',
        },
        {   test_name => 'with use v5.12',
            preamble  => 'use v5.12;',
        },
    );

    plan tests => 2 * @cases;

    # Script in temp dir's scripts/ bans whitespace in whitespace/. Fails,
    # listing only the no-break space.
    for my $case (@cases) {
        my $test_name = delete $case->{test_name} or confess 'test_name is required';
        my $preamble  = delete $case->{preamble} || '';

        confess "Unrecognized keys: @{[ keys %$case ]}" if keys %$case;

        my $script = $temp_dir->child( 'scripts', ( $preamble ? 'with' : 'without' ) . '-v5.12.t' );
        $script->parent->mkpath;
        $script->spew_raw(<<"END_SCRIPT");
$preamble
use strict;
use warnings;
use Test::More tests => 1;
use Test::CodeAudit;
code_audit_ok( root => '$temp_dir', paths => 'whitespace', pattern => qr/\\s/ );
END_SCRIPT

        script_fails_in_dir(
            dir       => $temp_dir,
            script    => $script,
            exit      => 1,
            test_name => "$test_name: fails",
        );
        script_stderr_like( qr/^\#\s+1 of 2 .*:\n\#\s+whitespace\/nbsp\.txt:1\n(?!\#\s{4})/m,
            "$test_name: lists only the no-break space" );
    }
};
