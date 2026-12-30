#!/usr/bin/env perl
# Merged (k402) from the files named at each block; every block has its own
# package, and what it sets in the environment ends with it.
use strict;
use warnings;
use Test::More;
use lib 't/lib';
use TestGit qw( require_git_c );
use TestKarr ();    # its exit override has to precede any App::karr module
require_git_c();

##############################################################################
# t/387-view-directory.t
{
package P_387_view_directory;

# t/387-view-directory.t
#
# `karr materialize DIR` and `karr import DIR --yes` name the directory of the
# file view. materialize never overwrites a config.yml or a card that is
# already there unless --force says so, and neither it nor `karr init` touches
# a .gitignore.

use strict;
use warnings;
use Test::More;
use lib 't/lib';
use TestGit qw( require_git_c );
require_git_c();
use TestKarr qw( run_karr );
use File::Temp qw( tempdir );
use JSON::MaybeXS qw( decode_json );
use Path::Tiny qw( path );

use App::karr::Git;

sub _init_repo {
  my $repo = tempdir( CLEANUP => 1 );
  system( 'git', 'init', '-q', $repo ) == 0 or BAIL_OUT('git init failed');
  system( 'git', '-C', $repo, 'config', 'user.email', 'test@example.com' ) == 0
    or BAIL_OUT('git config failed');
  system( 'git', '-C', $repo, 'config', 'user.name', 'Test User' ) == 0
    or BAIL_OUT('git config failed');
  return path($repo);
}

sub _build_init_board {
  my (@titles) = @_;
  my $repo = _init_repo();
  is( run_karr( "$repo", 'init', '--name', 'View' )->{exit}, 0, 'board initialized' );
  is( run_karr( "$repo", 'create', $_ )->{exit}, 0, "created: $_" ) for @titles;
  return $repo;
}

# k402: the board is built once per distinct argument list and copied for
# every later caller; no test sees the template itself. MSWin32 has no cp and
# builds every board afresh.
my %TEMPLATE_INIT_BOARD;

sub _init_board {
    return _build_init_board(@_) if $^O eq 'MSWin32';
    my $from = $TEMPLATE_INIT_BOARD{ join( "\0", @_ ) } //= _build_init_board(@_);
    require File::Temp;
    my $copy = File::Temp::tempdir( CLEANUP => 1 );
    system( 'cp', '-Rp', "$from/.", $copy ) == 0 or die "copy the board template: $from";
    return ref $from ? path($copy) : $copy;
}

sub _title {
  my ( $repo, $id ) = @_;
  return App::karr::Git->new( dir => "$repo" )->load_task_ref($id)->title;
}

sub _last_line {
  my ($text) = @_;
  my @lines = grep { length } split /\n/, $text;
  return $lines[-1];
}

sub _retitle {
  my ( $view, $from, $to ) = @_;
  my ($card) = $view->child('tasks')->children(qr/\.md\z/);
  ( my $text = $card->slurp_utf8 ) =~ s/^title: \Q$from\E$/title: $to/m;
  $card->spew_utf8($text);
}

subtest 'the directory is a required argument' => sub {
  my $repo = _init_board('A card');

  for my $case (
    [ [ 'materialize' ],     '  karr materialize ../board' ],
    [ [ 'import', '--yes' ], '  karr import ../board --yes' ],
    [ ['import'],            '  karr import ../board --yes' ],
    )
  {
    my ( $argv, $hint ) = @$case;
    my $rv = run_karr( "$repo", @$argv );
    is( $rv->{exit}, 2, "@$argv is a usage error" );
    like( $rv->{stderr}, qr/\AUsage: karr $argv->[0] DIR/, 'naming the argument' );
    is( _last_line( $rv->{stderr} ), $hint, 'the last line is a runnable command' );
  }
  ok( !$repo->child('tasks')->exists,      'no tasks/ written' );
  ok( !$repo->child('config.yml')->exists, 'no config.yml written' );
};

subtest 'more than one argument is refused' => sub {
  my $repo = _init_board('A card');
  for my $argv ( [ 'materialize', 'a', 'b' ], [ 'import', 'a', 'b', '--yes' ] ) {
    my $rv = run_karr( "$repo", @$argv );
    is( $rv->{exit}, 2, "@$argv is a usage error" );
    like( $rv->{stderr}, qr/unexpected extra argument: 'b'/, 'naming the surplus one' );
  }
  ok( !$repo->child('a')->exists, 'nothing written' );
};

subtest 'an untracked foreign config.yml is never overwritten' => sub {
  my $repo = _init_board('A card');
  my $view = $repo->child('view');
  $view->mkpath;
  $view->child('config.yml')->spew_raw("service: payments\r\n");

  my $rv = run_karr( "$repo", 'materialize', 'view' );
  is( $rv->{exit}, 1, 'refused' );
  like( $rv->{stderr}, qr/^  config\.yml$/m, 'the file is named' );
  is( _last_line( $rv->{stderr} ), '  karr materialize view --force',
    'the last line is the way through' );
  is( $view->child('config.yml')->slurp_raw, "service: payments\r\n", 'byte-identical' );
  ok( !$view->child('tasks')->exists, 'not even tasks/ was created' );
};

subtest 'an untracked foreign card is never overwritten or swept' => sub {
  my $repo = _init_board('A card');
  my $view = $repo->child('view');
  $view->child('tasks')->mkpath;
  # The very name the board's card would take, and another one.
  $view->child( 'tasks', '001-a-card.md' )->spew_raw("mine\n");
  $view->child( 'tasks', '042-other.md' )->spew_raw("also mine\n");

  my $rv = run_karr( "$repo", 'materialize', 'view' );
  is( $rv->{exit}, 1, 'refused' );
  like( $rv->{stderr}, qr{^  tasks/001-a-card\.md$}m, 'the first card is named' );
  like( $rv->{stderr}, qr{^  tasks/042-other\.md$}m,  'and the second' );
  is( $view->child( 'tasks', '001-a-card.md' )->slurp_raw, "mine\n",    'untouched' );
  is( $view->child( 'tasks', '042-other.md' )->slurp_raw,  "also mine\n", 'untouched' );
  ok( !$view->child('config.yml')->exists, 'no config.yml written' );
};

subtest '--force replaces the view and leaves other files alone' => sub {
  my $repo = _init_board('A card');
  my $view = $repo->child('view');
  $view->child('tasks')->mkpath;
  $view->child('config.yml')->spew_raw("service: payments\n");
  $view->child( 'tasks', '042-old.md' )->spew_raw("old\n");
  $view->child( 'tasks', 'runbook.md' )->spew_raw("runbook\n");
  $view->child('notes.txt')->spew_raw("notes\n");

  my $rv = run_karr( "$repo", 'materialize', 'view', '--force' );
  is( $rv->{exit}, 0, 'goes through' ) or diag $rv->{stderr};
  like( $view->child('config.yml')->slurp_utf8, qr/View/, 'config.yml replaced' );
  ok( !$view->child( 'tasks', '042-old.md' )->exists,   'the old card is gone' );
  ok( $view->child( 'tasks', '001-a-card.md' )->exists, 'the board card is there' );
  is( $view->child( 'tasks', 'runbook.md' )->slurp_raw, "runbook\n", 'other file in tasks/ kept' );
  is( $view->child('notes.txt')->slurp_raw, "notes\n", 'other file in DIR kept' );
};

subtest 'other files alone do not stop materialize' => sub {
  my $repo = _init_board('A card');
  my $view = $repo->child('view');
  $view->child('tasks')->mkpath;
  $view->child( 'tasks', 'runbook.md' )->spew_raw("runbook\n");

  my $rv = run_karr( "$repo", 'materialize', 'view' );
  is( $rv->{exit}, 0, 'materialize succeeds' ) or diag $rv->{stderr};
  is( $view->child( 'tasks', 'runbook.md' )->slurp_raw, "runbook\n", 'kept' );
};

subtest 'a DIR that is a file is refused' => sub {
  my $repo = _init_board('A card');
  $repo->child('view')->spew_raw("a file\n");
  my $rv = run_karr( "$repo", 'materialize', 'view', '--force' );
  is( $rv->{exit}, 1, 'refused' );
  like( $rv->{stderr}, qr/view exists and is not a directory/, 'saying why' );
  is( $repo->child('view')->slurp_raw, "a file\n", 'untouched' );
};

# False where the platform or the filesystem has no symlinks.
sub _symlink {
  my ( $target, $link ) = @_;
  return eval { symlink( "$target", "$link" ) } && -l "$link";
}

subtest '--force replaces a symlinked config.yml, not its target' => sub {
  my $repo = _init_board('A card');
  my $view = $repo->child('view');
  $view->mkpath;
  my $target = $repo->child('theirs.yml');
  $target->spew_raw("theirs\n");
  plan skip_all => 'no symlinks here' unless _symlink( $target, $view->child('config.yml') );

  is( run_karr( "$repo", 'materialize', 'view' )->{exit}, 1, 'refused without --force' );
  is( run_karr( "$repo", 'materialize', 'view', '--force' )->{exit}, 0, '--force goes through' );
  is( $target->slurp_raw, "theirs\n", 'the target is untouched' );
  ok( !-l $view->child('config.yml')->stringify, 'the link is replaced by a file' );

  $view = $repo->child('dangling');
  $view->mkpath;
  my $nowhere = $repo->child('nowhere.yml');
  ok( _symlink( $nowhere, $view->child('config.yml') ), 'a dangling link' );
  is( run_karr( "$repo", 'materialize', 'dangling', '--force' )->{exit}, 0, '--force' );
  ok( !$nowhere->exists, 'its target was not created' );
  ok( !-l $view->child('config.yml')->stringify && $view->child('config.yml')->is_file,
    'a real config.yml is there' );
};

subtest 'a directory where a file belongs is refused before any write' => sub {
  my $repo = _init_board('A card');
  my $view = $repo->child('view');
  $view->child('config.yml')->mkpath;

  for my $force ( [], ['--force'] ) {
    my $rv = run_karr( "$repo", 'materialize', 'view', @$force );
    is( $rv->{exit}, 1, "config.yml/ refused @$force" );
    like( $rv->{stderr}, qr{view/config\.yml is a directory}, 'saying why' );
  }
  is( scalar $view->child('config.yml')->children, 0, 'nothing put inside it' );
  ok( !$view->child('tasks')->exists, 'no tasks/ written' );

  $view = $repo->child('cards');
  $view->child( 'tasks', '007-x.md' )->mkpath;
  $view->child('config.yml')->spew_raw("theirs\n");
  my $rv = run_karr( "$repo", 'materialize', 'cards', '--force' );
  is( $rv->{exit}, 1, 'a card that is a directory is refused' );
  like( $rv->{stderr}, qr{cards/tasks/007-x\.md is a directory}, 'saying why' );
  is( $view->child('config.yml')->slurp_raw, "theirs\n", 'config.yml not replaced first' );
};

subtest 'a directory that cannot be created is a clean message' => sub {
  my $repo = _init_board('A card');
  $repo->child('afile')->spew_raw("a file\n");
  my @cases = ('afile/view');
  push @cases, 'dangling' if _symlink( $repo->child('nowhere'), $repo->child('dangling') );
  $repo->child('view')->mkpath;
  push @cases, 'view' if _symlink( $repo->child('gone'), $repo->child( 'view', 'tasks' ) );

  for my $dir (@cases) {
    my $rv = run_karr( "$repo", 'materialize', $dir, '--force' );
    is( $rv->{exit}, 1, "$dir: refused" );
    like( $rv->{stderr}, qr/\ACould not create /, 'saying what failed' );
    unlike( $rv->{stderr}, qr/BoardStore| line \d+/, 'without a module location' );
  }
  ok( !$repo->child('nowhere')->exists && !$repo->child('gone')->exists, 'no target created' );
  ok( !$repo->child( 'view', 'config.yml' )->exists, 'no config.yml written' );
};

subtest 'suggestions for a DIR with a leading dash run as printed' => sub {
  my $repo = _init_board('A card');
  is( run_karr( "$repo", 'materialize', './-dash' )->{exit}, 0, 'materialize' );

  my $rv = run_karr( "$repo", 'materialize', './-dash' );
  is( _last_line( $rv->{stderr} ), '  karr materialize ./-dash --force', 'materialize' );
  $rv = run_karr( "$repo", 'import', '--', '-dash' );
  is( _last_line( $rv->{stderr} ), '  karr import ./-dash --yes', 'import without --yes' );
  $rv = run_karr( "$repo", 'import', '--yes', '--', '-nowhere' );
  is( _last_line( $rv->{stderr} ), '  karr materialize ./-nowhere', 'import without a view' );
  $_->remove for $repo->child('-dash', 'tasks')->children;
  $rv = run_karr( "$repo", 'import', '--yes', '--', '-dash' );
  like( $rv->{stderr}, qr{^  karr materialize \./-dash$}m, 'import of an empty view' );

  is( run_karr( "$repo", 'materialize', './-dash', '--force' )->{exit}, 0, 'and it runs' );
};

# A filesystem that ignores case holds 001-a-card.md under 001-a-card.MD, which
# the scan for old cards does not list. Blinding the scan shows the same on any
# filesystem: every path about to be written is asked for itself.
subtest 'a path materialize writes is protected even when the card scan misses it' => sub {
  plan skip_all => 'needs the in-process runner' if $ENV{KARR_TEST_SUBPROC};
  my $repo = _init_board('A card');
  my $card = $repo->child( 'view', 'tasks', '001-a-card.md' );
  $card->parent->mkpath;
  $card->spew_raw("mine\n");

  no warnings 'redefine';
  local *App::karr::BoardStore::_materialized_cards = sub { return };
  my $rv = run_karr( "$repo", 'materialize', 'view' );
  is( $rv->{exit}, 1, 'refused' );
  like( $rv->{stderr}, qr{^  tasks/001-a-card\.md$}m, 'named' );
  is( $card->slurp_raw, "mine\n", 'untouched' );
};

subtest 'other case on a filesystem that ignores it' => sub {
  my $repo = _init_board('A card');
  my $view = $repo->child('view');
  $view->child('tasks')->mkpath;
  $view->child('Config.YML')->spew_raw("theirs\n");
  plan skip_all => 'this filesystem tells the cases apart' unless $view->child('config.yml')->exists;
  is( run_karr( "$repo", 'materialize', 'view' )->{exit}, 1, 'Config.YML stops it' );
  $view->child('Config.YML')->remove;
  $view->child( 'tasks', '001-a-card.MD' )->spew_raw("mine\n");
  is( run_karr( "$repo", 'materialize', 'view' )->{exit}, 1, 'so does 001-a-card.MD' );
  is( $view->child( 'tasks', '001-a-card.MD' )->slurp_raw, "mine\n", 'untouched' );
};

subtest 'init and materialize leave .gitignore alone' => sub {
  my $repo = _init_repo();
  is( run_karr( "$repo", 'init', '--name', 'Bare' )->{exit}, 0, 'init' );
  ok( !$repo->child('.gitignore')->exists, 'init creates none' );
  is( run_karr( "$repo", 'materialize', 'view' )->{exit}, 0, 'materialize' );
  ok( !$repo->child('.gitignore')->exists,            'materialize creates none' );
  ok( !$repo->child( 'view', '.gitignore' )->exists, 'none in DIR either' );

  $repo = _init_repo();
  my $ignore = "*.log\r\nbuild/";    # no final newline, CRLF: kept as bytes
  $repo->child('.gitignore')->spew_raw($ignore);
  my $init = run_karr( "$repo", 'init', '--name', 'Kept' );
  is( $init->{exit}, 0, 'init' );
  unlike( $init->{stdout}, qr/gitignore/, 'init does not mention it' );
  is( run_karr( "$repo", 'materialize', '.' )->{exit}, 0, 'materialize into the root' );
  is( $repo->child('.gitignore')->slurp_raw, $ignore, 'byte-identical' );
};

subtest 'round trip with DIR outside the repository' => sub {
  my $repo = _init_board('Before');
  my $view = path( tempdir( CLEANUP => 1 ) )->child( 'deep', 'view' );

  my $rv = run_karr( "$repo", 'materialize', "$view" );
  is( $rv->{exit}, 0, 'materialize creates DIR' ) or diag $rv->{stderr};
  like( $rv->{stderr}, qr/\QMaterialized 1 task(s) to $view\E$/m, 'and names it' );
  ok( !$repo->child('tasks')->exists, 'nothing in the repository' );

  _retitle( $view, 'Before', 'After' );
  $rv = run_karr( "$repo", 'import', "$view", '--yes' );
  is( $rv->{exit}, 0, 'import' ) or diag $rv->{stderr};
  like( $rv->{stderr}, qr/\Qfrom $view\E/, 'naming DIR' );
  is( _title( $repo, 1 ), 'After', 'the edit landed' );
};

subtest 'DIR is relative to the current directory, not to the repository' => sub {
  my $repo = _init_board('Before');
  my $sub  = $repo->child( 'src', 'lib' );
  $sub->mkpath;

  is( run_karr( "$sub", 'materialize', '../view' )->{exit}, 0, 'materialize from below' );
  my $view = $repo->child( 'src', 'view' );
  ok( $view->child('config.yml')->exists, 'written next to the current directory' );
  _retitle( $view, 'Before', 'After' );
  is( run_karr( "$sub", 'import', '../view', '--yes' )->{exit}, 0, 'import from below' );
  is( _title( $repo, 1 ), 'After', 'the edit landed' );

  my $elsewhere = path( tempdir( CLEANUP => 1 ) );
  my $rv = run_karr( "$elsewhere", '--dir', "$repo", 'materialize', 'here' );
  is( $rv->{exit}, 0, '--dir names the board' ) or diag $rv->{stderr};
  ok( $elsewhere->child( 'here', 'config.yml' )->exists, 'DIR stays relative to cwd' );
  ok( !$repo->child('here')->exists, 'and not to --dir' );
  is( run_karr( "$elsewhere", 'import', 'here', '--yes', '--dir', "$repo" )->{exit},
    0, 'import likewise' );
};

subtest 'a DIR with a space' => sub {
  my $repo = _init_board('Before');
  my $view = $repo->child('my board');

  is( run_karr( "$repo", 'materialize', 'my board' )->{exit}, 0, 'materialize' );
  my $rv = run_karr( "$repo", 'materialize', 'my board' );
  is( $rv->{exit}, 1, 'a second run needs --force, its own view included' );
  is( _last_line( $rv->{stderr} ), "  karr materialize 'my board' --force", 'quoted' );

  $rv = run_karr( "$repo", 'import', 'my board' );
  is( _last_line( $rv->{stderr} ), "  karr import 'my board' --yes", 'quoted here too' );
  _retitle( $view, 'Before', 'After' );
  is( run_karr( "$repo", 'import', 'my board', '--yes' )->{exit}, 0, 'import' );
  is( _title( $repo, 1 ), 'After', 'the edit landed' );
};

subtest 'import refuses a missing or empty view before touching a ref' => sub {
  my $repo = _init_board('Survivor');

  my $rv = run_karr( "$repo", 'import', 'nowhere', '--yes' );
  is( $rv->{exit}, 1, 'missing DIR refused' );
  like( $rv->{stderr}, qr/\Qfound at nowhere (no tasks\/ directory)\E/, 'naming DIR' );
  is( _last_line( $rv->{stderr} ), '  karr materialize nowhere', 'suggestion carries DIR' );

  $repo->child( 'view', 'tasks' )->mkpath;
  $rv = run_karr( "$repo", 'import', 'view', '--yes' );
  is( $rv->{exit}, 1, 'empty view refused' );
  like( $rv->{stderr}, qr{view/tasks -- the file view is empty}, 'naming DIR' );
  like( $rv->{stderr}, qr/^  karr materialize view$/m, 'suggestion carries DIR' );
  is( _title( $repo, 1 ), 'Survivor', 'the board is intact' );
};
}

##############################################################################
# t/392-import-ids.t
{
package P_392_import_ids;

use strict;
use warnings;
use Test::More;
use lib 't/lib';
use TestGit qw( require_git_c );
require_git_c();
use TestKarr qw( run_karr );
use TestSandbox;
use TestShell;
use File::Temp qw( tempdir );
use Path::Tiny qw( path );

my $home = tempdir( CLEANUP => 1 );
local $ENV{HOME} = $home;
local $ENV{USERPROFILE} = $home;
local $ENV{GIT_CONFIG_NOSYSTEM} = 1;

sub cli {
  my ( $repo, @args ) = @_;
  return run_karr( $repo, '--dir', $repo, @args );
}

sub refs {
  my ( $repo ) = @_;
  my $output = TestShell::capture( 'git', '-C', $repo, 'for-each-ref',
    '--format=%(refname) %(objectname)', 'refs/karr/', 'refs/karr-local/deleted/' );
  BAIL_OUT('could not snapshot refs') if $? != 0;
  my %refs = map { split / /, $_, 2 } grep { length } split /\n/, $output;
  BAIL_OUT('ref snapshot is empty or lacks board config') unless $refs{'refs/karr/config'};
  return \%refs;
}

sub build_fixture {
  my $work = path( tempdir( CLEANUP => 1 ) );
  my $repo = $work->child('repo');
  my $remote = $work->child('remote.git');
  my $view = $work->child('view');
  system( 'git', 'init', '-q', "$repo" ) == 0 or BAIL_OUT('git init');
  system( 'git', 'init', '-q', '--bare', "$remote" ) == 0 or BAIL_OUT('git init bare');
  system( 'git', '-C', "$repo", 'config', 'user.email', 'test@example.test' ) == 0 or BAIL_OUT('git config');
  system( 'git', '-C', "$repo", 'config', 'user.name', 'Test' ) == 0 or BAIL_OUT('git config');
  system( 'git', '-C', "$repo", 'remote', 'add', 'origin', "$remote" ) == 0 or BAIL_OUT('git remote');
  for my $args ( [ 'init', '--name', 'Before' ], map { [ 'create', $_ ] } qw( First Second Third ) ) {
    my $r = cli( "$repo", @$args );
    BAIL_OUT( 'setup: '.$r->{stderr} ) if $r->{exit};
  }
  my $r = cli( "$repo", 'materialize', "$view" );
  BAIL_OUT( 'materialize: '.$r->{stderr} ) if $r->{exit};
  return ( "$repo", "$remote", $view );
}

# k402: built once, copied for each subtest; MSWin32 has no cp.
my $TEMPLATE;

sub fixture {
  return build_fixture() if $^O eq 'MSWin32';
  $TEMPLATE //= path( ( build_fixture() )[0] )->parent->stringify;
  my $work = path( tempdir( CLEANUP => 1 ) );
  system( 'cp', '-Rp', "$TEMPLATE/.", "$work" ) == 0 or BAIL_OUT('copy the fixture');
  my ( $repo, $remote, $view ) = map { $work->child($_) } qw( repo remote.git view );
  system( 'git', '-C', "$repo", 'remote', 'set-url', 'origin', "$remote" ) == 0 or BAIL_OUT('set-url');
  return ( "$repo", "$remote", $view );
}

subtest 'a single nonnumeric ID cannot replace a card' => sub {
  my ( $repo, $remote, $view ) = fixture();
  my $file = $view->child('tasks')->child('002-second.md');
  ( my $text = $file->slurp_utf8 ) =~ s/^id: 2$/id: abc/m or BAIL_OUT('fixture has no id');
  $file->spew_utf8($text);
  my $before = refs($repo);
  my $remote_before = refs($remote);
  my $r = cli( $repo, 'import', "$view", '--yes' );
  isnt( $r->{exit}, 0, 'nonnumeric ID is rejected' );
  like( $r->{stderr}, qr/002-second\.md/, 'the file is named' );
  unlike( $r->{stderr}, qr/isn't numeric/, 'no raw numeric warning' );
  unlike( $r->{stdout}.$r->{stderr}, qr/Imported \d+ task/, 'no success payload' );
  is_deeply( refs($repo), $before, 'local refs and tombstones unchanged' );
  is_deeply( refs($remote), $remote_before, 'bare remote refs unchanged' );
};

subtest 'a boolean ID cannot replace a card' => sub {
  my ( $repo, $remote, $view ) = fixture();
  my $tasks = $view->child('tasks');
  $tasks->child('001-first.md')->remove;
  my $file = $tasks->child('002-second.md');
  ( my $text = $file->slurp_utf8 ) =~ s/^id: 2$/id: true/m or BAIL_OUT('fixture has no id');
  $file->spew_utf8($text);
  my $before = refs($repo);
  my $remote_before = refs($remote);
  my $r = cli( $repo, 'import', "$view", '--yes' );
  isnt( $r->{exit}, 0, 'boolean ID is rejected' );
  like( $r->{stderr}, qr/002-second\.md/, 'the file is named' );
  unlike( $r->{stdout}.$r->{stderr}, qr/Imported \d+ task/, 'no success payload' );
  is_deeply( refs($repo), $before, 'local refs and tombstones unchanged' );
  is_deeply( refs($remote), $remote_before, 'bare remote refs unchanged' );
};

subtest 'invalid IDs are all named and the whole import is atomic' => sub {
  my ( $repo, $remote, $view ) = fixture();
  my $tasks = $view->child('tasks');
  my $first = $tasks->child('001-first.md');
  my $base = $first->slurp_utf8;
  ( my $changed = $base ) =~ s/^title: First$/title: Changed/m;
  $first->spew_utf8($changed);
  $tasks->child('003-third.md')->remove;
  my $cfg = $view->child('config.yml');
  ( my $config = $cfg->slurp_utf8 ) =~ s/Before/After/g;
  $cfg->spew_utf8($config);
  my %bad = ( abc => 'abc', zero => '0', leading => '01', negative => '-1', fraction => '1.5', sequence => '[1, 2]', mapping => '{x: 1}', missing => undef );
  my @files;
  my $n = 10;
  for my $label ( sort keys %bad ) {
    my $file = sprintf '%03d-%s.md', $n++, $label;
    my $text = $base;
    my $replacement = defined $bad{$label} ? 'id: '.$bad{$label} : '';
    $text =~ s/^id: 1$/$replacement/m or BAIL_OUT('fixture has no id');
    $tasks->child($file)->spew_utf8($text);
    push @files, $file;
  }
  my $before = refs($repo);
  my $remote_before = refs($remote);
  my $r = cli( $repo, 'import', "$view", '--yes' );
  isnt( $r->{exit}, 0, 'invalid IDs reject the import' );
  like( $r->{stderr}, qr/\Q$_\E/, "names $_" ) for @files;
  unlike( $r->{stderr}, qr/(?:isn't numeric|uninitialized value|ARRAY\(0x|HASH\(0x)/, 'no raw Perl warnings' );
  unlike( $r->{stdout}.$r->{stderr}, qr/Imported \d+ task/, 'no success payload' );
  is_deeply( refs($repo), $before, 'all board and tombstone OIDs unchanged locally' );
  is_deeply( refs($remote), $remote_before, 'all remote board OIDs unchanged' );

  $tasks->child($_)->remove for @files;
  my $fixed = cli( $repo, 'import', "$view", '--yes' );
  is( $fixed->{exit}, 0, 'corrected view imports' ) or diag $fixed->{stderr};
  like( cli( $repo, 'show', '1' )->{stdout}, qr/Changed/, 'valid edit imported' );
  isnt( cli( $repo, 'show', '3' )->{exit}, 0, 'intentional removal imported' );
};

for my $count ( 2, 3 ) {
  subtest "$count files with the same ID are refused" => sub {
    my ( $repo, $remote, $view ) = fixture();
    my $tasks = $view->child('tasks');
    my $first = $tasks->child('001-first.md');
    my $base = $first->slurp_utf8;
    my @names = ( '001-first.md' );
    if ( $count == 2 ) {
      my $file = $tasks->child('002-second.md');
      ( my $text = $file->slurp_utf8 ) =~ s/^id: 2$/id: 1/m or BAIL_OUT('fixture has no id');
      $file->spew_utf8($text);
      push @names, '002-second.md';
    } else {
      for my $n ( 2 .. $count ) {
        my $name = sprintf '001-duplicate-%d.md', $n;
        $tasks->child($name)->spew_utf8($base);
        push @names, $name;
      }
    }
    $tasks->child('003-third.md')->remove;
    my $cfg = $view->child('config.yml');
    ( my $config = $cfg->slurp_utf8 ) =~ s/Before/After/g;
    $cfg->spew_utf8($config);
    my $before = refs($repo);
    my $remote_before = refs($remote);
    my $r = cli( $repo, 'import', "$view", '--yes' );
    isnt( $r->{exit}, 0, 'duplicate ID refuses import' );
    like( $r->{stderr}, qr/\Q$_\E/, "names $_" ) for @names;
    like( $r->{stderr}, qr/\b1\b/, 'names the ambiguous ID' );
    unlike( $r->{stdout}.$r->{stderr}, qr/Imported \d+ task/, 'no success payload' );
    is_deeply( refs($repo), $before, 'local board and tombstone OIDs unchanged' );
    is_deeply( refs($remote), $remote_before, 'remote OIDs unchanged' );
  };
}
}

##############################################################################
# t/82-materialize-import-safety.t
{
package P_82_materialize_import_safety;

use strict;
use warnings;
use Test::More;
use lib 't/lib';
use TestGit qw( require_git_c );
require_git_c();
use TestKarr qw( run_karr );
use File::Temp qw( tempdir );
use Path::Tiny qw( path );
use YAML::XS qw( LoadFile );

use App::karr::Git;
use App::karr::BoardStore;
use App::karr::Task;

# The refs<->files bridge, four board tickets:
#
#   #48  `karr materialize` wrote its file view straight into the working tree:
#        it overwrote config.yml and removed every tasks/*.md, target unseen.
#        A repo with its own tracked tasks/ or config.yml lost them, from a
#        command that only reads the board.
#   #50  `karr import --yes` treated an existing but empty tasks/ as a view to
#        import, so it deleted every task ref and reported success.
#   #60  the materialized config.yml was unreadable to kanban-md -- the point
#        of the bridge -- because Perl's 1/0 are YAML integers where the Go
#        schema wants bools, and next_id (validated >= 1) was never written.
#   #70  import wrote refs as it parsed, so one malformed card aborted the run
#        mid-write and left the board half updated, with the offending file
#        never named.

# In-process runner (t/lib/TestKarr.pm): same ($cwd, @argv) signature and
# { exit, stdout, stderr } return as the open3 helper this file used to carry,
# dispatched through the shared App::karr::Dispatch path. KARR_TEST_SUBPROC=1
# restores the old open3 path.
sub _run_karr { return run_karr(@_) }

sub _init_repo {
  my $repo = tempdir( CLEANUP => 1 );
  system( 'git', 'init', '-q', $repo );
  system( 'git', '-C', $repo, 'config', 'user.email', 'test@example.com' );
  system( 'git', '-C', $repo, 'config', 'user.name', 'Test User' );
  return $repo;
}

sub _build_init_board {
  my ( $name, @titles ) = @_;
  my $repo = _init_repo();
  is( _run_karr( $repo, 'init', '--name', $name )->{exit}, 0, "board '$name' initialized" );
  is( _run_karr( $repo, 'create', $_ )->{exit}, 0, "created: $_" ) for @titles;
  return $repo;
}

# k402: the board is built once per distinct argument list and copied for
# every later caller; no test sees the template itself. MSWin32 has no cp and
# builds every board afresh.
my %TEMPLATE_INIT_BOARD;

sub _init_board {
    return _build_init_board(@_) if $^O eq 'MSWin32';
    my $from = $TEMPLATE_INIT_BOARD{ join( "\0", @_ ) } //= _build_init_board(@_);
    require File::Temp;
    my $copy = File::Temp::tempdir( CLEANUP => 1 );
    system( 'cp', '-Rp', "$from/.", $copy ) == 0 or die "copy the board template: $from";
    return ref $from ? path($copy) : $copy;
}

sub _task_ids {
  my ($repo) = @_;
  return [ sort { $a <=> $b } App::karr::Git->new( dir => $repo )->list_task_refs ];
}

sub _titles {
  my ($repo) = @_;
  my $git = App::karr::Git->new( dir => $repo );
  return { map { $_ => $git->load_task_ref($_)->title } $git->list_task_refs };
}

# A file the pre-fix code deletes has to be reportable as a failed assertion,
# not as a die that takes the rest of the file down with it.
sub _slurp {
  my ($file) = @_;
  return $file->exists ? $file->slurp_utf8 : "<missing: $file>";
}

# ---------------------------------------------------------------- ticket #48

subtest 'materialize refuses to overwrite or delete project files' => sub {
  my $repo = _init_repo();
  my $root = path($repo);

  # A project that already owns both names materialize writes to, and that
  # additionally keeps a card-shaped file under tasks/ -- the one shape the
  # sweep would otherwise remove.
  $root->child('tasks')->mkpath;
  $root->child('tasks')->child('001-legacy-card.md')->spew_utf8("# Legacy\n");
  $root->child('config.yml')->spew_utf8("service: payments\n");
  system( 'git', '-C', $repo, 'add', 'tasks/001-legacy-card.md', 'config.yml' );
  system( 'git', '-C', $repo, 'commit', '-qm', 'project files' );

  is( _run_karr( $repo, 'init', '--name', 'Clobber Board' )->{exit}, 0, 'board initialized' );
  is( _run_karr( $repo, 'create', 'A task' )->{exit}, 0, 'task created' );

  my $rv = _run_karr( $repo, 'materialize', '.' );
  isnt( $rv->{exit}, 0, 'materialize refuses instead of clobbering' );
  like( $rv->{stderr}, qr/already holds/, 'stderr says why it refused' );
  like( $rv->{stderr}, qr/\bconfig\.yml\b/,          'the tracked config.yml is named' );
  like( $rv->{stderr}, qr/tasks\/001-legacy-card\.md/, 'the tracked card is named' );

  is( _slurp( $root->child('config.yml') ), "service: payments\n",
    "the project's own config.yml is untouched" );
  is( _slurp( $root->child('tasks')->child('001-legacy-card.md') ), "# Legacy\n",
    "the project's own card is still there" );

  # Refusing means refusing before any write, not writing the board and then
  # complaining: no card of our own may have been laid down either.
  my @cards = grep { $_->basename ne '001-legacy-card.md' }
    $root->child('tasks')->children(qr/\.md$/);
  is_deeply( \@cards, [], 'nothing was materialized on the refusal path' );
};

# ---------------------------------------------------------------- ticket #50

# ---------------------------------------------------------------- ticket #60

subtest 'the materialized config is one kanban-md can load' => sub {
  my $repo = _init_board( 'Interop Board', 'Interop task' );
  is( _run_karr( $repo, 'materialize', '.' )->{exit}, 0, 'view materialized' );

  my $config_file = path($repo)->child('config.yml');
  my $raw = $config_file->slurp_utf8;

  # go-yaml refuses to unmarshal `1` into a Go bool, and every one of these is
  # typed bool in kanban-md's schema, so an integer here makes the whole board
  # unreadable to it. Assert on the text: a Perl-side reload cannot tell a YAML
  # `true` from a YAML `1`.
  like( $raw, qr/^\s*(?:-\s*)?require_claim:\s*true\s*$/m,
    'require_claim is a YAML boolean' );
  # bypass_column_wip used to be checked here as well -- it sat on the default
  # expedite class until #227 removed the class WIP keys karr never enforced, so
  # a default board's view no longer carries one. The key is still typed as a
  # boolean for the boards that do carry it (t/129 pins that); what stands in for
  # it here is karr's own boolean, which kanban-md ignores but go-yaml still has
  # to parse.
  like( $raw, qr/^\s*(?:-\s*)?enabled:\s*true\s*$/m,
    'foundation.enabled is a YAML boolean' );
  unlike( $raw, qr/^\s*(?:-\s*)?(?:require_claim|bypass_column_wip|enabled):\s*[01]\s*$/m,
    'no boolean key is written as an integer' );

  # kanban-md validates next_id >= 1 and rejects a config without it.
  my $config = LoadFile( $config_file->stringify );
  ok( defined $config->{next_id}, 'next_id is present in the view' );
  cmp_ok( $config->{next_id}, '>=', 1, 'next_id is >= 1' );

  my $store = App::karr::BoardStore->new( git => App::karr::Git->new( dir => $repo ) );
  is( $config->{next_id}, $store->peek_next_id,
    'and it carries the id refs/karr/meta/next-id would hand out next' );

  # The counter stays in the ref: importing the view back must not turn it into
  # a config override.
  is( _run_karr( $repo, 'import', '.', '--yes' )->{exit}, 0, 'the view imports back cleanly' );
  my $overrides = App::karr::Git->new( dir => $repo )->read_config_ref;
  ok( !exists $overrides->{next_id}, 'import does not fold next_id into refs/karr/config' );
  is( $store->peek_next_id, $config->{next_id}, 'and the next-id ref is unchanged' );
};

# ---------------------------------------------------------------- ticket #70

subtest 'a malformed card aborts the whole import, changing nothing' => sub {
  my $repo = _init_board( 'Atomic Board', 'Task one', 'Task two', 'Task three' );
  is( _run_karr( $repo, 'materialize', '.' )->{exit}, 0, 'view materialized' );

  my $before = _titles($repo);
  my $tasks  = path($repo)->child('tasks');

  # A view that changes something on every axis import touches: a rewritten
  # card, a removed card (which the prune would delete) -- and one broken file.
  my $one = $tasks->child('001-task-one.md');
  ( my $edited = $one->slurp_utf8 ) =~ s/^title: Task one$/title: Renamed one/m;
  $one->spew_utf8($edited);
  $tasks->child('003-task-three.md')->remove;
  $tasks->child('004-broken.md')->spew_utf8("no frontmatter at all\n");

  my $rv = _run_karr( $repo, 'import', '.', '--yes' );
  isnt( $rv->{exit}, 0, 'import fails on the malformed card' );
  like( $rv->{stderr}, qr/004-broken\.md/, 'the offending file is named' );
  like( $rv->{stderr}, qr/No refs were changed/, 'stderr promises the board is untouched' );

  is_deeply( _titles($repo), $before, 'no task ref was rewritten' );
  is_deeply( _task_ids($repo), [ 1, 2, 3 ], 'and the prune never ran either' );
};

subtest 'every unparseable card is named, not just the first' => sub {
  my $repo = _init_board( 'Naming Board', 'Fine' );
  is( _run_karr( $repo, 'materialize', '.' )->{exit}, 0, 'view materialized' );

  my $tasks = path($repo)->child('tasks');
  $tasks->child('002-no-frontmatter.md')->spew_utf8("just prose\n");
  $tasks->child('003-no-id.md')->spew_utf8("---\ntitle: nameless\n---\n");

  my $rv = _run_karr( $repo, 'import', '.', '--yes' );
  isnt( $rv->{exit}, 0, 'import fails' );
  like( $rv->{stderr}, qr/002-no-frontmatter\.md/, 'the first bad file is named' );
  like( $rv->{stderr}, qr/003-no-id\.md/,          'the second bad file is named too' );
  like( $rv->{stderr}, qr/2 of 3 task file\(s\)/,  'and the count is reported' );
};

subtest 'a CRLF card is rejected by name, not as a bare parse error' => sub {
  # Task->_parse_content requires a literal "\A---\n" for kanban-md parity, so
  # a CRLF card is invalid on purpose. What was missing was which file it was.
  my $repo = _init_board( 'CRLF Board', 'Fine' );
  is( _run_karr( $repo, 'materialize', '.' )->{exit}, 0, 'view materialized' );

  my $tasks = path($repo)->child('tasks');
  ( my $crlf = $tasks->child('001-fine.md')->slurp_utf8 ) =~ s/\n/\r\n/g;
  $tasks->child('002-crlf.md')->spew_utf8($crlf);

  my $rv = _run_karr( $repo, 'import', '.', '--yes' );
  isnt( $rv->{exit}, 0, 'import fails' );
  like( $rv->{stderr}, qr/002-crlf\.md/, 'the CRLF file is named' );
};

subtest 'Task->from_file names the file it could not parse' => sub {
  my $dir  = path( tempdir( CLEANUP => 1 ) );
  my $file = $dir->child('001-broken.md');
  $file->spew_utf8("no frontmatter at all\n");

  my $err = '';
  eval { App::karr::Task->from_file($file); 1 } or $err = $@;
  like( $err, qr/Invalid task format/, 'still reports what went wrong' );
  like( $err, qr/\Q001-broken.md\E/,   'and which file it went wrong in' );

  my $missing = $dir->child('002-no-id.md');
  $missing->spew_utf8("---\ntitle: nameless\n---\n");
  $err = '';
  eval { App::karr::Task->from_file($missing); 1 } or $err = $@;
  like( $err, qr/\Q002-no-id.md\E/, 'a rejected frontmatter names its file too' );
};
}

##############################################################################
# t/55-materialize-import.t
{
package P_55_materialize_import;

use strict;
use warnings;
use Test::More;
use lib 't/lib';
use TestGit qw( require_git_c );
require_git_c();
use TestKarr qw( run_karr run_karr_stdin );
use File::Temp qw( tempdir );
use Path::Tiny qw( path );
use JSON::MaybeXS qw( decode_json );
use Encode qw( encode_utf8 decode FB_CROAK LEAVE_SRC );

use App::karr::Git;
use App::karr::Task;

# Ticket #21: `karr materialize DIR` writes refs/karr/* out as a disposable
# kanban-md file view (config.yml + tasks/*.md) and `karr import DIR` reads
# such a view back into refs. materialize reads only (no sync); import
# mutates refs, so it needs a --yes guard and preserves task timestamps
# verbatim (the serialize_from path, pinned by the timestamp subtest below).
#
# Ticket #63: the assertions here were right all along -- only the fixtures were
# ASCII, which is why the round trip stayed green while materialize was writing
# triple-encoded files (#53). The fixtures below carry non-ASCII, handed to the
# child as the UTF-8 octets a shell would deliver.
my $TITLE = "Only t\x{e5}sk \x{2014} \x{fc}";
my $BODY  = "Caf\x{e9} \x{2014} na\x{ef}ve";
my $TAG   = "gr\x{fc}n";

# In-process runner (t/lib/TestKarr.pm): same ($cwd, $stdin, @argv) signature
# and { exit, stdout, stderr } return as the open3 helper this file used to
# carry, dispatched through the shared App::karr::Dispatch path.
# KARR_TEST_SUBPROC=1 restores the old open3 path.
sub _run_karr {
    my ( $cwd, $stdin, @argv ) = @_;
    return defined $stdin
        ? run_karr_stdin( $cwd, $stdin, @argv )
        : run_karr( $cwd, @argv );
}

sub _init_repo {
  my $repo = tempdir( CLEANUP => 1 );
  system( 'git', 'init', '-q', $repo );
  system( 'git', '-C', $repo, 'config', 'user.email', 'test@example.com' );
  system( 'git', '-C', $repo, 'config', 'user.name', 'Test User' );
  return $repo;
}

sub _build_init_board {
  my ( $name, @tasks ) = @_;
  my $repo = _init_repo();
  is( _run_karr( $repo, undef, 'init', '--name', $name )->{exit}, 0, "board '$name' initialized" );
  for my $t (@tasks) {
    is( _run_karr( $repo, undef, 'create', @$t )->{exit}, 0, "created: $t->[0]" );
  }
  return $repo;
}

# k402: the board is built once per distinct argument list and copied for
# every later caller; no test sees the template itself. MSWin32 has no cp and
# builds every board afresh.
my %TEMPLATE_INIT_BOARD;

sub _init_board {
    return _build_init_board(@_) if $^O eq 'MSWin32';
    my $from = $TEMPLATE_INIT_BOARD{ join( "\0", $_[0], map { "@$_" } @_[ 1 .. $#_ ] ) } //= _build_init_board(@_);
    require File::Temp;
    my $copy = File::Temp::tempdir( CLEANUP => 1 );
    system( 'cp', '-Rp', "$from/.", $copy ) == 0 or die "copy the board template: $from";
    return ref $from ? path($copy) : $copy;
}

subtest 'materialize writes a kanban-md file view that round-trips the refs' => sub {
  my $repo = _init_board( 'View Board',
    [ 'First task', '--priority', 'high', '--body', encode_utf8($BODY), '--tags', encode_utf8($TAG) ],
    [ 'Second task' ],
  );

  my $rv = _run_karr( $repo, undef, 'materialize', '.' );
  is( $rv->{exit}, 0, 'materialize exits 0' );
  like( $rv->{stderr}, qr/Materialized 2 task\(s\)/, 'reports the number of tasks written' );

  my $root = path($repo);
  ok( $root->child('config.yml')->exists, 'config.yml written into DIR' );
  like( $root->child('config.yml')->slurp_utf8, qr/View Board/, 'config.yml carries the board name' );

  my @files = sort map { $_->basename } $root->child('tasks')->children(qr/\.md$/);
  is_deeply( \@files, [ '001-first-task.md', '002-second-task.md' ], 'both cards materialized as files' );

  my $card = $root->child('tasks')->child('001-first-task.md');
  my $t1 = App::karr::Task->from_file($card);
  is( $t1->id,       1,            'materialized file has the ref id' );
  is( $t1->title,    'First task', 'materialized file round-trips the title from refs' );
  is( $t1->priority, 'high',       'materialized file round-trips the priority from refs' );
  is( $t1->body,     $BODY,        'materialized file round-trips a non-ASCII body' );
  is_deeply( $t1->tags, [$TAG],    'materialized file round-trips a non-ASCII tag' );

  # from_file decodes, so it cannot tell singly- from multiply-encoded content
  # on its own. Look at the bytes on disk: kanban-md has to be able to read them.
  my $raw = do { open my $fh, '<:raw', "$card" or die $!; local $/; <$fh> };
  ok( index( $raw, encode_utf8($BODY) ) >= 0, 'the file holds singly-encoded UTF-8' );
  ok( defined eval { decode( 'UTF-8', $raw, FB_CROAK | LEAVE_SRC ) }, 'the file is valid UTF-8' );
};

subtest 'materialize --json always emits a task array' => sub {
  my $repo = _init_board( 'Json Board', [ encode_utf8($TITLE) ] );

  my $rv = _run_karr( $repo, undef, 'materialize', '.', '--json' );
  is( $rv->{exit}, 0, 'materialize --json exits 0' );

  my $data = decode_json( $rv->{stdout} );
  is( ref $data, 'ARRAY', 'a one-task board still yields an array, not a bare object' );
  is( scalar @$data, 1, 'one task in the payload' );
  is( $data->[0]{id},    1,      'task id present in json' );
  is( $data->[0]{title}, $TITLE, 'task title present in json' );
  ok( index( $rv->{stdout}, encode_utf8($TITLE) ) >= 0,
    'stdout carries the title as singly-encoded UTF-8' );
};

subtest 'import requires --yes and is a no-op on refs without it' => sub {
  my $repo = _init_board( 'Guard Board', [ 'Keep me' ] );
  is( _run_karr( $repo, undef, 'materialize', '.' )->{exit}, 0, 'view materialized' );

  # Edit the file view so we can prove nothing lands without --yes.
  my $file = ( path($repo)->child('tasks')->children(qr/\.md$/) )[0];
  my $edited = $file->slurp_utf8;
  $edited =~ s/Keep me/Renamed away/;
  $file->spew_utf8($edited);

  my $rv = _run_karr( $repo, undef, 'import', '.' );
  isnt( $rv->{exit}, 0, 'import without --yes fails' );
  like( $rv->{stderr}, qr/--yes/, 'stderr tells the user to re-run with --yes' );

  my $show = _run_karr( $repo, undef, 'show', '1', '--json' );
  my $task = decode_json( $show->{stdout} );
  is( $task->{title}, 'Keep me', 'the refused import did not change the ref' );
};

subtest 'import --yes reads the edited file view back into refs' => sub {
  my $repo = _init_board( 'Import Board', [ 'Before' ] );
  is( _run_karr( $repo, undef, 'materialize', '.' )->{exit}, 0, 'view materialized' );

  my $file = ( path($repo)->child('tasks')->children(qr/\.md$/) )[0];
  my $edited = $file->slurp_utf8;
  $edited =~ s/Before/$TITLE/;
  $file->spew_utf8($edited);

  my $rv = _run_karr( $repo, undef, 'import', '.', '--yes' );
  is( $rv->{exit}, 0, 'import --yes exits 0' );
  like( $rv->{stderr}, qr/Imported 1 task\(s\)/, 'reports the number of tasks imported' );

  my $show = _run_karr( $repo, undef, 'show', '1', '--json' );
  my $task = decode_json( $show->{stdout} );
  is( $task->{title}, $TITLE, 'the non-ASCII edit in the file view landed in refs' );

  # The ref is the canonical state; assert its bytes rather than only what show
  # renders, so a compensating pair of encode/decode errors cannot hide here.
  my $git = App::karr::Git->new( dir => $repo );
  is( $git->load_task_ref(1)->title, $TITLE, 'and the ref itself holds the characters' );
};

subtest 'import preserves task timestamps verbatim' => sub {
  my $repo = _init_board( 'Stamp Board', [ 'Timeless' ] );
  is( _run_karr( $repo, undef, 'materialize', '.' )->{exit}, 0, 'view materialized' );

  # Backdate the materialized card's `updated` stamp; a faithful import must
  # not bump it (the serialize_from contract).
  my $backdated = '2020-01-01T00:00:00Z';
  my $file = ( path($repo)->child('tasks')->children(qr/\.md$/) )[0];
  my $edited = $file->slurp_utf8;
  $edited =~ s/^updated:.*$/updated: $backdated/m;
  $file->spew_utf8($edited);

  is( _run_karr( $repo, undef, 'import', '.', '--yes' )->{exit}, 0, 'import --yes exits 0' );

  my $show = _run_karr( $repo, undef, 'show', '1', '--json' );
  my $task = decode_json( $show->{stdout} );
  is( $task->{updated}, $backdated, 'import kept the original updated timestamp' );
};

subtest 'import mirrors deletions from the file view' => sub {
  my $repo = _init_board( 'Delete Board',
    [ 'Stays' ],
    [ 'Goes away' ],
  );
  is( _run_karr( $repo, undef, 'materialize', '.' )->{exit}, 0, 'view materialized' );

  # Drop the second card from the view, then import: the matching ref must go.
  path($repo)->child('tasks')->child('002-goes-away.md')->remove;

  is( _run_karr( $repo, undef, 'import', '.', '--yes' )->{exit}, 0, 'import --yes exits 0' );

  my $git = App::karr::Git->new( dir => $repo );
  is_deeply( [ $git->list_task_refs ], [1], 'the removed card is dropped from refs, the kept one stays' );
};
}

##############################################################################
# t/102-import-config-reconcile.t
{
package P_102_import_config_reconcile;

use strict;
use warnings;
use Test::More;
use lib 't/lib';
use TestGit qw( require_git_c );
require_git_c();
use TestKarr qw( run_karr );
use File::Temp qw( tempdir );
use Path::Tiny qw( path );

use App::karr::Git;
use App::karr::BoardStore;

# `karr import` used to replace refs/karr/config with whatever the file view
# held. The file view cannot hold everything the board does, so two things went
# wrong on an ordinary interop round trip -- karr disable, karr materialize,
# kanban list, karr import --yes:
#
#   #87  kanban-md rewrites config.yml the moment it loads one (it migrates the
#        version and re-serializes from its Go structs), and karr's
#        `foundation` key is not in that schema, so it vanishes. Import then
#        read the board as never having been disabled and turned it back ON --
#        karr-foundation resumed running agents on a board the maintainer had
#        switched off, with nothing warning at any step.
#   #88  the same round trip recorded kanban-md's migrated defaults -- version
#        10, its fully-expanded statuses, its whole tui block -- as deliberate
#        per-board overrides, because diffing them against karr's defaults sees
#        them as changed. The board then carried a frozen copy of another
#        tool's defaults and stopped following karr's own.
#
# The fixture below is not a guess at what kanban-md writes: it is the verbatim
# config.yml a kanban-md binary built from the reference implementation left
# behind after `kanban-md list` on a karr-materialized view, board name and
# next_id aside.

# In-process runner (t/lib/TestKarr.pm): same ($cwd, @argv) signature and
# { exit, stdout, stderr } return as the open3 helper this file used to carry,
# dispatched through the shared App::karr::Dispatch path. KARR_TEST_SUBPROC=1
# restores the old open3 path.
sub _run_karr { return run_karr(@_) }

sub _init_repo {
  my $repo = tempdir( CLEANUP => 1 );
  system( 'git', 'init', '-q', $repo );
  system( 'git', '-C', $repo, 'config', 'user.email', 'test@example.com' );
  system( 'git', '-C', $repo, 'config', 'user.name', 'Test User' );
  return $repo;
}

# A board with one card, materialized, ready for the other tool to chew on.
sub _build_materialized_board {
  my (@karr_setup) = @_;
  my $repo = _init_repo();
  is( _run_karr( $repo, 'init', '--name', 'Round Trip' )->{exit}, 0, 'board initialized' );
  is( _run_karr( $repo, 'create', 'A card' )->{exit},             0, 'card created' );
  is( _run_karr( $repo, @$_ )->{exit}, 0, "karr @$_" ) for @karr_setup;
  is( _run_karr( $repo, 'materialize', '.' )->{exit}, 0, 'materialized' );
  return $repo;
}

# k402: the board is built once per distinct argument list and copied for
# every later caller; no test sees the template itself. MSWin32 has no cp and
# builds every board afresh.
my %TEMPLATE_MATERIALIZED_BOARD;

sub _materialized_board {
    return _build_materialized_board(@_) if $^O eq 'MSWin32';
    my $from = $TEMPLATE_MATERIALIZED_BOARD{ join( "\0", map { "@$_" } @_ ) } //= _build_materialized_board(@_);
    require File::Temp;
    my $copy = File::Temp::tempdir( CLEANUP => 1 );
    system( 'cp', '-Rp', "$from/.", $copy ) == 0 or die "copy the board template: $from";
    return ref $from ? path($copy) : $copy;
}

# What kanban-md leaves in config.yml after loading a karr-materialized view.
sub _kanban_md_rewrote {
  my ($repo) = @_;
  path($repo)->child('config.yml')->spew_utf8( <<'END' );
version: 10
board:
    name: Round Trip
tasks_dir: tasks
statuses:
    - name: backlog
      show_duration: false
    - name: todo
    - name: in-progress
      require_claim: true
    - name: review
      require_claim: true
    - name: done
      show_duration: false
    - name: archived
      show_duration: false
priorities:
    - low
    - medium
    - high
    - critical
defaults:
    status: backlog
    priority: medium
    class: standard
claim_timeout: 1h
classes:
    - name: expedite
      wip_limit: 1
      bypass_column_wip: true
    - name: fixed-date
    - name: standard
    - name: intangible
tui:
    title_lines: 2
    age_thresholds:
        - after: 0s
          color: "242"
        - after: 1h
          color: "34"
        - after: 24h
          color: "226"
        - after: 72h
          color: "208"
        - after: 168h
          color: "196"
next_id: 2
END
  return $repo;
}

sub _overrides {
  my ($repo) = @_;
  return App::karr::Git->new( dir => $repo )->read_config_ref;
}

# The question karr-foundation actually asks before it runs agents on a board.
# Asserting on the raw override hash is not enough: a missing `foundation` key
# reads as falsy there while meaning the opposite here.
sub _foundation_enabled {
  my ($repo) = @_;
  return App::karr::BoardStore->new( git => App::karr::Git->new( dir => $repo ) )
    ->foundation_enabled;
}

subtest '#87 a kanban-md round trip cannot re-enable a disabled board' => sub {
  my $repo = _materialized_board( [ 'disable', '--reason', 'abandoned driver' ] );
  _kanban_md_rewrote($repo);

  is( _run_karr( $repo, 'import', '.', '--yes' )->{exit}, 0, 'import --yes exits 0' );

  is( _foundation_enabled($repo), 0,
    'karr-foundation still sees a board it must not touch' )
    or diag explain _overrides($repo);
  is( _overrides($repo)->{foundation}{reason}, 'abandoned driver',
    'and the board still says why it was disabled' );

  my $show = _run_karr( $repo, 'config', 'show' );
  like( $show->{stdout}, qr/^foundation\.enabled\s+0$/m,
    'karr config show agrees the board is off' );
};

subtest '#88 a round trip records no override the user did not make' => sub {
  my $repo   = _materialized_board( [ 'disable', '--reason', 'abandoned driver' ] );
  my $before = _overrides($repo);
  _kanban_md_rewrote($repo);

  is( _run_karr( $repo, 'import', '.', '--yes' )->{exit}, 0, 'import --yes exits 0' );

  is_deeply( _overrides($repo), $before,
    'the sparse overrides come back exactly as they went in' )
    or diag explain _overrides($repo);

  my $after = _overrides($repo);
  ok( !exists $after->{tui},
    "kanban-md's tui block is not adopted as board config" );
  ok( !exists $after->{statuses},
    'the migrated status list is not frozen in as an override' );
  is( $after->{version}, 1,
    "karr keeps its own config version, not kanban-md's" );
};

subtest 'a karr-only override the view cannot carry survives the round trip' => sub {
  # lock_timeout is karr's alone -- kanban-md's schema has no such key, so its
  # rewrite drops it exactly the way it drops foundation. Same bug, same fix.
  my $repo = _materialized_board( [ 'config', 'set', 'lock_timeout', '30m' ] );
  _kanban_md_rewrote($repo);

  is( _run_karr( $repo, 'import', '.', '--yes' )->{exit}, 0, 'import --yes exits 0' );
  is( _overrides($repo)->{lock_timeout}, '30m',
    'the lock_timeout override is not reset to the default' );
};

subtest 'a real edit in the file view still lands' => sub {
  # The reconcile must not turn import into a no-op: whatever the view carries
  # and karr models is still the view's to change.
  my $repo = _materialized_board( [ 'disable', '--reason', 'abandoned driver' ] );
  my $config = path($repo)->child('config.yml');
  my $yaml   = $config->slurp_utf8;
  $yaml =~ s/name: Round Trip/name: Renamed By Hand/
    or die 'fixture no longer carries the board name';
  $yaml =~ s/^  priority: medium$/  priority: high/m
    or die 'fixture no longer carries defaults.priority';
  $config->spew_utf8($yaml);

  is( _run_karr( $repo, 'import', '.', '--yes' )->{exit}, 0, 'import --yes exits 0' );

  my $after = _overrides($repo);
  is( $after->{board}{name}, 'Renamed By Hand', 'the renamed board lands' );
  is( $after->{defaults}{priority}, 'high',     'the changed default lands' );
  is( _foundation_enabled($repo), 0,
    'and the key the view never carried is still preserved' );
};

subtest 'a config.yml that is not a mapping is still refused' => sub {
  # Reading the view as a set of changes must not turn "this file is broken"
  # into "this file said nothing" -- the import still aborts, board untouched.
  my $repo = _materialized_board();
  path($repo)->child('config.yml')->spew_utf8("- not\n- a mapping\n");

  my $rv = _run_karr( $repo, 'import', '.', '--yes' );
  isnt( $rv->{exit}, 0, 'import fails' );
  like( $rv->{stderr}, qr/its config\.yml is not a mapping/,
    'and says what is wrong with the view, not "Not a HASH reference"' );
  unlike( $rv->{stderr}, qr/Not a HASH reference/,
    'no bare dereference error' );
  is( _overrides($repo)->{board}{name}, 'Round Trip',
    'the board config is untouched' );
};
}

##############################################################################
# t/58-import-next-id-seed.t
{
package P_58_import_next_id_seed;

use strict;
use warnings;
use Test::More;
use lib 't/lib';
use TestGit qw( require_git_c );
require_git_c();
use TestKarr qw( run_karr run_karr_stdin );
use File::Temp qw( tempdir );
use Path::Tiny qw( path );

use App::karr::Git;
use App::karr::BoardStore;
use App::karr::Task;

# Ticket #30: `karr import` deliberately does not require an existing board, so
# a kanban-md tasks/ view can bootstrap a fresh repo. serialize_from used to
# leave refs/karr/meta/next-id untouched, so on a boardless repo the ref was
# missing and the next `karr create` re-allocated from 1 -- colliding with the
# just-imported ids. serialize_from now seeds next-id past the highest imported
# id when the stored next-id is missing or stale, while leaving a next-id that
# is already ahead of the imported ids alone.

# In-process runner (t/lib/TestKarr.pm): same ($cwd, $stdin, @argv) signature
# and { exit, stdout, stderr } return as the open3 helper this file used to
# carry, dispatched through the shared App::karr::Dispatch path.
# KARR_TEST_SUBPROC=1 restores the old open3 path.
sub _run_karr {
    my ( $cwd, $stdin, @argv ) = @_;
    return defined $stdin
        ? run_karr_stdin( $cwd, $stdin, @argv )
        : run_karr( $cwd, @argv );
}

sub _init_repo {
  my $repo = tempdir( CLEANUP => 1 );
  system( 'git', 'init', '-q', $repo );
  system( 'git', '-C', $repo, 'config', 'user.email', 'test@example.com' );
  system( 'git', '-C', $repo, 'config', 'user.name', 'Test User' );
  return $repo;
}

# Lay down a bare kanban-md tasks/ view (no refs yet) carrying the given ids.
sub _write_view {
  my ( $repo, @ids ) = @_;
  my $tasks = path($repo)->child('tasks');
  $tasks->mkpath;
  for my $id (@ids) {
    App::karr::Task->new(
      id       => $id,
      title    => "Imported task $id",
      status   => 'backlog',
      priority => 'medium',
      class    => 'standard',
    )->save($tasks);
  }
  return $tasks;
}

subtest 'import into a fresh repo seeds next-id past the imported ids' => sub {
  my $repo = _init_repo();
  _write_view( $repo, 1, 2, 3 );

  my $git = App::karr::Git->new( dir => $repo );
  ok( !$git->ref_exists('refs/karr/meta/next-id'), 'fresh repo has no next-id ref' );

  my $imp = _run_karr( $repo, undef, 'import', '.', '--yes' );
  is( $imp->{exit}, 0, 'import --yes into a boardless repo exits 0' );

  my $created = _run_karr( $repo, undef, 'create', 'Fresh task' );
  is( $created->{exit}, 0, 'create after bootstrap import exits 0' );
  like( $created->{stdout}, qr/Created task 4:/,
    'the next create gets id 4, not a duplicate of an imported id' );

  is_deeply( [ $git->list_task_refs ], [ 1, 2, 3, 4 ],
    'no id collision: the imported ids and the new id are all distinct' );
};

subtest 'import bumps a stale next-id that would collide with the view' => sub {
  my $repo  = _init_repo();
  my $git   = App::karr::Git->new( dir => $repo );
  my $store = App::karr::BoardStore->new( git => $git );

  # next-id says 2 but the view carries ids up to 5 (e.g. an external edit that
  # added higher-numbered cards). Import must seed next-id past the highest id.
  $store->set_next_id(2);
  _write_view( $repo, 1, 2, 3, 4, 5 );

  $store->serialize_from( path($repo)->stringify );

  is( $store->peek_next_id, 6,
    'a next-id at or below the highest imported id is bumped past it' );
};
}

##############################################################################
# t/103-import-next-id-floor.t
{
package P_103_import_next_id_floor;

use strict;
use warnings;
use Test::More;
use lib 't/lib';
use TestGit qw( require_git_c );
require_git_c();
use File::Temp qw( tempdir );
use Path::Tiny qw( path );

use App::karr::Git;
use App::karr::BoardStore;
use App::karr::Task;

# Ticket #90. The id counter lives in refs/karr/meta/next-id, and `karr
# materialize` copies it into the file view because kanban-md validates it
# (#60) -- but `karr import` threw the view's copy away and re-seeded from the
# highest card it could see.
#
# That is only safe while the view's counter can never be ahead of its cards,
# and it can: kanban-md keeps next_id after a card is gone, on purpose. Its own
# rule for this value is max(stored, highest id + 1), never lower -- see
# syncNextID in internal/task/consistency.go -- so a kanban-md board that ever
# lost a card carries a counter past its highest id, and karr walked it back
# and handed the next `karr create` an id kanban-md had already retired.
#
# Verified against a kanban-md binary built from the reference implementation:
# three creates then removing the third card leaves next_id at 4 with 002 as
# the highest card, and kanban-md holds it at 4 across further loads.
#
# The counter moves forward across the bridge in both directions and never
# backwards. The t/58 block above pins the same seeding for a view with no config.yml at all,
# where there is no counter to read and nothing here changes.

sub _init_repo {
  my $repo = tempdir( CLEANUP => 1 );
  system( 'git', 'init', '-q', $repo );
  system( 'git', '-C', $repo, 'config', 'user.email', 'test@example.com' );
  system( 'git', '-C', $repo, 'config', 'user.name', 'Test User' );
  return $repo;
}

# A minimal file view: cards with the given ids, plus a config.yml carrying the
# counter -- the shape kanban-md leaves behind.
sub _write_view {
  my ( $repo, $next_id, @ids ) = @_;
  my $tasks = path($repo)->child('tasks');
  $tasks->mkpath;
  for my $id (@ids) {
    App::karr::Task->new(
      id       => $id,
      title    => "Imported task $id",
      status   => 'backlog',
      priority => 'medium',
      class    => 'standard',
    )->save($tasks);
  }
  path($repo)->child('config.yml')->spew_utf8( <<"END" );
version: 1
board:
  name: Bridged Board
next_id: $next_id
END
  return $tasks;
}

sub _store {
  my ($repo) = @_;
  return App::karr::BoardStore->new( git => App::karr::Git->new( dir => $repo ) );
}

subtest 'a view counter ahead of its cards is adopted, not walked back' => sub {
  my $repo  = _init_repo();
  my $store = _store($repo);
  # What a kanban-md board looks like once it has lost a card: cards 1 and 2,
  # counter already at 9 because ids 3..8 were handed out and are gone.
  _write_view( $repo, 9, 1, 2 );

  $store->serialize_from( path($repo)->stringify );

  is( $store->peek_next_id, 9,
    'the counter the other tool reached survives the crossing' );
  is( $store->allocate_next_id, 9,
    'so the next created task cannot collide with a retired id' );
};

subtest 'a view counter behind its cards is still seeded past them' => sub {
  my $repo  = _init_repo();
  my $store = _store($repo);
  # A hand-edited or stale view: the config says 2 but there are cards up to 5.
  _write_view( $repo, 2, 1, 2, 3, 4, 5 );

  $store->serialize_from( path($repo)->stringify );

  is( $store->peek_next_id, 6,
    'the highest card still sets the floor when the view lags behind it' );
};

subtest 'a counter already ahead of the view is left alone' => sub {
  my $repo  = _init_repo();
  my $store = _store($repo);
  $store->set_next_id(20);
  _write_view( $repo, 9, 1, 2 );

  $store->serialize_from( path($repo)->stringify );

  is( $store->peek_next_id, 20,
    'import never lowers a healthy board counter to match the view' );
};

subtest 'a next_id the view cannot mean is ignored' => sub {
  my $repo  = _init_repo();
  my $store = _store($repo);
  _write_view( $repo, 3, 1, 2 );
  # Replace the counter with something that is not one.
  my $config = path($repo)->child('config.yml');
  ( my $yaml = $config->slurp_utf8 ) =~ s/^next_id: 3$/next_id: "not a number"/m
    or die 'fixture no longer carries next_id';
  $config->spew_utf8($yaml);

  $store->serialize_from( path($repo)->stringify );

  is( $store->peek_next_id, 3,
    'the cards alone decide when the view\'s counter is unusable' );
};
}

##############################################################################
# t/126-scalar-list-frontmatter.t
{
package P_126_scalar_list_frontmatter;

use strict;
use warnings;
use Test::More;
use lib 't/lib';
use TestGit qw( require_git_c );
require_git_c();
use TestKarr qw( run_karr );
use File::Temp qw( tempdir );
use Path::Tiny qw( path );

use App::karr::Git;
use App::karr::Task;

# Ticket #125: a scalar where a list belongs -- `depends_on: 1`, `tags: urgent`
# -- passed the parse gate and died only when the write dereferenced it in
# to_frontmatter:
#
#   Can't use string ("1") as an ARRAY ref while "strict refs" in use
#     at lib/App/karr/Task.pm line 335.
#
# A raw Perl message with a source location (the #77 class), and worse, it fired
# mid-import: `karr import --yes` of a hand-edited view had already run
# save_config and written every card sorted before the bad one when it died, and
# the prune never ran -- exactly the half-import serialize_from promises cannot
# happen (ticket #70). Nothing karr writes itself can carry a scalar there; a
# hand-written or third-party card in a materialized view can, and `tags` is the
# field people actually type by hand.
#
# The fix refuses the scalar at the parse gate, in Task::BUILD next to the other
# frontmatter normalisation (#58, #98), so from_file names the field and the
# file, and serialize_from's all-or-nothing gate catches it before any ref
# moves. An empty or null value is not a scalar value: per the #98 interop rule
# it is the same state as "absent" and loads as the empty list.

# In-process runner (t/lib/TestKarr.pm): same ($cwd, @argv) signature and
# { exit, stdout, stderr } return as the open3 helper this file used to carry,
# dispatched through the shared App::karr::Dispatch path. KARR_TEST_SUBPROC=1
# restores the old open3 path.
sub _run_karr { return run_karr(@_) }

sub _init_repo {
  my $repo = tempdir( CLEANUP => 1 );
  system( 'git', 'init', '-q', $repo );
  system( 'git', '-C', $repo, 'config', 'user.email', 'test@example.com' );
  system( 'git', '-C', $repo, 'config', 'user.name', 'Test User' );
  return $repo;
}

sub _build_init_board {
  my ( $name, @titles ) = @_;
  my $repo = _init_repo();
  is( _run_karr( $repo, 'init', '--name', $name )->{exit}, 0, "board '$name' initialized" );
  is( _run_karr( $repo, 'create', $_ )->{exit}, 0, "created: $_" ) for @titles;
  return $repo;
}

# k402: the board is built once per distinct argument list and copied for
# every later caller; no test sees the template itself. MSWin32 has no cp and
# builds every board afresh.
my %TEMPLATE_INIT_BOARD;

sub _init_board {
    return _build_init_board(@_) if $^O eq 'MSWin32';
    my $from = $TEMPLATE_INIT_BOARD{ join( "\0", @_ ) } //= _build_init_board(@_);
    require File::Temp;
    my $copy = File::Temp::tempdir( CLEANUP => 1 );
    system( 'cp', '-Rp', "$from/.", $copy ) == 0 or die "copy the board template: $from";
    return ref $from ? path($copy) : $copy;
}

sub _task_ids {
  my ($repo) = @_;
  return [ sort { $a <=> $b } App::karr::Git->new( dir => $repo )->list_task_refs ];
}

sub _titles {
  my ($repo) = @_;
  my $git = App::karr::Git->new( dir => $repo );
  return { map { $_ => $git->load_task_ref($_)->title } $git->list_task_refs };
}

sub card {
  my (%extra) = @_;
  my $fm = join '', map { "$_: $extra{$_}\n" } sort keys %extra;
  return "---\nid: 1\ntitle: Interop card\nstatus: backlog\n"
    . "priority: medium\nclass: standard\n"
    . "created: 2026-01-01T00:00:00Z\nupdated: 2026-01-01T00:00:00Z\n"
    . $fm . "---\n";
}

subtest 'a scalar list field is refused at the parse gate' => sub {
  for my $case ( [ tags => 'urgent' ], [ depends_on => 1 ] ) {
    my ( $field, $value ) = @$case;
    my $err = '';
    eval { App::karr::Task->from_string( card( $field => $value ) ); 1 }
      or $err = $@;
    ok( length $err, "$field: $value does not pass the parse gate" )
      or next;
    like( $err, qr/\AFrontmatter field '\Q$field\E' must be a list, not a single value\n\z/,
      "$field: the refusal names the field" );
  }
};

subtest 'a mapping is refused too' => sub {
  # `depends_on: {a: 1}` used to die as "Not an ARRAY reference" at the same
  # dereference. Same gate, same shape of message.
  for my $field (qw( tags depends_on )) {
    my $err = '';
    eval { App::karr::Task->from_string( card( $field => '{a: 1}' ) ); 1 }
      or $err = $@;
    like( $err, qr/\AFrontmatter field '\Q$field\E' must be a list\n\z/,
      "$field: a mapping is refused by field name" );
  }
};

subtest 'the refusal carries no source location' => sub {
  # The #77 rule: where karr keeps its source is never the reader's problem.
  for my $field (qw( tags depends_on )) {
    my $err = '';
    eval { App::karr::Task->from_string( card( $field => 'scalar' ) ); 1 }
      or $err = $@;
    unlike( $err, qr/ at \S+ line \d+/, "$field: no 'at ... line N'" );
    unlike( $err, qr{lib/App/karr},     "$field: no lib path" );
  }
};

subtest 'an empty or null list field loads as the empty list' => sub {
  # Present but empty is "absent" on the kanban-md side (omitempty), the same
  # interop state ticket #98 normalizes for the optional scalars. Pre-fix these
  # died in to_markdown as "Can't use an undefined value as an ARRAY ref".
  for my $spelling ( q{""}, '~' ) {
    my $task = App::karr::Task->from_string(
      card( tags => $spelling, depends_on => $spelling ) );
    is_deeply( $task->tags,       [], "tags: $spelling loads as []" );
    is_deeply( $task->depends_on, [], "depends_on: $spelling loads as []" );
    my $md = eval { $task->to_markdown };
    ok( defined $md, "and the card writes ($spelling)" ) or diag($@);
    unlike( $md, qr/^(?:tags|depends_on):/m, 'with neither key in the document' );
  }
};

subtest 'from_file names the file as well as the field' => sub {
  my $dir  = path( tempdir( CLEANUP => 1 ) );
  my $file = $dir->child('002-scalar-depends.md');
  $file->spew_utf8( card( depends_on => 1 ) );

  my $err = '';
  eval { App::karr::Task->from_file($file); 1 } or $err = $@;
  like( $err, qr/Frontmatter field 'depends_on' must be a list/,
    'the field is named' );
  like( $err, qr/\Q002-scalar-depends.md\E/, 'and so is the file' );
};

# The ticket's reproduced scenario: a view edited on every axis import touches
# -- a renamed card, a scalar depends_on, a deleted card. Pre-fix the import
# died mid-write: card 1 was rewritten, card 2 was not, card 3 was never pruned,
# and stderr was the raw Perl line with the lib path.
subtest 'a scalar list field aborts the whole import, changing nothing' => sub {
  my $repo = _init_board( 'Gate Board', 'Task one', 'Task two', 'Task three' );
  is( _run_karr( $repo, 'materialize', '.' )->{exit}, 0, 'view materialized' );

  my $before = _titles($repo);
  my $tasks  = path($repo)->child('tasks');

  my $one = $tasks->child('001-task-one.md');
  ( my $edited = $one->slurp_utf8 ) =~ s/^title: Task one$/title: Renamed one/m;
  $one->spew_utf8($edited);

  my $two = $tasks->child('002-task-two.md');
  ( my $scalar = $two->slurp_utf8 ) =~ s/\A---\n/---\ndepends_on: 1\n/;
  $two->spew_utf8($scalar);

  $tasks->child('003-task-three.md')->remove;

  my $rv = _run_karr( $repo, 'import', '.', '--yes' );
  isnt( $rv->{exit}, 0, 'import fails on the scalar list field' );
  like( $rv->{stderr}, qr/002-task-two\.md/, 'the offending file is named' );
  like( $rv->{stderr}, qr/Frontmatter field 'depends_on' must be a list/,
    'and so is the field' );
  like( $rv->{stderr}, qr/No refs were changed/,
    'stderr promises the board is untouched' );
  unlike( $rv->{stderr}, qr/ARRAY ref|lib\/App\/karr\/Task\.pm| at \S+ line \d+/,
    'and carries no raw Perl dereference error' );

  is_deeply( _titles($repo), $before, 'no task ref was rewritten' );
  is_deeply( _task_ids($repo), [ 1, 2, 3 ], 'and the prune never ran either' );
};
}

done_testing;
