#!/usr/bin/env perl
use strict;
use warnings;
use Test::More;
use lib 't/lib';
# A t/lib helper before any App::karr module (k402): the guard and the
# retry-pause override only reach code compiled after them.
use TestGit ();

# Portable karr-foundation basics.
#
# One block per former test file (k402), each in a package of its own, with its
# header comment and ticket number. A block leaves %ENV as it found it.

# =========================================================================
# 63-foundation-disable-config.t
# =========================================================================
{
    package K402::T63;
    use Test::More;
    local %ENV = %ENV;

SKIP: {
    skip 'git too old (need >= 2.4 for karr)', 1 if !TestGit::git_at_least( 2, 4 );

use Test::More;
use lib 't/lib';
use TestGit qw( require_git_c );
use File::Temp qw( tempdir );
use YAML::XS qw( Load );

use App::karr::Config;
use App::karr::Git;
use App::karr::BoardStore;

# Ticket #32: board-level disable flag for karr-foundation, stored as
# foundation.enabled (+ foundation.reason) in refs/karr/config. These tests
# cover the Config-layer primitives (foundation_enabled/foundation_reason/
# parse_bool) and the BoardStore round trip that ultimately backs `karr
# disable`/`karr enable`. All Git state lives in throwaway tempdir repos --
# never the developer's real board.

# ---------------------------------------------------------------------------
# Config: default_config carries the enabled-by-default switch
# ---------------------------------------------------------------------------

subtest 'default_config: foundation.enabled defaults to 1' => sub {
  my $d = App::karr::Config->default_config;
  is( ref $d->{foundation}, 'HASH', 'foundation key is a hashref' );
  is( $d->{foundation}{enabled}, 1, 'enabled defaults to 1' );
};

# ---------------------------------------------------------------------------
# Config: foundation_enabled
# ---------------------------------------------------------------------------

subtest 'foundation_enabled: default (code default_config)' => sub {
  my $config = App::karr::Config->from_merged( App::karr::Config->default_config );
  is( $config->foundation_enabled, 1, 'a board that never touched the flag is enabled' );
};

subtest 'foundation_enabled: missing foundation key entirely -> enabled' => sub {
  my $config = App::karr::Config->from_merged( {} );
  is( $config->foundation_enabled, 1, 'no foundation key at all still reads as enabled' );
};

subtest 'foundation_enabled: explicit 0 and 1' => sub {
  my $off = App::karr::Config->from_merged( { foundation => { enabled => 0 } } );
  is( $off->foundation_enabled, 0, 'explicit 0 is disabled' );

  my $on = App::karr::Config->from_merged( { foundation => { enabled => 1 } } );
  is( $on->foundation_enabled, 1, 'explicit 1 is enabled' );
};

# ---------------------------------------------------------------------------
# Config: foundation_reason
# ---------------------------------------------------------------------------

subtest 'foundation_reason' => sub {
  my $none = App::karr::Config->from_merged( App::karr::Config->default_config );
  is( $none->foundation_reason, undef, 'no reason on a board that never disabled' );

  my $with = App::karr::Config->from_merged(
    { foundation => { enabled => 0, reason => 'abandoned driver' } } );
  is( $with->foundation_reason, 'abandoned driver', 'reason text returned verbatim' );

  my $empty = App::karr::Config->from_merged(
    { foundation => { enabled => 0, reason => '' } } );
  is( $empty->foundation_reason, undef, 'an empty-string reason reads back as undef' );
};

# ---------------------------------------------------------------------------
# Config: parse_bool
# ---------------------------------------------------------------------------

subtest 'parse_bool: accepted true/false spellings' => sub {
  for my $true (qw( 1 true TRUE True yes YES on ON )) {
    is( App::karr::Config->parse_bool($true), 1, "'$true' -> 1" );
  }
  for my $false (qw( 0 false FALSE False no NO off OFF )) {
    is( App::karr::Config->parse_bool($false), 0, "'$false' -> 0" );
  }
};

subtest "parse_bool: the footgun case -- 'false' must not be Perl-truthy" => sub {
  my $v = App::karr::Config->parse_bool('false');
  ok( !$v, "parse_bool('false') is falsy in Perl too" );
  is( $v, 0, "parse_bool('false') is the number 0, not just falsy" );
};

subtest 'parse_bool: whitespace is trimmed' => sub {
  is( App::karr::Config->parse_bool('  true  '), 1, 'padded true still parses' );
};

subtest 'parse_bool: garbage dies' => sub {
  for my $bad ( 'maybe', 'yes please', 'nope', '2', '', 'truthy' ) {
    my $lbl = length($bad) ? $bad : '(empty string)';
    eval { App::karr::Config->parse_bool($bad) };
    like( $@, qr/Invalid boolean/, "'$lbl' dies with Invalid boolean" );
  }
};

subtest 'parse_bool: undef dies' => sub {
  eval { App::karr::Config->parse_bool(undef) };
  like( $@, qr/Missing boolean value/, 'undef dies with a distinct message' );
};

# ---------------------------------------------------------------------------
# BoardStore round trip against a real (temporary) git repo
# ---------------------------------------------------------------------------

sub _init_repo {
  my $repo = tempdir( CLEANUP => 1 );
  system( 'git', 'init', '-q', $repo ) == 0 or die 'git init failed';
  system( 'git', '-C', $repo, 'config', 'user.email', 'test@example.com' );
  system( 'git', '-C', $repo, 'config', 'user.name',  'Test User' );
  return $repo;
}

# Writes refs/karr/config the way `karr init` does: effective_config()
# (defaults + a sparse override) run back through save_config()'s diff, so
# the raw ref only ever carries what actually differs from the code default.
sub _init_board {
  my ($store) = @_;
  my $effective = App::karr::Config->effective_config( { version => 1 } );
  $store->save_config($effective);
  return;
}

sub _raw_config_ref {
  my ($git) = @_;
  my $content = $git->read_ref('refs/karr/config');
  return {} unless $content;
  return Load($content);
}

subtest 'freshly initialized board: enabled, and no foundation key in the raw ref' => sub {
  my $repo  = _init_repo();
  my $git   = App::karr::Git->new( dir => $repo );
  my $store = App::karr::BoardStore->new( git => $git );
  _init_board($store);

  ok( $store->foundation_enabled, 'fresh board is enabled' );
  is( $store->foundation_reason, undef, 'fresh board has no reason' );

  my $raw = _raw_config_ref($git);
  ok( !exists $raw->{foundation},
    'the raw refs/karr/config content carries no foundation key at all -- '
    . 'the default is implicit, not written out' );
};

subtest 'set_foundation_enabled(0, reason): disables and persists the reason' => sub {
  my $repo  = _init_repo();
  my $git   = App::karr::Git->new( dir => $repo );
  my $store = App::karr::BoardStore->new( git => $git );
  _init_board($store);

  $store->set_foundation_enabled( 0, 'abandoned driver' );

  is( $store->foundation_enabled, 0, 'store reports disabled' );
  is( $store->foundation_reason, 'abandoned driver', 'store reports the reason' );

  my $raw = _raw_config_ref($git);
  is_deeply(
    $raw->{foundation},
    { enabled => 0, reason => 'abandoned driver' },
    'raw ref content stores enabled=>0 and the reason'
  );
};

subtest 're-enabling drops the reason AND removes the whole foundation key from the sparse overrides' => sub {
  my $repo  = _init_repo();
  my $git   = App::karr::Git->new( dir => $repo );
  my $store = App::karr::BoardStore->new( git => $git );
  _init_board($store);

  $store->set_foundation_enabled( 0, 'abandoned driver' );
  my $raw_disabled = _raw_config_ref($git);
  ok( exists $raw_disabled->{foundation}, 'sanity: foundation key present while disabled' );

  $store->set_foundation_enabled(1);

  is( $store->foundation_enabled, 1, 'store reports enabled again' );
  is( $store->foundation_reason, undef, 'store reports no reason after re-enable' );

  # The interesting assertion: because enabled=>1 (no reason) now matches the
  # code default_config exactly, save_config's defaults-diff must drop the
  # *entire* foundation key back out of the persisted overrides -- not just
  # reset enabled to 1 while leaving an empty {} behind.
  my $raw = _raw_config_ref($git);
  ok( !exists $raw->{foundation},
    'foundation key is gone entirely from the raw ref content after re-enable' );
};

subtest 'disable without a reason (undef) stores no reason key' => sub {
  my $repo  = _init_repo();
  my $git   = App::karr::Git->new( dir => $repo );
  my $store = App::karr::BoardStore->new( git => $git );
  _init_board($store);

  $store->set_foundation_enabled( 0, undef );

  is( $store->foundation_enabled, 0, 'disabled' );
  is( $store->foundation_reason, undef, 'no reason' );

  my $raw = _raw_config_ref($git);
  is_deeply( $raw->{foundation}, { enabled => 0 }, 'raw ref carries only enabled=>0' );
};
}
}

# =========================================================================
# 166-foundation-dedup-repos.t
# =========================================================================
{
    package K402::T166;
    use Test::More;
    local %ENV = %ENV;

SKIP: {
    skip 'git too old (need >= 2.4 for karr)', 1 if !TestGit::git_at_least( 2, 4 );

use Test::More;
use lib q{t/lib};
use TestGit qw( require_git_c );
use Path::Tiny qw( path tempdir );

use App::karr::Foundation;
use App::karr::Git;

# ---------------------------------------------------------------------------
# Helpers (kept small; the existing t/30-* tests carry the heavy lifting)
# ---------------------------------------------------------------------------

sub new_foundation {
  return App::karr::Foundation->new(@_);
}

sub make_git_repo {
  my $dir = tempdir( CLEANUP => 1 );
  system( 'git', '-C', "$dir", 'init', '-q' ) == 0
    or die "git init failed";
  system( 'git', '-C', "$dir", 'config', 'user.email', 'test@example.invalid' ) == 0
    or die "git config email failed";
  system( 'git', '-C', "$dir", 'config', 'user.name', 'Test' ) == 0
    or die "git config name failed";
  return $dir;
}

sub write_karr_file {
  my ( $dir ) = @_;
  $dir->child('.karr')->spew_utf8("command: echo hello\n");
}

sub write_config {
  my ( $dirs, $scan ) = @_;
  my $cfg_dir  = tempdir( CLEANUP => 1 );
  my $cfg_file = $cfg_dir->child('config.yml');
  my $body = '';
  $body .= "dirs:\n" . join( '', map { "  - $_\n" } @$dirs ) if $dirs && @$dirs;
  $body .= "scan:\n" . join( '', map { "  - $_\n" } @$scan ) if $scan && @$scan;
  $cfg_file->spew_utf8($body);
  return ( $cfg_dir, $cfg_file );
}

# ---------------------------------------------------------------------------
# Regression: ticket #166 — a repo reachable through both dirs: and scan:
# must be processed exactly once per tick. Before the fix _discover_repos
# returned the same Path::Tiny twice, so _process_repo ran twice (real money
# for a claude agent, real board churn) and --status printed the board twice.
# ---------------------------------------------------------------------------

subtest '_discover_repos: dirs + scan dedup (#166)' => sub {
  my $parent = tempdir( CLEANUP => 1 );
  my $repo   = $parent->child('b1');
  $repo->mkpath;
  system( 'git', '-C', "$repo", 'init', '-q' );
  system( 'git', '-C', "$repo", 'config', 'user.email', 'test@example.invalid' );
  system( 'git', '-C', "$repo", 'config', 'user.name',  'Test' );
  write_karr_file( $repo );

  my ( $cfg_dir, $cfg ) = write_config( ["$repo"], ["$parent"] );
  my $f = new_foundation( config => "$cfg" );
  my @repos = $f->_discover_repos;
  is scalar @repos, 1, 'repo reachable via dirs: AND scan: counted once';
  is "$repos[0]", "$repo", '...and the surviving entry is the real path';
};

# Same repo via two different path spellings — trailing slash, relative
# spelling, parent through scan:. All should collapse to one entry. The
# ticket explicitly asks for path-based (not URL-based) dedup; the key is
# the canonical filesystem path.
subtest '_discover_repos: dedup across path spellings (#166)' => sub {
  my $parent = tempdir( CLEANUP => 1 );
  my $repo   = $parent->child('b1');
  $repo->mkpath;
  system( 'git', '-C', "$repo", 'init', '-q' );
  write_karr_file( $repo );

  # Trailing slash on the dirs: spelling — same dir, different string.
  my ( $cfg_dir, $cfg ) = write_config( [ "$repo/" ], ["$parent"] );
  my $f = new_foundation( config => "$cfg" );
  my @repos = $f->_discover_repos;
  is scalar @repos, 1, 'trailing-slash spelling still counts as one';
};

# A symlink that points at the real repo must not double-count either:
# the explicit dirs: entry names the symlink, scan: names the real parent,
# and the two Path::Tiny objects are different strings but resolve to the
# same canonical filesystem location.
subtest '_discover_repos: symlinked dirs: path is the same board (#166)' => sub {
  my $parent  = tempdir( CLEANUP => 1 );
  my $real    = $parent->child('real');
  my $symlink = $parent->child('link');
  $real->mkpath;
  system( 'git', '-C', "$real", 'init', '-q' );
  write_karr_file( $real );
  # No symlinks without the privilege for them on MSWin32 (k328).
  eval { symlink "$real", "$symlink" }
    or plan skip_all => "no symlink here: " . ( $@ || $! );

  my ( $cfg_dir, $cfg ) = write_config( ["$symlink"], ["$parent"] );
  my $f = new_foundation( config => "$cfg" );
  my @repos = $f->_discover_repos;
  is scalar @repos, 1, 'symlink + real parent collapse to one entry';
};

# Order preservation: an explicit dirs: entry should keep its place ahead
# of a scan: finding that names the same repo. The fix uses a hash by
# canonical path, but it must walk the inputs in order and record first
# occurrence — otherwise a scan: hit could shove the explicit entry out of
# position and flip the iteration order in run().
subtest '_discover_repos: dedup preserves first-seen order (#166)' => sub {
  my $parent = tempdir( CLEANUP => 1 );
  my $repo1  = $parent->child('a1');
  my $repo2  = $parent->child('a2');
  $repo1->mkpath;
  $repo2->mkpath;
  system( 'git', '-C', "$repo1", 'init', '-q' );
  system( 'git', '-C', "$repo2", 'init', '-q' );
  write_karr_file( $repo1 );
  write_karr_file( $repo2 );

  # dirs: lists a1, a2 in that order; scan: finds both via the parent.
  my ( $cfg_dir, $cfg ) = write_config( [ "$repo1", "$repo2" ], ["$parent"] );
  my $f = new_foundation( config => "$cfg" );
  my @repos = $f->_discover_repos;
  is scalar @repos, 2, 'two distinct repos still count as two';
  is "$repos[0]", "$repo1", 'dirs: order preserved (a1 before a2)';
  is "$repos[1]", "$repo2", '...and the scan: duplicates did not reorder';

  # Reverse it: scan: first, dirs: second. The first-seen wins.
  my ( $cfg_dir2, $cfg2 ) = write_config( [ "$repo2", "$repo1" ], ["$parent"] );
  my $f2 = new_foundation( config => "$cfg2" );
  my @r2  = $f2->_discover_repos;
  is "$r2[0]", "$repo2", 'explicit dirs: order is the source of truth';
  is "$r2[1]", "$repo1", '...not the order the scan happened to find them';
};

# End-to-end: --status would have rendered the same board twice before the
# fix; after the fix the overview shows it once. We capture stdout to check.
subtest '_print_overview: duplicate dirs/scan boards render once (#166)' => sub {
  my $parent = tempdir( CLEANUP => 1 );
  my $repo   = $parent->child('b1');
  $repo->mkpath;
  system( 'git', '-C', "$repo", 'init', '-q' );
  write_karr_file( $repo );

  my ( $cfg_dir, $cfg ) = write_config( ["$repo"], ["$parent"] );
  my $f = new_foundation( config => "$cfg" );

  my @repos = $f->_discover_repos;
  is scalar @repos, 1, 'discovery deduplicated';

  my $out = '';
  {
    local *STDOUT;
    open STDOUT, '>', \$out or die $!;
    $f->_print_overview( \@repos );
  }
  my $hits = () = $out =~ /b1/g;
  is $hits, 1, 'overview shows the board exactly once';
};
}
}

# =========================================================================
# 325-foundation-refuses-windows.t
# =========================================================================
{
    package K402::T325;
    use Test::More;
    local %ENV = %ENV;

use Test::More;
use File::Temp qw( tempdir );
use App::karr::Foundation;
use App::karr::Error qw( is_usage_error );

# k325: karr-foundation's drain starts and supervises its agents with fork,
# setsid, alarm, a process-group kill and /bin/sh -c. On MSWin32 none of those
# exist, so it says so before it discovers a single board -- and leaves the
# mailbox commands, which only read and write refs, alone.

my $config = tempdir( CLEANUP => 1 ) . '/no-such-config.yml';

{
    local $^O = 'MSWin32';
    my $foundation = App::karr::Foundation->new( config => $config );
    my $exit = eval { $foundation->run };
    my $err  = $@;
    like $err, qr/cannot run agents on Windows/, 'a drain is refused on MSWin32';
    like $err, qr/\A[^\n]+\n?\z/, 'in one line';
    ok !is_usage_error($err), 'as a runtime failure, not a usage error';

    eval { $foundation->run('no-such-command') };
    like $@, qr/Unknown command/,
        'the command dispatch still comes first, so the mailbox is reachable';
}

{
    # Pinned, so that "elsewhere" is elsewhere when the suite runs on MSWin32.
    local $^O = 'linux';
    my $foundation = App::karr::Foundation->new( config => $config );
    eval { $foundation->run };
    unlike $@, qr/Windows/, 'and nothing is refused elsewhere';
}
}

# =========================================================================
# 326-home-dir.t
# =========================================================================
{
    package K402::T326;
    use Test::More;
    local %ENV = %ENV;

SKIP: {
    skip 'git too old (need >= 2.4 for karr)', 1 if !TestGit::git_at_least( 2, 4 );

use Test::More;
use lib 't/lib';
use TestGit qw( require_git_c );
use TestKarr qw( run_karr );
use File::Temp qw( tempdir );
use Path::Tiny;

use App::karr::Home qw( home_dir );
use App::karr::Git;
use App::karr::CrossBoard;
use App::karr::Foundation;

# k326: four places built a path from $ENV{HOME} directly. PowerShell and cmd
# set USERPROFILE and no HOME, so on Windows the ssh key was looked for under
# "/.ssh/", `karr skill --global` died inside Path::Tiny, and the two
# karr-foundation config lookups died the same way. One helper answers the
# question now, and every site is run here with HOME unset.

subtest 'home_dir' => sub {
    my $dir = tempdir( CLEANUP => 1 );

    {
        local $ENV{HOME} = $dir;
        is home_dir(), $dir, 'HOME answers';
    }
    {
        local $ENV{HOME};
        delete $ENV{HOME};
        local $ENV{USERPROFILE} = $dir;
        local $^O = 'MSWin32';
        is home_dir(), $dir, 'USERPROFILE answers on MSWin32 when HOME is unset';
    }
    {
        local $ENV{HOME} = '';
        local $ENV{USERPROFILE} = $dir;
        local $^O = 'MSWin32';
        is home_dir(), $dir, 'an empty HOME is an unset one';
    }
    {
        local $ENV{HOME} = "$dir/home";
        local $ENV{USERPROFILE} = "$dir/profile";
        local $^O = 'MSWin32';
        is home_dir(), "$dir/home", 'HOME wins where both are set (Git Bash)';
    }
    {
        local $ENV{HOME};
        delete $ENV{HOME};
        local $ENV{USERPROFILE} = $dir;
        local $^O = 'linux';
        is home_dir(), undef, 'USERPROFILE is not consulted elsewhere';
    }
};

# From here on: no HOME, as under PowerShell.
delete $ENV{HOME};
delete $ENV{USERPROFILE};

sub warnings_from {
    my ($code) = @_;
    my @warned;
    local $SIG{__WARN__} = sub { push @warned, $_[0] };
    $code->();
    return \@warned;
}

subtest 'the ssh key lookup' => sub {
    my $cb = App::karr::Git::_default_credentials_cb();
    my $answer;
    my $warned = warnings_from( sub {
        # allowed_types 2 = ssh key. The first call offers the agent; the
        # second is the one that walks ~/.ssh.
        $cb->( username_from_url => 'git', allowed_types => 2 );
        $answer = $cb->( username_from_url => 'git', allowed_types => 2 );
    } );
    is_deeply $warned, [], 'no uninitialized-value warning without a home';
    is $answer, undef, 'and no key is offered from a path that was never asked for';

    my $home = tempdir( CLEANUP => 1 );
    path($home)->child('.ssh')->mkpath;
    path($home)->child( '.ssh', 'id_ed25519' )->spew('not a key');
    local $ENV{USERPROFILE} = $home;
    local $^O = 'MSWin32';
    my $with = App::karr::Git::_default_credentials_cb();
    $with->( username_from_url => 'git', allowed_types => 2 );
    my $cred = $with->( username_from_url => 'git', allowed_types => 2 );
    ok $cred, 'with USERPROFILE on MSWin32 the key under it is offered';
};

subtest 'karr skill --global' => sub {
    my $dir = tempdir( CLEANUP => 1 );
    system( 'git', 'init', '-q', $dir );
    my $r = run_karr( $dir, 'skill', 'check', '--global', '--agent',
        'claude-code' );
    is $r->{exit}, 1, 'fails as a runtime error';
    like $r->{stderr}, qr/HOME/, 'and names the variable that is missing';
    unlike $r->{stderr}, qr/Path::Tiny| line \d+/,
        'in one clean line, not from inside Path::Tiny';
};

subtest 'the fleet config lookups' => sub {
    my $cross = App::karr::CrossBoard->new;
    my $data  = eval { $cross->_config_data };
    is $@, '', 'CrossBoard: no default config file is no error';
    is_deeply $data, {}, 'and reads as an empty config';

    my $foundation = eval { App::karr::Foundation->new };
    my $path = eval { $foundation->_config_path };
    like $@, qr/HOME/, 'Foundation: the default config path names what is missing';
    unlike $@, qr/Path::Tiny/, 'rather than dying inside Path::Tiny';

    # Forward slashes throughout: that is how the path comes back on MSWin32.
    my $given = ( tempdir( CLEANUP => 1 ) =~ tr{\\}{/}r ) . '/config.yml';
    is eval { App::karr::Foundation->new( config => $given )->_config_path },
        $given, 'an explicit --config needs no home at all';
};
}
}

done_testing;
