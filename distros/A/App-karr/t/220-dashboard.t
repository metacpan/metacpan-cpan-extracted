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
# t/220-dashboard.t
{
package P_220_dashboard;

use strict;
use warnings;
use Test::More;
use lib 't/lib';
use TestGit qw( require_git_c );
require_git_c();
use File::Temp qw( tempdir );
use Path::Tiny qw( path );
use YAML::XS qw( Dump );
use JSON::MaybeXS qw( decode_json );
use Encode qw( decode );

use App::karr::Git;
use App::karr::BoardStore;
use App::karr::Task;
use App::karr::Cmd::Dashboard;

# Ticket #220: `karr dashboard` -- a configuration-free, multi-board overview
# of every karr board found under a directory tree. This pins the five areas
# the spec called out as the minimum: a tree with boarded and board-less
# repos, the depth limit, a board with non-default status names (#67 -- status
# names are per-board configurable and nothing here may hardcode them), --json,
# and that NO_COLOR (in this rig, simply not writing to a real tty) leaves no
# escape sequences in the output. Two more are pinned alongside them because
# they were exercised manually while building the command and are cheap to
# keep: never descending into a symlinked directory (loop safety) and never
# aborting the whole scan on one unreadable directory.
#
# Always throwaway repos under File::Temp; this never touches the developer's
# real board.

# ---------------------------------------------------------------------------
# Helpers
# ---------------------------------------------------------------------------

sub _git_repo {
  my ($dir) = @_;
  $dir->mkpath;
  system( 'git', 'init', '-q', "$dir" ) == 0        or die 'git init failed';
  system( 'git', '-C', "$dir", 'config', 'user.email', 'test@example.com' ) == 0
    or die 'git config email failed';
  system( 'git', '-C', "$dir", 'config', 'user.name', 'Test User' ) == 0
    or die 'git config name failed';
  return $dir;
}

# Git repo + an initialized karr board, ready for save_task. %opt: name,
# statuses (arrayref, to exercise #67 -- a board naming its own columns).
sub _board_repo {
  my ( $dir, %opt ) = @_;
  _git_repo($dir);
  my $git = App::karr::Git->new( dir => "$dir" );
  my %cfg = ( version => 1, board => { name => $opt{name} // 'Board' } );
  $cfg{statuses} = $opt{statuses} if $opt{statuses};
  $git->write_ref( 'refs/karr/config', Dump( \%cfg ) );
  return App::karr::BoardStore->new( git => $git );
}

sub _task {
  my ( $store, %a ) = @_;
  my $t = App::karr::Task->new(
    id     => $a{id},
    title  => $a{title} // "Task $a{id}",
    status => $a{status} // 'backlog',
    class  => 'standard',
  );
  $t->blocked( $a{blocked} ) if $a{blocked};
  $store->save_task($t);
  return $t;
}

# Runs Dashboard->new(%opt)->execute([$start], []) with STDOUT captured to a
# string, the same in-process render() pattern the board-render block of t/98-terminal-status-config.t uses for
# App::karr::Cmd::Board -- faster than shelling out to bin/karr, and this
# rig's STDOUT (a scalar-ref filehandle) is never a tty either way, so it
# already exercises the "no colour" path the real NO_COLOR env var exercises
# on a real terminal; setting it too keeps the assertion honest about intent.
sub _dashboard {
  my ( $start, %opt ) = @_;
  local $ENV{NO_COLOR} = 1;
  # Pin the width: _term_width consults COLUMNS first, so this makes the grid
  # deterministic instead of depending on whatever terminal `prove` ran under.
  local $ENV{COLUMNS} = delete $opt{columns} // 80;
  my $cmd = App::karr::Cmd::Dashboard->new(%opt);
  my $buf = '';
  {
    local *STDOUT;
    open STDOUT, '>', \$buf or die $!;
    binmode STDOUT, ':encoding(UTF-8)';    # bin/karr does this too (enable_std_utf8)
    $cmd->execute( [ "$start" ], [] );
  }
  # The capture handle carries the same :encoding(UTF-8) layer bin/karr puts
  # on STDOUT, so $buf holds octets. Decode back to characters before anyone
  # measures it: a terminal column is a character, and every bar block
  # (U+2588) is three UTF-8 bytes -- measuring the octets is what made the
  # first review read a 160-character line as 205.
  return decode( 'UTF-8', $buf );
}

# The visible width of the widest line: ANSI escapes occupy no columns, and
# trailing padding is not content -- both have to come off before measuring,
# or the assertion measures the wrong thing in both directions.
sub _max_line_width {
  my ($text) = @_;
  my $max = 0;
  for my $line ( split /\n/, $text, -1 ) {
    $line =~ s/\e\[[0-9;]*m//g;
    $line =~ s/\s+$//;
    $max = length($line) if length($line) > $max;
  }
  return $max;
}

# ---------------------------------------------------------------------------
# Fixture tree
#
#   root/
#     alpha/            -- board, 2 backlog + 1 todo (default statuses)
#     bravo/             -- plain git repo, no board
#     custom/            -- board with non-default statuses (#67):
#                            backlog,doing,shipped; 1 doing, 1 shipped (terminal)
#     nested/mid/charlie/            -- board, 0 tasks (depth 2)
#     nested/mid/deep/one/two/delta/ -- board, 1 backlog task (depth 5)
#     loop -> alpha                  -- symlink, must never be followed
#     locked/inner/                  -- board, but 'locked' is chmod 0000
# ---------------------------------------------------------------------------

my $root = path( tempdir( CLEANUP => 1 ) );

my $alpha_store = _board_repo( $root->child('alpha'), name => 'Alpha' );
_task( $alpha_store, id => 1, status => 'backlog' );
_task( $alpha_store, id => 2, status => 'backlog' );
_task( $alpha_store, id => 3, status => 'todo' );

_git_repo( $root->child('bravo') );    # no board at all

my $custom_store = _board_repo(
  $root->child('custom'),
  name     => 'Custom',
  statuses => [qw( backlog doing shipped )],    # 'shipped' is the terminal one
);
_task( $custom_store, id => 1, status => 'doing' );
_task( $custom_store, id => 2, status => 'shipped' );    # terminal: not open

my $charlie_dir = $root->child(qw( nested mid charlie ));
my $charlie_store = _board_repo( $charlie_dir, name => 'Charlie' );

my $delta_dir = $root->child(qw( nested mid deep one two delta ));
my $delta_store = _board_repo( $delta_dir, name => 'Delta' );
_task( $delta_store, id => 1, status => 'backlog' );

symlink( "$root/alpha", "$root/loop" ) or die "symlink: $!" unless $^O eq 'MSWin32';

my $locked_dir = $root->child('locked');
my $locked_inner_store = _board_repo( $locked_dir->child('inner'), name => 'Locked' );
_task( $locked_inner_store, id => 1, status => 'backlog' );
chmod 0000, "$locked_dir";

END { chmod 0755, "$locked_dir" if -d "$locked_dir" }    # tempdir cleanup needs it back

# ---------------------------------------------------------------------------

subtest 'tree with boarded and board-less repos, default depth' => sub {
  my $out = _dashboard($root);

  like $out, qr/alpha/,   'boarded repo alpha appears';
  like $out, qr/custom/,  'boarded repo custom appears';
  like $out, qr/charlie/, 'boarded repo charlie (depth 2) appears';
  unlike $out, qr/\bdelta\b/, 'delta (depth 5) is past the default depth-4 limit';

  like $out, qr/No board:.*bravo/, 'board-less bravo is named in the dimmed summary line';
  unlike $out, qr/^bravo\s/m, 'bravo is not rendered as a board entry';

  # 'loop' is a symlink to alpha's own board directory. It must not surface
  # anywhere -- not as its own grid entry, and not in the no-board summary --
  # because a symlinked directory is never descended into or inspected at all.
  unlike $out, qr/^loop\s/m,            'loop is not a board entry';
  unlike $out, qr/No board:.*\bloop\b/, 'loop is not in the no-board summary either';

  # chmod 0000 on $locked_dir keeps 'inner' unreachable for a normal user, but
  # root ignores directory permission bits entirely (CI's dzil test runs as
  # root inside the perl:<ver> container), so under root 'inner' IS found and
  # this assertion would fail on an environment difference, not a real bug.
  SKIP: {
    skip 'root bypasses directory permission bits, so inner is reachable', 1
      if $> == 0;

    unlike $out, qr/\binner\b/, 'a repo under an unreadable parent directory is never found';
  }
};

subtest 'depth limiting: --depth widened finds delta, narrowed drops charlie' => sub {
  my $wide = _dashboard( $root, depth => 6 );
  like $wide, qr/\bdelta\b/, '--depth 6 reaches delta (5 levels down)';

  my $narrow = _dashboard( $root, depth => 1 );
  unlike $narrow, qr/\bcharlie\b/, '--depth 1 does not reach charlie (2 levels down)';
  like $narrow, qr/\balpha\b/, '--depth 1 still finds alpha (1 level down)';
};

subtest 'board with non-default status names (#67): nothing hardcoded' => sub {
  my $out = _dashboard( $root, hide_no_board => 1 );

  # 'doing' is open, 'shipped' is this board's own terminal status and must
  # not count -- neither hardcoded name ('todo'/'done') exists on this board
  # at all, so any hardcoding would either crash or silently show 0 open.
  like $out, qr/custom.*\(1\)/, 'custom board shows exactly 1 open task (doing), not 2';
};

subtest '--json' => sub {
  my $cmd = App::karr::Cmd::Dashboard->new( json => 1 );
  my $buf = '';
  {
    local *STDOUT;
    open STDOUT, '>', \$buf or die $!;
    binmode STDOUT, ':encoding(UTF-8)';    # bin/karr does this too (enable_std_utf8)
    $cmd->execute( [ "$root" ], [] );
  }
  my $doc = decode_json($buf);

  is $doc->{root}, "$root", 'root echoed back';
  # At the default depth (4), delta (5 levels down) and the repo behind the
  # unreadable 'locked' directory are both out of reach -- see the discovery
  # subtest above -- so only alpha, bravo, custom and charlie are found, and
  # of those only bravo has no board.
  # As above: root ignores the chmod 0000 on 'locked', so the 'inner' board
  # (1 backlog task) is found too, shifting these three counts by exactly one
  # repo/board/open task. Same environment difference, not a real bug.
  SKIP: {
    skip 'root bypasses directory permission bits, so inner inflates these counts', 3
      if $> == 0;

    is $doc->{summary}{repos},  4, 'summary counts all 4 repos found at this depth';
    is $doc->{summary}{boards}, 3, 'summary counts 3 of them as boarded (alpha, custom, charlie)';
    is $doc->{summary}{open},   4, 'summary open total: 3 (alpha) + 1 (custom) + 0 (charlie)';
  }

  my ($alpha) = grep { $_->{name} eq 'alpha' } @{ $doc->{boards} };
  ok $alpha, 'alpha present in boards[]';
  is $alpha->{open}, 3, 'alpha: 3 open tasks';
  is $alpha->{statuses}{backlog}, 2, 'alpha: 2 backlog';
  is $alpha->{statuses}{todo}, 1, 'alpha: 1 todo';

  my ($custom) = grep { $_->{name} eq 'custom' } @{ $doc->{boards} };
  ok $custom, 'custom present';
  is $custom->{open}, 1, 'custom: terminal "shipped" task excluded from open count';
  is $custom->{statuses}{doing}, 1, 'custom: doing count present under its own name';
  ok !exists $custom->{statuses}{shipped}, 'terminal status is not even listed in statuses{}';

  my @no_board_names = map { path($_)->basename } @{ $doc->{no_board} };
  ok( ( grep { $_ eq 'bravo' } @no_board_names ), 'bravo listed in no_board' );
};

subtest '--compact' => sub {
  my $cmd = App::karr::Cmd::Dashboard->new( compact => 1 );
  my $buf = '';
  {
    local *STDOUT;
    open STDOUT, '>', \$buf or die $!;
    binmode STDOUT, ':encoding(UTF-8)';    # bin/karr does this too (enable_std_utf8)
    $cmd->execute( [ "$root" ], [] );
  }
  like $buf, qr/^alpha\t.*backlog:2.*todo:1.*blocked:0/m, 'alpha compact line has status:count tokens';
  like $buf, qr/^bravo\tno-board$/m, 'bravo compact line says no-board';
};

subtest 'blocked task stays visible in the counts' => sub {
  my $blocked_store = _board_repo( $root->child('echo'), name => 'Echo' );
  _task( $blocked_store, id => 1, status => 'backlog', blocked => 'waiting' );
  _task( $blocked_store, id => 2, status => 'backlog' );

  my $cmd = App::karr::Cmd::Dashboard->new( json => 1, hide_no_board => 1 );
  my $buf = '';
  {
    local *STDOUT;
    open STDOUT, '>', \$buf or die $!;
    binmode STDOUT, ':encoding(UTF-8)';    # bin/karr does this too (enable_std_utf8)
    $cmd->execute( [ "$root" ], [] );
  }
  my $doc = decode_json($buf);
  my ($echo) = grep { $_->{name} eq 'echo' } @{ $doc->{boards} };
  is $echo->{blocked}, 1, 'echo: exactly one blocked task counted';
  is $echo->{open}, 2, 'echo: blocked task still counts toward open total';
  # A blocked task is excluded from its own status bucket (it renders in its
  # own bar segment instead -- see App::karr::Cmd::Dashboard/_bar_segments),
  # so 'backlog' only carries the non-blocked one.
  is $echo->{statuses}{backlog}, 1, 'echo: blocked task not double-counted under backlog';
};

subtest 'NO_COLOR: no escape sequences in default rendering' => sub {
  my $out = _dashboard($root);
  unlike $out, qr/\e\[/, 'no ANSI escape sequences anywhere in the output';
};

subtest '--hide-no-board omits the summary line and the JSON key' => sub {
  my $out = _dashboard( $root, hide_no_board => 1 );
  unlike $out, qr/No board:/, 'no-board summary line is gone from the default view';

  my $cmd = App::karr::Cmd::Dashboard->new( json => 1, hide_no_board => 1 );
  my $buf = '';
  {
    local *STDOUT;
    open STDOUT, '>', \$buf or die $!;
    binmode STDOUT, ':encoding(UTF-8)';    # bin/karr does this too (enable_std_utf8)
    $cmd->execute( [ "$root" ], [] );
  }
  my $doc = decode_json($buf);
  ok !exists $doc->{no_board}, 'no_board key omitted entirely under --hide-no-board';
};

subtest 'usage errors: bad start path and negative depth' => sub {
  my $cmd = App::karr::Cmd::Dashboard->new;
  eval { $cmd->execute( [ "$root/does-not-exist" ], [] ) };
  like $@, qr/Usage error:.*not a directory/, 'non-existent start path is a usage error';

  my $cmd2 = App::karr::Cmd::Dashboard->new( depth => -1 );
  eval { $cmd2->execute( [ "$root" ], [] ) };
  like $@, qr/Usage error:.*--depth must be 0 or greater/, 'negative --depth is a usage error';
};

# ---------------------------------------------------------------------------
# Layout invariants (review of #220). Two escapes got through the first round
# because nothing measured the output:
#
#   1. a cell can be wider than the terminal (a long repo name on a narrow
#      terminal), and a one-column grid cannot shrink below its own content --
#      so the content has to be capped, or the row soft-wraps and the column
#      alignment the command exists for falls apart;
#   2. the board-less repositories were joined into ONE line -- 837 characters
#      for 46 repos on a real tree -- which soft-wrapped over seven terminal
#      lines and buried the summary underneath it.
#
# The grid capacity arithmetic itself was never wrong; the 205-character line
# in the review was measured in BYTES, and every bar block (U+2588) is three
# UTF-8 bytes. _max_line_width above measures characters, which is what a
# terminal column actually is.
# ---------------------------------------------------------------------------

my $wide_root = path( tempdir( CLEANUP => 1 ) );
for my $i ( 1 .. 12 ) {
  my $st = _board_repo(
    $wide_root->child( sprintf 'board-%02d-with-a-longish-name', $i ),
    name => "Board $i",
  );
  _task( $st, id => $_, status => 'backlog' ) for 1 .. ( $i % 5 ) + 1;
}
_git_repo( $wide_root->child( sprintf 'plain-repo-%02d-longish', $_ ) ) for 1 .. 20;

subtest 'no rendered line ever exceeds the terminal width' => sub {
  # 80/120/200 are the widths named in the review; 40 and 24 are narrow enough
  # that a single cell no longer fits and the name/bar caps have to engage.
  for my $w ( 24, 40, 80, 120, 200 ) {
    for my $mode ( [], [ show_no_board  => 1 ],
                       [ hide_no_board  => 1 ] ) {
      my %opt = ( @$mode, columns => $w );
      my $label = @$mode ? "--$mode->[0]" : 'default';
      $label =~ tr/_/-/;
      my $out = _dashboard( $wide_root, %opt );
      my $got = _max_line_width($out);
      ok $got <= $w, "COLUMNS=$w ($label): widest line is $got, within $w"
        or diag "offending output:\n$out";
    }
  }
};

subtest 'the grid really is multi-column at these widths' => sub {
  # Guards the assertion above from passing vacuously: a one-entry-per-line
  # list would satisfy "nothing too wide" while losing the whole point.
  for my $w ( 120, 200 ) {
    my $out = _dashboard( $wide_root, columns => $w, hide_no_board => 1 );
    my ($grid_line) = grep { /board-\d\d/ } split /\n/, $out;
    my $entries = () = $grid_line =~ /board-\d\d/g;
    cmp_ok $entries, '>', 1, "COLUMNS=$w: a grid row carries $entries entries side by side";
  }
};

subtest 'many board-less repos: collapsed by default, wrapped on request' => sub {
  my $out = _dashboard( $wide_root, columns => 80 );
  like $out, qr/^No board: 20 repos \(--show-no-board to list them\)$/m,
    'default collapses a too-long list to a count plus the flag that expands it';
  unlike $out, qr/plain-repo-01/, '...and names no repository on that line';
  like $out, qr/^\d+ repos  \d+ boards  \d+ open$/m,
    'the summary line is still there and still readable underneath it';

  my $shown = _dashboard( $wide_root, columns => 80, show_no_board => 1 );
  like $shown, qr/plain-repo-01/, '--show-no-board lists the names';
  like $shown, qr/plain-repo-20/, '...including the last one';
  my @nb = grep { /^No board: |^ {10}plain-repo/ } split /\n/, $shown;
  cmp_ok scalar @nb, '>', 1, '...wrapped over several lines rather than one long one';
  like $nb[1], qr/^ {10}\S/, '...with continuation lines indented under the prefix';
};

subtest 'a single over-wide entry is truncated, not allowed to overhang' => sub {
  my $narrow_root = path( tempdir( CLEANUP => 1 ) );
  my $st = _board_repo(
    $narrow_root->child( 'a-really-quite-excessively-long-repository-name-here' ),
    name => 'Long',
  );
  _task( $st, id => $_, status => 'backlog' ) for 1 .. 3;

  my $out = _dashboard( $narrow_root, columns => 30, hide_no_board => 1 );
  cmp_ok _max_line_width($out), '<=', 30, 'the over-wide entry is brought inside the width';
  like $out, qr/\.\./, '...and the cut is marked, so it cannot read as a real shorter name';
};
}

##############################################################################
# t/225-dashboard-root-dir.t
{
package P_225_dashboard_root_dir;

use strict;
use warnings;
use Test::More;
use lib 't/lib';
use TestGit qw( require_git_c );
require_git_c();
use TestKarr qw( run_karr );
use File::Temp qw( tempdir );
use Path::Tiny qw( path );
use YAML::XS qw( Dump );

use App::karr::Git;
use App::karr::BoardStore;
use App::karr::Task;

# Ticket #225: `karr --help` advertises --dir as THE root option ("USAGE: karr
# [--dir PATH] <command>"), and every board command honours it in that
# position. `karr dashboard` did not: --dir is declared on
# App::karr::Role::BoardDiscovery, dashboard composes neither that role nor
# BoardAccess, and MooX::Cmd leaves the parsed value sitting on the root
# instance in the command chain. So the option was accepted, discarded without
# a word, and the scan ran on the current directory -- printing a list of
# repositories with counts behind them, which always looks plausible. Measured
# before the fix, from a directory holding a board called "alpha", with --dir
# pointing at a wholly separate tree holding "beta":
#
#   karr --dir THERE dashboard --compact
#   -> alpha  backlog:1,...        (exit 0)
#
# The other placement was already loud and right: `karr dashboard --dir THERE`
# is rejected by MooX::Options as an unknown option, exit 2.
#
# Resolution: refuse the root form too, and say where the scan root goes. The
# two paths are not the same path -- --dir seeds the walk UPWARD to one
# repository's root (BoardDiscovery::_build_git_root), dashboard's positional
# PATH is the root of a walk DOWNWARD through a tree of repositories
# (Dashboard::_find_repos, bounded by --depth) -- so adopting one as the other
# would have made the same argument mean a different directory per command.
#
# Everything here runs against throwaway repositories under File::Temp; the
# developer's own board is never touched.

# In-process runner (t/lib/TestKarr.pm): same ($cwd, @argv) signature and
# { exit, stdout, stderr } return as the open3 helper this file used to carry,
# dispatched through the shared App::karr::Dispatch path. KARR_TEST_SUBPROC=1
# restores the old open3 path.
sub _run_karr { return run_karr(@_) }

# A Git repository with an initialized karr board and one backlog task per id.
sub _board_repo {
    my ( $dir, $name, @ids ) = @_;
    $dir->mkpath;
    system( 'git', 'init', '-q', "$dir" ) == 0 or BAIL_OUT('git init failed');
    system( 'git', '-C', "$dir", 'config', 'user.email', 'test@example.com' ) == 0
        or BAIL_OUT('git config failed');
    system( 'git', '-C', "$dir", 'config', 'user.name', 'Test User' ) == 0
        or BAIL_OUT('git config failed');

    my $git = App::karr::Git->new( dir => "$dir" );
    $git->write_ref( 'refs/karr/config', Dump( { version => 1, board => { name => $name } } ) );
    my $store = App::karr::BoardStore->new( git => $git );
    $store->save_task(
        App::karr::Task->new(
            id     => $_,
            title  => "Task $_ on $name",
            status => 'backlog',
            class  => 'standard',
        )
    ) for @ids;
    return $store;
}

# Two trees that cannot be mistaken for one another: the command runs from
# HERE, and --dir points at THERE. "alpha" appearing in the output means the
# current directory was described; "beta" means the tree named by --dir was.
my $tmp   = path( tempdir( CLEANUP => 1 ) );
my $here  = $tmp->child('here');
my $there = $tmp->child('there');
_board_repo( $here->child('alpha'), 'Alpha', 1 );
_board_repo( $there->child('beta'), 'Beta', 1, 2 );

subtest 'the root form is refused, and says where the scan root goes' => sub {
    my $r = _run_karr( "$here", '--dir', "$there", 'dashboard', '--compact' );

    is $r->{exit}, 2, 'exit 2 -- a usage error, not a successful answer (ADR 0002)';
    like $r->{stderr}, qr/--dir/, 'the message names the option that was refused';
    like $r->{stderr}, qr/karr dashboard PATH/,
        'and points at the positional scan root instead';

    # The heart of #225: the old behaviour was not a wrong exit code, it was a
    # plausible-looking answer to a question nobody asked.
    unlike $r->{stdout}, qr/alpha/, 'the current directory is NOT described instead';
    is $r->{stdout}, '', 'nothing at all on stdout';
};

subtest 'a positional PATH alongside --dir does not rescue it' => sub {
    # The precedence question the ticket raised, answered by not having one:
    # --dir is never adopted here, so there is nothing for a positional to win
    # against. Documented in Cmd/Dashboard.pm's SEARCH section.
    my $r = _run_karr( "$here", '--dir', "$there", 'dashboard', "$there", '--compact' );
    is $r->{exit}, 2, 'still a usage error';
    like $r->{stderr}, qr/karr dashboard PATH/, 'same message';
    is $r->{stdout}, '', 'and no board list';
};

subtest 'the documented way to scan another tree still works' => sub {
    my $r = _run_karr( "$here", 'dashboard', "$there", '--compact' );
    is $r->{exit}, 0, 'positional PATH succeeds';
    like $r->{stdout}, qr/^beta\t/m, 'and describes the tree it was given';
    unlike $r->{stdout}, qr/alpha/, 'not the current directory';
};

subtest 'without --dir the current directory is described as before' => sub {
    my $r = _run_karr( "$here", 'dashboard', '--compact' );
    is $r->{exit}, 0, 'no false rejection when no --dir was given anywhere';
    like $r->{stdout}, qr/^alpha\t/m, 'the current directory is the default scan root';
};

subtest 'the subcommand placement stays the loud unknown option it was' => sub {
    my $r = _run_karr( "$here", 'dashboard', '--dir', "$there", '--compact' );
    is $r->{exit}, 2, 'exit 2';
    like $r->{stderr}, qr/Unknown option: dir/, 'rejected by MooX::Options itself';
    is $r->{stdout}, '', 'no board list';
};

subtest '--dir keeps its meaning for the board commands' => sub {
    # The refusal above is dashboard's alone: nothing here narrows the root
    # option for the commands that do discover a board from it.
    my $r = _run_karr( "$here", '--dir', "$there/beta", 'list', '--compact' );
    is $r->{exit}, 0, 'karr --dir PATH list still succeeds';
    like $r->{stdout}, qr/Task 1 on Beta/, 'and reads the board under that path';
};
}

##############################################################################
# t/282-no-color-flag.t
{
package P_282_no_color_flag;

use strict;
use warnings;
use Test::More;
use lib 't/lib';
use TestGit qw( require_git_c );
require_git_c();
use TestKarr qw( run_karr );
use File::Temp qw( tempdir );
use Path::Tiny qw( path );
use YAML::XS qw( Dump );

use App::karr;
use App::karr::Git;
use App::karr::BoardStore;
use App::karr::Task;
use App::karr::Cmd::Board;
use App::karr::Cmd::Dashboard;

# Ticket #282: a root --no-color flag that disables colour for the one call,
# beside the NO_COLOR variable. The renderers' colour test (-t STDOUT &&
# !$ENV{NO_COLOR}) moved into App::karr::Role::Color, and the flag is declared
# there so it works in both placements: `karr --no-color board` and
# `karr board --no-color`.
#
# The acceptance criterion is byte-identity: output under --no-color must be
# byte-identical to output under NO_COLOR=1. That only means something where
# colour would otherwise be on, i.e. on a real terminal, so the renderer-level
# tests drive STDOUT through an IO::Pty (skipped when the module is not
# installed -- it is not a cpanfile dependency).

my $HAS_PTY = eval { require IO::Pty; 1 };

# Positive colour controls must not inherit the invoking environment.
local $ENV{NO_COLOR};
delete $ENV{NO_COLOR};

# ---------------------------------------------------------------------------
# Fixtures (always throwaway repos under File::Temp)
# ---------------------------------------------------------------------------

sub _git_repo {
  my ($dir) = @_;
  system( 'git', 'init', '-q', "$dir" ) == 0 or die 'git init failed';
  system( 'git', '-C', "$dir", 'config', 'user.email', 'test@example.com' ) == 0
    or die 'git config email failed';
  system( 'git', '-C', "$dir", 'config', 'user.name', 'Test User' ) == 0
    or die 'git config name failed';
  return $dir;
}

my $repo  = _git_repo( tempdir( CLEANUP => 1 ) );
my $git   = App::karr::Git->new( dir => $repo );
$git->write_ref( 'refs/karr/config', Dump( { version => 1, board => { name => 'My Board' } } ) );
my $store = App::karr::BoardStore->new( git => $git );
$store->save_task( App::karr::Task->new(
  id => 1, title => 'Write docs', status => 'todo', priority => 'high', class => 'standard',
) );
$store->save_task( App::karr::Task->new(
  id => 2, title => 'Review PRs', status => 'in-progress', class => 'standard',
) );

my $tree  = tempdir( CLEANUP => 1 );
my $alpha = path($tree)->child('alpha');
$alpha->mkpath;
_git_repo($alpha);
my $git2 = App::karr::Git->new( dir => "$alpha" );
$git2->write_ref( 'refs/karr/config', Dump( { version => 1, board => { name => 'Alpha' } } ) );
my $store2 = App::karr::BoardStore->new( git => $git2 );
$store2->save_task( App::karr::Task->new( id => 1, title => 'One', status => 'todo', class => 'standard' ) );
$store2->save_task( App::karr::Task->new( id => 2, title => 'Two', status => 'backlog', class => 'standard' ) );

# ---------------------------------------------------------------------------
# STDOUT redirection helpers
# ---------------------------------------------------------------------------

# Runs $code with STDOUT on a pty slave and returns everything written to the
# master. The slave is closed before reading so the master sees EOF; the read
# is non-blocking with a deadline so a hung writer cannot hang the test.
sub _on_pty {
  my ($code) = @_;
  my $pty = IO::Pty->new or die "IO::Pty->new: $!";
  my $slave = $pty->slave;
  {
    local *STDOUT;
    open STDOUT, '>&', $slave or die "dup to pty: $!";
    binmode STDOUT, ':encoding(UTF-8)';    # what bin/karr's enable_std_utf8 does
    $code->();
  }
  close $slave;
  $pty->blocking(0);
  my $data = '';
  my $deadline = time + 5;
  while ( time < $deadline ) {
    my $n = sysread( $pty, my $chunk, 4096 );
    if ( defined $n && $n > 0 ) { $data .= $chunk; next }
    last if defined $n && $n == 0;    # EOF
    # A master whose slave is closed answers EIO, not EOF, on Linux once the
    # buffered output is read: without this every render waited out the
    # deadline (k402).
    last if !defined $n && $!{EIO};
    select undef, undef, undef, 0.05;
  }
  return $data;
}

sub _on_scalar {
  my ($code) = @_;
  my $buf = '';
  {
    local *STDOUT;
    open STDOUT, '>', \$buf or die $!;
    $code->();
  }
  return $buf;
}

sub _render_board {
  my ( $store, %opt ) = @_;
  my $tty          = delete $opt{tty};
  my $no_color_env = delete $opt{no_color_env};
  my $cmd = App::karr::Cmd::Board->new( store => $store, %opt );
  my $run = sub { $cmd->execute( [], [] ) };
  if ($no_color_env) {
    local $ENV{NO_COLOR} = 1;
    return $tty ? _on_pty($run) : _on_scalar($run);
  }
  return $tty ? _on_pty($run) : _on_scalar($run);
}

sub _render_dashboard {
  my ( $start, %opt ) = @_;
  my $tty          = delete $opt{tty};
  my $no_color_env = delete $opt{no_color_env};
  local $ENV{COLUMNS} = delete $opt{columns} // 80;
  my $cmd = App::karr::Cmd::Dashboard->new(%opt);
  my $run = sub { $cmd->execute( [ "$start" ], [] ) };
  if ($no_color_env) {
    local $ENV{NO_COLOR} = 1;
    return $tty ? _on_pty($run) : _on_scalar($run);
  }
  return $tty ? _on_pty($run) : _on_scalar($run);
}

# ---------------------------------------------------------------------------
# The shared decision (App::karr::Role::Color)
# ---------------------------------------------------------------------------

subtest '_want_color: not a tty -> no colour' => sub {
  my $cmd  = App::karr::Cmd::Board->new( store => $store );
  my $want;
  _on_scalar( sub { $want = $cmd->_want_color } );
  is( $want, 0, 'not a tty -> no colour' );
};

subtest '_effective_color: root --no-color reaches the command via the chain' => sub {
  my $root  = App::karr->new( color => 0 );
  my $board = App::karr::Cmd::Board->new( store => $store, command_chain => [$root] );
  is( $board->_effective_color, 0, 'root --no-color disables colour' );

  my $root2  = App::karr->new;
  my $board2 = App::karr::Cmd::Board->new( store => $store, command_chain => [$root2] );
  is( $board2->_effective_color, 1, 'no flag anywhere -> colour allowed' );
};

SKIP: {
  skip 'IO::Pty not available (not a cpanfile dependency)', 3 unless $HAS_PTY;

  subtest '_want_color: tty cases' => sub {
    my $cmd = App::karr::Cmd::Board->new( store => $store );
    my $want;
    _on_pty( sub { $want = $cmd->_want_color } );
    is( $want, 1, 'tty, no NO_COLOR, no flag -> colour' );

    {
      local $ENV{NO_COLOR} = 1;
      _on_pty( sub { $want = $cmd->_want_color } );
      is( $want, 0, 'tty + NO_COLOR -> no colour' );
    }

    my $no_color = App::karr::Cmd::Board->new( store => $store, color => 0 );
    _on_pty( sub { $want = $no_color->_want_color } );
    is( $want, 0, 'tty + --no-color -> no colour' );
  };

  subtest 'board: --no-color output is byte-identical to NO_COLOR=1 output' => sub {
    my $colored = _render_board( $store, tty => 1 );
    my $flag    = _render_board( $store, tty => 1, color => 0 );
    my $env     = _render_board( $store, tty => 1, no_color_env => 1 );

    like( $colored, qr/\x1b\[/, 'coloured render really carries ANSI escapes' );
    isnt( $flag, $colored, '--no-color output differs from the coloured one' );
    is( $flag, $env, '--no-color output is byte-identical to NO_COLOR=1 output' );
  };

  subtest 'dashboard: --no-color output is byte-identical to NO_COLOR=1 output' => sub {
    my $colored = _render_dashboard( $tree, tty => 1 );
    my $flag    = _render_dashboard( $tree, tty => 1, color => 0 );
    my $env     = _render_dashboard( $tree, tty => 1, no_color_env => 1 );

    like( $colored, qr/\x1b\[/, 'coloured render really carries ANSI escapes' );
    isnt( $flag, $colored, '--no-color output differs from the coloured one' );
    is( $flag, $env, '--no-color output is byte-identical to NO_COLOR=1 output' );
  };
}

# ---------------------------------------------------------------------------
# CLI level: the flag is accepted in both placements and changes nothing
# where there is no tty (the run_karr capture is never a terminal, so both
# placements must match the NO_COLOR=1 run byte for byte).
# ---------------------------------------------------------------------------

subtest 'CLI: --no-color in both placements matches NO_COLOR=1' => sub {
  my $flag_cmd  = run_karr( $repo, 'board', '--no-color' );
  my $flag_root = run_karr( $repo, '--no-color', 'board' );
  my $env;
  {
    local $ENV{NO_COLOR} = 1;
    $env = run_karr( $repo, 'board' );
  }

  is( $flag_cmd->{exit}, 0, 'karr board --no-color exits 0' ) or diag $flag_cmd->{stderr};
  is( $flag_root->{exit}, 0, 'karr --no-color board exits 0' ) or diag $flag_root->{stderr};
  is( $flag_cmd->{stdout}, $env->{stdout},
    'karr board --no-color output is byte-identical to NO_COLOR=1' );
  is( $flag_root->{stdout}, $env->{stdout},
    'karr --no-color board output is byte-identical to NO_COLOR=1' );
};

subtest 'CLI: dashboard --no-color matches NO_COLOR=1' => sub {
  my $flag = run_karr( $tree, 'dashboard', '--no-color' );
  my $env;
  {
    local $ENV{NO_COLOR} = 1;
    $env = run_karr( $tree, 'dashboard' );
  }

  is( $flag->{exit}, 0, 'karr dashboard --no-color exits 0' ) or diag $flag->{stderr};
  is( $flag->{stdout}, $env->{stdout},
    'karr dashboard --no-color output is byte-identical to NO_COLOR=1' );
};

subtest 'karr --help lists --no-color under OPTIONS' => sub {
  my $rv = run_karr( $repo, '--help' );
  is( $rv->{exit}, 0, 'karr --help exits 0' ) or diag $rv->{stderr};
  ( my $plain = $rv->{stdout} ) =~ s/\x1b\[[0-9;]*m//g;
  like( $plain, qr/^  --no-color\s+Disable colour output for this invocation$/m,
    'help lists --no-color under OPTIONS' );
};
}

done_testing;
