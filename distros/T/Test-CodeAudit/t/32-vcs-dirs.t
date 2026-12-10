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

# Version control is skipped wherever it turns up below a searched dir, but
# searched when named in paths itself. A git repo can't hold a .git, so
# the tree is laid out in a temp dir, every file holding the banned word:
#
#   lib/Code.pm                code, always searched
#   <name>/config              for each version-control name, at the top
#   lib/vendor/.git/HEAD       nested, as in a submodule
#   worktree/.git              a .git file, as in worktrees
#
# A failing audit lists the files searched, relative to the temp dir.

my $temp     = Path::Tiny->tempdir;
my $temp_dir = $temp->realpath;

my @vcs_dirs = ( Test::CodeAudit::_VCS_ROOT_MARKERS(), Test::CodeAudit::_VCS_DIRS_IN_EVERY_DIR() );    ## no critic (Subroutines::ProtectPrivateSubs) shared list

for my $file ( 'lib/Code.pm', ( map {"$_/config"} @vcs_dirs ), 'lib/vendor/.git/HEAD', 'worktree/.git' ) {
    write_file($file);
}

# Call code_audit_ok on temp tree with args, banning FORBIDDEN. Fails,
# listing expected_files.
sub code_audit_ok_vcs_dirs {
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

subtest 'code_audit_ok(paths => ?, ...) skips version control below it' => sub {
    my @cases = (
        {   test_name      => 'every kind, at the top, nested, and a .git file',
            args           => [ paths => '.' ],
            expected_files => ['lib/Code.pm'],
        },
        {   test_name      => 'nested under a given dir',
            args           => [ paths => 'lib' ],
            expected_files => ['lib/Code.pm'],
        },
    );

    plan tests => 2 * @cases;

    code_audit_ok_vcs_dirs(%$_) for @cases;
};

subtest 'code_audit_ok(paths => ?, ...) searches version control named in paths' => sub {
    my @cases;

    for my $vcs_dir (@vcs_dirs) {
        push @cases, {    #
            test_name      => $vcs_dir,
            args           => [ paths => $vcs_dir ],
            expected_files => ["$vcs_dir/config"],
        };
    }

    push @cases, {    #
        test_name      => 'a nested .git',
        args           => [ paths => 'lib/vendor/.git' ],
        expected_files => ['lib/vendor/.git/HEAD'],
    };

    push @cases, {    #
        test_name      => 'a .git file',
        args           => [ paths => 'worktree/.git' ],
        expected_files => ['worktree/.git'],
    };

    plan tests => 2 * @cases;

    code_audit_ok_vcs_dirs(%$_) for @cases;
};

sub write_file {
    my ($relative) = @_;
    $temp_dir->child($relative)->touchpath->spew_raw("FORBIDDEN\n");
    return;
}
