use strict;
use warnings;

use Test::Tester tests => 4;

use Carp qw(confess);
use FindBin ();
use Path::Tiny qw(path);
use Test::More;

use Test::CodeAudit;

use lib "$FindBin::Bin/lib";
use Local::Diag qw(files_listed_in_diag);

# Which files audit searches: paths, extensions, exclusions.
#
# Fixture tree, t/fixtures/repo:
#   bin/README  bin/tool.pl  docs/guide.md
#   lib/Clean.pm  lib/Dirty.pm  lib/Legacy/Old.pm  lib/Notes.txt
#
# All but docs/guide.md and lib/Clean.pm mention File::Temp: failing audit
# lists files searched, minus those two. Searching none of them passes.

my $fixture_repo = path($FindBin::Bin)->child('fixtures/repo')->realpath;
my $file_temp    = qr/File::Temp/;

# Call code_audit_ok on fixture tree with args, looking for File::Temp.
# expected_diag: fails with exactly that diag. expected_files: lists those
# files; fails, or passes if none.
sub code_audit_ok_file_filters {
    my %args = @_;

    my $test_name      = delete $args{test_name} or confess 'test_name is required';
    my $args           = delete $args{args}      or confess 'args is required';
    my $expected_diag  = delete $args{expected_diag};
    my $expected_files = delete $args{expected_files};

    confess "Unrecognized parameters: @{[ keys %args ]}" if keys %args;

    my ( undef, $result ) = run_tests( sub { code_audit_ok( root => $fixture_repo, pattern => $file_temp, @$args ) } );

    my $expected_outcome = ( defined $expected_diag || @$expected_files ) ? 'fails'  : 'passes';
    my $outcome          = $result->{ok}                                  ? 'passes' : 'fails';
    is( $outcome, $expected_outcome, "$test_name: $expected_outcome" );

    if ( defined $expected_diag ) {
        is( $result->{diag}, $expected_diag, "$test_name: says why" );
    } else {
        my @listed = files_listed_in_diag( $result->{diag} );
        is_deeply( \@listed, $expected_files, "$test_name: lists the files searched" );
    }

    return;
}

subtest 'code_audit_ok(paths => ?, ...)' => sub {
    my @cases = (
        {   test_name      => 'every file by default',
            args           => [ paths => 'lib' ],
            expected_files => [ 'lib/Dirty.pm', 'lib/Legacy/Old.pm', 'lib/Notes.txt' ],
        },
        {   test_name     => 'the count covers every file searched',
            args          => [ paths => 'lib' ],
            expected_diag => join( "\n",
                "  3 of 4 files in lib match ${\ qr/File::Temp/ }:",
                ( map {"    $_"} qw(lib/Dirty.pm:2 lib/Legacy/Old.pm:2 lib/Notes.txt:1) ), '' ),
        },
        {   test_name      => 'several directories, sorted together',
            args           => [ paths => [ 'lib', 'bin' ], include_exts => [qw(pm pl)] ],
            expected_files => [ 'bin/tool.pl', 'lib/Dirty.pm', 'lib/Legacy/Old.pm' ],
        },
        {   test_name      => 'overlapping directories list a file once',
            args           => [ paths => [ 'lib', 'lib/Legacy' ] ],
            expected_files => [ 'lib/Dirty.pm', 'lib/Legacy/Old.pm', 'lib/Notes.txt' ],
        },
        {   test_name      => 'an absolute directory is listed relative to the root',
            args           => [ paths => $fixture_repo->child('bin') ],
            expected_files => [ 'bin/README', 'bin/tool.pl' ],
        },
        {   test_name => 'path objects that stringify',
            args      => [
                paths         => path('lib'),
                include_exts  => ['pm'],
                exclude_paths => [ path('lib/Legacy') ],
            ],
            expected_files => ['lib/Dirty.pm'],
        },
        {   test_name      => 'a file',
            args           => [ paths => 'lib/Dirty.pm' ],
            expected_files => ['lib/Dirty.pm'],
        },
        {   test_name      => 'a file and a directory, sorted together',
            args           => [ paths => [ 'lib', 'bin/tool.pl' ] ],
            expected_files => [ 'bin/tool.pl', 'lib/Dirty.pm', 'lib/Legacy/Old.pm', 'lib/Notes.txt' ],
        },
        {   test_name      => 'a file also under a given directory is listed once',
            args           => [ paths => [ 'lib', 'lib/Dirty.pm' ] ],
            expected_files => [ 'lib/Dirty.pm', 'lib/Legacy/Old.pm', 'lib/Notes.txt' ],
        },
    );

    plan tests => 2 * @cases;

    code_audit_ok_file_filters(%$_) for @cases;
};

subtest 'code_audit_ok(include_exts => ?, exclude_exts => ?, ...)' => sub {
    my @cases = (
        {   test_name      => 'include_exts',
            args           => [ paths => 'lib', include_exts => ['pm'] ],
            expected_files => [ 'lib/Dirty.pm', 'lib/Legacy/Old.pm' ],
        },
        {   test_name      => 'include_exts with a leading dot',
            args           => [ paths => 'lib', include_exts => ['.pm'] ],
            expected_files => [ 'lib/Dirty.pm', 'lib/Legacy/Old.pm' ],
        },
        {   test_name      => 'exclude_exts',
            args           => [ paths => 'lib', exclude_exts => ['txt'] ],
            expected_files => [ 'lib/Dirty.pm', 'lib/Legacy/Old.pm' ],
        },
        {   test_name      => 'include_exts skips files without an extension',
            args           => [ paths => 'bin', include_exts => ['pl'] ],
            expected_files => ['bin/tool.pl'],
        },
        {   test_name      => 'exclude_exts keeps files without an extension',
            args           => [ paths => 'bin', exclude_exts => ['pl'] ],
            expected_files => ['bin/README'],
        },
        {   test_name      => 'include_exts with the empty string: files without an extension',
            args           => [ paths => 'bin', include_exts => [''] ],
            expected_files => ['bin/README'],
        },
        {   test_name      => 'include_exts with the empty string and an extension',
            args           => [ paths => [ 'lib', 'bin' ], include_exts => [ 'pm', '' ] ],
            expected_files => [ 'bin/README', 'lib/Dirty.pm', 'lib/Legacy/Old.pm' ],
        },
        {   test_name      => 'exclude_exts with the empty string skips files without an extension',
            args           => [ paths => 'bin', exclude_exts => [''] ],
            expected_files => ['bin/tool.pl'],
        },
        {   test_name      => 'no files left after filtering',
            args           => [ paths => 'docs', include_exts => ['pm'] ],
            expected_files => [],
        },
        {   test_name      => 'include_exts leaves in a file named in paths',
            args           => [ paths => [ 'lib', 'bin/README' ], include_exts => ['pm'] ],
            expected_files => [ 'bin/README', 'lib/Dirty.pm', 'lib/Legacy/Old.pm' ],
        },
        {   test_name      => 'exclude_exts leaves in a file named in paths',
            args           => [ paths => [ 'lib', 'lib/Notes.txt' ], exclude_exts => ['txt'] ],
            expected_files => [ 'lib/Dirty.pm', 'lib/Legacy/Old.pm', 'lib/Notes.txt' ],
        },
    );

    plan tests => 2 * @cases;

    code_audit_ok_file_filters(%$_) for @cases;
};

# A dotfile's name is not its extension: it has none. Laid out in a temp
# dir, each file holding File::Temp:
#
#   bin/.toolrc   dotfile: no extension
#   bin/deploy    no extension
#   bin/tool.pl   extension pl
subtest 'code_audit_ok(include_exts => ?, ...) with a dotfile' => sub {
    my $temp     = Path::Tiny->tempdir;
    my $temp_dir = $temp->realpath;

    for my $file (qw(bin/.toolrc bin/deploy bin/tool.pl)) {
        $temp_dir->child($file)->touchpath->spew_raw("use File::Temp;\n");
    }

    my @cases = (
        {   test_name      => 'a dotfile has no extension',
            include_exts   => [''],
            expected_files => [ 'bin/.toolrc', 'bin/deploy' ],
        },
        {   test_name      => "a dotfile's name is not its extension",
            include_exts   => ['toolrc'],
            expected_files => [],
        },
    );

    plan tests => 2 * @cases;

    for my $case (@cases) {
        my $test_name      = delete $case->{test_name}      or confess 'test_name is required';
        my $include_exts   = delete $case->{include_exts}   or confess 'include_exts is required';
        my $expected_files = delete $case->{expected_files} or confess 'expected_files is required';

        confess "Unrecognized keys: @{[ keys %$case ]}" if keys %$case;

        my ( undef, $result ) = run_tests(
            sub {
                code_audit_ok(
                    root         => $temp_dir,
                    pattern      => $file_temp,
                    paths        => 'bin',
                    include_exts => $include_exts,
                );
            }
        );

        my $expected_outcome = @$expected_files ? 'fails'  : 'passes';
        my $outcome          = $result->{ok}    ? 'passes' : 'fails';
        is( $outcome, $expected_outcome, "$test_name: $expected_outcome" );

        my @listed = files_listed_in_diag( $result->{diag} );
        is_deeply( \@listed, $expected_files, "$test_name: lists the files searched" );
    }
};

subtest 'code_audit_ok(exclude_paths => ?, ...)' => sub {
    my @cases = (
        {   test_name      => 'a directory',
            args           => [ paths => 'lib', exclude_paths => ['lib/Legacy'] ],
            expected_files => [ 'lib/Dirty.pm', 'lib/Notes.txt' ],
        },
        {   test_name      => 'a file',
            args           => [ paths => 'lib', exclude_paths => ['lib/Dirty.pm'] ],
            expected_files => [ 'lib/Legacy/Old.pm', 'lib/Notes.txt' ],
        },
        {   test_name      => 'an absolute directory',
            args           => [ paths => 'lib', exclude_paths => [ $fixture_repo->child('lib/Legacy') ] ],
            expected_files => [ 'lib/Dirty.pm', 'lib/Notes.txt' ],
        },
        {   test_name      => 'the whole directory',
            args           => [ paths => 'lib', exclude_paths => ['lib'] ],
            expected_files => [],
        },
        {   test_name      => 'a file named in paths',
            args           => [ paths => [ 'lib/Dirty.pm', 'bin/tool.pl' ], exclude_paths => ['lib/Dirty.pm'] ],
            expected_files => ['bin/tool.pl'],
        },
    );

    plan tests => 2 * @cases;

    code_audit_ok_file_filters(%$_) for @cases;
};
