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
# t/233-pick-fixed-date-due.t
{
package P_233_pick_fixed_date_due;

use strict;
use warnings;
use Test::More;
use lib 't/lib';
use TestGit qw( require_git_c );
require_git_c();
use File::Temp qw( tempdir );
use YAML::XS qw( Dump );

use App::karr::Git;
use App::karr::BoardStore;
use App::karr::Task;
use App::karr::Cmd::Pick;

# Ticket #233: kanban-md's sortPickCandidates (internal/board/pick.go) has one
# exception to "class of service, then priority": when *both* candidates carry
# the `fixed-date` class -- the class whose whole point is the date -- the
# earlier due date decides before priority is asked at all. karr's pick_rank
# went class -> priority -> id and never read `due`, so on the ticket's board
#
#     #1  todo  class=fixed-date  priority=high  due=2026-03-15
#     #2  todo  class=fixed-date  priority=low   due=2026-02-15
#
# kanban-md picked 2 and karr picked 1.
#
# Three things are pinned here, because the exception is easy to over-apply:
# the positive case, the fallbacks kanban-md's compareDue leaves to priority
# (no due at all on either card, or the same due on both), and -- the part a
# naive fix breaks -- that a card without a due date sorts *last* among
# fixed-date cards rather than first, and that a comparison involving any
# other class never consults `due` at all.

sub _init_repo {
  my $repo = tempdir( CLEANUP => 1 );
  system( 'git', 'init', '-q', $repo ) == 0 or die "git init failed";
  system( 'git', '-C', $repo, 'config', 'user.email', 'test@example.com' );
  system( 'git', '-C', $repo, 'config', 'user.name',  'Test User' );
  return $repo;
}

# The default board, so `classes` is kanban-md's own list -- expedite,
# fixed-date, standard, intangible -- and the class indexes the exception has
# to stay out of the way of are the ones the reference test uses.
sub _board {
  my (%override) = @_;
  my $repo = _init_repo();
  my $git  = App::karr::Git->new( dir => $repo );
  $git->write_ref( 'refs/karr/config',
    Dump( { version => 1, board => { name => 'Due Board' }, %override } ) );
  return App::karr::BoardStore->new( git => $git );
}

sub mk {
  my ( $store, %a ) = @_;
  my $t = App::karr::Task->new(
    id       => $a{id},
    title    => $a{title} // "task $a{id}",
    status   => $a{status}   // 'todo',
    priority => $a{priority} // 'medium',
    class    => $a{class}    // 'fixed-date',
    ( exists $a{due} ? ( due => $a{due} ) : () ),
  );
  $store->save_task($t);
  return $t;
}

# `karr pick --claim AGENT` end to end, returning the id it handed out.
sub pick_id {
  my ( $store, %opt ) = @_;
  my $cmd = App::karr::Cmd::Pick->new( store => $store, %opt );
  my $buf = '';
  my $err = do {
    local $@;
    eval {
      local *STDOUT;
      open STDOUT, '>', \$buf or die $!;
      $cmd->execute( [], [] );
    };
    $@;
  };
  die "pick died: $err" if $err;
  return $buf =~ /^Picked task (\d+):/m ? $1 : undef;
}

subtest 'two fixed-date cards: the sooner due one wins over the more urgent one' => sub {
  # The ticket's board, card for card (kanban-md's TestPickFixedDateByDueDate).
  my $store = _board();
  mk( $store, id => 1, priority => 'high', due => '2026-03-15' );
  mk( $store, id => 2, priority => 'low',  due => '2026-02-15' );

  is pick_id( $store, claim => 'agent-a' ), 2,
    'pick hands out the card due in February, not the high-priority one due in March'
    or diag 'pre-#233 pick_rank never read `due` and priority decided';
  is pick_id( $store, claim => 'agent-b' ), 1,
    'the later-due card is next, not skipped';
};

subtest 'a fixed-date card without a due date sorts last, not first' => sub {
  # compareDue (internal/board/sort.go): a nil due is not "due now", it loses
  # to any card that has one -- even a card at the lowest priority on the
  # board. A fix that treats a missing date as the empty string, or as
  # infinitely early, picks 1 here.
  my $store = _board();
  mk( $store, id => 1, priority => 'critical' );
  mk( $store, id => 2, priority => 'low', due => '2026-03-01' );

  is pick_id( $store, claim => 'agent-a' ), 2,
    'the dated card goes first even though the undated one is critical';
};

subtest 'fixed-date cards the due date cannot separate fall through to priority' => sub {
  # Both of compareDue's "neither is before the other" cases: no due dates at
  # all, and the same due date on both. kanban-md then asks priority, which is
  # what karr did all along -- the exception must not swallow that.
  my $none = _board();
  mk( $none, id => 1, priority => 'low' );
  mk( $none, id => 2, priority => 'high' );
  is pick_id( $none, claim => 'agent-a' ), 2,
    'neither card is dated, so the higher priority wins';

  my $same = _board();
  mk( $same, id => 1, priority => 'low',  due => '2026-03-01' );
  mk( $same, id => 2, priority => 'high', due => '2026-03-01' );
  is pick_id( $same, claim => 'agent-b' ), 2,
    'both are due the same day, so the higher priority wins';
};

subtest 'the exception needs fixed-date on BOTH cards' => sub {
  # kanban-md guards the due comparison with
  # `candidates[i].Class == "fixed-date" && candidates[j].Class == "fixed-date"`.
  # Against any other class the class index alone decides, in both directions:
  # expedite outranks fixed-date however soon the fixed-date card is due, and
  # fixed-date outranks standard however soon the standard card is due.
  my $vs_expedite = _board();
  mk( $vs_expedite, id => 1, class => 'expedite', priority => 'low' );
  mk( $vs_expedite, id => 2, class => 'fixed-date',
    priority => 'critical', due => '2026-01-01' );
  is pick_id( $vs_expedite, claim => 'agent-a' ), 1,
    'expedite (class index 0) wins, and the fixed-date due date never enters it';

  my $vs_standard = _board();
  mk( $vs_standard, id => 1, class => 'standard',
    priority => 'medium', due => '2026-01-01' );
  mk( $vs_standard, id => 2, class => 'fixed-date', priority => 'medium' );
  is pick_id( $vs_standard, claim => 'agent-b' ), 2,
    'fixed-date (class index 1) wins over standard, undated against a January date';
};

subtest 'cards of another class are still ranked by priority, never by due' => sub {
  # The same-class case for a class that is not fixed-date: two standard
  # cards, the low-priority one due tomorrow. A due comparison applied to
  # every class -- rather than gated on fixed-date -- would pick 1.
  my $store = _board();
  mk( $store, id => 1, class => 'standard', priority => 'low',  due => '2026-01-01' );
  mk( $store, id => 2, class => 'standard', priority => 'high', due => '2030-12-31' );

  is pick_id( $store, claim => 'agent-a' ), 2,
    'priority decides between two standard cards, whatever their due dates say';
};
}

##############################################################################
# t/97-pick-json-empty.t
{
package P_97_pick_json_empty;

# t/97-pick-json-empty.t
#
# Ticket #65: both of `karr pick`'s empty paths printed an English sentence and
# ignored --json, so the one command in karr most certain to be machine-parsed
# was the one that handed its consumer a JSON decode error instead of an empty
# result. Every other command already honoured the flag: `list --json` prints
# [] on an empty board, `archive --json` prints its note as an object.
#
# The empty payload is {"picked":null} -- an object rather than a bare `null`,
# because App::karr::Encoding's shared encoder runs with allow_nonref off and a
# top-level null cannot be emitted without loosening that for every command.
#
# The exit status deliberately stays 0 on the empty path. kanban-md raises a
# NothingToPick error and exits nonzero; karr spends exit 1 on failure and 2 on
# usage (ADR 0002), and "nothing for you right now" is the normal answer to a
# poll -- a drain loop that read it as a failure would stop on its first idle
# pass. The JSON payload, not the exit code, is what an agent branches on.
use strict;
use warnings;
use Test::More;
use lib 't/lib';
use TestGit qw( require_git_c );
require_git_c();
use File::Temp qw( tempdir );
use JSON::MaybeXS qw( decode_json );
use YAML::XS qw( Dump );

use App::karr::Git;
use App::karr::BoardStore;
use App::karr::Task;
use App::karr::Cmd::Pick;

sub init_repo {
  my $repo = tempdir( CLEANUP => 1 );
  system( 'git', 'init', '-q', $repo ) == 0 or BAIL_OUT('git init failed');
  system( 'git', '-C', $repo, 'config', 'user.email', 'test@example.com' ) == 0
    or BAIL_OUT('git config failed');
  system( 'git', '-C', $repo, 'config', 'user.name', 'Test User' ) == 0
    or BAIL_OUT('git config failed');
  return $repo;
}

sub init_board {
  my $repo = init_repo();
  my $git  = App::karr::Git->new( dir => $repo );
  $git->write_ref( 'refs/karr/config',
    Dump( { version => 1, board => { name => 'JSON' } } ) );
  $git->write_ref( 'refs/karr/meta/next-id', "2\n" );
  return App::karr::BoardStore->new( git => $git );
}

sub run_execute {
  my ( $cmd, @args ) = @_;
  my $out = '';
  my $err = do {
    local $@;
    eval {
      local *STDOUT;
      open STDOUT, '>', \$out or die $!;
      $cmd->execute( \@args, [] );
    };
    $@;
  };
  return ( $err, $out );
}

subtest 'pick --json on an empty board emits decodable JSON' => sub {
  my $store = init_board();

  my $cmd = App::karr::Cmd::Pick->new(
    store => $store, claim => 'bob', json => 1 );
  my ( $err, $out ) = run_execute($cmd);

  is( $err, '', 'pick does not die' ) or diag("died with: $err");
  unlike( $out, qr/No available tasks/,
    'the English sentence is not on stdout under --json' )
    or diag("got:\n$out");

  my $data = eval { decode_json($out) };
  ok( $data, 'stdout decodes as JSON' )
    or diag( "decode failed: $@\ngot:\n$out" );
  is_deeply( $data, { picked => undef }, 'the empty result is {"picked":null}' );
};

subtest 'pick --json emits the same empty payload when every candidate is taken'
  => sub {
  my $store = init_board();
  $store->save_task(
    App::karr::Task->new(
      id         => 1,
      title      => 'Taken',
      status     => 'todo',
      priority   => 'high',
      class      => 'standard',
      claimed_by => 'alice',
      claimed_at => '2999-01-01T00:00:00Z',
    )
  );

  my $cmd = App::karr::Cmd::Pick->new(
    store => $store, claim => 'bob', json => 1 );
  my ( $err, $out ) = run_execute($cmd);

  is( $err, '', 'pick does not die' ) or diag("died with: $err");
  my $data = eval { decode_json($out) };
  ok( $data, 'stdout decodes as JSON' )
    or diag( "decode failed: $@\ngot:\n$out" );
  is_deeply( $data, { picked => undef }, 'still {"picked":null}' );
  };

subtest 'a successful pick --json still emits the task object itself' => sub {
  my $store = init_board();
  $store->save_task(
    App::karr::Task->new(
      id       => 1,
      title    => 'Open work',
      status   => 'todo',
      priority => 'high',
      class    => 'standard',
    )
  );

  my $cmd = App::karr::Cmd::Pick->new(
    store => $store, claim => 'bob', json => 1 );
  my ( $err, $out ) = run_execute($cmd);

  is( $err, '', 'pick does not die' ) or diag("died with: $err");
  my $data = eval { decode_json($out) };
  ok( $data, 'stdout decodes as JSON' )
    or diag( "decode failed: $@\ngot:\n$out" );

  # The success shape is unchanged by #65: the payload is the card, not a
  # wrapper around it. An agent tells the two apart by asking for the id.
  is( $data->{id},         1,     'the payload carries the task id' );
  is( $data->{title},      'Open work', 'and its title' );
  is( $data->{claimed_by}, 'bob', 'and the claim just made' );
  ok( !exists $data->{picked}, 'the success payload is not wrapped in "picked"' );
};

subtest 'without --json the human sentences are unchanged' => sub {
  my $store = init_board();

  my $cmd = App::karr::Cmd::Pick->new( store => $store, claim => 'bob' );
  my ( $err, $out ) = run_execute($cmd);

  is( $err, '', 'pick does not die' ) or diag("died with: $err");
  is( $out, "No available tasks to pick.\n",
    'the plain path still prints its sentence' );
};
}

##############################################################################
# t/251-pick-compact.t
{
package P_251_pick_compact;

# t/251-pick-compact.t
#
# Ticket #251: App::karr::Cmd::Pick composes App::karr::Role::Output, which
# declares --compact next to --json, and then never read the option. So
#
#   karr pick --claim probe1
#   karr pick --claim probe2 --compact
#
# came out character-identical, three parts each: the assignment line, the
# "Status | Priority | Class" detail line, and the body. An accepted option
# that changes nothing is the failure #225 and #226 refused to leave standing
# -- output that looks like an answer while disobeying the flag.
#
# The resolution follows the reference rather than inventing a meaning:
# kanban-md spends a flag of its own on exactly this cut (`pick --no-body`,
# "suppress full task details after pick", cmd/pick.go:104) -- confirmation
# line, then return, before the detail block. karr already had the option, so
# it needed no second flag.
#
# What --compact deliberately does NOT touch: --json (the JSON branch returns
# before the plaintext block, as noBody sits after the JSON check over there),
# and the dependency warnings, which are STDERR and answer to --quiet.
#
# Everything here runs against throwaway repositories under File::Temp; the
# developer's own board is never touched.
use strict;
use warnings;
use Test::More;
use lib 't/lib';
use TestGit qw( require_git_c );
require_git_c();
use TestKarr ();
use File::Temp qw( tempdir );
use JSON::MaybeXS qw( decode_json );
use YAML::XS qw( Dump );

use App::karr::Git;
use App::karr::BoardStore;
use App::karr::Task;
use App::karr::Cmd::Pick;

sub init_board {
  my $repo = tempdir( CLEANUP => 1 );
  system( 'git', 'init', '-q', $repo ) == 0 or BAIL_OUT('git init failed');
  system( 'git', '-C', $repo, 'config', 'user.email', 'test@example.com' ) == 0
    or BAIL_OUT('git config failed');
  system( 'git', '-C', $repo, 'config', 'user.name', 'Test User' ) == 0
    or BAIL_OUT('git config failed');

  my $git = App::karr::Git->new( dir => $repo );
  $git->write_ref( 'refs/karr/config',
    Dump( { version => 1, board => { name => 'Compact' } } ) );
  $git->write_ref( 'refs/karr/meta/next-id', "2\n" );
  return ( App::karr::BoardStore->new( git => $git ), $repo );
}

sub one_card_board {
  my ($store) = @_;
  $store->save_task(
    App::karr::Task->new(
      id       => 1,
      title    => 'Open work',
      status   => 'todo',
      priority => 'high',
      class    => 'standard',
      body     => 'A body long enough to be missed when it goes away.',
    )
  );
  return $store;
}

sub run_execute {
  my ( $cmd, @args ) = @_;
  my $out = '';
  my $err = do {
    local $@;
    eval {
      local *STDOUT;
      open STDOUT, '>', \$out or die $!;
      $cmd->execute( \@args, [] );
    };
    $@;
  };
  return ( $err, $out );
}

# In-process runner (t/lib/TestKarr.pm), wrapped to keep this file's own
# NO_COLOR/KARR_NO_AUTO_FETCH env setup. KARR_TEST_SUBPROC=1 restores the old
# open3 path.
sub run_karr {
  my ( $cwd, @argv ) = @_;
  local $ENV{NO_COLOR}           = 1;
  local $ENV{KARR_NO_AUTO_FETCH} = 1;
  return TestKarr::run_karr( $cwd, @argv );
}

subtest 'the default rendering is unchanged: assignment, detail, body' => sub {
  my ($store) = init_board();
  one_card_board($store);

  my ( $err, $out ) =
    run_execute( App::karr::Cmd::Pick->new( store => $store, claim => 'bob' ) );

  is( $err, '', 'pick does not die' ) or diag("died with: $err");
  is( $out,
      "Picked task 1: Open work (claimed by bob)\n"
    . "Status: todo | Priority: high | Class: standard\n"
    . "\nA body long enough to be missed when it goes away.\n",
    'all three parts are printed without --compact' )
    or diag("got:\n$out");
};

subtest '--compact prints the assignment and stops' => sub {
  my ($store) = init_board();
  one_card_board($store);

  my ( $err, $out ) = run_execute(
    App::karr::Cmd::Pick->new( store => $store, claim => 'bob', compact => 1 ) );

  is( $err, '', 'pick does not die' ) or diag("died with: $err");
  is( $out, "Picked task 1: Open work (claimed by bob)\n",
    'the assignment line is the whole of the output' )
    or diag("got:\n$out");

  # Named separately from the is() above, because these two are the ticket:
  # the detail line and the body are what --compact is asked to withhold.
  unlike( $out, qr/^Status: /m, 'no Status | Priority | Class line' );
  unlike( $out, qr/A body long enough/, 'no body' );
};

subtest '--compact does not reach --json' => sub {
  my ($store) = init_board();
  one_card_board($store);

  my ( $err, $out ) = run_execute(
    App::karr::Cmd::Pick->new(
      store => $store, claim => 'bob', json => 1, compact => 1 ) );

  is( $err, '', 'pick does not die' ) or diag("died with: $err");
  my $data = eval { decode_json($out) };
  ok( $data, 'stdout still decodes as JSON' )
    or diag( "decode failed: $@\ngot:\n$out" );

  # The full card, not a compacted one: --compact shapes the plaintext half.
  is( $data->{id},       1,           'the payload carries the task id' );
  is( $data->{status},   'todo',      'and the status the detail line would show' );
  is( $data->{priority}, 'high',      'and the priority' );
  is( $data->{class},    'standard',  'and the class' );
  is( $data->{body}, 'A body long enough to be missed when it goes away.',
    'and the body --compact withholds from the plaintext rendering' );
};

subtest 'the empty path is one line either way' => sub {
  my ($store) = init_board();

  my ( $err, $out ) = run_execute(
    App::karr::Cmd::Pick->new( store => $store, claim => 'bob', compact => 1 ) );

  is( $err, '', 'pick does not die' ) or diag("died with: $err");
  is( $out, "No available tasks to pick.\n",
    'nothing to compact, so nothing changes' );
};

subtest 'the flag travels from argv, not just from the constructor' => sub {
  my ( $store, $repo ) = init_board();
  $store->save_task(
    App::karr::Task->new(
      id       => $_,
      title    => "Card $_",
      status   => 'todo',
      priority => 'high',
      class    => 'standard',
      body     => "Body of card $_.",
    )
  ) for 1, 2;

  my $plain = run_karr( $repo, 'pick', '--claim', 'probe1' );
  is( $plain->{exit}, 0, 'plain pick exits 0' ) or diag $plain->{stderr};
  like( $plain->{stdout}, qr/^Picked task 1: Card 1 \(claimed by probe1\)$/m,
    'plain pick takes card 1' );
  like( $plain->{stdout}, qr/^Status: todo \| Priority: high \| Class: standard$/m,
    'and prints the detail line' );

  my $compact = run_karr( $repo, 'pick', '--claim', 'probe2', '--compact' );
  is( $compact->{exit}, 0, 'pick --compact exits 0' ) or diag $compact->{stderr};
  is( $compact->{stdout}, "Picked task 2: Card 2 (claimed by probe2)\n",
    'and prints one line only' )
    or diag( "got:\n" . $compact->{stdout} );
};
}

##############################################################################
# t/153-pick-custom-priorities.t
{
package P_153_pick_custom_priorities;

use strict;
use warnings;
use Test::More;
use lib 't/lib';
use TestGit qw( require_git_c );
require_git_c();
use File::Temp qw( tempdir );
use YAML::XS qw( Dump );

use App::karr::Git;
use App::karr::BoardStore;
use App::karr::Task;
use App::karr::Cmd::Pick;
use App::karr::Cmd::Context;

# Ticket #149: karr pick ranked candidates through
# App::karr::Config->priority_order / ->class_order -- a hardcoded table that
# only knew the four default priorities and four default classes. A board
# imported from kanban-md with a longer priorities list (or a name the table
# did not know) collapsed every unknown priority into the `// 2` default and
# handed out the wrong card, while `karr list --sort priority` showed the
# correct order right next to it. `karr context --sections in-progress` had
# the same blind spot for the same reason.
#
# Each subtest pins a different angle of the bug. The pre-#149 code fails
# every "the configured priority order, not the hardcoded table" assertion.
# The pre-#149 pick uses ($class_order{$a->class} // 2) and
# ($pri_order{$a->priority} // 2); the post-#149 code reads the board's own
# lists and the `// 2` fallback is gone.

sub _init_repo {
  my $repo = tempdir( CLEANUP => 1 );
  system( 'git', 'init', '-q', $repo ) == 0 or die "git init failed";
  system( 'git', '-C', $repo, 'config', 'user.email', 'test@example.com' );
  system( 'git', '-C', $repo, 'config', 'user.name',  'Test User' );
  return $repo;
}

# A board whose config can be overridden per test, so "config order" is
# proven to come from the config rather than from a hardcoded table.
sub _board {
  my (%override) = @_;
  my $repo = _init_repo();
  my $git  = App::karr::Git->new( dir => $repo );
  $git->write_ref( 'refs/karr/config',
    Dump( { version => 1, board => { name => 'Sort Board' }, %override } ) );
  return App::karr::BoardStore->new( git => $git );
}

sub mk {
  my ( $store, %a ) = @_;
  my $t = App::karr::Task->new(
    id       => $a{id},
    title    => $a{title},
    status   => $a{status}   // 'todo',
    priority => $a{priority} // 'medium',
    class    => $a{class}    // 'standard',
  );
  $store->save_task($t);
  return $t;
}

# Capture `karr pick --claim AGENT` and return the picked id (or undef if
# nothing was picked). The :encoding(UTF-8) layer bin/karr installs on STDOUT
# (App::karr::Encoding::enable_std_utf8) is dropped when STDOUT is reopened
# onto a scalar, so the buffer carries raw bytes here.
sub pick_id {
  my ( $store, %opt ) = @_;
  my $cmd = App::karr::Cmd::Pick->new( store => $store, %opt );
  my $buf = '';
  my $err = do {
    local $@;
    eval {
      local *STDOUT;
      open STDOUT, '>', \$buf or die $!;
      $cmd->execute( [], [] );
    };
    $@;
  };
  die "pick died: $err" if $err;
  return $buf =~ /^Picked task (\d+):/m ? $1 : undef;
}

# Capture the in-progress section of `karr context --sections in-progress`
# and return the task ids in the order they were listed.
sub context_ids {
  my ( $store, %opt ) = @_;
  my $cmd = App::karr::Cmd::Context->new( store => $store, %opt );
  my $buf = '';
  my $err = do {
    local $@;
    eval {
      local *STDOUT;
      open STDOUT, '>', \$buf or die $!;
      $cmd->execute( [], [] );
    };
    $@;
  };
  die "context died: $err" if $err;
  my ($section) = $buf =~ /### In Progress\n(.*?)\n\n/s;
  return [ $section =~ /^\s*-\s*\*\*#(\d+)/mg ] if defined $section;
  return [];
}

subtest 'pick honours a board with priorities outside the old hardcoded table' => sub {
  # The pre-#149 hardcoded class methods only knew [critical high medium low];
  # every name past `critical` (including any custom priority) tied via
  # `// 2` and went out by id. The ticket's reproduction is the exact case
  # this pins: `blocker` is the most urgent priority on this board, and pick
  # should hand out the blocker card.
  my $store = _board(
    priorities => [qw( low medium high critical blocker )],
  );
  mk( $store, id => 1, title => 'merely critical', priority => 'critical' );
  mk( $store, id => 2, title => 'a blocker',      priority => 'blocker' );

  is pick_id( $store, claim => 'agent-test' ), 2,
    'pick hands out the blocker (the most urgent on this board), not id 1'
    or diag 'pre-#149 both priorities fell into // 2 and id 1 won by tie-break';
};

subtest 'pick orders priorities by config, not by an alphabetical fallback' => sub {
  # A row of priorities whose only order is the one in the config list: an
  # alphabetical or hardcoded-table sort would still produce either
  # [id 1, 2, 3, 4, 5] or [id 5, 4, 3, 2, 1] -- neither is what the
  # config says. The exhaustive list-ids ordering is what the test
  # pins, so any future "fall back to a default" regression fails here.
  my $store = _board(
    priorities => [qw( p0 p1 p2 p3 p4 )],
  );
  mk( $store, id => 1, title => 'at p4', priority => 'p4' );
  mk( $store, id => 2, title => 'at p0', priority => 'p0' );
  mk( $store, id => 3, title => 'at p2', priority => 'p2' );
  mk( $store, id => 4, title => 'at p3', priority => 'p3' );
  mk( $store, id => 5, title => 'at p1', priority => 'p1' );

  my @picked;
  for ( 1 .. 5 ) {
    push @picked, pick_id( $store, claim => "agent-$_" );
  }
  is_deeply \@picked, [ 1, 4, 3, 5, 2 ],
    'pick order is p4, p3, p2, p1, p0 -- the config read most-urgent-last'
    or diag "pre-#149 the alphabetical tie-break threw this order away";
};

subtest 'pick respects classes outside the old hardcoded table' => sub {
  # The pre-#149 class_order only knew [expedite, fixed-date, standard,
  # intangible]. The ticket points at this board as the case where the
  # hardcoded table still happened to agree for one entry (expedite) and
  # silently lied about the other (standard). With a fully custom list
  # (none of expedite/fixed-date/standard/intangible present), every class
  # hit the `// 2` fallback and ordering was by id.
  my $store = _board(
    classes => [qw( alpha beta )],
  );
  mk( $store, id => 1, title => 'in alpha', class => 'alpha' );
  mk( $store, id => 2, title => 'in beta',  class => 'beta' );

  is pick_id( $store, claim => 'agent-test' ), 1,
    'alpha sorts first (index 0 in classes is the most urgent class)';
};

subtest 'pick honours class + priority together on a custom board' => sub {
  # Class wins over priority in the sort (ticket #149 / kanban-md pick.go:
  # lower class index wins, then priority). Reorders within the same class
  # by priority, then by id.
  my $store = _board(
    priorities => [qw( low high )],
    classes    => [qw( alpha beta )],
  );
  mk( $store, id => 1, title => 'alpha high',   class => 'alpha', priority => 'high' );
  mk( $store, id => 2, title => 'alpha low',    class => 'alpha', priority => 'low' );
  mk( $store, id => 3, title => 'beta high',    class => 'beta',  priority => 'high' );
  mk( $store, id => 4, title => 'beta low',     class => 'beta',  priority => 'low' );

  my @picked;
  for ( 1 .. 4 ) {
    push @picked, pick_id( $store, claim => "agent-$_" );
  }
  is_deeply \@picked, [ 1, 2, 3, 4 ],
    'alpha wins on class; within each class, priority is most-urgent-first';
};

subtest 'context in-progress section honours a custom priority list' => sub {
  # Cmd::Context::Pri_order used the same hardcoded table pick did, so the
  # briefing hung a `blocker` card in the middle of the in-progress list
  # even though the board had it as the most urgent. The pre-#149 code
  # ordered critical above blocker -- a regression here would bring it
  # back.
  my $store = _board(
    priorities => [qw( low medium high critical blocker )],
  );
  # Three in-progress tasks at the three most urgent priorities.
  for my $row (
    [ 1, 'p-critical', 'critical' ],
    [ 2, 'p-blocker',  'blocker' ],
    [ 3, 'p-medium',   'medium' ],
  ) {
    mk( $store, id => $row->[0], title => $row->[1],
      priority => $row->[2], status => 'in-progress' );
  }

  is_deeply context_ids($store), [ 2, 1, 3 ],
    'context in-progress lists blocker, critical, medium -- the config order';
};

subtest 'pick degrades on a malformed board instead of crashing' => sub {
  # Every pre-#149 pick on a board whose priorities list did not mention
  # a priority name on the card returned a value out of the hardcoded
  # table (via `// 2`), silently inverting the bug. A board that opted
  # out of the priorities list entirely is the same shape -- the config
  # accessors fall back to the built-in defaults, and pick then ranks
  # against those defaults rather than dying.
  my $store = _board();
  mk( $store, id => 1, title => 'critical', priority => 'critical' );
  mk( $store, id => 2, title => 'low',      priority => 'low' );

  is pick_id( $store, claim => 'agent-test' ), 1,
    'on the default board, critical still wins (sanity check)';
};
}

##############################################################################
# t/96-empty-optional-fields.t
{
package P_96_empty_optional_fields;

# t/96-empty-optional-fields.t
#
# Ticket #59: an optional frontmatter field set to the empty string counted as
# "set", because Moo's predicate only knows whether the attribute was passed.
#
# That is exactly the shape kanban-md hands over. Go writes these fields with
# `omitempty`, so a card it produced omits them -- but a card it *read* and
# rewrote, or any hand-written one, carries `claimed_by: ""` and
# `block_reason: ""` verbatim, and `karr import` stores them as it found them.
# `karr pick` then read that empty string as a claim by somebody and skipped the
# card, so on a freshly imported kanban-md board it answered "No available tasks
# to pick." while `karr list` showed the very same work sitting in backlog. The
# whole point of the bridge is that an agent can pick up work that came in
# through it.
#
# The same assumption showed up wherever a predicate stood in for "has a value":
# `karr list` printed a bare "@" for `assignee: ""`, and `karr context` counted
# `due: ""` as overdue for ever, because the empty string sorts before every
# real date.
use strict;
use warnings;
use Test::More;
use lib 't/lib';
use TestGit qw( require_git_c );
require_git_c();
use TestKarr qw( run_karr );
use File::Temp qw( tempdir );
use JSON::MaybeXS qw( decode_json );
use Time::Piece;
use YAML::XS qw( Dump );

use App::karr::Git;
use App::karr::BoardStore;
use App::karr::Task;
use App::karr::Cmd::Pick;
use App::karr::Cmd::List;
use App::karr::Cmd::Context;

# The exact card in the ticket: `blocked: false` (which Task normalises away
# already, per #58) plus the two empty strings that survive it. In todo, as
# are the pick fixtures below: backlog is held back and never picked (ticket
# k306), and these are about the claim and blocked fields, not the column.
my $KANBAN_CARD = <<'CARD';
---
id: 1
title: kanban-written
status: todo
priority: high
blocked: false
block_reason: ""
claimed_by: ""
---
CARD

sub init_repo {
  my $repo = tempdir( CLEANUP => 1 );
  system( 'git', 'init', '-q', $repo ) == 0 or BAIL_OUT('git init failed');
  system( 'git', '-C', $repo, 'config', 'user.email', 'test@example.com' ) == 0
    or BAIL_OUT('git config failed');
  system( 'git', '-C', $repo, 'config', 'user.name', 'Test User' ) == 0
    or BAIL_OUT('git config failed');
  return $repo;
}

# A ref-backed board carrying one task built from a raw kanban-md document, so
# the empty strings reach the store exactly as import would leave them.
sub board_with_card {
  my ($content) = @_;
  my $repo = init_repo();
  my $git  = App::karr::Git->new( dir => $repo );
  $git->write_ref( 'refs/karr/config',
    Dump( { version => 1, board => { name => 'Interop' } } ) );
  $git->write_ref( 'refs/karr/meta/next-id', "2\n" );
  my $store = App::karr::BoardStore->new( git => $git );
  $store->save_task( App::karr::Task->from_string($content) );
  return $store;
}

sub run_execute {
  my ( $cmd, @args ) = @_;
  my $out = '';
  my $err = do {
    local $@;
    eval {
      local *STDOUT;
      open STDOUT, '>', \$out or die $!;
      $cmd->execute( \@args, [] );
    };
    $@;
  };
  return ( $err, $out );
}

subtest 'the empty strings do not survive the import' => sub {
  my $store = board_with_card($KANBAN_CARD);
  my ($task) = $store->load_tasks;

  ok( $task, 'the card is on the board' );
  ok( !$task->has_blocked, 'blocked: false is normalised away (ticket #58)' );

  # This assertion is inverted from the one #59 left here, which recorded that
  # the empty strings reached the task untouched and named itself "the one to
  # revisit if a later change makes Task normalise them on load". Ticket #98 is
  # that change: an optional field whose value has no length now loads as
  # unset, which is the same fix for every reader at once. The behaviour
  # assertions below are unchanged and stay green either way -- which is the
  # point of having had them.
  ok( !$task->has_claimed_by,   'claimed_by: "" loads as no claim at all' );
  ok( !$task->has_block_reason, 'block_reason: "" loads as no reason at all' );
};

subtest 'pick claims a card whose claimed_by is the empty string' => sub {
  my $store = board_with_card($KANBAN_CARD);

  my $cmd = App::karr::Cmd::Pick->new( store => $store, claim => 'bob' );
  my ( $err, $out ) = run_execute($cmd);

  is( $err, '', 'pick does not die' ) or diag("died with: $err");
  like( $out, qr/Picked task 1: kanban-written/,
    'the imported card is pickable (was "No available tasks to pick.")' )
    or diag("got:\n$out");

  my ($task) = $store->load_tasks;
  is( $task->claimed_by, 'bob', 'the claim landed on the card' );
};

subtest 'a real claim is still a claim' => sub {
  my $store = board_with_card( <<'CARD' );
---
id: 1
title: taken
status: todo
priority: high
claimed_by: alice
claimed_at: 2999-01-01T00:00:00Z
---
CARD

  my $cmd = App::karr::Cmd::Pick->new( store => $store, claim => 'bob' );
  my ( $err, $out ) = run_execute($cmd);

  is( $err, '', 'pick does not die' ) or diag("died with: $err");
  like( $out, qr/No available tasks to pick/,
    'a non-empty claim inside its timeout still hides the card' )
    or diag("got:\n$out");

  my ($task) = $store->load_tasks;
  is( $task->claimed_by, 'alice', 'alice keeps her claim' );
};

subtest 'an expired claim is still reaped' => sub {
  my $stale = gmtime( time - 86_400 )->datetime . 'Z';
  my $store = board_with_card( <<"CARD" );
---
id: 1
title: abandoned
status: todo
priority: high
claimed_by: alice
claimed_at: $stale
---
CARD

  my $cmd = App::karr::Cmd::Pick->new( store => $store, claim => 'bob' );
  my ( $err, $out ) = run_execute($cmd);

  is( $err, '', 'pick does not die' ) or diag("died with: $err");
  like( $out, qr/Picked task 1: abandoned/,
    'a claim older than claim_timeout is still taken over' )
    or diag("got:\n$out");
};

subtest 'a blocked card is still skipped' => sub {
  my $store = board_with_card( <<'CARD' );
---
id: 1
title: stuck
status: todo
priority: high
blocked: true
block_reason: waiting on upstream
claimed_by: ""
---
CARD

  my $cmd = App::karr::Cmd::Pick->new( store => $store, claim => 'bob' );
  my ( $err, $out ) = run_execute($cmd);

  is( $err, '', 'pick does not die' ) or diag("died with: $err");
  like( $out, qr/No available tasks to pick/,
    'blocked: true still wins over an empty claimed_by' )
    or diag("got:\n$out");
};

subtest 'list does not render an empty assignee as a bare @' => sub {
  my $store = board_with_card( <<'CARD' );
---
id: 1
title: nobody-assigned
status: backlog
priority: high
assignee: ""
---
CARD

  my $cmd = App::karr::Cmd::List->new( store => $store );
  my ( $err, $out ) = run_execute($cmd);

  is( $err, '', 'list does not die' ) or diag("died with: $err");
  like( $out, qr/\[high\]/, 'the meta list carries the priority alone' )
    or diag("got:\n$out");
  unlike( $out, qr/\@/, 'no "@" is printed for an empty assignee' )
    or diag("got:\n$out");
};

subtest 'context does not count an empty due date as overdue' => sub {
  my $store = board_with_card( <<'CARD' );
---
id: 1
title: no-due-date
status: backlog
priority: high
due: ""
---
CARD

  my $cmd = App::karr::Cmd::Context->new( store => $store );
  my ( $err, $out ) = run_execute($cmd);

  is( $err, '', 'context does not die' ) or diag("died with: $err");
  like( $out, qr/\| 0 overdue/, 'the summary counts no overdue task' )
    or diag("got:\n$out");
  unlike( $out, qr/### Overdue/, 'and renders no Overdue section' )
    or diag("got:\n$out");
};

subtest 'context --json omits an empty assignee rather than emitting ""' => sub {
  my $store = board_with_card( <<'CARD' );
---
id: 1
title: unassigned
status: in-progress
priority: high
assignee: ""
---
CARD

  my $cmd = App::karr::Cmd::Context->new( store => $store, json => 1 );
  my ( $err, $out ) = run_execute($cmd);

  is( $err, '', 'context --json does not die' ) or diag("died with: $err");
  my $data = eval { decode_json($out) };
  ok( $data, 'the payload decodes' ) or diag("decode failed: $@\ngot:\n$out");

  my ($item) = map { @{ $_->{items} } } @{ $data->{sections} || [] };
  ok( $item, 'the in-progress task is in a section' ) or return;
  ok( !exists $item->{assignee},
    'no assignee key is emitted for an empty assignee' )
    or diag( 'got assignee: ' . ( $item->{assignee} // '(undef)' ) );
};

# The reported reproduction, end to end through the CLI: a kanban-md file view
# imported with `karr import --yes`, then picked.
subtest 'karr import then karr pick, through the CLI' => sub {
  my $repo = init_repo();

  is( run_karr( $repo, 'init', '--name', 'Interop' )->{exit}, 0, 'karr init' );

  mkdir "$repo/tasks" or die "mkdir $repo/tasks: $!";
  open my $fh, '>', "$repo/tasks/001-kanban-written.md" or die $!;
  binmode $fh;    # a task file is LF everywhere; text mode writes CRLF on MSWin32 (k328)
  print {$fh} $KANBAN_CARD;
  close $fh;

  my $import = run_karr( $repo, 'import', '.', '--yes' );
  is( $import->{exit}, 0, 'karr import --yes succeeds' )
    or diag( $import->{stderr} );

  my $list = run_karr( $repo, 'list', '--compact' );
  like( $list->{stdout}, qr/kanban-written/, 'the card is on the board' );

  my $pick = run_karr( $repo, 'pick', '--claim', 'bob' );
  is( $pick->{exit}, 0, 'karr pick exits 0' );
  like( $pick->{stdout}, qr/Picked task 1: kanban-written/,
    'an imported kanban-md board is not invisible to pick' )
    or diag( "stdout: $pick->{stdout}\nstderr: $pick->{stderr}" );
};
}

done_testing;
