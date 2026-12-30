#!/usr/bin/env perl
use strict;
use warnings;
use Test::More;
# k328: karr-foundation refuses a drain on MSWin32 -- no fork, process groups or /bin/sh there.
BEGIN { plan skip_all => 'karr-foundation cannot run agents on MSWin32' if $^O eq 'MSWin32' }
use lib 't/lib';
# A t/lib helper before any App::karr module (k402): the guard and the
# retry-pause override only reach code compiled after them.
use TestGit qw( git_at_least );

# karr-foundation basics, and its warnings in ASCII.
#
# One block per former test file (k402), each in a package of its own, with its
# header comment and ticket number. A block leaves %ENV as it found it.

# =========================================================================
# 30-foundation.t
# =========================================================================
{
    package K402::T30;
    use Test::More;
    local %ENV = %ENV;

SKIP: {
    skip 'git too old (need >= 2.4 for karr)', 1 if !git_at_least( 2, 4 );

use Test::More;
# k328: karr-foundation refuses a drain on MSWin32 -- no fork, process groups or /bin/sh there.
use Path::Tiny qw( path tempdir );
use YAML::XS ();
use lib "t/lib";
use TestGit qw( git_at_least require_git_c );

use App::karr::Foundation;
use App::karr::Git;

# ---------------------------------------------------------------------------
# Helpers
# ---------------------------------------------------------------------------

sub new_foundation {
  my (%opts) = @_;
  # MooX::Options::new_with_options reads @ARGV — bypass by ->new
  return App::karr::Foundation->new( %opts );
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
  my ( $dir, %opts ) = @_;
  my $content = "command: " . ( $opts{command} // 'echo hello' ) . "\n";
  $content .= "on_idle: " . ( $opts{on_idle} // 'skip' ) . "\n";
  $content .= "max_runtime: " . ( $opts{max_runtime} // 1800 ) . "\n";
  $dir->child('.karr')->spew_utf8( $content );
}

# Returns ($cfg_dir, $cfg_file) — caller must keep $cfg_dir alive to avoid cleanup
sub write_config {
  my ( $dirs ) = @_;
  my $cfg_dir  = tempdir( CLEANUP => 1 );
  my $cfg_file = $cfg_dir->child('config.yml');
  $cfg_file->spew_utf8( "dirs:\n" . join( '', map { "  - $_\n" } @$dirs ) );
  return ( $cfg_dir, $cfg_file );
}

# karr-init a repo the way `karr init` does: write refs/karr/config, no .karr
# file. Detection must therefore rely on the ref, not a sidecar file.
sub init_karr_board {
  my ( $dir ) = @_;
  App::karr::Git->new( dir => "$dir" )
    ->write_config_ref( { board => { name => 'Test Board' } } );
}

# ---------------------------------------------------------------------------
# Compilation
# ---------------------------------------------------------------------------

subtest 'module loads' => sub {
  use_ok('App::karr::Foundation');
};

# ---------------------------------------------------------------------------
# Config loading
# ---------------------------------------------------------------------------

subtest 'missing config warns and returns empty' => sub {
  # Isolate HOME so the default ~/.config/karr-foundation/config.yml path
  # cannot resolve to a real file on the machine running the tests.
  local $ENV{HOME} = tempdir( CLEANUP => 1 );
  my $f = new_foundation();
  # The warning is the subject of this subtest, so catch it rather than let it
  # through to the harness's STDERR. The message is plain ASCII since ticket
  # #214: an in-process caller leaves STDERR without the :encoding(UTF-8) layer
  # bin/karr-foundation installs via enable_std_utf8, so a special character in
  # it would warn "Wide character in warn" over every run that provoked one.
  # The second block below and t/124-source-ascii-only.t keep it that way.
  my @warnings;
  my $cfg = do {
    local $SIG{__WARN__} = sub { push @warnings, $_[0] };
    $f->_config_data;
  };
  is ref $cfg, 'HASH', 'returns hashref';
  is scalar keys %$cfg, 0, 'empty when no config';
  is scalar @warnings, 1, 'and says so exactly once';
  like $warnings[0], qr/config not found/, '...naming the missing config';
};

subtest 'config file loaded' => sub {
  my $tmp = tempdir( CLEANUP => 1 );
  my $cfg = $tmp->child('config.yml');
  $cfg->spew_utf8("dirs:\n  - /tmp/fake-repo\n");
  my $f = new_foundation( config => "$cfg" );
  my $data = $f->_config_data;
  is ref $data->{dirs}, 'ARRAY', 'dirs is array';
  is $data->{dirs}[0], '/tmp/fake-repo', 'correct dir';
};

# ---------------------------------------------------------------------------
# Repo discovery
# ---------------------------------------------------------------------------

subtest '_discover_repos: explicit dirs' => sub {
  my $repo1 = make_git_repo();
  my $repo2 = make_git_repo();
  write_karr_file( $repo1 );
  write_karr_file( $repo2 );

  my ( $cfg_dir, $cfg ) = write_config( [ "$repo1", "$repo2" ] );
  my $f   = new_foundation( config => "$cfg" );
  my @repos = $f->_discover_repos;
  is scalar @repos, 2, 'found 2 repos';
};

subtest '_discover_repos: scan parent dir' => sub {
  my $parent = tempdir( CLEANUP => 1 );
  my $repo1  = $parent->child('proj1');
  my $repo2  = $parent->child('proj2');
  $repo1->mkpath;
  $repo2->mkpath;
  system( 'git', '-C', "$repo1", 'init', '-q' );
  system( 'git', '-C', "$repo2", 'init', '-q' );
  write_karr_file( $repo1 );
  # repo2 has no .karr file — should not be picked up

  my $cfg_dir = tempdir( CLEANUP => 1 );
  my $cfg     = $cfg_dir->child('config.yml');
  $cfg->spew_utf8( "scan:\n  - $parent\n" );

  my $f = new_foundation( config => "$cfg" );
  my @repos = $f->_discover_repos;
  is scalar @repos, 1, 'only the repo with .karr found';
  like "$repos[0]", qr/proj1/, 'correct repo discovered';
};

# --- Regression: board detection must resolve refs (bug #16) ----------------
# A karr board with no .karr file used to be detected by testing for the loose
# file .git/refs/karr/config. That file disappears after `git gc` / `git
# pack-refs` (the ref is still there, just packed) and never exists at all in a
# worktree (gitdir indirection), so real boards were silently skipped.

subtest '_discover_repos: scan finds a karr repo whose refs are packed (#16)' => sub {
  my $parent = tempdir( CLEANUP => 1 );
  my $repo   = $parent->child('board');
  $repo->mkpath;
  system( 'git', '-C', "$repo", 'init', '-q' ) == 0 or die "git init failed";
  system( 'git', '-C', "$repo", 'config', 'user.email', 'test@example.invalid' );
  system( 'git', '-C', "$repo", 'config', 'user.name',  'Test' );

  # karr-init'd repo, no .karr file — detection must rely on refs/karr/config.
  init_karr_board( $repo );

  # git gc / pack-refs moves the loose ref into packed-refs; the loose file
  # .git/refs/karr/config vanishes although the ref still resolves.
  system( 'git', '-C', "$repo", 'pack-refs', '--all' ) == 0 or die "pack-refs failed";
  ok ! $repo->child('.git/refs/karr/config')->exists,
    'loose ref file gone after pack-refs (old path check would miss the board)';

  my $cfg_dir = tempdir( CLEANUP => 1 );
  my $cfg     = $cfg_dir->child('config.yml');
  $cfg->spew_utf8( "scan:\n  - $parent\n" );

  my $f     = new_foundation( config => "$cfg" );
  my @repos = $f->_discover_repos;
  is scalar @repos, 1, 'packed-ref karr board still discovered';
  like "$repos[0]", qr/board/, 'correct repo discovered';
};

subtest '_discover_repos: scan finds a karr board inside a git worktree (#16)' => sub {
  plan skip_all => "git worktree needs git 2.5" unless git_at_least( 2, 5 );
  my $main = make_git_repo();
  # Worktrees need a commit to branch from.
  $main->child('README')->spew_utf8("x\n");
  system( 'git', '-C', "$main", 'add', 'README' ) == 0 or die "git add failed";
  system( 'git', '-C', "$main", 'commit', '-q', '-m', 'init' ) == 0 or die "git commit failed";

  my $parent = tempdir( CLEANUP => 1 );
  my $wt     = $parent->child('wt');
  system( "git -C '$main' worktree add -b feature '$wt' >/dev/null 2>&1" ) == 0
    or die "worktree add failed";
  ok -f "$wt/.git", '.git in worktree is a file, not a directory';

  # Init the board from inside the worktree — refs/karr/* are shared refs.
  init_karr_board( $wt );

  my $cfg_dir = tempdir( CLEANUP => 1 );
  my $cfg     = $cfg_dir->child('config.yml');
  $cfg->spew_utf8( "scan:\n  - $parent\n" );

  my $f     = new_foundation( config => "$cfg" );
  my @repos = $f->_discover_repos;
  is scalar @repos, 1, 'karr board in a worktree is discovered (gitdir indirection)';
  like "$repos[0]", qr/wt/, 'the worktree dir is the discovered board';
};

subtest '_discover_repos: plain dir nested in a karr repo is not a board (walk-up guard)' => sub {
  # The scan dir sits INSIDE a karr repo. libgit2's open_ext walks up to find a
  # .git, so a naive ref check on a plain child would resolve the ANCESTOR's
  # refs/karr/config — a false positive. The board root must be $child itself.
  my $outer = make_git_repo();
  init_karr_board( $outer );

  my $scan = $outer->child('scan');
  $scan->mkpath;
  my $plain = $scan->child('plain');   # not its own repo; ancestor is a karr repo
  $plain->mkpath;

  my $cfg_dir = tempdir( CLEANUP => 1 );
  my $cfg     = $cfg_dir->child('config.yml');
  $cfg->spew_utf8( "scan:\n  - $scan\n" );

  my $f     = new_foundation( config => "$cfg" );
  my @repos = $f->_discover_repos;
  is scalar @repos, 0, 'plain dir nested in a karr repo is not discovered as a board';

  ok ! $f->_is_karr_board_root( $plain ),
    'walk-up guard: resolved repo root is the ancestor, not the child';
  ok $f->_is_karr_board_root( $outer ),
    'the actual karr repo root IS detected as a board root';
};

subtest '_process_repo: packed-ref board is processed, not skipped (#16)' => sub {
  # Exercises the second detection site directly: with the old loose-file check
  # a packed-ref board without a .karr file was skipped as "no karr board", so
  # its agent never ran. The sentinel proves the command executed.
  my $repo = make_git_repo();
  init_karr_board( $repo );
  system( 'git', '-C', "$repo", 'pack-refs', '--all' ) == 0 or die "pack-refs failed";

  my $cfg_dir = tempdir( CLEANUP => 1 );
  my $cfg     = $cfg_dir->child('config.yml');
  $cfg->spew_utf8( "default_command: touch __sentinel__\n" );

  my $f = new_foundation( config => "$cfg", force => 1 );
  $f->_process_repo( $repo );
  ok $repo->child('__sentinel__')->exists,
    'agent command ran — packed-ref board detected by _process_repo';
};

# ---------------------------------------------------------------------------
# Lock file
# ---------------------------------------------------------------------------

subtest 'no lock file → not held' => sub {
  my $dir = tempdir( CLEANUP => 1 );
  my $f   = new_foundation();
  ok ! $f->_lock_held( $dir ), 'no lock when file absent';
};

# Ticket #162: the lock's source of truth is flock(2) on an open fd, not the
# pid written in the file. A file that names our pid but has no flock is
# stale and not held — the previous foundation died without releasing, and
# the next probe should be able to take over. Conversely, the live lock is
# the one whose fd we hold; an outside observer sees it via _lock_held.
subtest 'live lock held via flock, not via pid text' => sub {
  my $dir = tempdir( CLEANUP => 1 );
  # File exists and names our pid, but is not flock'd — not held.
  $dir->child('.karr.lock')->spew_utf8("$$\n");
  my $f = new_foundation();
  ok ! $f->_lock_held( $dir ), 'pid alone is no longer proof of life';

  # Now acquire — flock is what counts.
  ok $f->_acquire_lock( $dir ), 'acquire returns true';
  ok  $f->_lock_held( $dir ),  'live flock => held';
  # The file's content is JSON, not bare pid.
  my $content = $f->_read_lock_metadata( $dir );
  is $content->{pid}, $$ // 0, 'recorded pid matches ours'
    or diag 'lock file does not record our foundation pid';
  # _take_lock_fh drops the fd; the lock file may still exist briefly on
  # disk but is no longer held by anyone.
  $f->_take_lock_fh( $dir );
  ok ! $f->_lock_held( $dir ), 'fd closed => not held';
};

subtest 'acquire and release round-trip' => sub {
  my $dir = tempdir( CLEANUP => 1 );
  my $f   = new_foundation();
  ok $f->_acquire_lock( $dir ), 'acquire returns true';
  ok  $f->_lock_held( $dir ), 'held after acquire';
  $f->_release_lock( $dir );
  ok ! $f->_lock_held( $dir ), 'not held after release';
  ok ! $dir->child('.karr.lock')->exists, 'lock file removed on release';
};

# ---------------------------------------------------------------------------
# State file
# ---------------------------------------------------------------------------

subtest 'state get/set round-trip' => sub {
  my $dir = tempdir( CLEANUP => 1 );
  my $f   = new_foundation();

  is $f->_state_get( $dir, 'hash' ), undef, 'undef before any state written';

  $f->_state_set( $dir, hash => 'abc123', last_exit => 0 );
  is $f->_state_get( $dir, 'hash' ),      'abc123', 'hash persisted';
  is $f->_state_get( $dir, 'last_exit' ), 0,        'last_exit persisted';

  $f->_state_set( $dir, hash => 'def456' );
  is $f->_state_get( $dir, 'hash' ),      'def456', 'hash updated';
  is $f->_state_get( $dir, 'last_exit' ), 0,        'last_exit preserved on partial update';
};

# ---------------------------------------------------------------------------
# .karr file parsing
# ---------------------------------------------------------------------------

subtest '_load_karr: missing file → empty hash' => sub {
  my $dir = tempdir( CLEANUP => 1 );
  my $f   = new_foundation();
  my $k   = $f->_load_karr( $dir );
  is ref $k, 'HASH', 'returns hashref';
  is scalar keys %$k, 0, 'empty when no .karr';
};

subtest '_load_karr: parses correctly' => sub {
  my $dir = tempdir( CLEANUP => 1 );
  write_karr_file( $dir, command => 'echo hello', max_runtime => 900 );
  my $f = new_foundation();
  my $k = $f->_load_karr( $dir );
  is $k->{command},     'echo hello', 'command parsed';
  is $k->{max_runtime}, 900,          'max_runtime parsed';
};

# ---------------------------------------------------------------------------
# Dry-run end-to-end
# ---------------------------------------------------------------------------

subtest 'run with --dry-run: does not execute' => sub {
  my $repo = make_git_repo();
  write_karr_file( $repo, command => 'touch __sentinel__', on_idle => 'always-run' );

  my ( $cfg_dir, $cfg ) = write_config( ["$repo"] );
  my $f   = new_foundation( config => "$cfg", dry_run => 1, force => 1 );
  # dry_run => 1 short-circuits sync, lock, command execution, state write
  $f->run;
  ok ! $repo->child('__sentinel__')->exists,
    'sentinel not created — dry-run did not execute';
};
}
}

# =========================================================================
# 214-foundation-ascii-messages.t (the warning subtests)
# =========================================================================
{
    package K402::T214;
    use Test::More;
    local %ENV = %ENV;

use Test::More;
# k328: karr-foundation refuses a drain on MSWin32 -- no fork, process groups or /bin/sh there.
use Path::Tiny qw( path tempdir );

use App::karr::Foundation;
use App::karr::Foundation::Limits;

# Ticket #214: karr-foundation's own messages are ASCII.
#
# F<bin/karr-foundation> calls App::karr::Encoding::enable_std_utf8() before it
# builds anything, so through the script an em dash in a warning comes out
# right. Loaded as a module it does not: t/31-foundation-drain.t and
# t/33-foundation-run.t say `App::karr::Foundation->new` and nothing else, and
# every one of those runs printed
#
#     Wide character in warn at lib/App/karr/Foundation.pm line 188.
#
# on the way past. Noise in a test run that hides real warnings, and for anyone
# using the distribution as a library the same warning with no test harness
# around it.
#
# The fix is the message, not the handle. A library must not push an
# :encoding(UTF-8) layer onto the caller's STDERR: those layers stack, so a
# "just make sure" binmode on a handle that already carries one is a double
# encode, and CLAUDE.md gives the two crossings for the standard handles to
# App::karr::Encoding, called from the two scripts in F<bin/>. So the character
# goes instead -- an em dash in "config not found -- nothing to do" carries
# nothing a "--" does not.
#
# The warnings really do come out clean on an unconfigured handle. The other
# half of #214 -- no message in the foundation subsystem carries a non-ASCII
# character in the first place -- is scanned in t/124-source-ascii-only.t.

# ---------------------------------------------------------------------------
# Helpers
# ---------------------------------------------------------------------------

# Run $code with STDERR redirected to a file that carries NO encoding layer --
# exactly the state an in-process caller leaves it in -- and return the raw
# bytes that landed there. Perl's own "Wide character in warn" goes to the same
# handle, so it is captured along with the message it complains about.
sub stderr_bytes {
  my ($code) = @_;
  my $file = Path::Tiny->tempfile;
  open my $saved, '>&', \*STDERR or die "dup STDERR: $!";
  open STDERR, '>', "$file"      or die "reopen STDERR: $!";
  my $ok  = eval { $code->(); 1 };
  my $err = $@;
  open STDERR, '>&', $saved or die "restore STDERR: $!";
  close $saved;
  die $err unless $ok;
  return $file->slurp_raw;
}

# Report the offending bytes by name rather than printing mojibake back.
sub spell {
  my ($text) = @_;
  ( my $shown = $text ) =~ s/([^\x20-\x7e\n])/sprintf '<%02x>', ord $1/ge;
  return $shown;
}

sub clean_ok {
  my ( $bytes, $expect, $name ) = @_;
  subtest $name => sub {
    like $bytes, $expect, 'the message came out at all';
    unlike $bytes, qr/Wide character/,
      'perl did not complain about a wide character' or diag spell($bytes);
    unlike $bytes, qr/[^\x00-\x7f]/,
      'and nothing non-ASCII reached the handle' or diag spell($bytes);
  };
}

# Temporary directories outlive the sub that made them: Path::Tiny removes one
# the moment its object goes out of scope, and every config here is read lazily,
# long after the helper has returned.
my @KEEP;

sub keep_tempdir {
  push @KEEP, tempdir( CLEANUP => 1 );
  return $KEEP[-1];
}

# A foundation pointed at a config of our own making, so nothing on the machine
# running the tests is read.
sub foundation_with {
  my ($yaml) = @_;
  my $cfg = keep_tempdir()->child('config.yml');
  $cfg->spew_utf8($yaml);
  return App::karr::Foundation->new( config => "$cfg" );
}

# ---------------------------------------------------------------------------
# The warnings, on a handle nobody configured
# ---------------------------------------------------------------------------

subtest 'a missing config warns without a wide character' => sub {
  # The default path resolves under HOME; move it somewhere empty so the
  # warning is about a file that really is not there.
  local $ENV{HOME} = keep_tempdir()->stringify;
  my $f = App::karr::Foundation->new;
  my $bytes = stderr_bytes( sub { $f->_config_data } );
  clean_ok( $bytes, qr/config not found/, 'config not found' );
};

subtest 'an empty config warns without a wide character' => sub {
  my $f = foundation_with("dirs: []\n");
  my $bytes = stderr_bytes( sub { $f->run } );
  clean_ok( $bytes, qr/no repos found/, 'no repos found' );
};

subtest 'a bad chain limit warns without a wide character' => sub {
  my $f = foundation_with("dirs: []\n");
  my $limits = App::karr::Foundation::Limits->new(
    foundation   => $f,
    chain_limits => { concurrent => 'two' },
  );
  my $bytes = stderr_bytes( sub { $limits->concurrent } );
  clean_ok( $bytes, qr/ignored/, 'a chain number that is not one' );
};

subtest 'a malformed per_agent warns without a wide character' => sub {
  my $f = foundation_with("dirs: []\n");
  my $limits = App::karr::Foundation::Limits->new(
    foundation   => $f,
    chain_limits => { per_agent => 'minimax' },
  );
  my $bytes = stderr_bytes( sub { $limits->per_agent } );
  clean_ok( $bytes, qr/per_agent/, 'a per_agent that is not a mapping' );
};
}

done_testing;
