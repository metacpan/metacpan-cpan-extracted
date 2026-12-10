use strict;
use warnings;

use Test::Tester tests => 1;

use Carp qw(confess);
use FindBin    ();
use Path::Tiny ();
use Test::More;

use Test::CodeAudit;

use lib "$FindBin::Bin/lib";
use Local::Diag qw(files_listed_in_diag);

# Binary files are searched like any other, and exclude_exts leaves them out.
# Files are written to a temp dir, each holding FORBIDDEN as ASCII:
#
#   archive.zip   binary: a zip header, NULs, and bytes that aren't UTF-8
#   notes.txt     text
#
# A failing audit says how many files it searched and lists those matching.

my $temp     = Path::Tiny->tempdir;
my $temp_dir = $temp->realpath;

my %contents = (
    'archive.zip' => pack( 'C*', 0x50, 0x4B, 0x03, 0x04, 0, 0 ) . 'FORBIDDEN' . pack( 'C*', 0, 0xFF, 0xFE, 0x80 ),
    'notes.txt'   => "FORBIDDEN\n",
);

for my $file ( sort keys %contents ) {
    $temp_dir->child($file)->spew_raw( $contents{$file} );
}

subtest 'code_audit_ok([binary files], ...)' => sub {
    my @cases = (
        {   test_name         => 'searched by default',
            args              => [],
            expected_searched => 2,
            expected_files    => [qw(archive.zip notes.txt)],
        },
        {   test_name         => 'left out by exclude_exts',
            args              => [ exclude_exts => ['zip'] ],
            expected_searched => 1,
            expected_files    => [qw(notes.txt)],
        },
    );

    plan tests => 2 * @cases;

    # Ban FORBIDDEN in temp dir. Fails, saying it searched expected_searched
    # files and listing expected_files.
    for my $case (@cases) {
        my $test_name         = delete $case->{test_name}         or confess 'test_name is required';
        my $args              = delete $case->{args}              or confess 'args is required';
        my $expected_searched = delete $case->{expected_searched} or confess 'expected_searched is required';
        my $expected_files    = delete $case->{expected_files}    or confess 'expected_files is required';

        confess "Unrecognized keys: @{[ keys %$case ]}" if keys %$case;

        my ( undef, $result )
            = run_tests( sub { code_audit_ok( root => $temp_dir, paths => '.', pattern => qr/FORBIDDEN/, @$args ) } );

        my ($searched) = $result->{diag} =~ /\A \s+ \d+ \s of \s (\d+) \s files?/x;
        is( $searched, $expected_searched, "$test_name: searches $expected_searched files" );

        my @listed = files_listed_in_diag( $result->{diag} );
        is_deeply( \@listed, $expected_files, "$test_name: lists the matching files" );
    }
};
