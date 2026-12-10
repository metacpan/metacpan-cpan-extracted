use strict;
use warnings;

use Test::Tester tests => 2;

use Carp qw(confess);
use FindBin    ();
use Path::Tiny ();
use Test::More;

use Test::CodeAudit;

use lib "$FindBin::Bin/lib";
use Local::Diag qw(files_listed_in_diag);

# Files and dirs named in skip_named are skipped wherever they turn up below
# a searched dir, but searched when named in paths itself. Build output
# can't be committed, so the tree is laid out in a temp dir, every file
# holding the banned word:
#
#   lib/Code.pm              code, always searched
#   blib/lib/Code.pm         a build dir, at the top
#   lib/Dist/blib/Copy.pm    a build dir, nested, as in a monorepo
#   Makefile                 a build file, at the top
#   lib/Dist/Makefile        a build file, nested
#
# A failing audit lists the files searched, relative to the temp dir.

my $temp     = Path::Tiny->tempdir;
my $temp_dir = $temp->realpath;

for my $file (qw(lib/Code.pm blib/lib/Code.pm lib/Dist/blib/Copy.pm Makefile lib/Dist/Makefile)) {
    write_file($file);
}

# Call code_audit_ok on temp tree with args, banning FORBIDDEN. Fails,
# listing expected_files.
sub code_audit_ok_skip_named {
    my %args = @_;

    my $test_name      = delete $args{test_name}      or confess 'test_name is required';
    my $args           = delete $args{args}           or confess 'args is required';
    my $expected_files = delete $args{expected_files} or confess 'expected_files is required';

    confess "Unrecognized parameters: @{[ keys %args ]}" if keys %args;

    my ( undef, $result ) = run_tests( sub { code_audit_ok( root => $temp_dir, pattern => qr/FORBIDDEN/, @$args ) } );

    ok( !$result->{ok}, "$test_name: fails" );

    my @listed = files_listed_in_diag( $result->{diag} );
    is_deeply( \@listed, $expected_files, "$test_name: lists the files searched" );

    return;
}

subtest 'code_audit_ok(skip_named => ?, ...) skips files and dirs with those names below paths' => sub {
    my @cases = (
        {   test_name      => 'none named: every file',
            args           => [ paths => '.' ],
            expected_files => [qw(Makefile blib/lib/Code.pm lib/Code.pm lib/Dist/Makefile lib/Dist/blib/Copy.pm)],
        },
        {   test_name      => 'dirs and files, at the top and nested',
            args           => [ paths => '.', skip_named => [qw(blib Makefile)] ],
            expected_files => ['lib/Code.pm'],
        },
        {   test_name      => 'nested under a given dir',
            args           => [ paths => 'lib', skip_named => [qw(blib Makefile)] ],
            expected_files => ['lib/Code.pm'],
        },
        {   test_name      => 'a name nothing has',
            args           => [ paths => 'lib', skip_named => ['_build'] ],
            expected_files => [qw(lib/Code.pm lib/Dist/Makefile lib/Dist/blib/Copy.pm)],
        },
    );

    plan tests => 2 * @cases;

    code_audit_ok_skip_named(%$_) for @cases;
};

subtest 'code_audit_ok(skip_named => ?, ...) searches a file or dir with the name named in paths' => sub {
    my @cases = (
        {   test_name      => 'a dir at the top',
            args           => [ paths => 'blib', skip_named => ['blib'] ],
            expected_files => ['blib/lib/Code.pm'],
        },
        {   test_name      => 'a nested dir',
            args           => [ paths => 'lib/Dist/blib', skip_named => ['blib'] ],
            expected_files => ['lib/Dist/blib/Copy.pm'],
        },
        {   test_name      => 'a file at the top',
            args           => [ paths => 'Makefile', skip_named => ['Makefile'] ],
            expected_files => ['Makefile'],
        },
        {   test_name      => 'a nested file',
            args           => [ paths => 'lib/Dist/Makefile', skip_named => ['Makefile'] ],
            expected_files => ['lib/Dist/Makefile'],
        },
    );

    plan tests => 2 * @cases;

    code_audit_ok_skip_named(%$_) for @cases;
};

sub write_file {
    my ($relative) = @_;
    $temp_dir->child($relative)->touchpath->spew_raw("FORBIDDEN\n");
    return;
}
