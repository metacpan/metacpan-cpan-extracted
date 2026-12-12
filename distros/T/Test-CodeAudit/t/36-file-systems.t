use strict;
use warnings;
use charnames qw(:full);

use Test::Tester tests => 2;

use Carp qw(confess);
use Encode qw(encode_utf8);
use FindBin    ();
use Path::Tiny ();
use Test::More;
use Unicode::Normalize qw(NFC NFD);

use Test::CodeAudit;

use lib "$FindBin::Bin/lib";
use Local::Diag qw(files_listed_in_diag);

# Which files audit searches where file systems differ: names spelled
# differently that reach one file, and links to nothing. A case skips where
# the file system can't show the difference.

my $file_temp = qr/File::Temp/;

# An exclusion spelled differently from the file it names still excludes it,
# on a file system where both spellings reach the file, as on macOS. Each case
# lays out its own temp dir, each file holding File::Temp:
#
#   lib/Code.pm         searched
#   lib/Legacy/Old.pm   excluded as lib/legacy, differing in case
#   lib/cafe.pm         é as e plus an accent (NFD), excluded as one char (NFC)
#
# A case is skipped where its file can't be made, as an NFD name on some
# Windows code pages, or where the other spelling doesn't exist, as on Linux.
subtest 'code_audit_ok(exclude_paths => ?, ...) spelled differently from the file' => sub {
    my $cafe = "lib/caf\N{LATIN SMALL LETTER E WITH ACUTE}.pm";

    my @cases = (
        {   test_name => 'differing in case',
            file      => 'lib/Legacy/Old.pm',
            spelling  => 'lib/legacy',
        },
        {   test_name => 'differing in Unicode normalization',
            file      => encode_utf8( NFD($cafe) ),
            spelling  => encode_utf8( NFC($cafe) ),
        },
    );

    plan tests => 2 * @cases;

    for my $case (@cases) {
        my $test_name = delete $case->{test_name} or confess 'test_name is required';
        my $file      = delete $case->{file}      or confess 'file is required';
        my $spelling  = delete $case->{spelling}  or confess 'spelling is required';

        confess "Unrecognized keys: @{[ keys %$case ]}" if keys %$case;

        my $temp     = Path::Tiny->tempdir;
        my $temp_dir = $temp->realpath;

        my $are_files_made = eval {
            for my $path ( 'lib/Code.pm', $file ) {
                $temp_dir->child($path)->touchpath->spew_raw("use File::Temp;\n");
            }
            1;
        };

    SKIP: {
            if ( !$are_files_made ) {
                skip "$test_name: the file system can't name the file", 2;
            }

            if ( !$temp_dir->child($spelling)->exists ) {
                skip "$test_name: the file system tells the spellings apart", 2;
            }

            my ( undef, $result ) = run_tests(
                sub {
                    code_audit_ok(
                        root          => $temp_dir,
                        pattern       => $file_temp,
                        paths         => 'lib',
                        exclude_paths => [$spelling],
                    );
                }
            );

            ok( !$result->{ok}, "$test_name: fails" );

            my @listed = files_listed_in_diag( $result->{diag} );
            is_deeply( \@listed, ['lib/Code.pm'], "$test_name: excludes the file" );
        }
    }
};

# A dangling link has nothing to read, so it is skipped, not searched and
# not an error. Laid out in a temp dir:
#
#   lib/Code.pm   holds File::Temp
#   lib/Gone.pm   a link to a file that doesn't exist
#
# Skipped where symbolic links can't be made.
subtest 'code_audit_ok(paths => ?, ...) skips a dangling link' => sub {
    plan tests => 2;

    my $temp     = Path::Tiny->tempdir;
    my $temp_dir = $temp->realpath;

    $temp_dir->child('lib/Code.pm')->touchpath->spew_raw("use File::Temp;\n");

    my $is_link_made = eval { symlink 'Missing.pm', $temp_dir->child('lib/Gone.pm') };

SKIP: {
        if ( !$is_link_made ) {
            skip 'symbolic links cannot be made here', 2;
        }

        my ( undef, $result ) = run_tests(
            sub {
                code_audit_ok(
                    root    => $temp_dir,
                    pattern => $file_temp,
                    paths   => 'lib',
                );
            }
        );

        ok( !$result->{ok}, 'a dangling link: fails' );

        my @listed = files_listed_in_diag( $result->{diag} );
        is_deeply( \@listed, ['lib/Code.pm'], 'a dangling link: lists the files searched' );
    }
};
