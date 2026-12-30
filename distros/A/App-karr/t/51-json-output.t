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
# t/51-json-output.t
{
package P_51_json_output;

use strict;
use warnings;
use Test::More;
use lib 't/lib';
use TestGit qw( require_git_c );
require_git_c();
use File::Temp qw( tempdir );
use YAML::XS qw( Dump );
use JSON::MaybeXS qw( decode_json );
use Encode qw( encode_utf8 decode FB_CROAK LEAVE_SRC );

use App::karr::Git;
use App::karr::BoardStore;
use App::karr::Task;
use App::karr::Cmd::Move;
use App::karr::Cmd::Edit;
use App::karr::Cmd::Show;
use App::karr::Cmd::Pick;
use App::karr::Cmd::Handoff;

# Ticket #24: two JSON-output duplicates were pulled into shared helpers --
#   Role::Output->print_json_results (the "single result is a bare object,
#   many results are an array" tail used by move/edit/delete/archive) and
#   Task->to_json_hash (frontmatter + body payload used by show/pick/handoff).
# delete --json (t/44) and archive --json (t/43) already cover the first helper,
# but move/edit/show/pick/handoff had no --json coverage at all. This pins the
# behaviour those helpers now carry so the refactor -- and any future edit to it
# -- can't silently change the JSON contract.
#
# Ticket #63: every fixture here used to be ASCII and every assertion went
# through decode_json against the same literal the fixture was built from, which
# is an identity round trip -- the file stayed green while --json was handing
# agents double-encoded text (#53). The fixtures below carry non-ASCII, and the
# last subtest asserts on the raw bytes that reach stdout instead.
my $TITLE = "Fix \x{dc}nicode \x{2014} \x{e4}rger";
my $BODY  = "Caf\x{e9} \x{2014} na\x{ef}ve";

sub _fresh_store {
  my $repo = tempdir( CLEANUP => 1 );
  system( 'git', 'init', '-q', $repo );
  system( 'git', '-C', $repo, 'config', 'user.email', 'test@example.com' );
  system( 'git', '-C', $repo, 'config', 'user.name', 'Test User' );
  my $git = App::karr::Git->new( dir => $repo );
  $git->write_ref( 'refs/karr/config', Dump( { version => 1, board => { name => 'T' } } ) );
  $git->write_ref( 'refs/karr/meta/next-id', "9\n" );
  return App::karr::BoardStore->new( git => $git );
}

sub _save {
  my ( $store, %args ) = @_;
  $store->save_task(
    App::karr::Task->new(
      id       => $args{id},
      title    => $args{title},
      status   => $args{status}   // 'todo',
      priority => $args{priority} // 'medium',
      class    => 'standard',
      body     => $args{body}     // '',
    )
  );
}

# Capture STDOUT of a command's execute() (sync chatter goes to STDERR, so the
# capture stays clean JSON in --json mode). The :encoding(UTF-8) layer is the
# one F<bin/karr> installs (App::karr::Encoding::enable_std_utf8); reopening
# STDOUT drops it, so without restoring it here the capture would not be the
# bytes a caller of the CLI actually sees. $out therefore holds octets.
sub _run_execute {
  my ( $cmd, @args ) = @_;
  my $out;
  my $err = do {
    local $@;
    eval {
      local *STDOUT;
      open STDOUT, '>:encoding(UTF-8)', \$out or die $!;
      $cmd->execute( \@args, [] );
    };
    $@;
  };
  return ( $err, $out );
}

subtest 'Task->to_json_hash: frontmatter plus body only when body is set' => sub {
  my $with = App::karr::Task->new( id => 1, title => 'Alpha', body => 'hello' );
  my $h    = $with->to_json_hash;
  is( $h->{id},    1,       'id carried through from frontmatter' );
  is( $h->{title}, 'Alpha', 'title carried through from frontmatter' );
  is( $h->{body},  'hello', 'body key present when body is non-empty' );

  my $without = App::karr::Task->new( id => 2, title => 'Beta' );
  my $h2      = $without->to_json_hash;
  is( $h2->{id}, 2, 'frontmatter still built when body is empty' );
  ok( !exists $h2->{body}, 'body key absent when body is empty' );
};

subtest 'move --json: single id is a bare object, batch is an array' => sub {
  my $store = _fresh_store();
  _save( $store, id => 1, title => 'Alpha', status => 'todo' );

  my $cmd = App::karr::Cmd::Move->new( store => $store, json => 1 );
  my ( $err, $out ) = _run_execute( $cmd, '1', 'done' );
  is( $err, '', 'move 1 done --json does not die' ) or diag $err;

  my $data = eval { decode_json($out) };
  is( ref $data, 'HASH', 'single move --json emits a bare JSON object' ) or diag $out;
  is( $data->{id},         1,      'object carries the moved id' );
  is( $data->{old_status}, 'todo', 'old_status reported' );
  is( $data->{new_status}, 'done', 'new_status reported' );

  my $store2 = _fresh_store();
  _save( $store2, id => 1, title => 'Alpha', status => 'todo' );
  _save( $store2, id => 2, title => 'Beta',  status => 'todo' );

  my $cmd2 = App::karr::Cmd::Move->new( store => $store2, json => 1 );
  my ( $err2, $out2 ) = _run_execute( $cmd2, '1,2', 'done' );
  is( $err2, '', 'move 1,2 done --json does not die' ) or diag $err2;

  my $arr = eval { decode_json($out2) };
  is( ref $arr,       'ARRAY', 'batch move --json emits a JSON array' ) or diag $out2;
  is( scalar @$arr,   2,       'one array entry per moved task' );
  is( $arr->[0]{id},  1,       'first entry is task 1' );
  is( $arr->[1]{id},  2,       'second entry is task 2' );
};

subtest 'move without --json: print_json_results is a no-op (guard)' => sub {
  my $store = _fresh_store();
  _save( $store, id => 1, title => 'Alpha', status => 'todo' );

  my $cmd = App::karr::Cmd::Move->new( store => $store );
  my ( $err, $out ) = _run_execute( $cmd, '1', 'done' );
  is( $err, '', 'move without --json does not die' );
  like( $out, qr/Moved task 1/, 'human-readable line printed' );

  # A removed guard would leak the results object/array into plain output; the
  # human line itself carries no braces, so any brace means JSON leaked through.
  unlike( $out, qr/[{}]/, 'no JSON emitted when --json is absent' );

  my $decoded = eval { decode_json($out) };
  ok( !defined $decoded, 'plain output is not JSON-decodable' );
};

subtest 'edit --json: single id is a bare object with id and title' => sub {
  my $store = _fresh_store();
  _save( $store, id => 1, title => 'Old title', status => 'todo' );

  my $cmd = App::karr::Cmd::Edit->new(
    store => $store,
    json  => 1,
    title => $TITLE,
  );
  my ( $err, $out ) = _run_execute( $cmd, '1' );
  is( $err, '', 'edit 1 --json does not die' ) or diag $err;

  my $data = eval { decode_json($out) };
  is( ref $data,     'HASH', 'single edit --json emits a bare JSON object' ) or diag $out;
  is( $data->{id},    1,     'object carries the edited id' );
  is( $data->{title}, $TITLE, 'edited title reflected in the payload' );
};

subtest 'show --json: explicit id renders frontmatter + body via to_json_hash' => sub {
  my $store = _fresh_store();
  _save( $store, id => 1, title => $TITLE, status => 'todo', body => $BODY );

  my $cmd = App::karr::Cmd::Show->new( store => $store, json => 1 );
  my ( $err, $out ) = _run_execute( $cmd, '1' );
  is( $err, '', 'show 1 --json does not die' ) or diag $err;

  my $data = eval { decode_json($out) };
  is( ref $data,      'HASH',  'explicit id --json stays a bare object' ) or diag $out;
  is( $data->{id},     1,      'id present' );
  is( $data->{title},  $TITLE, 'title present' );
  is( $data->{status}, 'todo', 'status present' );
  is( $data->{body},   $BODY,  'body included when present' );
};

subtest 'pick --json: picked task payload built via to_json_hash' => sub {
  my $store = _fresh_store();
  _save( $store, id => 1, title => 'Alpha', status => 'todo', priority => 'high', body => 'Alpha body' );

  my $cmd = App::karr::Cmd::Pick->new(
    store => $store,
    claim => 'agent-test',
    json  => 1,
  );
  my ( $err, $out ) = _run_execute($cmd);
  is( $err, '', 'pick --json does not die' ) or diag $err;

  my $data = eval { decode_json($out) };
  is( ref $data,          'HASH',       'pick --json emits a bare JSON object' ) or diag $out;
  is( $data->{id},         1,           'picked id present' );
  is( $data->{claimed_by}, 'agent-test', 'claim reflected in payload' );
  is( $data->{body},       'Alpha body', 'body included' );
};

subtest 'handoff --json: review payload built via to_json_hash' => sub {
  my $store = _fresh_store();
  _save( $store, id => 1, title => 'Alpha', status => 'in-progress', body => 'Alpha body' );

  my $cmd = App::karr::Cmd::Handoff->new(
    store => $store,
    claim => 'agent-test',
    json  => 1,
  );
  my ( $err, $out ) = _run_execute( $cmd, '1' );
  is( $err, '', 'handoff --json does not die' ) or diag $err;

  my $data = eval { decode_json($out) };
  is( ref $data,          'HASH',       'handoff --json emits a bare JSON object' ) or diag $out;
  is( $data->{id},         1,           'handoff id present' );
  is( $data->{status},     'review',    'status moved to review' );
  is( $data->{claimed_by}, 'agent-test', 'claim reflected in payload' );
  is( $data->{body},       'Alpha body', 'body included' );
};

subtest 'print_json writes UTF-8 to stdout encoded exactly once' => sub {
  my $store = _fresh_store();
  _save( $store, id => 1, title => $TITLE, status => 'todo', body => $BODY );

  my $cmd = App::karr::Cmd::Show->new( store => $store, json => 1 );
  my ( $err, $out ) = _run_execute( $cmd, '1' );
  is( $err, '', 'show 1 --json does not die' ) or diag $err;

  # decode_json($out) eq $TITLE cannot distinguish a correct encoder from a
  # consistently wrong one, so assert on the octets themselves. Under #53's
  # double encode the first index is -1 and the second is 0.
  ok( index( $out, encode_utf8($TITLE) ) >= 0,
    'the title reaches stdout as singly-encoded UTF-8' )
    or diag unpack( 'H*', $out );
  is( index( $out, encode_utf8( encode_utf8($TITLE) ) ), -1,
    'and never as the double-encoded form' );
  ok( index( $out, encode_utf8($BODY) ) >= 0, 'same for the body' );

  my $decoded = eval { decode( 'UTF-8', $out, FB_CROAK | LEAVE_SRC ) };
  ok( defined $decoded, 'the whole payload is valid UTF-8' );

  my $data = eval { decode_json($out) };
  is( $data->{title}, $TITLE, 'and it still parses back to the characters that went in' );
  is( $data->{body},  $BODY,  'body round-trips too' );
};
}

##############################################################################
# t/268-create-init-agentname-json.t
{
package P_268_create_init_agentname_json;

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

# Ticket #268: create, init and agent-name get --json, each emitting exactly
# one JSON object and nothing else on stdout, so a caller can pipe the result
# into the next step.
#
#   karr create "x" --json   -> the card in the same shape `karr show --json`
#                               uses (frontmatter plus body, one object)
#   karr init --json         -> { "board": { "name": ... } }
#   karr agent-name --json   -> { "name": "..." }
#
# Before the ticket all three answered "Unknown option: json" with exit 2.
# Sync progress goes to STDERR (Role::SyncLifecycle), so the JSON stream on
# STDOUT stays clean -- asserted here as "nothing else on stdout".

sub _run_karr {
    my ( $cwd, @argv ) = @_;
    return run_karr( $cwd, @argv );
}

# Fresh isolated temp repo per subtest, never the developer's real board.
sub _bare_repo {
    my $repo = tempdir( CLEANUP => 1 );
    system( 'git', 'init', '-q', $repo )                                     == 0 or die 'git init';
    system( 'git', '-C', $repo, 'config', 'user.email', 'test@example.com' ) == 0 or die 'git config';
    system( 'git', '-C', $repo, 'config', 'user.name', 'Test User' )         == 0 or die 'git config';
    return $repo;
}

sub _build_board_repo {
    my $repo = _bare_repo();
    my $init = _run_karr( $repo, 'init', '--name', 'JSON Board' );
    is( $init->{exit}, 0, 'setup: karr init' ) or diag $init->{stderr};
    return $repo;
}

# k402: the board is built once per distinct argument list and copied for
# every later caller; no test sees the template itself. MSWin32 has no cp and
# builds every board afresh.
my %TEMPLATE_BOARD_REPO;

sub _board_repo {
    return _build_board_repo(@_) if $^O eq 'MSWin32';
    my $from = $TEMPLATE_BOARD_REPO{ join( "\0", @_ ) } //= _build_board_repo(@_);
    require File::Temp;
    my $copy = File::Temp::tempdir( CLEANUP => 1 );
    system( 'cp', '-Rp', "$from/.", $copy ) == 0 or die "copy the board template: $from";
    return ref $from ? path($copy) : $copy;
}

subtest 'create --json emits the show-shape card and nothing else' => sub {
    my $repo = _board_repo();

    my $rv = _run_karr( $repo, 'create', 'First card', '--body', 'Some body', '--json' );
    is( $rv->{exit}, 0, 'create --json succeeds' ) or diag $rv->{stderr};

    my $data = eval { decode_json( $rv->{stdout} ) };
    is( ref $data, 'HASH', 'stdout is exactly one JSON object' ) or diag $rv->{stdout};
    is( $data->{id},     1,          'id present' );
    is( $data->{title},  'First card', 'title present' );
    is( $data->{status}, 'backlog',  'default status present' );
    is( $data->{body},   'Some body', 'body included, the show --json shape' );
    ok( exists $data->{created} && exists $data->{updated},
        'lifecycle stamps present' );

    unlike( $rv->{stdout}, qr/Created task/, 'no human "Created task" line leaks into stdout' );
    is( $rv->{stderr}, '', 'and nothing on stderr either' ) or diag $rv->{stderr};
};

subtest 'create --json --claim carries the claim fields' => sub {
    my $repo = _board_repo();

    # --status todo: the default backlog holds no claim (ticket k306).
    my $rv = _run_karr( $repo, 'create', 'Claimed', '--status', 'todo', '--claim', 'fox-1', '--json' );
    is( $rv->{exit}, 0, 'create --json --claim succeeds' ) or diag $rv->{stderr};

    my $data = eval { decode_json( $rv->{stdout} ) };
    is( ref $data, 'HASH', 'one JSON object' ) or diag $rv->{stdout};
    is( $data->{claimed_by}, 'fox-1', 'claimed_by stamped' );
    ok( exists $data->{claimed_at}, 'claimed_at stamped' );
};

subtest 'create --json with a non-ASCII title round-trips' => sub {
    my $repo = _board_repo();
    my $title = "Fix \x{dc}nicode \x{2014} \x{e4}rger";

    my $rv = _run_karr( $repo, 'create', $title, '--json' );
    is( $rv->{exit}, 0, 'create --json succeeds' ) or diag $rv->{stderr};

    my $data = eval { decode_json( $rv->{stdout} ) };
    is( $data->{title}, $title, 'title round-trips through the JSON boundary' )
        or diag $rv->{stdout};
};

subtest 'agent-name --json emits {"name":"..."} and nothing else' => sub {
    my $repo = _bare_repo();

    my $rv = _run_karr( $repo, 'agent-name', '--json' );
    is( $rv->{exit}, 0, 'agent-name --json succeeds' ) or diag $rv->{stderr};

    my $data = eval { decode_json( $rv->{stdout} ) };
    is( ref $data, 'HASH', 'one JSON object' ) or diag $rv->{stdout};
    like( $data->{name}, qr/\A[a-z0-9]+(?:-[a-z0-9]+)*\z/,
        'name is a claim-safe checkout token (ADR 0005)' );
    is( scalar keys %$data, 1, 'and nothing but the name' );
    is( $rv->{stderr}, '', 'nothing on stderr' ) or diag $rv->{stderr};
};

subtest 'init --json reports the board name' => sub {
    my $repo = _bare_repo();

    my $rv = _run_karr( $repo, 'init', '--name', 'Named Board', '--json' );
    is( $rv->{exit}, 0, 'init --json succeeds' ) or diag $rv->{stderr};

    my $data = eval { decode_json( $rv->{stdout} ) };
    is( ref $data, 'HASH', 'one JSON object' ) or diag $rv->{stdout};
    is( $data->{board}{name}, 'Named Board', 'board name reported' );
    is( scalar keys %$data, 1, 'and nothing but the board' );

    unlike( $rv->{stdout}, qr/Initialized karr board/, 'no human line leaks into stdout' );
    is( $rv->{stderr}, '', 'nothing on stderr' ) or diag $rv->{stderr};
};

subtest 'init --json without --name reports the default board name' => sub {
    my $repo = _bare_repo();

    my $rv = _run_karr( $repo, 'init', '--json' );
    is( $rv->{exit}, 0, 'init --json succeeds' ) or diag $rv->{stderr};

    my $data = eval { decode_json( $rv->{stdout} ) };
    is( $data->{board}{name}, 'Kanban Board', 'default name reported' );
};

subtest 'init --json --claude-skill still installs, silently' => sub {
    my $repo = _bare_repo();

    my $rv = _run_karr( $repo, 'init', '--claude-skill', '--json' );
    is( $rv->{exit}, 0, 'init --json --claude-skill succeeds' ) or diag $rv->{stderr};

    my $data = eval { decode_json( $rv->{stdout} ) };
    is( ref $data, 'HASH', 'one JSON object' ) or diag $rv->{stdout};
    unlike( $rv->{stdout}, qr/Installed Claude Code skill/,
        'the install confirmation is not on stdout' );

    for my $name (qw( kanban-issues-karr-coordination kanban-issues-karr-ticket )) {
        my $skill = path($repo)->child(".claude/skills/$name/SKILL.md");
        ok( -f $skill, "the $name skill file was still written" );
    }
};

subtest 'the plaintext forms are unchanged' => sub {
    my $repo = _board_repo();

    my $create = _run_karr( $repo, 'create', 'Plain' );
    is( $create->{exit}, 0, 'create without --json succeeds' );
    like( $create->{stdout}, qr/\ACreated task 1: Plain\n\z/,
        'the human line is exactly as before' );

    my $name = _run_karr( $repo, 'agent-name' );
    is( $name->{exit}, 0, 'agent-name without --json succeeds' );
    like( $name->{stdout}, qr/\A[a-z0-9]+(?:-[a-z0-9]+)*\n\z/,
        'the bare name line is a claim-safe checkout token (ADR 0005)' );

    my $repo2 = _bare_repo();
    my $init  = _run_karr( $repo2, 'init', '--name', 'Plain Board' );
    is( $init->{exit}, 0, 'init without --json succeeds' );
    like( $init->{stdout}, qr/\AInitialized karr board in refs\/karr\/\n/,
        'the human line is exactly as before' );
};
}

##############################################################################
# t/254-compact-output-role.t
{
package P_254_compact_output_role;

# t/254-compact-output-role.t
#
# Ticket #254: App::karr::Role::Output declared --compact beside --json, and
# every command with an alternate rendering composed that role for --json --
# so all twenty-two of them advertised --compact in --help while only five
# (board, list, pick, and, half-heartedly, show/context/log/config -- see
# below) ever read the option, and the other thirteen accepted it and threw it
# away without a word. `karr show 5 --compact` printed the same full detail
# view `karr show 5` did; `karr move 5 done --compact` "succeeded" too, having
# ignored the flag entirely. #251 already pinned this failure for `pick`
# specifically and fixed it there; #254 is the rest of the census plus the
# structural fix: --compact moved out of Role::Output into a new role,
# App::karr::Role::CompactOutput, composed by exactly the nine commands that
# render a compact form (board, config, context, dashboard, list, log,
# metrics, pick, show). Everywhere else --compact is now simply not a
# declared option, so MooX::Options rejects it the way it rejects any other
# typo: "Unknown option: compact", the usage block, exit 2 (ADR 0002's usage-
# error contract) -- instead of the old silent no-op.
#
# Since k263 that rejection reads bottom-up -- the usage block first and the
# diagnostic last, where an agent reading `tail -n` will actually see it. An
# unknown option is the one k263 shape that gets no suggestion line under it
# (the only command that would run is the caller's own word deleted), so the
# wording below is exactly what it always was.
#
# Four of the nine also gained a *new* rendering as part of the same ticket
# (show, context, log, config show); the other five (board, list, metrics,
# pick, dashboard) already had one and are unchanged by this ticket beyond
# moving house. This file pins:
#
#   1. The loud rejection -- a representative sample of the thirteen, chosen
#      to cross all three domain-worker boundaries rather than clustering in
#      one file: `move`/`edit`/`delete` (karr-board-worker, three different
#      argument shapes: id+status, id+flag, batch+confirm), `disable`
#      (karr-foundation-worker, a board-config toggle), and
#      `materialize`/`unlock` (karr-ref-worker, the file-view bridge and the
#      lock-management command). All thirteen were probed by hand against the
#      running binary while this file was written and behave identically; six
#      is enough to catch a regression without re-deriving the other seven's
#      usage strings here.
#   2. The nine still take --compact, exit 0.
#   3. The four new renderings, each pinned to its actual shape:
#      - `show --compact` is byte-identical to the line `list --compact`
#        prints for the same card (both now go through
#        App::karr::Task::compact_line, so this is a non-drift guarantee, not
#        a coincidence).
#      - `log --compact` has no column padding, no trailing whitespace, and
#        omits a detail field entirely when the entry carries none.
#      - `config show --compact` prints the same keys as the padded table,
#        as `key=value`.
#      - `context --compact` prints exactly the five keys the --json summary
#        uses.
#   4. --json wins over --compact on all four: `--json --compact` output is
#      byte-identical to `--json` alone.
#   5. The role split itself: App::karr::Role::Output no longer declares
#      compact, and CompactOutput is composed by exactly the nine named
#      above and no other command class -- checked against the full roster
#      of thirty-one Cmd:: classes, so a tenth consumer or a dropped ninth
#      both fail this file rather than only the file for the one command
#      affected.
#
# Every subtest below runs against a throwaway repository under File::Temp;
# the developer's own board is never touched.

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
use App::karr::Role::Output;
use App::karr::Role::CompactOutput;
use App::karr::Cmd::List;
use App::karr::Cmd::Show;
use App::karr::Cmd::Log;
use App::karr::Cmd::Config;
use App::karr::Cmd::Context;

# The full roster, for the role-partition test (point 5). Every Cmd:: class
# under lib/App/karr/Cmd/, loaded so ->does() answers for real composition
# rather than for a name that merely resolves.
use App::karr::Cmd::AgentName;
use App::karr::Cmd::Archive;
use App::karr::Cmd::Backup;
use App::karr::Cmd::Board;
use App::karr::Cmd::Create;
use App::karr::Cmd::Dashboard;
use App::karr::Cmd::Delete;
use App::karr::Cmd::Destroy;
use App::karr::Cmd::Disable;
use App::karr::Cmd::Edit;
use App::karr::Cmd::Enable;
use App::karr::Cmd::GetRefs;
use App::karr::Cmd::Handoff;
use App::karr::Cmd::Import;
use App::karr::Cmd::Init;
use App::karr::Cmd::Materialize;
use App::karr::Cmd::Metrics;
use App::karr::Cmd::Move;
use App::karr::Cmd::Needs;
use App::karr::Cmd::Pick;
use App::karr::Cmd::Repair;
use App::karr::Cmd::Restore;
use App::karr::Cmd::SetRefs;
use App::karr::Cmd::Skill;
use App::karr::Cmd::Sync;
use App::karr::Cmd::Unlock;

# ---------------------------------------------------------------- helpers --

sub init_board {
  my (%opts) = @_;
  my $name = $opts{name} // 'Compact';
  my $repo = tempdir( CLEANUP => 1 );
  system( 'git', 'init', '-q', $repo ) == 0 or BAIL_OUT('git init failed');
  system( 'git', '-C', $repo, 'config', 'user.email', 'test@example.com' ) == 0
    or BAIL_OUT('git config failed');
  system( 'git', '-C', $repo, 'config', 'user.name', 'Test User' ) == 0
    or BAIL_OUT('git config failed');

  my $git = App::karr::Git->new( dir => $repo );
  $git->write_ref( 'refs/karr/config',
    Dump( { version => 1, board => { name => $name } } ) );
  $git->write_ref( 'refs/karr/meta/next-id', "2\n" );
  return ( App::karr::BoardStore->new( git => $git ), $repo, $git );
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

sub cli_setup_repo {
  my $repo = tempdir( CLEANUP => 1 );
  system( 'git', 'init', '-q', $repo ) == 0 or BAIL_OUT('git init failed');
  system( 'git', '-C', $repo, 'config', 'user.email', 'test@example.com' ) == 0
    or BAIL_OUT('git config failed');
  system( 'git', '-C', $repo, 'config', 'user.name', 'Test User' ) == 0
    or BAIL_OUT('git config failed');

  my $init = run_karr( $repo, 'init', '--name', 'Compact CLI Board' );
  is( $init->{exit}, 0, 'karr init succeeds' ) or diag $init->{stderr};
  return $repo;
}

# ------------------------------------------------------------ 5. role split

subtest 'App::karr::Role::Output no longer declares --compact' => sub {
  {
    package OutputOnlyConsumer;
    use Moo;
    use MooX::Options;
    with 'App::karr::Role::Output';
  }
  ok( !OutputOnlyConsumer->can('compact'),
    'a class composing only Role::Output has no ->compact accessor' );
  ok( OutputOnlyConsumer->can('json'),
    '...but still has ->json -- that half of the old role stayed' );
};

subtest 'CompactOutput is composed by exactly the nine rendering commands' => sub {
  my @NINE = qw( Board Config Context Dashboard List Log Metrics Pick Show );
  my @ALL  = qw(
    AgentName Archive Backup Board Config Context Create Dashboard Delete
    Destroy Disable Edit Enable GetRefs Handoff Import Init List Log
    Materialize Metrics Move Needs Pick Repair Restore SetRefs Show Skill
    Sync Unlock
  );
  is( scalar(@ALL), 31, 'sanity: the roster covers every Cmd:: class on disk' );

  my %expect_compact = map { $_ => 1 } @NINE;

  for my $name (@ALL) {
    my $class    = "App::karr::Cmd::$name";
    my $does     = $class->does('App::karr::Role::CompactOutput') ? 1 : 0;
    my $expected = $expect_compact{$name} ? 1 : 0;
    is( $does, $expected,
      "$class ->does(CompactOutput) is " . ( $expected ? 'true' : 'false' ) );
  }
};

# ---------------------------------------------------- 1. the loud rejection

subtest 'a representative sample of the thirteen reject --compact loudly' => sub {
  my $repo = cli_setup_repo();
  my $create = run_karr( $repo, 'create', '--title', 'T1', '--status', 'todo' );
  is( $create->{exit}, 0, 'seed task created' ) or diag $create->{stderr};

  my @CASES = (
    # [ label, argv (without --compact), usage-prefix ]
    [ 'move',        [ 'move', 1, 'done' ],                 'move' ],
    [ 'edit',         [ 'edit', 1, '--title', 'New' ],        'edit' ],
    [ 'delete',       [ 'delete', 1, '--yes' ],               'delete' ],
    [ 'disable',      [ 'disable' ],                          'disable' ],
    [ 'materialize',  [ 'materialize' ],                      'materialize' ],
    [ 'unlock',       [ 'unlock' ],                           'unlock' ],
  );

  for my $case (@CASES) {
    my ( $label, $argv, $usage_cmd ) = @$case;
    my $rv = run_karr( $repo, @$argv, '--compact' );

    is( $rv->{exit}, 2, "karr $label ... --compact exits 2" )
      or diag "stdout: $rv->{stdout}\nstderr: $rv->{stderr}";
    is( $rv->{stdout}, '', "karr $label ... --compact prints nothing to stdout" );
    like( $rv->{stderr}, qr/^Unknown option: compact$/m,
      "karr $label ... --compact: STDERR says so on its own line" );
    unlike( $rv->{stderr}, qr/^  karr /m,
      "karr $label ... --compact: and offers no command in its place" );
    like( $rv->{stderr}, qr/^USAGE: karr \Q$usage_cmd\E\b/m,
      "karr $label ... --compact: the usage block is there too" );
  }

  # The rejection happens at option-parse time, before execute() ever runs --
  # confirmed by nothing the rejected calls asked for having happened.
  my $show = run_karr( $repo, 'show', 1 );
  is( $show->{exit}, 0, 'task 1 is still readable' ) or diag $show->{stderr};
  like( $show->{stdout}, qr/^Status:\s+todo$/m,
    'move --compact never ran: task 1 is still todo' );
  like( $show->{stdout}, qr/^Task #1: T1$/m,
    'edit --compact never ran: task 1 title is unchanged' );

  my $cfg = run_karr( $repo, 'config', 'get', 'foundation.enabled' );
  is( $cfg->{exit}, 0, 'config get foundation.enabled succeeds' ) or diag $cfg->{stderr};
  is( $cfg->{stdout}, "1\n", 'disable --compact never ran: foundation is still enabled' );

  ok( !-d "$repo/tasks", 'materialize --compact never ran: no tasks/ directory was written' );
};

# --------------------------------------------------- 2. the nine still take
# --compact, and exit 0.

subtest 'the nine rendering commands still accept --compact (exit 0)' => sub {
  my $repo = cli_setup_repo();
  my $create = run_karr( $repo, 'create', '--title', 'T1', '--status', 'todo' );
  is( $create->{exit}, 0, 'seed task created' ) or diag $create->{stderr};

  my @CASES = (
    [ 'board',     [ 'board', '--compact' ] ],
    [ 'config',    [ 'config', 'show', '--compact' ] ],
    [ 'context',   [ 'context', '--compact' ] ],
    [ 'dashboard', [ 'dashboard', '--compact' ] ],
    [ 'list',      [ 'list', '--compact' ] ],
    [ 'log',       [ 'log', '--compact' ] ],
    [ 'metrics',   [ 'metrics', '--compact' ] ],
    [ 'pick',      [ 'pick', '--claim', 'probe', '--compact' ] ],
    [ 'show',      [ 'show', 1, '--compact' ] ],
  );

  for my $case (@CASES) {
    my ( $label, $argv ) = @$case;
    my $rv = run_karr( $repo, @$argv );
    is( $rv->{exit}, 0, "karr @$argv exits 0" ) or diag $rv->{stderr};
    unlike( $rv->{stderr}, qr/Unknown option: compact/,
      "karr @$argv: --compact was not rejected" );
  }
};

# ---------------------------------------------- 3./4. the four new renderings

subtest 'show --compact is exactly the line list --compact prints for the card' => sub {
  my ($store) = init_board();
  $store->save_task( App::karr::Task->new(
    id => 1, title => 'Ship the compact rendering', status => 'todo',
    priority => 'high', class => 'standard',
  ) );
  $store->save_task( App::karr::Task->new(
    id => 2, title => 'Also in progress', status => 'in-progress',
    priority => 'medium', class => 'standard',
  ) );
  $store->save_task( App::karr::Task->new(
    id => 3, title => 'Finished already', status => 'done',
    priority => 'low', class => 'standard',
  ) );

  my ( $lerr, $list_out ) =
    run_execute( App::karr::Cmd::List->new( store => $store, compact => 1 ) );
  is( $lerr, '', 'list --compact does not die' ) or diag "died with: $lerr";

  # list excludes the terminal status (done) by default, so only 1 and 2 are
  # in here -- extract each card's own line by its leading id rather than
  # assuming order, so this test does not also have to pin list's sort order.
  my %list_line_by_id;
  for my $line ( split /\n/, $list_out ) {
    $list_line_by_id{$1} = $line if $line =~ /^#(\d+)/;
  }
  is( scalar( keys %list_line_by_id ), 2, 'list --compact prints the two non-terminal cards' )
    or diag "got:\n$list_out";

  for my $id ( 1, 2 ) {
    my ( $serr, $show_out ) = run_execute(
      App::karr::Cmd::Show->new( store => $store, compact => 1 ), $id );
    is( $serr, '', "show $id --compact does not die" ) or diag "died with: $serr";
    is( $show_out, $list_line_by_id{$id} . "\n",
      "show $id --compact is byte-identical to list --compact's line for card $id" );
  }

  # And the line itself has the documented shape: #id, right-aligned status,
  # then the title -- not merely "shorter than the full view".
  like( $list_line_by_id{1}, qr/^#1\s+todo\s+Ship the compact rendering$/,
    'the line carries id, status and title in that shape' );
};

subtest '--json wins over --compact for show' => sub {
  my ($store) = init_board();
  $store->save_task( App::karr::Task->new(
    id => 1, title => 'T1', status => 'todo', priority => 'high', class => 'standard',
  ) );

  my ( undef, $json_only ) = run_execute(
    App::karr::Cmd::Show->new( store => $store, json => 1 ), 1 );
  my ( undef, $json_and_compact ) = run_execute(
    App::karr::Cmd::Show->new( store => $store, json => 1, compact => 1 ), 1 );

  is( $json_and_compact, $json_only,
    'show --json --compact is byte-identical to show --json' );
  ok( length($json_only), 'sanity: the json payload is not empty' );
};

subtest 'log --compact: no column padding, no trailing whitespace, no empty detail' => sub {
  my ( $store, $repo, $git ) = init_board();

  # Written directly as log refs (the shape App::karr::Cmd::Log reads), one
  # entry with a detail and one without -- the activity-log tests seed entries
  # the same way. One extra field (detail) is the whole difference between the two
  # rendering rules under test.
  my $with_detail =
    '{"ts":"2026-03-19T10:00:00Z","agent":"agent-a","action":"pick","task_id":1,"detail":"in-progress"}';
  my $without_detail =
    '{"ts":"2026-03-19T10:05:00Z","agent":"agent-b","action":"move","task_id":2}';
  $git->write_ref( 'refs/karr/log/agent-a_test.com', $with_detail );
  $git->write_ref( 'refs/karr/log/agent-b_test.com', $without_detail );

  my ( $err, $out ) =
    run_execute( App::karr::Cmd::Log->new( store => $store, compact => 1 ) );
  is( $err, '', 'log --compact does not die' ) or diag "died with: $err";

  is( $out,
      "2026-03-19T10:00:00Z agent-a pick #1 in-progress\n"
    . "2026-03-19T10:05:00Z agent-b move #2\n",
    'one space-separated line per entry, in timestamp order' )
    or diag("got:\n$out");

  # Named apart from the exact-string check above, because these are the two
  # promises the ticket makes about this rendering specifically.
  unlike( $out, qr/ \n/, 'no trailing space before any newline' );
  like( $out, qr/move #2$/m,
    'the entry with no detail ends at the task id -- nothing appended for it' );

  # And the padded default still pads, so the two renderings actually differ.
  my ( undef, $padded ) = run_execute( App::karr::Cmd::Log->new( store => $store ) );
  isnt( $padded, $out, 'the default rendering is not the same string' );
  like( $padded, qr/task#1/, 'the padded rendering still spells the id as task#N' );
};

subtest '--json wins over --compact for log' => sub {
  my ( $store, $repo, $git ) = init_board();
  $git->write_ref( 'refs/karr/log/agent-a_test.com',
    '{"ts":"2026-03-19T10:00:00Z","agent":"agent-a","action":"pick","task_id":1}' );

  my ( undef, $json_only ) =
    run_execute( App::karr::Cmd::Log->new( store => $store, json => 1 ) );
  my ( undef, $json_and_compact ) =
    run_execute( App::karr::Cmd::Log->new( store => $store, json => 1, compact => 1 ) );

  is( $json_and_compact, $json_only,
    'log --json --compact is byte-identical to log --json' );
  ok( length($json_only), 'sanity: the json payload is not empty' );
};

subtest 'config show --compact prints the same keys as the padded table, as key=value' => sub {
  my ($store) = init_board( name => 'Compact Config Board' );

  my ( $perr, $padded ) =
    run_execute( App::karr::Cmd::Config->new( store => $store ), 'show' );
  is( $perr, '', 'config show does not die' ) or diag "died with: $perr";

  my ( $cerr, $compact ) =
    run_execute( App::karr::Cmd::Config->new( store => $store, compact => 1 ), 'show' );
  is( $cerr, '', 'config show --compact does not die' ) or diag "died with: $cerr";

  my @compact_pairs;
  for my $line ( split /\n/, $compact ) {
    like( $line, qr/^[^=\s]+=/, "compact line has key=value shape: $line" );
    my ( $key, $val ) = $line =~ /^([^=]+)=(.*)$/;
    push @compact_pairs, [ $key, $val ];
  }
  ok( scalar(@compact_pairs) > 5, 'more than a handful of keys are printed' );

  my @padded_keys = map { /^(\S+)/ ? $1 : () } split /\n/, $padded;
  my @compact_keys = map { $_->[0] } @compact_pairs;
  is_deeply( [ sort @compact_keys ], [ sort @padded_keys ],
    'the compact rendering names exactly the same keys as the padded table' );

  # Same values too, not just the same key names: for every compact
  # "key=value" line, the padded table has a line starting with that key,
  # padding, then that exact value.
  for my $pair (@compact_pairs) {
    my ( $key, $val ) = @$pair;
    like( $padded, qr/^\Q$key\E\s+\Q$val\E$/m,
      "padded table agrees with compact on $key" );
  }

  # And it really did drop the padding -- the two renderings differ.
  isnt( $compact, $padded, 'compact and padded are different strings' );
  unlike( $compact, qr/^\S+ {2,}\S/m,
    'no compact line pads its key out with multiple spaces' );
};

subtest '--json wins over --compact for config show' => sub {
  my ($store) = init_board();

  my ( undef, $json_only ) =
    run_execute( App::karr::Cmd::Config->new( store => $store, json => 1 ), 'show' );
  my ( undef, $json_and_compact ) = run_execute(
    App::karr::Cmd::Config->new( store => $store, json => 1, compact => 1 ), 'show' );

  is( $json_and_compact, $json_only,
    'config show --json --compact is byte-identical to config show --json' );
  ok( length($json_only), 'sanity: the json payload is not empty' );
};

subtest 'context --compact prints exactly the five --json summary keys' => sub {
  my ($store) = init_board( name => 'Compact Context Board' );
  $store->save_task( App::karr::Task->new(
    id => 1, title => 'T1', status => 'todo', priority => 'high', class => 'standard',
  ) );

  my ( $err, $out ) =
    run_execute( App::karr::Cmd::Context->new( store => $store, compact => 1 ) );
  is( $err, '', 'context --compact does not die' ) or diag "died with: $err";

  is( $out,
      "board_name=Compact Context Board\n"
    . "total_tasks=1\n"
    . "active=1\n"
    . "blocked=0\n"
    . "overdue=0\n",
    'exactly the five keys, in the order the --json summary reports them' )
    or diag("got:\n$out");

  # No headings, no sections, no sentinels -- unlike the Markdown rendering.
  unlike( $out, qr/^##/m,        'no Markdown heading' );
  unlike( $out, qr/BEGIN kanban-md/, 'no sentinel comment' );
};

subtest '--json wins over --compact for context' => sub {
  my ($store) = init_board();
  $store->save_task( App::karr::Task->new(
    id => 1, title => 'T1', status => 'todo', priority => 'high', class => 'standard',
  ) );

  my ( undef, $json_only ) =
    run_execute( App::karr::Cmd::Context->new( store => $store, json => 1 ) );
  my ( undef, $json_and_compact ) = run_execute(
    App::karr::Cmd::Context->new( store => $store, json => 1, compact => 1 ) );

  is( $json_and_compact, $json_only,
    'context --json --compact is byte-identical to context --json' );
  ok( length($json_only), 'sanity: the json payload is not empty' );

  my $data = decode_json($json_only);
  is( $data->{summary}{total_tasks}, 1, 'sanity: the json payload has the real summary' );
};
}

##############################################################################
# t/32-show.t
{
package P_32_show;

use strict;
use warnings;
use Test::More;
use lib 't/lib';
use TestGit qw( require_git_c );
require_git_c();
use TestKarr qw( run_karr );
use File::Temp qw( tempdir );
use YAML::XS qw( Dump );
use JSON::MaybeXS qw( decode_json );

use App::karr::Git;
use App::karr::BoardStore;
use App::karr::Task;
use App::karr::Cmd::Show;

sub _init_repo {
  my $repo = tempdir( CLEANUP => 1 );
  system( 'git', 'init', '-q', $repo );
  system( 'git', '-C', $repo, 'config', 'user.email', 'test@example.com' );
  system( 'git', '-C', $repo, 'config', 'user.name', 'Test User' );
  return $repo;
}

my $repo  = _init_repo();
my $git   = App::karr::Git->new( dir => $repo );
$git->write_ref( 'refs/karr/config', Dump( { version => 1, board => { name => 'T' } } ) );
$git->write_ref( 'refs/karr/meta/next-id', "9\n" );
my $store = App::karr::BoardStore->new( git => $git );

# Three tasks, deterministic 'updated' so recency ordering is stable.
my %updated = (
  1 => '2026-01-01T00:00:00Z',
  2 => '2026-03-01T00:00:00Z',
  3 => '2026-02-01T00:00:00Z',
);
for my $id ( 1, 2, 3 ) {
  my $t = App::karr::Task->new(
    id       => $id,
    title    => "Task $id",
    status   => 'backlog',
    priority => 'medium',
    class    => 'standard',
  );
  $t->updated( $updated{$id} );
  $t->claimed_by('fox-owl') if $id == 3;
  $store->save_task($t);
}

my $ids = sub { map { $_->id } @_ };

subtest 'explicit id wins over selectors' => sub {
  my $cmd = App::karr::Cmd::Show->new( store => $store, me => 1, last => 5 );
  my @t = $cmd->_select_tasks(1);
  is_deeply [ $ids->(@t) ], [1], 'returns exactly the requested task';
};

subtest 'no id, default last=1 -> most recently updated' => sub {
  my $cmd = App::karr::Cmd::Show->new( store => $store );
  my @t = $cmd->_select_tasks(undef);
  is_deeply [ $ids->(@t) ], [2], 'task 2 is newest by updated';
};

subtest '--last 2 -> two newest, descending' => sub {
  my $cmd = App::karr::Cmd::Show->new( store => $store, last => 2 );
  my @t = $cmd->_select_tasks(undef);
  is_deeply [ $ids->(@t) ], [ 2, 3 ], 'two newest in updated-desc order';
};

subtest '--agent filters by claimed_by' => sub {
  my $cmd = App::karr::Cmd::Show->new( store => $store, agent => 'fox-owl', last => 5 );
  my @t = $cmd->_select_tasks(undef);
  is_deeply [ $ids->(@t) ], [3], 'only the task claimed by fox-owl';
};

subtest '--me resolves via the activity log identity' => sub {
  # Two entries for this identity; task 1 is the most recent action.
  my $ref = 'refs/karr/log/user/test_example.com';
  my $l1  = '{"ts":"2026-01-01T00:00:00Z","agent":"fox-owl","action":"pick","task_id":3}';
  my $l2  = '{"ts":"2026-04-01T00:00:00Z","agent":"fox-owl","action":"move","task_id":1}';
  $git->write_ref( $ref, "$l1\n$l2" );

  my $cmd = App::karr::Cmd::Show->new( store => $store, me => 1 );
  my @t = $cmd->_select_tasks(undef);
  is_deeply [ $ids->(@t) ], [1], '--me default last=1 -> last task acted on';

  my $cmd2 = App::karr::Cmd::Show->new( store => $store, me => 1, last => 5 );
  my @t2 = $cmd2->_select_tasks(undef);
  is_deeply [ $ids->(@t2) ], [ 1, 3 ], '--me dedupes and orders newest first';
};

# ---------------------------------------------------------------------------
# the ID[,ID,...] batch form (ticket #274)
# ---------------------------------------------------------------------------

# A throwaway board with three tasks, driven through the CLI so exit codes and
# STDERR are the ones a caller of `karr` actually sees. Never the developer's
# real board.
sub _build_cli_board {
  my $repo = tempdir( CLEANUP => 1 );
  system( 'git', 'init', '-q', $repo ) == 0                                  or die 'git init';
  system( 'git', '-C', $repo, 'config', 'user.email', 'test@example.com' ) == 0 or die 'git config';
  system( 'git', '-C', $repo, 'config', 'user.name',  'Test User' ) == 0     or die 'git config';
  is( run_karr( $repo, 'init', '--name', 'Show Batch' )->{exit}, 0,
      'setup: karr init exits 0' );
  for my $i ( 1 .. 3 ) {
    is( run_karr( $repo, 'create', "Task $i" )->{exit}, 0,
        "setup: task $i created" );
  }
  return $repo;
}

# k402: the board is built once per distinct argument list and copied for
# every later caller; no test sees the template itself. MSWin32 has no cp and
# builds every board afresh.
my %TEMPLATE_CLI_BOARD;

sub _cli_board {
    return _build_cli_board(@_) if $^O eq 'MSWin32';
    my $from = $TEMPLATE_CLI_BOARD{ join( "\0", @_ ) } //= _build_cli_board(@_);
    require File::Temp;
    my $copy = File::Temp::tempdir( CLEANUP => 1 );
    system( 'cp', '-Rp', "$from/.", $copy ) == 0 or die "copy the board template: $from";
    return $copy;
}

subtest 'show ID,ID prints the cards one after another, in the given order' => sub {
  my $repo = _cli_board();

  my $rv = run_karr( $repo, 'show', '2,1' );
  is( $rv->{exit}, 0, 'exit 0' ) or diag $rv->{stderr};
  my $i2 = index( $rv->{stdout}, 'Task #2:' );
  my $i1 = index( $rv->{stdout}, 'Task #1:' );
  ok( $i2 >= 0 && $i1 >= 0, 'both cards are rendered' );
  ok( $i2 < $i1, 'cards come in the order the ids were given, not sorted' );
};

subtest 'show ID,ID --json is an array, as list --json is' => sub {
  my $repo = _cli_board();

  my $rv = run_karr( $repo, 'show', '1,2', '--json' );
  is( $rv->{exit}, 0, 'exit 0' ) or diag $rv->{stderr};
  my $data = eval { decode_json( $rv->{stdout} ) };
  is( ref $data, 'ARRAY', 'STDOUT is a JSON array' ) or diag $rv->{stdout};
  return unless ref $data eq 'ARRAY';
  is( scalar @$data, 2, 'one entry per card' );
  is( $data->[0]{id}, 1, 'first card is the first id' );
  is( $data->[1]{id}, 2, 'second card is the second id' );
};

subtest 'show ID,ID --compact is one line per card' => sub {
  my $repo = _cli_board();

  my $rv = run_karr( $repo, 'show', '1,2', '--compact' );
  is( $rv->{exit}, 0, 'exit 0' ) or diag $rv->{stderr};
  my @lines = grep { length } split /\n/, $rv->{stdout};
  is( scalar @lines, 2, 'one compact line per card' );
  like( $lines[0], qr/^#1\b/, 'first line is card 1' );
  like( $lines[1], qr/^#2\b/, 'second line is card 2' );
};

subtest 'a missing id in the batch is reported, the others are still shown, exit 1' => sub {
  my $repo = _cli_board();

  my $rv = run_karr( $repo, 'show', '1,999,2' );

  is( $rv->{exit}, 1, 'partial batch failure exits 1 (ADR 0002)' );
  like( $rv->{stderr}, qr/Task 999 not found/, 'STDERR names the missing id' );
  like( $rv->{stderr}, qr/1 of 3 ids failed/, 'and the batch summary' );
  like( $rv->{stdout}, qr/^Task #1:/m, 'the id before the bad one is shown' );
  like( $rv->{stdout}, qr/^Task #2:/m, 'the id AFTER the bad one is shown too' );
};

subtest 'a missing id in the batch is reported under --json too' => sub {
  my $repo = _cli_board();

  my $rv = run_karr( $repo, 'show', '1,999,2', '--json' );
  is( $rv->{exit}, 1, 'exit 1' );
  like( $rv->{stderr}, qr/Task 999 not found/,
      'STDERR reports the missing id even under --json' );

  my $data = eval { decode_json( $rv->{stdout} ) };
  is( ref $data, 'ARRAY', 'STDOUT is still a clean JSON array of the found cards' )
      or diag $rv->{stdout};
  return unless ref $data eq 'ARRAY';
  is( scalar @$data, 2, 'one entry per found card, none for the missing id' );
  is( $data->[0]{id}, 1, 'first found card' );
  is( $data->[1]{id}, 2, 'second found card' );
};

subtest 'a batch where every id is missing exits 1 without the empty-selection line' => sub {
  my $repo = _cli_board();

  my $rv = run_karr( $repo, 'show', '999,998' );
  is( $rv->{exit}, 1, 'exit 1' );
  like( $rv->{stderr}, qr/2 of 2 ids failed/, 'the batch summary' );
  unlike( $rv->{stdout}, qr/No tasks found/,
      'no misleading "No tasks found." -- the per-id reports already said it' );
};

subtest 'the batch form is an array even when only one card survives' => sub {
  my $repo = _cli_board();

  my $rv = run_karr( $repo, 'show', '1,999', '--json' );
  is( $rv->{exit}, 1, 'exit 1' );
  my $data = eval { decode_json( $rv->{stdout} ) };
  is( ref $data, 'ARRAY', 'a batch is an array, not a bare object' )
      or diag $rv->{stdout};
  return unless ref $data eq 'ARRAY';
  is( scalar @$data, 1, 'the one surviving card' );
  is( $data->[0]{id}, 1, 'and it is the found one' );
};

subtest 'a single id keeps the bare-object --json and the id-wins selectors' => sub {
  my $repo = _cli_board();

  my $json = run_karr( $repo, 'show', '1', '--json' );
  is( $json->{exit}, 0, 'show 1 --json exits 0' );
  my $data = eval { decode_json( $json->{stdout} ) };
  is( ref $data, 'HASH', 'a single explicit lookup stays a bare object' )
      or diag $json->{stdout};

  my $me = run_karr( $repo, 'show', '1', '--me' );
  is( $me->{exit}, 0, 'show 1 --me exits 0' );
  like( $me->{stdout}, qr/^Task #1:/m, 'the explicit id wins over --me' );
};
}

done_testing;
