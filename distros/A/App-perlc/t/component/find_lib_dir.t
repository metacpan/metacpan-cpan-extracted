#!/usr/bin/env perl

use strict;
use warnings;

use Test2::V0;

use FindBin qw($Bin);
use lib "$Bin/../lib", "$Bin/../../lib";

use App::perlc::CLI;
use App::perlc::Path qw(path);

use Local::NamedArgs;
use Local::PerlcTest qw(has_git make_git_repo new_perlc temp_dir);

skip_all 'git is not available' if !has_git();

plan 6;

# Finding the lib dir by walking up from cwd, without --lib

my @cases = (
    {   name  => 'the lib directory holding the modules',
        files => {
            'lib/Foo.pm'           => module('Foo'),
            'lib/Foo/Bar.pm'       => module('Foo::Bar'),
            'lib/Foo/Baz.pm'       => module('Foo::Baz'),
            'Makefile.PL'          => "1;\n",
            't/foo.t'              => "1;\n",
            't/lib/Helper.pm'      => module('Helper'),
            't/lib/Helper/A.pm'    => module('Helper::A'),
            't/lib/Helper/B.pm'    => module('Helper::B'),
            't/lib/Helper/C.pm'    => module('Helper::C'),
            'xt/lib/Author.pm'     => module('Author'),
            'inc/Module/Inst.pm'   => module('Module::Inst'),
            'eg/lib/Example.pm'    => module('Example'),
            'examples/Sample.pm'   => module('Sample'),
            'blib/lib/Foo.pm'      => module('Foo'),
            'local/lib/perl5/X.pm' => module('X'),
        },
        from     => 'lib/Foo',
        expected => [ '.', 'lib' ],
    },
    {   name  => 'a lib directory nested in the git repository',
        files => {
            'perl/lib/Foo/Bar.pm' => module('Foo::Bar'),
            'perl/lib/Foo.pm'     => module('Foo'),
        },
        from     => '.',
        expected => [ '.', 'perl/lib' ],
    },
    {   name  => 'the git root as the lib directory',
        files => {
            'Foo.pm'     => module('Foo'),
            'Foo/Bar.pm' => module('Foo::Bar'),
        },
        from     => 'Foo',
        expected => [ '.', '.' ],
    },
    {   name  => 'a t directory within the package path is kept',
        files => {
            'lib/App/t/Foo.pm' => module('App::t::Foo'),
            'lib/App.pm'       => module('App'),
        },
        from     => '.',
        expected => [ '.', 'lib' ],
    },
    {   name  => 'the package matching the path, past others in the file',
        files => {
            'lib/Foo.pm' => "=head1 SYNOPSIS\n\n    package Other::Thing;\n\n=cut\n\npackage Foo::Helper;\n\npackage Foo;\n1;\n",
            'lib/Bar.pm' => module('Bar'),
        },
        from     => '.',
        expected => [ '.', 'lib' ],
    },
    {   name  => 'a majority wins over a stray module',
        files => {
            'lib/A.pm'      => module('A'),
            'lib/B.pm'      => module('B'),
            'bin/Helper.pm' => module('Helper'),
        },
        from     => 'bin',
        expected => [ '.', 'lib' ],
    },
    {   name  => 'modules whose package does not match the path are not counted',
        files => {
            'lib/A.pm'   => module('A'),
            'other/B.pm' => module('Not::B'),
            'other/C.pm' => "1;\n",
        },
        from     => '.',
        expected => [ '.', 'lib' ],
    },
    {   name  => 'without a majority, every lib directory, sorted',
        files => {
            'a/lib/A.pm'  => module('A'),
            'b/lib/B.pm'  => module('B'),
            'b/lib/B2.pm' => module('B2'),
            'c/lib/C.pm'  => module('C'),
        },
        from     => 'a/lib',
        expected => [ '.', 'a/lib', 'b/lib', 'c/lib' ],
    },
    {   name     => 'no modules',
        files    => { 'README' => "Not perl\n" },
        from     => '.',
        expected => ['.'],
    },
    {   name  => 'a .perlcrc closer than the .git',
        files => {
            'lib/.perlcrc'   => '',
            'lib/Foo.pm'     => module('Foo'),
            'other/lib/A.pm' => module('A'),
            'other/lib/B.pm' => module('B'),
        },
        from     => 'lib',
        expected => [ undef, 'lib' ],
    },
    {   name  => 'a .perlcrc at the git root, over the lib directory holding the modules',
        files => {
            '.perlcrc' => '',
            'lib/A.pm' => module('A'),
            'lib/B.pm' => module('B'),
        },
        from     => 'lib',
        expected => [ undef, '.' ],
    },
    {   name  => 'a .perlcrc in a child of the git root, over one at the root',
        files => {
            '.perlcrc'     => '',
            'lib/.perlcrc' => '',
            'Foo.pm'       => module('Foo'),
        },
        from     => '.',
        expected => [ undef, 'lib' ],
    },

    # Too deep for the search to find their .perlcrc: only git's modules lead to them
    {   name  => 'a deep .perlcrc, without a majority',
        files => {
            'a/x/lib/.perlcrc' => '',
            'a/x/lib/A.pm'     => module('A'),
            'b/y/lib/B.pm'     => module('B'),
        },
        from     => '.',
        expected => [ '.', 'a/x/lib' ],
    },
    {   name  => 'a deep .perlcrc, over a majority elsewhere',
        files => {
            'a/x/lib/.perlcrc' => '',
            'a/x/lib/A.pm'     => module('A'),
            'b/y/lib/B.pm'     => module('B'),
            'b/y/lib/B2.pm'    => module('B2'),
        },
        from     => '.',
        expected => [ '.', 'a/x/lib' ],
    },
    {   name  => 'several deep .perlcrc files, sorted',
        files => {
            'a/x/lib/.perlcrc' => '',
            'a/x/lib/A.pm'     => module('A'),
            'b/y/lib/B.pm'     => module('B'),
            'c/z/lib/.perlcrc' => '',
            'c/z/lib/C.pm'     => module('C'),
            'c/z/lib/C2.pm'    => module('C2'),
        },
        from     => '.',
        expected => [ '.', 'a/x/lib', 'c/z/lib' ],
    },
    {   name  => 'a deep .perlcrc in a test directory is not used',
        files => {
            'a/x/lib/A.pm'       => module('A'),
            'a/x/t/lib/.perlcrc' => '',
            'a/x/t/lib/T.pm'     => module('T'),
        },
        from     => '.',
        expected => [ '.', 'a/x/lib' ],
    },
);

subtest 'lib directories found from the cwd' => sub {
    plan scalar @cases;

    for my $case (@cases) {
        my $args     = Local::NamedArgs->new(%$case);
        my $name     = $args->get_r('name');
        my $files    = $args->get_r('files');
        my $from     = $args->get_r('from');
        my $expected = $args->get_r('expected');

        $args->done;

        subtest $name => sub {
            plan 1;

            my $repo = make_git_repo($files);

            my ( $git_root, @lib_dirs ) = @$expected;

            is( search( $repo->child($from) ),
                [ ( defined $git_root ? real( $repo->child($git_root) ) : undef ), real( map { $repo->child($_) } @lib_dirs ) ],
                "found from $from",
              );
        };
    }
};

subtest 'untracked modules are not counted' => sub {
    plan 1;

    my $repo = make_git_repo( { 'lib/Foo.pm' => module('Foo') } );

    for my $file (qw(A.pm B.pm C.pm)) {
        ( my $pkg = $file ) =~ s/\.pm\z//;
        $repo->child( 'scratch', 'lib', $file )->touchpath->spew_utf8( module($pkg) );
    }

    is( search($repo), [ real( $repo, $repo->child('lib') ) ], 'only the tracked lib directory' );
};

subtest 'a .git file, as in a worktree or submodule' => sub {
    plan 2;

    my $repo = make_git_repo( files => { 'lib/Foo.pm' => module('Foo') }, separate_git_dir => 1 );

    ok( -f $repo->child('.git'), 'the .git is a file' );
    is( search( $repo->child('lib') ), [ real( $repo, $repo->child('lib') ) ], 'is the git root' );
};

subtest 'a .perlcrc above the git root is not reached' => sub {
    plan 1;

    my $outer = temp_dir('outer');
    $outer->child( 'other', '.perlcrc' )->touchpath;

    my $repo  = make_git_repo( { 'README' => "Not perl\n" } );
    my $inner = $outer->child('repo');
    $repo->move($inner);

    is( search($inner), [ real($inner) ], 'stops at the git root with nothing found' );
};

# As / under Termux on Android (#475)
subtest 'a directory above the cwd that perlc cannot read' => sub {
    my $outer = temp_dir('outer');
    $outer->child( 'lib', '.perlcrc' )->touchpath;

    my $unreadable = $outer->child('unreadable');
    my $cwd        = $unreadable->child('cwd')->mkdir;

    $unreadable->chmod(0100);

    if ( opendir my $dh, $unreadable ) {
        $unreadable->chmod(0700);
        skip_all 'this user can read a directory without read permission, as root can';
    }

    plan 1;

    my $found = eval { search($cwd) };
    my $error = $@;

    $unreadable->chmod(0700);    # For temp_dir to remove, or keep

    die $error if $error;

    is( $found, [ undef, real( $outer->child('lib') ) ], 'walks on past it' );
};

# So perlc catches it, and only it, to show the usage
subtest 'a --lib that does not exist throws App::perlc::UsageError' => sub {
    plan 2;

    my $missing = temp_dir('missing')->child('lib');

    my $perlc = new_perlc(undef);
    $perlc->cli_initial( App::perlc::CLI->new_from_argv( argv => [ '--lib', "$missing" ] ) );

    my $error = dies { $perlc->find_lib_dir };

    isa_ok( $error, ['App::perlc::UsageError'], 'the error' );
    is( $error->message, "The --lib $missing does not exist", 'with the message' );
};

# Source of a module declaring package $pkg
sub module {
    my $pkg = shift;

    return "package $pkg;\n1;\n";
}

# Git root and lib dirs found from $dir, as realpath strings, so a tempdir under a
# symlink, as on macOS, compares equal
sub search {
    my $dir = shift;

    my ( $git_root, @lib_dirs ) = new_perlc(undef)->search_cwd($dir);

    my @found = map { defined $_ ? path($_)->realpath->stringify : undef } $git_root, @lib_dirs;

    return \@found;
}

# Each of @paths as a realpath string
sub real {
    my @paths = @_;

    my @real_paths = map { path($_)->realpath->stringify } @paths;

    return @real_paths;
}
