#!/usr/bin/env perl

use strict;
use warnings;

use Test2::V0;

plan 5;

use Carp qw(confess);
use Config;
use File::Spec;
use FindBin qw($Bin);
use lib "$Bin/../lib", "$Bin/../../lib";

use App::perlc::Perlcrc;

use Local::PerlcTest qw(
    has_git
    make_git_repo
    new_perlc
    run_perlc_in
    skip_reason_for_perlcrc_in_inc
    temp_dir
);

# Finding the lib dir from @INC: a .perlcrc used only if well formed and saving the
# namespaces observed in its dir.  Each case: dirs as in @INC, given as their
# files.  @INC localized to them, after a dir that does not exist if missing.

my $SAVES_APP_PERLC = "namespaces:\n  - App::perlc\n";

my @cases = (
    {   name                    => 'a .perlcrc saving the namespaces observed is used',
        dirs                    => [ { '.perlcrc' => $SAVES_APP_PERLC, 'App/perlc.pm' => '' } ],
        expected_indexes        => [0],
        ignored_reason_by_index => {},
    },
    {   name                    => 'a directory without a .perlcrc is passed over',
        dirs                    => [ { 'App/perlc.pm' => '' } ],
        expected_indexes        => [],
        ignored_reason_by_index => {},
    },
    {   name                    => 'a .perlcrc saving no namespaces is ignored',
        dirs                    => [ { '.perlcrc' => '', 'App/perlc.pm' => '' } ],
        expected_indexes        => [],
        ignored_reason_by_index => { 0 => 'it saves no namespaces' },
    },
    {   name                       => 'a badly formed .perlcrc is ignored',
        dirs                       => [ { '.perlcrc' => "surprise: {}\n", 'App/perlc.pm' => '' } ],
        expected_indexes           => [],
        unloadable_reason_by_index => { 0 => 'it has unknown fields: surprise' },
    },
    {   name             => 'a .perlcrc in a shared directory is ignored',
        dirs             => [ { '.perlcrc' => $SAVES_APP_PERLC, 'App/perlc.pm' => '', 'Moose.pm' => '', 'Try/Tiny.pm' => '' } ],
        expected_indexes => [],
        ignored_reason_by_index => { 0 => 'it is for App::perlc, but the directory also holds Moose and Try::Tiny' },
    },
    {   name             => 'a .perlcrc in a shared directory is ignored for the others in its namespace, not its own',
        dirs             => [ { '.perlcrc' => $SAVES_APP_PERLC, 'App/perlc.pm' => '', 'App/Ack.pm' => '', 'Moose.pm' => '' } ],
        expected_indexes => [],
        ignored_reason_by_index => { 0 => 'it is for App::perlc, but the directory also holds App::Ack and Moose' },
    },
    {   name             => 'a .perlcrc beside many namespaces names only the first few',
        dirs             => [ { '.perlcrc' => $SAVES_APP_PERLC, 'App/perlc.pm' => '', map { ( "$_.pm" => '' ) } 'A' .. 'G' } ],
        expected_indexes => [],
        ignored_reason_by_index => { 0 => 'it is for App::perlc, but the directory also holds A, B, C, D, E and 2 more' },
    },
    {   name                    => 'a .perlcrc saving a namespace no longer there is ignored',
        dirs                    => [ { '.perlcrc' => "${SAVES_APP_PERLC}  - Old::Gone\n", 'App/perlc.pm' => '' } ],
        expected_indexes        => [],
        ignored_reason_by_index => { 0 => 'it is for App::perlc and Old::Gone, but the directory does not hold Old::Gone' },
    },
    {   name             => 'only the .perlcrc saving the namespaces observed is used',
        dirs             => [ { '.perlcrc' => '', 'Other.pm' => '' }, { '.perlcrc' => $SAVES_APP_PERLC, 'App/perlc.pm' => '' } ],
        expected_indexes => [1],
        ignored_reason_by_index => { 0 => 'it saves no namespaces' },
    },
    {   name                    => 'a directory in @INC that does not exist is passed over',
        dirs                    => [ { '.perlcrc' => $SAVES_APP_PERLC, 'App/perlc.pm' => '' } ],
        missing                 => 1,
        expected_indexes        => [0],
        ignored_reason_by_index => {},
    },
    {   name                    => 'a directory in @INC twice is found once',
        dirs                    => [ { '.perlcrc' => $SAVES_APP_PERLC, 'App/perlc.pm' => '' } ],
        twice                   => 1,
        expected_indexes        => [0],
        ignored_reason_by_index => {},
    },
    {   name                    => 'a lib directory found from the cwd is left out, and not checked',
        dirs                    => [ { '.perlcrc' => "surprise: {}\n", 'App/perlc.pm' => '' } ],
        cwd_lib_dir_indexes     => [0],
        expected_indexes        => [],
        ignored_reason_by_index => {},
    },
);

# Older Perls, such as 5.14, load parts of themselves from @INC on first use (as
# utf8_heavy.pl for a regex on what slurp_utf8 read).  Load a .perlcrc once with
# the real @INC, as each case replaces it.  Not as a cwd lib dir: its .perlcrc
# is never read.  Its warnings, about this machine's @INC, dropped.
{
    local $SIG{__WARN__} = sub { };

    my $dir = make_dir( { '.perlcrc' => $SAVES_APP_PERLC, 'App/perlc.pm' => '' } );

    local @INC = ( @INC, "$dir" );
    new_perlc(undef)->get_inc_lib_dirs;
}

subtest 'lib directories found from @INC' => sub {
    plan scalar @cases;

    for my $case (@cases) {
        my $name                       = delete $case->{name}                       // confess 'name is required';
        my $dir_files                  = delete $case->{dirs}                       // confess 'dirs is required';
        my $expected_indexes           = delete $case->{expected_indexes}           // confess 'expected_indexes is required';
        my $missing                    = delete $case->{missing}                    // 0;
        my $twice                      = delete $case->{twice}                      // 0;
        my $cwd_lib_dir_indexes        = delete $case->{cwd_lib_dir_indexes}        // [];
        my $ignored_reason_by_index    = delete $case->{ignored_reason_by_index}    // {};
        my $unloadable_reason_by_index = delete $case->{unloadable_reason_by_index} // {};

        confess "Unrecognized keys: @{[ keys %$case ]}" if keys %$case;

        subtest $name => sub {
            plan 2;

            my @dirs = map { make_dir($_) } @$dir_files;
            # Missing dir first, so passed over before the others are looked at
            my @inc
                = map {"$_"}
                ( $missing ? $dirs[0]->child('no-such-dir') : (), @dirs, $twice ? $dirs[0]->child( 'App', '..' ) : (), );

            my $perlc = new_perlc(undef);

            my @lib_dirs;
            my $warnings = warnings {
                local @INC = @inc;
                @lib_dirs = $perlc->get_inc_lib_dirs( cwd_lib_dirs => [ @dirs[@$cwd_lib_dir_indexes] ] );
            };

            is( [ map {"$_"} @lib_dirs ], [ map {"$dirs[$_]"} @$expected_indexes ], 'the lib directories found' );
            my @unloadable_warnings
                = map {"Ignoring @{[ $dirs[$_]->child('.perlcrc') ]} in \@INC, as $unloadable_reason_by_index->{$_}.\n"}
                sort { $a <=> $b } keys %$unloadable_reason_by_index;
            my @ignored_warnings = map { ignored_warning( $dirs[$_], $ignored_reason_by_index->{$_} ) }
                sort { $a <=> $b } keys %$ignored_reason_by_index;

            is( $warnings, [ @unloadable_warnings, @ignored_warnings ], 'a warning for each ignored, saying why' );
        };
    }
};

# Lib dir found from cwd gets a note when @INC holds a copy (same namespace), not
# this one.  perlc runs in its own process, so other lib dirs go in its @INC via PERL5LIB.
subtest 'the note that @INC holds a copy' => sub {
    if ( my $skip_reason = skip_reason_for_perlcrc_in_inc() ) {
        skip_all $skip_reason;
    }

    plan 5;

    my $saves_same = "namespaces:\n  - Same\n";

    my $dir = make_dir( { 'lib/.perlcrc' => $saves_same, 'lib/Same.pm' => '' } );
    my $lib = $dir->child('lib')->realpath;

    my @copies    = map { make_dir( { '.perlcrc' => $saves_same, 'Same.pm' => '' } )->realpath } 1 .. 2;
    my $unrelated = make_dir( { '.perlcrc' => "namespaces:\n  - Other\n", 'Other.pm' => '' } )->realpath;

    is( stderr_with_inc( $dir, $copies[0] ),
        inc_note( found_from => 'the cwd', lib => $lib, copies => [ $copies[0] ] ),
        'given when @INC holds a copy, and not this one'
      );
    is( stderr_with_inc( $dir, @copies ),
        inc_note( found_from => 'the cwd', lib => $lib, copies => \@copies ),
        'listing each copy, one per line'
      );
    is( stderr_with_inc( $dir, $unrelated, $copies[0] ),
        inc_note( found_from => 'the cwd', lib => $lib, copies => [ $copies[0] ] ),
        'leaving out a lib directory saving other namespaces'
      );
    is( stderr_with_inc( $dir, $unrelated ), '', 'not when @INC holds no copy' );
    is( stderr_with_inc( $dir, $copies[0], $lib ),
        '', 'not when @INC holds this one, and it is not warned about as an @INC lib directory either' );
};

# Found from git's modules: the note says so, and how to save it, not a separate notice
subtest 'the note that @INC holds a copy, for a lib directory found from git' => sub {
    skip_all 'git is not available' if !has_git();

    if ( my $skip_reason = skip_reason_for_perlcrc_in_inc() ) {
        skip_all $skip_reason;
    }

    plan 1;

    my $repo = make_git_repo( { 'lib/Foo.pm' => "package Foo;\n1;\n" } )->realpath;
    my $copy = make_dir( { '.perlcrc' => "namespaces:\n  - Foo\n", 'Foo.pm' => '' } )->realpath;

    my $lib = $repo->child('lib');

    is( stderr_with_inc( $repo, $copy ),
        inc_note(
            found_from => "the modules in the git repository at $repo",
            lib        => $lib,
            copies     => [$copy],
            to_save    => "To save it, run:\n    perlc config add\n",
        ),
        'one notice, saying how it was found and how to save it'
      );
};

# From a cwd in no git repo (the root dir), perlc tests the one lib dir in @INC, and says so
subtest 'the notice for a lib directory found from @INC' => sub {
    plan 2;

    my $lib_dir = make_dir( { '.perlcrc' => $SAVES_APP_PERLC, 'App/perlc.pm' => '' } );

    my $perlc = new_perlc(undef);
    $perlc->cli_initial( App::perlc::CLI->new_from_argv( argv => [] ) );

    my $cwd = Path::Tiny->cwd;
    chdir File::Spec->rootdir or die "chdir to the root directory: $!";

    my $warnings = warnings {
        local @INC = ("$lib_dir");
        $perlc->find_lib_dir;
    };

    chdir $cwd or die "chdir $cwd: $!";

    is( $warnings,
        ["Using the lib directory $lib_dir from \@INC, as none was found from the cwd.\n\n"],
        'names the lib directory and why'
      );
    is( $perlc->lib_path->stringify, "$lib_dir", 'and tests it' );
};

# Not a usage error, as a badly formed one is: dies, rather than being ignored
subtest 'an unreadable .perlcrc in @INC' => sub {
    my $dir     = make_dir( { '.perlcrc' => $SAVES_APP_PERLC, 'App/perlc.pm' => '' } );
    my $perlcrc = $dir->child('.perlcrc');

    $perlcrc->chmod(0);
    skip_all 'this user can read a file without read permission, as root can' if -r $perlcrc;

    plan 1;

    my $error = dies {
        local @INC = ("$dir");
        new_perlc(undef)->get_inc_lib_dirs;
    };

    isa_ok( $error, ['Path::Tiny::Error'], 'dies with the error reading it' );
};

# Warnings of perlc config list run in $dir, with @inc in front of PERL5LIB
sub stderr_with_inc {
    my ( $dir, @inc ) = @_;

    local $ENV{PERL5LIB} = join $Config{path_sep}, @inc, $ENV{PERL5LIB} || ();

    return run_perlc_in( $dir, qw(config list) )->{stderr};
}

# Whole note for the lib dir in lib, found from found_from: @INC copies aligned under it,
# then to_save if given
sub inc_note {
    my %args = @_;

    my $found_from = delete $args{found_from} // confess 'found_from is required';
    my $lib        = delete $args{lib}        // confess 'lib is required';
    my $copies     = delete $args{copies}     // confess 'copies is required';
    my $to_save    = delete $args{to_save}    // '';

    confess "Unrecognized parameters: @{[ keys %args ]}" if keys %args;

    my $inc_copies = join "\n           ", @$copies;

    my $inc_note
        = "Using the lib directory found from $found_from, not the copy in \@INC:\n"
        . "    cwd:   $lib\n"
        . "    \@INC:  $inc_copies\n"
        . "A module missing from the cwd's copy may load from the one in \@INC.\n"
        . "$to_save\n";

    return $inc_note;
}

# Warning that $dir's .perlcrc is ignored for $difference, saying what to do
sub ignored_warning {
    my ( $dir, $difference ) = @_;

    my $ignored_warning
        = "Ignoring @{[ $dir->child('.perlcrc') ]} in \@INC, as $difference.\n"
        . "If it was installed by mistake with other modules, delete it.\n"
        . "If perlc should check $dir, run perlc config add --lib $dir to update it.\n\n";

    return $ignored_warning;
}

# New dir holding $files, each path mapped to its content
sub make_dir {
    my $files = shift;

    my $dir = temp_dir('inc');

    for my $file ( keys %$files ) {
        $dir->child($file)->touchpath->spew_utf8( $files->{$file} );
    }

    return $dir;
}
