package TestDenied;
use strict;
use warnings;

# Scenes for the read-only-clone tests (k333, parts B, C and E): a bare
# origin, one clone with an initialised and published board, and the knobs to
# make the origin refuse writes (chmod) or the push URL unreachable (a closed
# local port), plus a GIT_TRACE file that logs every git command so "no push
# was attempted" is a count, not a guess.
#
# Everything lives in temporary directories, HOME included; nothing here
# touches the developer's board or configuration.
#
# run() goes through TestKarr's in-process runner, which captures at descriptor
# level, so the git child whose stderr karr classifies a denial from writes into
# the capture as it does under a real process (k335, k349). run_subproc() starts
# a real bin/karr, for the scenes that need one: code injected through PERL5OPT,
# or a property of the process itself (k402). KARR_TEST_SUBPROC=1 makes both
# subprocesses.
#
# new_scene moves HOME for karr's git children; in-process libgit2 keeps the
# search path it took at load time, as in every other in-process test.

use Exporter ();
use Cwd ();
use File::Find ();
use File::Temp qw( tempdir );
use JSON::MaybeXS ();
use Path::Tiny qw( path );
use TestKarr qw( run_karr run_karr_subproc );
use TestShell ();
use Test::More ();

# k358: the scenes are set up with sh command lines; with no POSIX shell on the
# machine (MSWin32 without Git for Windows' sh.exe) there is nothing to run
# them with. Say so when a test file loads this module.
sub import {
    Test::More::plan( skip_all => 'needs a POSIX shell for the scene setup' )
        unless TestShell::have_sh();
    goto &Exporter::import;
}

our @EXPORT_OK = qw(
    new_scene run run_subproc deny allow pushes pushes_in reset_log refs_dump karr_config
    add_mirror origin_has_refs can_deny closed_port_url lines_matching
);

my @SCENES;

# Permissions must come back before File::Temp removes the directories; this
# END block is compiled after File::Temp's, so it runs first.
END { allow($_) for @SCENES }

# Whether a bare repository can be made unwritable for this user: not as root,
# which ignores the mode bits, and not on MSWin32, where the read-only
# attribute does not stop git from creating and renaming files in a directory.
sub can_deny { return $^O ne 'MSWin32' && $> != 0 }

# The pristine origin.git, clone and HOME per seed count, built once per
# process and copied for every scene (k402); no test ever sees the template
# itself. MSWin32 has no cp and builds every scene afresh. The scenes of one
# file therefore share their board-id and the seed cards' timestamps.
my %TEMPLATE;

# new_scene( seed => N ): origin.git (bare), clone a/ with a board that is on
# the origin, N seed cards (default 0) published too. GIT_TRACE points at the
# scene's log from here on, for this process and every karr child.
#
# The log is git's own trace, not a stand-in `git` first on PATH (k361): Perl's
# Win32 spawn looks for a git.exe on PATH and does not start a git.cmd lying in
# front of it, so a shim there saw no call at all; GIT_TRACE is read by the
# real git on every platform, whichever way karr started it.
sub new_scene {
    my (%opt) = @_;
    die 'no git binary on PATH' unless TestShell::find_exe('git');
    my $seed = $opt{seed} // 0;
    my $s    = _paths( tempdir( CLEANUP => 1 ) );

    my $template = $^O eq 'MSWin32' ? undef : ( $TEMPLATE{$seed} //= _template($seed) );

    # No HOME config of the developer, no prompt a credential helper could open.
    $ENV{HOME}                = "$s->{work}/home";
    $ENV{GIT_TERMINAL_PROMPT} = 0;

    if ($template) {
        for my $part (qw( origin.git a home )) {
            system( 'cp', '-Rp', "$template/$part", "$s->{work}/$part" ) == 0
                or die "copy the scene template: $part";
        }
        # Before GIT_TRACE is set: the log starts with what the test does.
        delete local $ENV{GIT_TRACE};
        system( 'git', '-C', $s->{clone}, 'config', 'remote.origin.url', $s->{origin} ) == 0
            or die 'git config remote.origin.url';
    }

    $ENV{GIT_TRACE} = $s->{log}->stringify;
    _build_scene( $s, $seed ) unless $template;

    push @SCENES, $s;
    return $s;
}

sub _paths {
    my ($work) = @_;
    return {
        work   => $work,
        origin => "$work/origin.git",
        clone  => "$work/a",
        log    => path("$work/git-calls.log"),
    };
}

# A scene directory nobody but new_scene's copy ever reads.
sub _template {
    my ($seed) = @_;
    my $t = _paths( tempdir( CLEANUP => 1 ) );
    local $ENV{HOME}                = "$t->{work}/home";
    local $ENV{GIT_TERMINAL_PROMPT} = 0;
    local $ENV{GIT_TRACE};
    delete $ENV{GIT_TRACE};
    _build_scene( $t, $seed );
    return $t->{work};
}

sub _build_scene {
    my ( $s, $seed ) = @_;
    mkdir "$s->{work}/home";

    system( 'git', 'init', '-q', '--bare', $s->{origin} ) == 0 or die 'git init --bare';
    system("git clone -q '$s->{origin}' '$s->{clone}' 2>/dev/null");
    system( 'git', '-C', $s->{clone}, 'config', 'user.email', 'a@karr.test' );
    system( 'git', '-C', $s->{clone}, 'config', 'user.name',  'agent-a' );

    run( $s, 'init' )->{exit} == 0 or die 'karr init failed';
    for my $n ( 1 .. $seed ) {
        run( $s, 'create', "seed $n" )->{exit} == 0 or die 'seed create failed';
    }
    # init pushes nothing; put the board on the origin so that what follows is
    # a change against a published board, not against an empty remote.
    run( $s, 'sync' )->{exit} == 0 or die 'karr sync failed';
    return;
}

sub run {
    my ( $s, @argv ) = @_;
    return run_karr( $s->{clone}, @argv );
}

sub run_subproc {
    my ( $s, @argv ) = @_;
    return run_karr_subproc( $s->{clone}, @argv );
}

# chmod -R a-w / u+w, without a chmod program (there is none on MSWin32).
sub _chmod_tree {
    my ( $dir, $clear, $set ) = @_;
    File::Find::finddepth(
        { no_chdir => 1, wanted => sub {
            my $mode = ( stat $File::Find::name )[2];
            return unless defined $mode;
            chmod( ( ( $mode & 07777 ) & ~$clear ) | $set, $File::Find::name );
        } },
        $dir,
    );
    return;
}

sub deny { my ($s) = @_; _chmod_tree( $s->{origin}, 0222, 0 ); return }
sub allow {
    my ($s) = @_;
    for my $dir ( grep { defined && -d } $s->{origin}, $s->{mirror} ) {
        _chmod_tree( $dir, 0, 0200 );
    }
    return;
}

# A writable second bare repository holding exactly what the origin holds now:
# the "writable remote" a denied clone is pointed at with set-url --push. Make
# it BEFORE the clone changes anything, so both stand at the same board state.
sub add_mirror {
    my ($s) = @_;
    $s->{mirror} = "$s->{work}/mirror.git";
    system( 'git', 'clone', '-q', '--mirror', $s->{origin}, $s->{mirror} ) == 0
        or die 'git clone --mirror';
    return $s->{mirror};
}

# A push URL nothing listens on: the board pulls fine from `url`, and a push
# is refused with a connection error.
sub closed_port_url { return 'http://127.0.0.1:1/x.git' }

# Number of `git push` invocations since reset_log: the trace names every
# built-in git command it starts ("trace: built-in: git push --porcelain ..."),
# global options such as -C already stripped; git before the trace format change
# (2.11 and older) quotes each argument: "git 'push' '--porcelain' ...". The receive-pack a local push
# starts is another command and does not match.
sub pushes {
    my ($s) = @_;
    return pushes_in( $s->{log} );
}
sub pushes_in {
    my ($log) = @_;
    return 0 unless $log->exists;
    return scalar grep { /\btrace: built-in: git '?push'?(?:\s|$)/ } $log->lines_raw;
}
sub reset_log { $_[0]{log}->remove; return }

# The board's refs and their values, byte for byte. $repo is a directory;
# @patterns default to the board and the foundation namespace.
sub refs_dump {
    my ( $repo, @patterns ) = @_;
    @patterns = ( 'refs/karr', 'refs/karr-foundation' ) unless @patterns;
    my $out = `git -C '$repo' for-each-ref --format='%(refname) %(objectname)' @patterns`;
    return $out;
}

# The karr.* keys of the clone's git config, as a hash (keys lower-cased by git).
sub karr_config {
    my ($s) = @_;
    my %c;
    for my $line ( `git -C '$s->{clone}' config --local --get-regexp '^karr\\.'` ) {
        chomp $line;
        my ( $k, $v ) = split / /, $line, 2;
        $c{$k} = $v;
    }
    return \%c;
}

# Whether the origin (or any bare repository) has refs under a prefix.
sub origin_has_refs {
    my ( $repo, $prefix ) = @_;
    my $out = `git -C '$repo' for-each-ref $prefix`;
    return length $out ? 1 : 0;
}

sub lines_matching {
    my ( $text, $re ) = @_;
    return scalar grep { $_ =~ $re } split /\n/, $text;
}

1;
