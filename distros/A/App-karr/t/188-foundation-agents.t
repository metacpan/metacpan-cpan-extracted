#!/usr/bin/env perl
use strict;
use warnings;
use Test::More;
# k328: karr-foundation refuses a drain on MSWin32 -- no fork, process groups or /bin/sh there.
BEGIN { plan skip_all => 'karr-foundation cannot run agents on MSWin32' if $^O eq 'MSWin32' }
use lib 't/lib';
# A t/lib helper before any App::karr module (k402): the guard and the
# retry-pause override only reach code compiled after them.
use TestGit qw( require_git_c );
require_git_c();

# karr-foundation: named agents, the on_drained hook and the coordination agent.
#
# One block per former test file (k402), each in a package of its own, with its
# header comment and ticket number. A block leaves %ENV as it found it.

# =========================================================================
# 188-foundation-agents.t
# =========================================================================
{
    package K402::T188;
    use Test::More;
    local %ENV = %ENV;

use Test::More;
# k328: karr-foundation refuses a drain on MSWin32 -- no fork, process groups or /bin/sh there.
use lib 't/lib';
use TestGit qw( require_git_c );
use Path::Tiny qw( path tempdir );
use YAML::XS ();

use App::karr::Foundation;
use App::karr::Foundation::Agents;
use App::karr::Git;
use App::karr::BoardStore;
use App::karr::Task;
use App::karr::Encoding qw( json_decode json_encode );
use TestAgent qw( mover );

# Ticket #188: named agent definitions in the LOCAL config, the claude-code
# invocation contract, and per-agent availability.
#
# Three things are pinned here, and each of them is a decision that could have
# gone another way:
#
#   1. Definitions are local. An agent command that exists on this machine does
#      not exist on the next, and a spent account limit belongs to a person,
#      not to a project -- so nothing about agents goes near refs/karr/*.
#   2. `kind: claude-code` is the whole invocation contract: which arguments
#      karr appends, and (through --output-format) how the result is read. The
#      reader landed with #187; this wires it up, and it does so with
#      stream-json rather than json, because plain json prints nothing until
#      the run ends and would silently cancel the live output foundation
#      promises for a TTY.
#   3. Availability is ok / failing since X / next attempt at Y and nothing
#      else -- no cost, no tokens, no quotas -- and it is shared by every board
#      that uses the agent, because "the command stopped working" is a fact
#      about the command, not about a repository.
#
# Everything runs against throwaway repositories and a fake agent that is a
# perl script printing canned text. No real agent is ever started.

# ---------------------------------------------------------------------------
# Helpers
# ---------------------------------------------------------------------------

sub make_git_repo {
  my $dir = tempdir( CLEANUP => 1 );
  system( 'git', '-C', "$dir", 'init', '-q' ) == 0                          or die "git init";
  system( 'git', '-C', "$dir", 'config', 'user.email', 'a@b.invalid' ) == 0 or die;
  system( 'git', '-C', "$dir", 'config', 'user.name', 'T' ) == 0            or die;
  return $dir;
}

sub seed_board {
  my ( $repo, @titles ) = @_;
  my $store = App::karr::BoardStore->new(
    git => App::karr::Git->new( dir => "$repo" ) );
  for my $title ( @titles ) {
    my $id = $store->allocate_next_id;
    # todo, not backlog: the board has to hold open work, and backlog is held
    # back and not actionable (ticket k306).
    $store->save_task( App::karr::Task->new(
      id => $id, status => 'todo', title => $title ) );
  }
}

sub tasks_of {
  return App::karr::BoardStore->new(
    git => App::karr::Git->new( dir => "$_[0]" ) )->load_tasks;
}

sub log_of {
  my $file = path( $_[0] )->child('.karr.log');
  return $file->exists ? $file->slurp_utf8 : '';
}

# A config directory of this test's own. Every Foundation built here points at
# it, so the per-machine agents.state can never be the developer's real one.
# STDOUT capture through a real file, not an in-memory scalar. The runner
# forks and dups the child's stdout onto a pipe; a scalar filehandle has no
# file descriptor to dup onto, so the agent's output escapes to the real
# terminal and the capture comes back empty.
sub capture_stdout {
  my ( $code ) = @_;
  my $file = Path::Tiny->tempfile;
  open my $save, '>&', \*STDOUT or die "dup stdout: $!";
  open STDOUT, '>', "$file"      or die "redirect stdout: $!";
  my $err;
  eval { $code->(); 1 } or $err = $@;
  open STDOUT, '>&', $save or die "restore stdout: $!";
  close $save;
  die $err if defined $err;
  return $file->slurp_utf8;
}

my @KEEP_TMP;   # Path::Tiny tempdirs vanish with their object; hold them
sub write_config {
  my ( %data ) = @_;
  my $dir = tempdir( CLEANUP => 1 );
  push @KEEP_TMP, $dir;
  my $file = $dir->child('config.yml');
  $file->spew_utf8( YAML::XS::Dump( \%data ) );
  return $file;
}

sub foundation {
  my ( $cfg, %args ) = @_;
  return App::karr::Foundation->new( config => "$cfg", %args );
}

# App::karr::Foundation::Agents holds its foundation weakly, exactly as the
# other three collaborators do, so a test that only kept the Agents object
# would watch its back-reference evaporate. Keep the foundation alive.
my @KEEP_ALIVE;
sub agents {
  my ( $cfg, %args ) = @_;
  my $f = foundation( $cfg, %args );
  push @KEEP_ALIVE, $f;
  return $f->_agents;
}

sub agents_state {
  my ( $cfg ) = @_;
  my $file = path( $cfg )->sibling('agents.state');
  return $file->exists ? json_decode( $file->slurp_utf8 ) : undef;
}

sub set_agents_state {
  my ( $cfg, $data ) = @_;
  path( $cfg )->sibling('agents.state')->spew_utf8( json_encode( $data ) );
}

# A run that moves one card: TestAgent's mover ahead of the fake agent, so that
# what karr appends to the command still reaches the script, whose exit code and
# output stay the run's (k402). Call it after the cards exist.
sub moving {
  my ( $repo, $agent ) = @_;
  return mover($repo) . '; ' . $agent;
}

# The fake agent. It ignores its arguments entirely -- which is exactly what
# makes it usable behind `kind: claude-code`, where karr appends a flag set the
# script has no opinion about -- prints the file it is pointed at and records
# that it ran. It opens no repository.
sub write_fake_agent {
  my ( $dir ) = @_;
  my $script = path($dir)->child('fake-agent.pl');
  $script->spew_utf8(<<'PERL');
use strict;
use warnings;
my $flag    = $ENV{KARR_FAKE_FLAG} // '';
my $failing = ( length $flag && -e $flag ) ? 1 : 0;

if ( my $runs = $ENV{KARR_FAKE_RUNS} ) {
  open my $fh, '>>', $runs or die $!;
  print {$fh} "run\n";
  close $fh;
}

my $out = $failing ? ( $ENV{KARR_FAKE_OUT_FAIL} // '' )
                   : ( $ENV{KARR_FAKE_OUT}      // '' );
if ( length $out && -e $out ) {
  open my $fh, '<', $out or die $!;
  local $/;
  print <$fh>;
  close $fh;
}
exit( $failing ? ( $ENV{KARR_FAKE_EXIT_FAIL} // 0 ) : 0 );
PERL
  return qq{PERL5OPT=-MTestNoRepo $^X "$script"};
}

# One line of `claude -p --output-format stream-json --include-partial-messages`
# as it really arrives: a text delta wrapped in a stream_event envelope.
sub delta {
  my ( $text ) = @_;
  return json_encode( {
    type  => 'stream_event',
    event => { type => 'content_block_delta',
               delta => { type => 'text_delta', text => $text } },
  } );
}

sub result_json {
  my ( %over ) = @_;
  return json_encode( {
    type             => 'result',
    subtype          => 'success',
    is_error         => \0,
    num_turns        => 3,
    duration_ms      => 1200,
    total_cost_usd   => 0.01,
    session_id       => 'abc',
    api_error_status => undef,
    %over,
  } );
}

# ---------------------------------------------------------------------------
# Definitions live in the local config, and are read strictly
# ---------------------------------------------------------------------------

subtest 'agent definitions are read from the local config' => sub {
  my $cfg = write_config( agents => {
    minimax => {
      command     => 'claude_with_minimax',
      kind        => 'claude-code',
      probe_every => '15m',
      description => "Cheap and fast.\nWeak on long refactors.\n",
    },
    scripted => { command => 'run-agent --board "$KARR_REPO"' },
  } );
  my $a = agents( $cfg );

  is_deeply [ $a->names ], [qw( minimax scripted )], 'both agents are known';
  is $a->definition('minimax')->{kind}, 'claude-code', 'the kind is kept';
  is $a->definition('scripted')->{kind}, 'shell',
    'a definition that names no kind is a plain shell template, because karr '
    . 'has no idea what the thing at the other end understands';
  like $a->definition('minimax')->{description}, qr/Weak on long refactors/,
    'the prose description survives verbatim -- it is the selection criterion, '
    . 'not a field karr ever branches on';
  is $a->probe_seconds('minimax'), 900, '15m is fifteen minutes';
  is $a->probe_seconds('scripted'),
     $App::karr::Foundation::Agents::DEFAULT_PROBE_SECONDS,
    'an agent whose reset rhythm nobody knows gets the fixed interval';
};

subtest 'probe_every accepts the durations a config writes' => sub {
  for my $case ( [ 45 => 45 ], [ '90s' => 90 ], [ '15m' => 900 ],
                 [ '2h' => 7200 ], [ '1d' => 86400 ] ) {
    my ( $written, $seconds ) = @$case;
    my $cfg = write_config( agents => { x => { command => 'c', probe_every => $written } } );
    is agents( $cfg )->probe_seconds('x'), $seconds, "probe_every: $written";
  }

  my $bad = write_config( agents => { x => { command => 'c', probe_every => '15min' } } );
  my $err = do { local $@; eval { agents( $bad )->probe_seconds('x') }; $@ };
  like $err, qr/cannot read '15min' as a duration/,
    'a duration karr cannot read is a config error, never a quiet default';
};

subtest 'a definition karr cannot use is refused, not guessed at' => sub {
  my $no_cmd = write_config( agents => { x => { kind => 'claude-code' } } );
  like do { local $@; eval { agents( $no_cmd )->names }; $@ },
    qr/Agent 'x' has no command/, 'an agent without a command';

  my $bad_kind = write_config( agents => { x => { command => 'c', kind => 'sorcery' } } );
  like do { local $@; eval { agents( $bad_kind )->names }; $@ },
    qr/unknown kind 'sorcery'/, 'an invocation contract karr does not know';

  my $not_map = write_config( agents => [ 'minimax' ] );
  like do { local $@; eval { agents( $not_map )->names }; $@ },
    qr/must be a mapping/, 'an agents: section that is not a mapping';

  my $unknown = write_config( agents => { x => { command => 'c', descripton => 'typo' } } );
  my @warned;
  {
    local $SIG{__WARN__} = sub { push @warned, $_[0] };
    agents( $unknown )->names;
  }
  like "@warned", qr/unknown key\(s\): descripton/,
    'a misspelled key is said out loud: it is the one thing here with no '
    . 'other feedback loop';
};

# ---------------------------------------------------------------------------
# kind: claude-code -- the invocation contract
# ---------------------------------------------------------------------------

subtest 'kind: claude-code appends the contract, and nothing else does' => sub {
  my $cfg = write_config( agents => {
    plain  => { command => 'claude_with_minimax', kind => 'claude-code' },
    shelly => { command => 'run-agent --board x' },
  } );
  my $a = agents( $cfg );

  my $inv = $a->invocation('plain');
  is $inv->{name}, 'plain', 'the invocation carries the name it was found under';
  is $inv->{command},
     'claude_with_minimax -p "$PROMPT" --output-format stream-json --verbose '
     . '--include-partial-messages --permission-mode bypassPermissions --max-turns 30',
    'the contract: -p, a structured output format, the permission mode, the turn cap';
  is $inv->{render}, 'stream-json',
    'and the runner is told to render that stream, because plain json would '
    . 'print nothing at all until the run ended';

  my $shell = $a->invocation('shelly');
  is $shell->{command}, 'run-agent --board x',
    'a shell agent is run exactly as written -- karr appends nothing it cannot '
    . 'know the other end understands';
  is $shell->{render}, undef, 'and its output is passed through untouched';
};

subtest 'the claude-code knobs, and the quoting of what came out of a config' => sub {
  my $cfg = write_config( agents => {
    picky => {
      command         => 'claude',
      kind            => 'claude-code',
      permission_mode => 'plan',
      max_turns       => 5,
      allowed_tools   => [ 'Bash', 'Edit' ],
    },
    loose  => { command => 'claude', kind => 'claude-code', max_turns => 0 },
    spacey => { command => 'claude', kind => 'claude-code',
                allowed_tools => 'Bash(git log:*)' },
  } );
  my $a = agents( $cfg );

  my $picky = $a->invocation('picky')->{command};
  like $picky, qr/--permission-mode plan/,     'permission_mode is passed through';
  like $picky, qr/--max-turns 5/,              'so is max_turns';
  like $picky, qr/--allowed-tools Bash,Edit/,  'and the allowed tool list';

  unlike $a->invocation('loose')->{command}, qr/--max-turns/,
    'max_turns: 0 drops the flag, the same "no limit" spelling max_runtime uses';

  like $a->invocation('spacey')->{command},
    qr/\Q--allowed-tools 'Bash(git log:*)'\E/,
    'a value with shell metacharacters in it is quoted, so it stays one '
    . 'argument instead of becoming three';
};

# ---------------------------------------------------------------------------
# Resolution: where a named agent sits, and what it must not disturb
# ---------------------------------------------------------------------------

subtest 'a board picks an agent by name, and the literal commands still win' => sub {
  my $cfg = write_config(
    agents => { fast => { command => 'fast-agent' },
                slow => { command => 'slow-agent' } },
    default_agent => 'slow',
  );
  my $repo = path( tempdir( CLEANUP => 1 ) );
  my $f = foundation( $cfg );

  my ( $cmd, $inv ) = $f->_resolve_agent( $repo, { agent => 'fast' } );
  is $cmd, 'fast-agent', ".karr 'agent:' resolves to that agent's command";
  is $inv->{name}, 'fast', 'and the run knows which agent it is running';

  ( $cmd, $inv ) = $f->_resolve_agent( $repo, {} );
  is $cmd, 'slow-agent', 'config default_agent applies to a board that names none';
  is $inv->{name}, 'slow', 'still a named agent';

  ( $cmd, $inv ) = $f->_resolve_agent( $repo, { agent => 'fast', command => 'literal' } );
  is $cmd, 'literal',
    "a board's own 'command:' is the most specific thing it can say and still wins";
  is $inv, undef,
    'and it resolves to no named agent, so nothing is recorded against one';

  ( $cmd, $inv ) = foundation( $cfg, command => 'cli' )->_resolve_agent( $repo, { agent => 'fast' } );
  is $cmd, 'cli',   '--command still beats everything';
  is $inv, undef,   'and is nobody in particular';

  ( $cmd, $inv ) = $f->_resolve_agent( $repo, { agent => 'fast', claude => 1 } );
  is $cmd, 'fast-agent',
    "a named agent beats 'claude: true', which is the oldest and vaguest of these";
};

subtest 'a board that names no agent is untouched by any of this' => sub {
  my $cfg = write_config( agents => { fast => { command => 'fast-agent' } } );
  my $repo = path( tempdir( CLEANUP => 1 ) );
  my $f = foundation( $cfg );

  my ( $cmd, $inv ) = $f->_resolve_agent( $repo, {} );
  is $cmd, undef, 'no agent configured is still no agent configured';

  ( $cmd, $inv ) = $f->_resolve_agent( $repo, { claude => 1 } );
  is $cmd, 'claude -p "$PROMPT" --permission-mode bypassPermissions --max-turns 30',
    "'claude: true' synthesizes exactly the command it always did -- adding "
    . '--output-format to it is what kind: claude-code is for';
  is $inv, undef, 'and it is not a named agent';
};

subtest 'a board naming an agent that is not defined says so' => sub {
  my $cfg  = write_config( agents => { fast => { command => 'fast-agent' } } );
  my $repo = path( tempdir( CLEANUP => 1 ) );
  my $err  = do {
    local $@;
    eval { foundation( $cfg )->_resolve_agent( $repo, { agent => 'fst' } ) };
    $@;
  };
  like $err, qr/No agent named 'fst' is defined \(known: fast\)/,
    'a typo is an error that skips the board, not a board that quietly stops '
    . 'running forever';
};

# ---------------------------------------------------------------------------
# Live output: the streaming trap
# ---------------------------------------------------------------------------

subtest 'a claude-code stream is rendered, not dumped as JSON' => sub {
  my $repo  = make_git_repo();
  seed_board( $repo, 'tidy the parser' );
  my $agent = write_fake_agent( $repo );
  my $cfg   = write_config( agents => {
    fake => { command => moving( $repo, $agent ), kind => 'claude-code' } } );

  my $out_file = path( $repo )->child('stream.txt');
  $out_file->spew_utf8( join "\n",
    qq({"type":"system","subtype":"init","tools":[]}),
    'a wrapper warning on the shared pipe',
    delta('Picked up '), delta('task 1.'),
    result_json(),
  );

  local $ENV{KARR_FAKE_OUT}  = "$out_file";

  my $f = foundation( $cfg, verbose => 1 );
  my ( $cmd, $inv ) = $f->_resolve_agent( path($repo), { agent => 'fake' } );

  my $res;
  my $shown = capture_stdout( sub {
    $res = $f->_drain_repo( path($repo),
      { max_runtime => 60, max_iterations => 1 }, $cmd, $inv );
  } );

  like $shown, qr/Picked up task 1\./,
    'the assistant text reaches the terminal as it is produced -- the live '
    . 'output foundation promises for a TTY survives the contract';
  like $shown, qr/a wrapper warning on the shared pipe/,
    'and a line that is not JSON at all is passed through, because the pipe '
    . 'is shared with the command stderr';
  unlike $shown, qr/stream_event|content_block_delta/,
    'the envelopes are machinery and stay out of a human being s way';
  unlike $shown, qr/"type":"result"/, 'so does the result object';

  my $log = log_of( $repo );
  like $log, qr/Picked up task 1\./, '.karr.log keeps the readable half too';
  unlike $log, qr/stream_event/,
    'rather than filling with a megabyte of JSON nobody can grep';
  like $log, qr/START agent=fake command=/,
    'and the START line names which agent ran';

  is $res->{outcome}, 'progress',
    'the run was still classified from the result object at the tail of the '
    . 'raw stream (#187), which rendering must not consume';
  like $log, qr/RESULT success/, 'and the report was read';
};

subtest 'a board with no agent definition streams exactly as it always did' => sub {
  my $repo  = make_git_repo();
  seed_board( $repo, 'tidy the parser' );
  my $agent = write_fake_agent( $repo );
  my $cfg   = write_config();

  my $out_file = path( $repo )->child('stream.txt');
  $out_file->spew_utf8( delta('hello') . "\n" );
  local $ENV{KARR_FAKE_OUT} = "$out_file";

  my $f = foundation( $cfg, verbose => 1 );
  my $shown = capture_stdout( sub {
    $f->_run_command( path($repo), { max_runtime => 60 }, $agent );
  } );
  like $shown, qr/stream_event/,
    'without an agent definition the octets the command printed go through '
    . 'untouched -- rendering is the contract is, not a sniffer';
  like log_of( $repo ), qr/^\[[^\]]+\] \d+: START command=/m,
    'and the START line is the one it always was';
  is agents_state( $cfg ), undef, 'no availability is recorded for nobody';
};

# ---------------------------------------------------------------------------
# Availability
# ---------------------------------------------------------------------------

subtest 'an agent that stopped working is recorded, and shared across boards' => sub {
  my $repo_a = make_git_repo();
  my $repo_b = make_git_repo();
  seed_board( $_, 'tidy the parser', 'update the docs' ) for $repo_a, $repo_b;
  my $agent  = write_fake_agent( $repo_a );
  # The run that gets through does so on repo B, the last one to probe: while
  # the flag file is there the command moves nothing.
  my $command = '[ -e "$KARR_FAKE_FLAG" ] || { ' . mover($repo_b) . '; }; ' . $agent;
  my $cfg    = write_config( agents => {
    fake => { command => $command, probe_every => '15m' } } );

  for my $r ( $repo_a, $repo_b ) {
    path($r)->child('.karr')->spew_utf8( "agent: fake\nmax_runtime: 60\n" );
  }

  my $fail_out = path( $repo_a )->child('fail.txt');
  $fail_out->spew_utf8(
    qq(API Error: 429 {"type":"error","error":{"type":"rate_limit_error"}}\n) );
  my $ok_out = path( $repo_a )->child('ok.txt');
  $ok_out->spew_utf8( "working\n" );

  my $flag = path( $repo_a )->child('RATE-LIMITED');
  $flag->spew_utf8('1');
  my $runs = path( $repo_a )->child('runs.txt');

  local $ENV{KARR_FAKE_FLAG}     = "$flag";
  local $ENV{KARR_FAKE_OUT}      = "$ok_out";
  local $ENV{KARR_FAKE_OUT_FAIL} = "$fail_out";
  local $ENV{KARR_FAKE_RUNS}     = "$runs";

  my $f = foundation( $cfg, force => 1 );

  $f->_process_repo( path($repo_a) );
  my $state = agents_state( $cfg );
  is $state->{fake}{state}, 'failing', 'the agent is marked failing';
  ok $state->{fake}{failing_since}, 'with the moment the outage started';
  is $state->{fake}{last_error}, 'rate limit',
    'and what it looked like from the outside -- no cost, no tokens, no quota';
  cmp_ok $state->{fake}{next_attempt}, '>', time + 800,
    'the next attempt is a probe_every away, because this config knows the rhythm';

  my $after_a = $runs->exists ? $runs->slurp_utf8 : '';
  is scalar( () = $after_a =~ /run/g ), 1, 'repo A ran the agent once';

  # The whole point: repo B has never failed and is not in cooldown, but the
  # agent it wants is the one that just stopped working.
  $f->_process_repo( path($repo_b) );
  my $after_b = $runs->exists ? $runs->slurp_utf8 : '';
  is $after_b, $after_a,
    'the second board did not start the agent at all: two repos on one agent '
    . 'share the outage instead of each burning a window discovering it';
  ok !grep( { $_->status eq 'done' } tasks_of( $repo_b ) ),
    'so nothing on it moved';

  ok $f->_cooldown_active( path($repo_a) ),
    'the per-board cooldown is still its own mechanism, one level down';

  # Time passes: the probe comes round. Nothing else changes -- the rate limit
  # is still on -- so the probe fails and the next attempt moves out again.
  set_agents_state( $cfg, { fake => { %{ $state->{fake} }, next_attempt => 1 } } );
  $f->_state_set( path($repo_b), cooldown_until => 1 );
  $f->_process_repo( path($repo_b) );
  is scalar( () = $runs->slurp_utf8 =~ /run/g ), 2,
    'when the next attempt comes round the agent is simply run again: the '
    . 'probe is the work, not a separate kind of run';
  my $again = agents_state( $cfg );
  is $again->{fake}{failing_since}, $state->{fake}{failing_since},
    'a failed probe does not restart the clock -- "failing since 09:12" is '
    . 'what a coordinator asks for, not "failing since just now"';
  cmp_ok $again->{fake}{next_attempt}, '>', time + 800, 'but it does move the next attempt';

  # The limit lifts.
  $flag->remove;
  set_agents_state( $cfg, { fake => { %{ $again->{fake} }, next_attempt => 1 } } );
  $f->_state_set( path($repo_b), cooldown_until => 1 );
  $f->_process_repo( path($repo_b) );

  my $back = agents_state( $cfg );
  is $back->{fake}{state}, 'ok', 'a run that was not a common error ends the outage';
  ok !exists $back->{fake}{next_attempt}, 'and there is nothing left to wait for';
  is scalar @{ $back->{fake}{recovered} }, 1, 'the recovery is recorded';
  my $rec = $back->{fake}{recovered}[0];
  is $rec->{failing_since}, $state->{fake}{failing_since}, 'from when it broke';
  ok $rec->{recovered_at} >= $rec->{failing_since},
    'to when it worked again -- which is the trail a coordination agent reads '
    . 'a rhythm out of, instead of karr learning one';
  is $rec->{error}, 'rate limit', 'carrying what the outage looked like';
};

subtest 'availability is machine-local: beside the config, never in the repo' => sub {
  my $repo  = make_git_repo();
  seed_board( $repo, 'tidy the parser' );
  my $agent = write_fake_agent( $repo );
  my $cfg   = write_config( agents => { fake => { command => $agent } } );
  path($repo)->child('.karr')->spew_utf8( "agent: fake\nmax_runtime: 60\n" );

  my $fail = path( $repo )->child('fail.txt');
  $fail->spew_utf8(
    qq(API Error: 429 {"type":"error","error":{"type":"rate_limit_error"}}\n) );
  my $flag = path( $repo )->child('RATE-LIMITED');
  $flag->spew_utf8('1');
  local $ENV{KARR_FAKE_FLAG}     = "$flag";
  local $ENV{KARR_FAKE_OUT_FAIL} = "$fail";

  foundation( $cfg, force => 1 )->_process_repo( path($repo) );

  ok path( $cfg )->sibling('agents.state')->exists,
    'the record sits beside the config that defines the agents, so --config '
    . 'relocates it and a second fleet cannot write over the first';

  my $board_state = json_decode( path($repo)->child('.karr.state')->slurp_utf8 );
  ok !grep( { /agent/i } keys %$board_state ),
    '.karr.state carries nothing about the agent: it is per repository, and '
    . 'availability is not';

  my $git = App::karr::Git->new( dir => "$repo" );
  my $refs = $git->ref_oids('refs/karr/') // {};
  ok !grep( { /agent|foundation/ } keys %$refs ),
    'and nothing was pushed into the board, which would sync an outage that '
    . 'belongs to this machine to everybody else';
};

subtest 'a spent turn budget is not an outage' => sub {
  my $repo  = make_git_repo();
  seed_board( $repo, 'tidy the parser', 'update the docs' );
  my $agent = write_fake_agent( $repo );
  my $cfg   = write_config( agents => {
    fake => { command => moving( $repo, $agent ), kind => 'claude-code' } } );
  path($repo)->child('.karr')->spew_utf8( "agent: fake\nmax_runtime: 60\n" );

  my $out = path( $repo )->child('stream.txt');
  $out->spew_utf8( join "\n",
    delta('half done'),
    result_json( is_error => \1, subtype => 'error_max_turns',
                 terminal_reason => 'max_turns' ) );
  local $ENV{KARR_FAKE_OUT}  = "$out";

  foundation( $cfg, force => 1 )->_process_repo( path($repo) );

  is agents_state( $cfg ), undef,
    'the agent worked and the provider answered -- the task was just bigger '
    . 'than the budget, so nothing about availability changed (#187)';
};

subtest 'an agent that never failed is never written down' => sub {
  my $repo  = make_git_repo();
  seed_board( $repo, 'tidy the parser' );
  my $agent = write_fake_agent( $repo );
  my $cfg   = write_config( agents => { fake => { command => moving( $repo, $agent ) } } );
  path($repo)->child('.karr')->spew_utf8( "agent: fake\nmax_runtime: 60\n" );

  foundation( $cfg, force => 1 )->_process_repo( path($repo) );
  is agents_state( $cfg ), undef,
    'an ordinary good run rewrites nothing: the file holds outages, not a '
    . 'heartbeat';
};

# ---------------------------------------------------------------------------
# What a human sees
# ---------------------------------------------------------------------------

subtest 'the overview says which agent, and whether it works' => sub {
  my $repo = make_git_repo();
  seed_board( $repo, 'tidy the parser' );
  my $cfg  = write_config( agents => {
    fake => { command => 'fake-agent', kind => 'claude-code',
              description => 'Cheap. Bad at long refactors.' },
    idle => { command => 'other-agent' },
  } );
  path($repo)->child('.karr')->spew_utf8("agent: fake\n");

  my $when = time - 300;
  set_agents_state( $cfg, { fake => {
    state => 'failing', failing_since => $when,
    next_attempt => $when + 900, last_error => 'api 429' } } );

  my $f = foundation( $cfg );
  my $out = capture_stdout( sub { $f->_print_overview( [ path($repo) ] ) } );
  like $out, qr/\[agent:fake failing\]/,
    'the board flag names its agent and says it is not currently working';
  like $out, qr/^Agents$/m, 'and there is one block for the agents themselves';
  like $out, qr/fake\s+failing since \S+, next attempt at \S+ \(api 429\)/,
    'ok / failing since X / next attempt at Y, and nothing else';
  like $out, qr/idle\s+ok/, 'an agent nobody has had trouble with is ok';
  unlike $out, qr/Bad at long refactors/,
    'the prose stays out of the default view: it is for the router, not the '
    . 'dashboard';

  my $fv = foundation( $cfg, verbose => 1 );
  my $verbose = capture_stdout( sub { $fv->_print_overview( [ path($repo) ] ) } );
  like $verbose, qr/kind: claude-code/, '--verbose shows the invocation contract';
  like $verbose, qr/Bad at long refactors/, 'and the description that routes work';
};

subtest 'the overview survives a board naming an agent that is gone' => sub {
  my $repo = make_git_repo();
  seed_board( $repo, 'tidy the parser' );
  my $cfg  = write_config( agents => { fake => { command => 'fake-agent' } } );
  path($repo)->child('.karr')->spew_utf8("agent: retired\n");

  my $fo = foundation( $cfg );
  my $out = capture_stdout( sub { $fo->_print_overview( [ path($repo) ] ) } );
  like $out, qr/\[agent-error\]/, 'the board is flagged rather than skipped';
  like $out, qr/agent-error: No agent named 'retired'/,
    'and the read-only view says what is wrong instead of dying on the operator';
};
}

# =========================================================================
# 193-foundation-on-drained.t
# =========================================================================
{
    package K402::T193;
    use Test::More;
    local %ENV = %ENV;

use Test::More;
# k328: karr-foundation refuses a drain on MSWin32 -- no fork, process groups or /bin/sh there.
use lib 't/lib';
use TestGit qw( require_git_c );
use TestProc qw( proc_running );
use Path::Tiny qw( path tempdir );
use Time::Piece;
use YAML::XS ();

use App::karr::Foundation;
use App::karr::Encoding qw( json_decode );
use App::karr::Git;
use App::karr::BoardStore;
use App::karr::Task;
use TestAgent qw( mover );

# Ticket #193: when a board drains, run a configured command. karr does not
# know and must not know what that command does -- in the fleet this design
# came from it is a release gate that builds a distribution, installs it and
# tests every dependent against it, none of which belongs in a kanban tool.
#
# So nothing below asserts anything about what the hook *is*. What is pinned
# here is the seam: when it runs, what it is told (where it is, and nothing
# else), what it may not be mistaken for (an agent run), and -- the part that
# needs the most care -- what stops "hook files a ticket, board is worked off,
# hook runs again" from being a loop with no end.

# ---------------------------------------------------------------------------
# Helpers
# ---------------------------------------------------------------------------

my @KEEP_TMP;

sub make_git_repo {
  my $dir = tempdir( CLEANUP => 1 );
  system( 'git', '-C', "$dir", 'init', '-q' ) == 0 or die "git init";
  system( 'git', '-C', "$dir", 'config', 'user.email', 'a@b.invalid' ) == 0 or die;
  system( 'git', '-C', "$dir", 'config', 'user.name', 'T' ) == 0 or die;
  return $dir;
}

sub store_of {
  my ( $repo ) = @_;
  return App::karr::BoardStore->new( git => App::karr::Git->new( dir => "$repo" ) );
}

sub seed_board {
  my ( $repo, @titles ) = @_;
  my $store = store_of( $repo );
  for my $title ( @titles ) {
    my $id = $store->allocate_next_id;
    $store->save_task(
      App::karr::Task->new( id => $id, title => $title, status => 'todo' ) );
  }
  return $store;
}

sub write_config {
  my ( %data ) = @_;
  my $dir = tempdir( CLEANUP => 1 );
  push @KEEP_TMP, $dir;
  my $file = $dir->child('config.yml');
  $file->spew_utf8( YAML::XS::Dump( \%data ) );
  return $file;
}

sub state_data {
  my ( $repo ) = @_;
  my $file = path( $repo )->child('.karr.state');
  return $file->exists ? json_decode( $file->slurp_utf8 ) : {};
}

sub log_of {
  my ( $repo ) = @_;
  my $file = path( $repo )->child('.karr.log');
  return $file->exists ? $file->slurp_utf8 : '';
}

# The agent: finishes every actionable card it finds, one per run, and leaves
# an activity-log entry behind so foundation can see it engaged the board.
sub write_fake_agent {
  my ( $dir ) = @_;
  my $lib    = path('lib')->absolute->stringify;
  my $script = path($dir)->child('fake-agent.pl');
  $script->spew_utf8(<<'PERL');
use strict;
use warnings;
require App::karr::Git;
require App::karr::BoardStore;
require App::karr::ActivityLog;
my $repo = $ENV{KARR_REPO} or die "no KARR_REPO\n";
open my $fh, '>>', "$repo/agent-runs.log" or die $!;
print {$fh} "run\n";
close $fh;
my $store = App::karr::BoardStore->new(
  git => App::karr::Git->new( dir => $repo ) );
my ( $t ) = grep {
  $_ && !$_->has_blocked && $_->status ne 'done' && $_->status ne 'archived'
} $store->load_tasks;
exit 0 unless $t;
$t->status('done');
$store->save_task($t);
App::karr::ActivityLog->new( git => $store->git, role => 'agent' )->log_entry(
  agent => 'fake-agent', action => 'move', task_id => $t->id + 0, detail => 'done' );
PERL
  return qq{$^X -I"$lib" "$script"};
}

# The hook. It records the environment it was handed -- that is the whole
# contract from karr's side -- and, when told to, puts a card back on the
# board, which is the case the ticket says the hook has to tolerate being the
# cause of.
# The cheap agent for the subtests about the hook rather than about who moved
# the card (k402): one card per run, recorded like the perl agent does. Call it
# after the cards exist.
sub quick_agent {
  my ( $repo ) = @_;
  return 'echo run >> agent-runs.log; ' . mover($repo);
}

# $opt{opens_board}: the hook is going to file a card, so it needs karr.
sub write_fake_hook {
  my ( $dir, %opt ) = @_;
  my $lib    = path('lib')->absolute->stringify;
  my $script = path($dir)->child('fake-hook.pl');
  $script->spew_utf8(<<'PERL');
use strict;
use warnings;
use Cwd ();
my $repo = $ENV{KARR_REPO} or die "no KARR_REPO\n";
open my $fh, '>>', "$repo/hook-runs.log" or die $!;
printf {$fh} "role=%s task=[%s] prompt=[%s] cwd=%s\n",
  ( $ENV{KARR_ROLE} // '<unset>' ), ( $ENV{KARR_TASK} // '<unset>' ),
  ( $ENV{PROMPT} // '<unset>' ), Cwd::getcwd();
close $fh;

print $ENV{KARR_FAKE_HOOK_OUTPUT} . "\n" if $ENV{KARR_FAKE_HOOK_OUTPUT};

if ( $ENV{KARR_FAKE_HOOK_FILES} ) {
  require App::karr::Git;
  require App::karr::BoardStore;
  require App::karr::Task;
  my $store = App::karr::BoardStore->new(
    git => App::karr::Git->new( dir => $repo ) );
  my $id = $store->allocate_next_id;
  $store->save_task( App::karr::Task->new(
    id => $id, title => "the gate found something", status => 'todo' ) );
}

exit( $ENV{KARR_FAKE_HOOK_EXIT} // 0 );
PERL
  return ( $opt{opens_board} ? '' : 'PERL5OPT=-MTestNoRepo ' )
    . qq{$^X -I"$lib" "$script"};
}

# Returned as an array so `scalar hook_runs($repo)` is the count and not the
# undef a bare `return ()` yields in scalar context.
sub runs_in {
  my ( $repo, $file ) = @_;
  my $log = path( $repo )->child( $file );
  my @lines = $log->exists ? ( grep { length } split /\n/, $log->slurp_utf8 ) : ();
  return @lines;
}

sub hook_runs  { return runs_in( $_[0], 'hook-runs.log' ) }
sub agent_runs { return runs_in( $_[0], 'agent-runs.log' ) }

# ---------------------------------------------------------------------------
# Where the command comes from
# ---------------------------------------------------------------------------

subtest 'on_drained is a .karr key with a config-wide fallback' => sub {
  my $f = App::karr::Foundation->new( _config_data => {} );
  is $f->_on_drained_command( {} ), undef,
    'no hook configured anywhere is the default -- nothing runs';

  is $f->_on_drained_command( { on_drained => 'gate.sh' } ), 'gate.sh',
    'the .karr key names it';

  my $g = App::karr::Foundation->new(
    _config_data => { on_drained => 'fleet-gate.sh' } );
  is $g->_on_drained_command( {} ), 'fleet-gate.sh',
    'a fleet can configure one for every board it drains';
  is $g->_on_drained_command( { on_drained => 'own.sh' } ), 'own.sh',
    'and the board is the more specific statement, as everywhere else here';
  is $g->_on_drained_command( { on_drained => '' } ), undef,
    'an empty string turns the fleet-wide hook off for one board';
};

# ---------------------------------------------------------------------------
# When it runs
# ---------------------------------------------------------------------------

subtest 'the hook runs when the board has no actionable work left' => sub {
  my $repo  = make_git_repo();
  seed_board( $repo, 'tidy the parser', 'update the docs' );
  my $agent = quick_agent( $repo );
  my $hook  = write_fake_hook( $repo );
  path( $repo )->child('.karr')->spew_utf8(
    "command: $agent\nmax_runtime: 60\non_drained: $hook\n" );

  my $f = App::karr::Foundation->new( _config_data => {} );
  $f->_process_repo( path( $repo ) );

  is scalar agent_runs( $repo ), 2,
    'the drain ran until the board stopped offering work';
  is scalar hook_runs( $repo ), 1, 'and then the hook ran, exactly once';
  like log_of( $repo ), qr/ON-DRAINED/, 'the log says the hook ran';
};

subtest 'a board with work left on it has not drained' => sub {
  my $repo  = make_git_repo();
  seed_board( $repo, 'tidy the parser', 'update the docs' );
  my $hook  = write_fake_hook( $repo );
  # An agent that does nothing at all: the board is untouched and still full
  # of actionable cards. An empty *run* is not an empty board.
  path( $repo )->child('.karr')->spew_utf8(
    "command: true\nmax_runtime: 60\non_drained: $hook\n" );

  my $f = App::karr::Foundation->new( _config_data => {}, force => 1 );
  $f->_process_repo( path( $repo ) );

  is scalar hook_runs( $repo ), 0,
    'an idle run over a board that still has cards is not a drained board';
};

subtest 'blocked and finished cards are not work, so the board has drained' => sub {
  my $repo = make_git_repo();
  my $hook = write_fake_hook( $repo );
  my $store = seed_board( $repo, 'cannot be done', 'already done' );
  my $blocked = $store->find_task( 1 );
  $blocked->block( 'waiting for the other repo' );
  $store->save_task( $blocked );
  my $done = $store->find_task( 2 );
  $done->status( 'done' );
  $store->save_task( $done );

  my $f = App::karr::Foundation->new( _config_data => {}, force => 1 );
  $f->_process_repo( path( $repo ) );
  # No agent is configured, so nothing is drained and nothing is hooked.
  is scalar hook_runs( $repo ), 0, 'no agent, no drain, no hook';

  my $agent = write_fake_agent( $repo );
  path( $repo )->child('.karr')->spew_utf8(
    "command: $agent\nmax_runtime: 60\non_drained: $hook\n" );
  $f->_process_repo( path( $repo ) );
  is scalar hook_runs( $repo ), 1,
    'a board whose remainder is blocked or terminal has no actionable work '
    . 'left, which is what draining means';
};

subtest 'a run that broke says nothing about the board being finished' => sub {
  my $repo = make_git_repo();
  my $hook = write_fake_hook( $repo );
  path( $repo )->child('.karr')->spew_utf8(
    "command: exit 3\nmax_runtime: 60\non_drained: $hook\n" );

  my $f = App::karr::Foundation->new( _config_data => {}, force => 1 );
  $f->_process_repo( path( $repo ) );

  ok $f->_cooldown_active( path( $repo ) ), 'the board is in cooldown';
  is scalar hook_runs( $repo ), 0,
    'an agent that could not run leaves an empty-looking board that is not '
    . 'evidence of anything -- the hook is not called on it';
};

# ---------------------------------------------------------------------------
# What the hook is told
# ---------------------------------------------------------------------------

subtest 'the hook is told where it is and nothing else' => sub {
  my $repo  = make_git_repo();
  seed_board( $repo, 'tidy the parser' );
  my $agent = quick_agent( $repo );
  my $hook  = write_fake_hook( $repo );
  path( $repo )->child('.karr')->spew_utf8(
    "command: $agent\nmax_runtime: 60\nprompt: DO THE AGENT THING\n"
    . "on_drained: $hook\n" );

  my $f = App::karr::Foundation->new( _config_data => {} );
  $f->_process_repo( path( $repo ) );

  my ( $line ) = hook_runs( $repo );
  ok defined $line, 'the hook ran' or return;
  like $line, qr/\brole=hook\b/,
    'KARR_ROLE says hook, so a karr write of its own is not filed as the '
    . "agent's engagement with a card";
  like $line, qr/\btask=\[\]/, 'no ticket: the hook was given no assignment';
  like $line, qr/\bprompt=\[\]/,
    'and no prompt -- the prompt is the agent instruction, and the hook is '
    . 'not an agent';
  like $line, qr{\bcwd=\Q$repo\E}, 'it runs in the board it drained';
};

# ---------------------------------------------------------------------------
# What the hook is not
# ---------------------------------------------------------------------------

subtest 'a hook that fails is not a failing agent' => sub {
  my $repo   = make_git_repo();
  seed_board( $repo, 'tidy the parser' );
  my $agent  = quick_agent( $repo );
  my $hook   = write_fake_hook( $repo );
  my $cfg    = write_config( agents => { fake => { command => $agent } } );
  path( $repo )->child('.karr')->spew_utf8(
    "agent: fake\nmax_runtime: 60\non_drained: $hook\n" );

  local $ENV{KARR_FAKE_HOOK_EXIT}   = 4;
  # The exact text the run classifier backs a board off for. A hook is not
  # classified at all, so it must not matter what it printed.
  local $ENV{KARR_FAKE_HOOK_OUTPUT} = 'API Error: 429 Too Many Requests';

  my $f = App::karr::Foundation->new( config => "$cfg" );
  $f->_process_repo( path( $repo ) );

  is scalar hook_runs( $repo ), 1, 'the hook ran and failed';
  my $state = state_data( $repo );
  ok !$f->_cooldown_active( path( $repo ) ),
    'a failed hook does not park the board';
  ok !exists $state->{last_error}, 'and is not recorded as the run\'s error';
  is $state->{last_exit}, 0, 'last_exit still describes the agent run';
  ok $f->_agents->available( 'fake' ),
    'nor does it mark the agent that drained the board as failing (#188)';
  like log_of( $repo ), qr/ON-DRAINED exit=4/,
    'what it did is written down, and interpreted by nobody';
  is $state->{last_on_drained}{exit}, 4, 'and kept for the operator';
};

# ---------------------------------------------------------------------------
# The loop question
# ---------------------------------------------------------------------------

subtest 'the hook does not run twice on the same board' => sub {
  my $repo = make_git_repo();
  my $hook = write_fake_hook( $repo );
  my $karr = { on_drained => $hook, max_runtime => 60 };

  my $f = App::karr::Foundation->new( _config_data => {} );
  $f->_run_on_drained( path( $repo ), $karr, { outcome => 'progress' } );
  is scalar hook_runs( $repo ), 1, 'the drained board called it';

  $f->_run_on_drained( path( $repo ), $karr, { outcome => 'progress' } );
  $f->_run_on_drained( path( $repo ), $karr, { outcome => 'idle' } );
  is scalar hook_runs( $repo ), 1,
    'a board that has not moved since is the same board, and the hook has '
    . 'already had its say about it -- otherwise a quiet repo would run a '
    . 'release gate on every cron tick, for ever';

  seed_board( $repo, 'something new happened' );
  my $store = store_of( $repo );
  my $t = $store->find_task( 1 );
  $t->status( 'done' );
  $store->save_task( $t );
  $f->_run_on_drained( path( $repo ), $karr, { outcome => 'progress' } );
  is scalar hook_runs( $repo ), 2, 'a board that moved is a new question';

  my $forced = App::karr::Foundation->new( _config_data => {}, force => 1 );
  $forced->_run_on_drained( path( $repo ), $karr, { outcome => 'progress' } );
  is scalar hook_runs( $repo ), 3, '--force asks it again anyway';
};

subtest 'a hook that puts work back on the board is tolerated, and capped' => sub {
  my $repo  = make_git_repo();
  seed_board( $repo, 'tidy the parser' );
  my $agent = write_fake_agent( $repo );
  my $hook  = write_fake_hook( $repo, opens_board => 1 );
  path( $repo )->child('.karr')->spew_utf8(
    "command: $agent\nmax_runtime: 60\non_drained: $hook\n"
    . "on_drained_max_rounds: 2\n" );

  local $ENV{KARR_FAKE_HOOK_FILES} = 1;

  # No --force anywhere: every tick below reaches the drain on its own merits,
  # because the previous tick's hook left an actionable card behind. That is
  # the loop, driven exactly as cron would drive it.
  my $f = App::karr::Foundation->new( _config_data => {} );

  $f->_process_repo( path( $repo ) );
  is scalar hook_runs( $repo ), 1, 'tick 1: board drained, hook ran';
  ok $f->_has_actionable_tasks( path( $repo ) ),
    'and the hook itself is why the board is no longer drained';

  $f->_process_repo( path( $repo ) );
  is scalar hook_runs( $repo ), 2,
    'tick 2: the agent worked the card the hook filed, the board drained '
    . 'again, and the hook is asked again -- that cycle is the point';

  $f->_process_repo( path( $repo ) );
  is scalar hook_runs( $repo ), 2,
    'tick 3: two consecutive hook runs made work and neither settled, so the '
    . 'third is refused rather than filing a ticket every cron tick for ever';
  like log_of( $repo ), qr/ON-DRAINED suppressed/,
    'loudly, in the board log, with the reason';

  my $before = scalar agent_runs( $repo );
  $f->_process_repo( path( $repo ) );
  is scalar hook_runs( $repo ), 2, 'tick 4: still refused';
  is scalar agent_runs( $repo ), $before,
    'and with the hook silent the board is quiet -- nothing left to run';

  my $forced = App::karr::Foundation->new( _config_data => {}, force => 1 );
  $forced->_process_repo( path( $repo ) );
  is scalar hook_runs( $repo ), 3,
    'the operator is the way out of the cap, and --force is how they say so';
};

subtest 'a hook that settles clears the count' => sub {
  my $repo  = make_git_repo();
  seed_board( $repo, 'tidy the parser' );
  my $agent = write_fake_agent( $repo );
  my $hook  = write_fake_hook( $repo );
  path( $repo )->child('.karr')->spew_utf8(
    "command: $agent\nmax_runtime: 60\non_drained: $hook\n"
    . "on_drained_max_rounds: 1\n" );

  my $f = App::karr::Foundation->new( _config_data => {} );
  $f->_process_repo( path( $repo ) );
  is scalar hook_runs( $repo ), 1, 'the hook ran on the drained board';
  is state_data( $repo )->{on_drained_rounds}, 0,
    'it left the board alone, so it starts no chain';

  # Something else moves the board -- a person, another machine, a sync.
  seed_board( $repo, 'a human filed this one' );
  $f->_process_repo( path( $repo ) );
  is scalar hook_runs( $repo ), 2,
    'a cap of 1 does not stop a hook that never made work in the first place';
};

# ---------------------------------------------------------------------------
# The hook goes through the same door as the agent
# ---------------------------------------------------------------------------

subtest 'a hook that hangs is killed with its whole process group' => sub {
  # #148's invariant, reached through the hook: a release gate is far more
  # likely to background a build than an agent is, and a hook that outlives
  # the foundation run that started it would be exactly the orphan the
  # process-group kill exists to prevent.
  # Kept as the Path::Tiny::Temp object it is: wrapping it in path() would drop
  # the guard and delete the directory before the hook ever ran in it.
  my $repo = tempdir( CLEANUP => 1 );
  # The hook writes down its own pid ($$, which exec keeps) and the
  # backgrounded sleep's ($!) in the directory it runs in, and the test asks
  # about exactly those two. It used to scan /proc for a "sleep" with a marker
  # argument, which on FreeBSD -- /proc there and empty -- found nothing and
  # passed without looking (k353), the way the runner tests in t/33 once did.
  my $cmd = 'sleep 45 & echo $! > bg.pid; echo $$ > hook.pid; exec sleep 45';

  my $f = App::karr::Foundation->new( _config_data => {} );
  my $start = time;
  $f->_run_on_drained( $repo,
    { on_drained => $cmd, on_drained_max_runtime => 1 },
    { outcome => 'progress' } );
  my $elapsed = time - $start;

  ok $elapsed < 15, "the hook has its own budget and it was enforced (${elapsed}s)"
    or diag 'the hook waited out the sleep -- it is not going through the '
          . 'runner, or it inherited no timeout';

  my @pids = map {
    my $file = $repo->child($_);
    ( $file->exists ? $file->slurp_utf8 : '' ) =~ /\A([0-9]+)\n\z/ ? $1 : ();
  } qw( hook.pid bg.pid );
  is scalar @pids, 2, 'the hook wrote down its own pid and its sleep\'s'
    or diag 'without them there is nothing to look for';

  # A killed process stays visible until whoever inherited it reaps it.
  my @survivors = @pids;
  my $end = time + 5;
  while ( @survivors && time < $end ) {
    @survivors = grep { proc_running($_) } @survivors;
    select undef, undef, undef, 0.05 if @survivors;
  }
  ok !@survivors, 'neither the hook nor the sleep it backgrounded outlived it'
    or do { diag "survivors: @survivors"; kill 'KILL', @survivors };

  like log_of( $repo ), qr/TIMEOUT after/,
    'and the log says the same thing it says for an agent that hung';
};

subtest 'a hook is never started under --dry-run' => sub {
  my $repo = make_git_repo();
  my $hook = write_fake_hook( $repo );

  my $f = App::karr::Foundation->new( _config_data => {}, dry_run => 1 );
  $f->_run_on_drained( path( $repo ),
    { on_drained => $hook }, { outcome => 'progress' } );

  is scalar hook_runs( $repo ), 0, 'nothing ran';
  is_deeply state_data( $repo ), {},
    'and nothing was written down about a run that never happened';
};

subtest 'a hook that explodes does not take the board lock with it' => sub {
  my $repo  = make_git_repo();
  seed_board( $repo, 'tidy the parser' );
  my $agent = quick_agent( $repo );
  # A command whose log the runner cannot open is the one failure that throws
  # out of _run_command; a directory where .karr.log has to go does it.
  path( $repo )->child('.karr')->spew_utf8(
    "command: $agent\nmax_runtime: 60\non_drained: true\n" );

  my $f = App::karr::Foundation->new( _config_data => {} );
  # Make _run_on_drained die outright, whatever it is doing internally.
  my $boom = sub { die "gate exploded\n" };
  no warnings 'redefine';
  local *App::karr::Foundation::_on_drained_command = $boom;
  use warnings 'redefine';

  my $warned = '';
  local $SIG{__WARN__} = sub { $warned .= $_[0] };
  ok eval { $f->_process_repo( path( $repo ) ); 1 },
    'the repo pass returns instead of propagating';
  like $warned, qr/on_drained/, 'with a warning naming the hook';
  ok !$f->_lock_held( path( $repo ) ),
    'and the board lock is released -- a leaked lock would park the board '
    . 'until a human removed the file';
};
}

# =========================================================================
# 210-foundation-coordinator.t
# =========================================================================
{
    package K402::T210;
    use Test::More;
    local %ENV = %ENV;

use Test::More;
# k328: karr-foundation refuses a drain on MSWin32 -- no fork, process groups or /bin/sh there.
use lib 't/lib';
use TestGit qw( require_git_c );
use Path::Tiny qw( path tempdir );
use YAML::XS ();
use App::karr::Encoding qw( json_encode json_decode );

use App::karr::Foundation;
use App::karr::Foundation::Coordinator;
use App::karr::Foundation::ChainStore;
use App::karr::Foundation::Questions;
use App::karr::Git;
use App::karr::BoardStore;
use App::karr::Task;

# Ticket #210, the judgement layer: the coordination agent karr-foundation
# calls when a written plan is missing or has broken -- and never otherwise.
#
# What is pinned here, and why each is a decision rather than an accident:
#
#   1. WHICH agent it is, is a marker on an agent definition (role:
#      coordinator) and not a second config key naming an agent that is
#      already named. Two markers are refused rather than guessed between.
#   2. NO AI IN THE HOT PATH. Routing is a lookup in the assignment: repo path
#      to an ordered agent list, first entry that currently works, explicit
#      WAIT for "rather wait than take the next one". A board the assignment
#      routes never calls the coordination agent.
#   3. ONE CALL PER TICK. Five deviations in one tick are one call carrying
#      five reasons, not five runs -- and the call happens at the END of the
#      tick, after the boards and the chain have done what they could.
#   4. IT IS AN AGENT LIKE ANY OTHER: invoked through its definition's command
#      under the kind: claude-code contract (#188), classified from its result
#      JSON (#187), and marked failing by the same availability record --
#      while it is failing the place that wanted it simply waits, which is the
#      behaviour karr-foundation had before it existed.
#   5. A FLEET THAT MARKS NO COORDINATOR IS UNCHANGED. Nothing is recorded,
#      nothing is called, and the chain tick says what it always said.
#
# Everything runs in throwaway repositories with a fake agent that records its
# arguments; HOME is redirected so the developer's own fleet config, agent
# availability and assignment can never be read or written by this file.

my $HOME = tempdir( CLEANUP => 1 );
$ENV{HOME} = "$HOME";

my $LIB = path('lib')->absolute->stringify;
my @KEEP;    # tempdirs vanish with their object

# ---------------------------------------------------------------------------
# Helpers
# ---------------------------------------------------------------------------

sub make_repo {
  my $dir = tempdir( CLEANUP => 1 );
  push @KEEP, $dir;
  system( 'git', '-C', "$dir", 'init', '-q' ) == 0 or die 'git init';
  system( 'git', '-C', "$dir", 'config', 'user.email', 'fleet@example.com' ) == 0 or die;
  system( 'git', '-C', "$dir", 'config', 'user.name', 'Fleet' ) == 0 or die;
  return $dir;
}

sub seed_board {
  my ( $repo, @specs ) = @_;
  my $store = App::karr::BoardStore->new( git => App::karr::Git->new( dir => "$repo" ) );
  for my $spec ( @specs ) {
    my $id = $store->allocate_next_id;
    $store->save_task( App::karr::Task->new( id => $id, title => "task $id", %$spec ) );
  }
  return $store;
}

sub chain_store {
  return App::karr::Foundation::ChainStore->new(
    git => App::karr::Git->new( dir => "$_[0]" ) );
}

# A config directory of this test's own, so agents.state and assignment.yml
# are this file's and nobody else's.
sub write_config {
  my ( %data ) = @_;
  my $dir = tempdir( CLEANUP => 1 );
  push @KEEP, $dir;
  my $file = $dir->child('config.yml');
  $file->spew_utf8( YAML::XS::Dump( \%data ) );
  return $file;
}

sub write_assignment {
  my ( $cfg, $data ) = @_;
  path($cfg)->sibling('assignment.yml')->spew_utf8( YAML::XS::Dump($data) );
  return;
}

sub set_agents_state {
  my ( $cfg, $data ) = @_;
  path($cfg)->sibling('agents.state')->spew_utf8( json_encode($data) );
  return;
}

# Never undef and never a nested deref on a missing key: a mutation that
# stops recording availability must FAIL a test, not die before it runs one.
sub agents_state {
  my ( $cfg ) = @_;
  my $file = path($cfg)->sibling('agents.state');
  return {} unless $file->exists;
  my $data = json_decode( $file->slurp_utf8 );
  return ref $data eq 'HASH' ? $data : {};
}

sub agent_record {
  my ( $cfg, $name ) = @_;
  return agents_state($cfg)->{$name} // {};
}

my @ALIVE;    # collaborators hold their foundation weakly
sub foundation {
  my ( $cfg, %args ) = @_;
  my $f = App::karr::Foundation->new( config => "$cfg", %args );
  push @ALIVE, $f;
  return $f;
}

sub coordinator { return foundation(@_)->_coordinator }

# STDOUT through a real file, not an in-memory scalar: the runner forks and
# dups the child's stdout onto a pipe, and a scalar filehandle has no
# descriptor to dup onto.
sub capture {
  my ( $code ) = @_;
  my $file = Path::Tiny->tempfile;
  open my $save, '>&', \*STDOUT or die "dup stdout: $!";
  open STDOUT, '>', "$file"     or die "redirect stdout: $!";
  binmode STDOUT, ':encoding(UTF-8)';
  my ( $ret, $err );
  eval { $ret = $code->(); 1 } or $err = $@;
  open STDOUT, '>&', $save or die "restore stdout: $!";
  close $save;
  die $err if defined $err;
  return ( $file->slurp_utf8, $ret );
}

# The fake coordination agent. It records what it was given -- its argv (so
# the kind: claude-code contract is visible), the prompt the shell expanded
# for it, its role and its working directory -- and can be told to fail or to
# leave a result object behind.
my $OUT;    # where the fake records, set per subtest
sub write_coordinator {
  my ( $dir ) = @_;
  my $script = path($dir)->child('fake-coordinator.pl');
  $script->spew_utf8(<<'PERL');
use strict;
use warnings;
use Path::Tiny qw( path );
my $out = path( $ENV{FAKE_OUT} or die "no FAKE_OUT\n" );
$out->mkpath unless $out->is_dir;
$out->child('runs')->append_utf8("run\n");
my ( $p ) = grep { $ARGV[$_] eq '-p' } 0 .. $#ARGV;
$out->child('prompt')->spew_utf8( defined $p ? ( $ARGV[ $p + 1 ] // '' ) : '' );
$out->child('argv')->spew_utf8( join "\n", @ARGV );
$out->child('env')->spew_utf8( join "\n",
  'role=' . ( $ENV{KARR_ROLE} // '' ),
  'task=' . ( $ENV{KARR_TASK} // '' ),
  'cwd='  . path('.')->realpath );
print "$ENV{FAKE_RESULT}\n" if defined $ENV{FAKE_RESULT} && length $ENV{FAKE_RESULT};
exit( $ENV{FAKE_EXIT} // 0 );
PERL
  # It opens no repository, so it starts without the karr guard's compile.
  return qq{PERL5OPT=-MTestNoRepo $^X -I"$LIB" "$script"};
}

sub fake_out {
  my $dir = tempdir( CLEANUP => 1 );
  push @KEEP, $dir;
  $OUT = $dir;
  $ENV{FAKE_OUT} = "$dir";
  return $dir;
}

sub coordinator_runs {
  my $f = $OUT->child('runs');
  return $f->exists ? ( grep { length } split /\n/, $f->slurp_utf8 ) : ();
}

sub coordinator_prompt {
  my $f = $OUT->child('prompt');
  return $f->exists ? $f->slurp_utf8 : '';
}

sub log_of {
  my $f = path( $_[0] )->child('.karr.log');
  return $f->exists ? $f->slurp_utf8 : '';
}

sub coordinator_env {
  my $f = $OUT->child('env');
  return '' unless $f->exists;
  return $f->slurp_utf8;
}

# ---------------------------------------------------------------------------
# 1. Which agent is the coordinator
# ---------------------------------------------------------------------------

subtest 'the coordinator is a marked agent definition, not a second config key'
=> sub {
  my $cfg = write_config(
    agents => {
      worker  => { command => 'true' },
      planner => { command => 'true', kind => 'claude-code',
                   role => 'coordinator' },
    },
  );
  my $c = coordinator($cfg);
  is $c->name, 'planner', 'the definition marked role: coordinator is the one';
  ok $c->configured, 'and the fleet has a judgement layer';

  my $none = coordinator( write_config( agents => { w => { command => 'true' } } ) );
  is $none->name, undef, 'a fleet that marks none has none';
  ok !$none->configured, 'and says so';

  my $two = coordinator( write_config( agents => {
    a => { command => 'true', role => 'coordinator' },
    b => { command => 'true', role => 'coordinator' },
  } ) );
  my $err = do { local $@; eval { $two->name }; $@ };
  like $err, qr/both marked/,
    'two marked definitions are refused rather than guessed between: "which '
    . 'of these is the judgement layer" has no safe default';

  my $typo = coordinator( write_config( agents => {
    a => { command => 'true', role => 'coordinater' },
  } ) );
  my $terr = do { local $@; eval { $typo->name }; $@ };
  like $terr, qr/unknown role 'coordinater'/,
    'and a typo in the marker is a hard error, not a fleet that quietly has '
    . 'no judgement layer at all';
};

# ---------------------------------------------------------------------------
# 2. The hot path: a lookup, and no AI in it
# ---------------------------------------------------------------------------

subtest 'the assignment routes a board, and the first working agent wins' => sub {
  fake_out();
  my $repo = make_repo();
  my $cfg  = write_config( agents => {
    fast    => { command => 'fast-cmd' },
    slow    => { command => 'slow-cmd' },
    planner => { command => write_coordinator($repo), kind => 'claude-code',
                 role => 'coordinator' },
  } );
  write_assignment( $cfg, { repos => { "$repo" => [ 'fast', 'slow' ] } } );

  my $f = foundation($cfg);
  my ( $cmd, $inv, $wait ) = $f->_resolve_agent( $repo, {} );
  is $cmd, 'fast-cmd', 'the first agent in the chain is taken';
  is $inv->{name}, 'fast', 'and it comes back as a named agent';
  is $wait, undef, 'nothing waits';
  is_deeply [ @{ $f->_coordinator->wanted } ], [],
    'and the coordination agent is NOT wanted: a board the assignment routes '
    . 'needs no judgement, which is the whole point of writing one down';

  # The same board once `fast` has stopped working: the fallback chain is what
  # the operator's estimate being wrong costs -- one step down the list.
  set_agents_state( $cfg,
    { fast => { state => 'failing', failing_since => time,
                next_attempt => time + 3600, last_error => 'rate limited' } } );
  my $f2 = foundation($cfg);
  my ( $cmd2, $inv2 ) = $f2->_resolve_agent( $repo, {} );
  is $cmd2, 'slow-cmd', 'a failing first choice falls through to the next';
  is $inv2->{name}, 'slow', 'under its own name, so its own availability is '
    . 'what gets written afterwards';

  ok !coordinator_runs(), 'and no coordination agent ran at any point: '
    . 'routing is a lookup, and no AI is in the hot path';
};

subtest 'WAIT is an answer, and an exhausted chain is the same answer' => sub {
  my $repo = make_repo();
  seed_board( $repo, { status => 'todo' } );
  # A .karr file so _process_repo below recognises a board at all -- the wait
  # is checked where the agent is resolved, which is after that.
  path($repo)->child('.karr')->spew_utf8("max_runtime: 60\n");
  my $cfg = write_config( agents => {
    fast => { command => 'fast-cmd' },
    slow => { command => 'slow-cmd' },
  } );
  write_assignment( $cfg, { repos => { "$repo" => [ 'fast', 'WAIT', 'slow' ] } } );
  set_agents_state( $cfg,
    { fast => { state => 'failing', failing_since => time,
                next_attempt => time + 3600 } } );

  my $f = foundation($cfg);
  my ( $cmd, $inv, $wait ) = $f->_resolve_agent( $repo, {} );
  is $cmd, undef, 'nothing runs on this board right now';
  like $wait, qr/WAIT/,
    'because the chain says WAIT before it reaches the next agent -- "rather '
    . 'wait than use something unsuitable here" is the one thing an ordered '
    . 'list cannot say by itself';
  unlike $wait, qr/slow/, 'and the agent below the WAIT is never considered';

  my $result = $f->_process_repo( $repo );
  is $result->{outcome}, 'skipped', 'the board is skipped for this tick';
  like $result->{reason}, qr/WAIT/,
    'with the routing reason, not "no agent configured" -- a board waiting '
    . 'for an agent to come back and a board nobody configured are fixed by '
    . 'different things';
  ok !path($repo)->child('.karr.log')->exists, 'and nothing was started';

  # No WAIT written, every agent failing: the same answer. Going past the end
  # of a chain the coordination agent wrote would be karr routing on its own.
  my $cfg2 = write_config( agents => { fast => { command => 'fast-cmd' } } );
  write_assignment( $cfg2, { repos => { "$repo" => ['fast'] } } );
  set_agents_state( $cfg2,
    { fast => { state => 'failing', failing_since => time,
                next_attempt => time + 3600 } } );
  my ( undef, undef, $wait2 ) = foundation($cfg2)->_resolve_agent( $repo, {} );
  like $wait2, qr/every agent .* is failing/,
    'an exhausted chain waits too, and says which agents it tried';
};

subtest 'the assignment sits below the board\'s own agent and above the default'
=> sub {
  my $repo = make_repo();
  my $cfg  = write_config(
    agents => {
      routed  => { command => 'routed-cmd' },
      own     => { command => 'own-cmd' },
      default => { command => 'default-cmd' },
    },
    default_agent => 'default',
  );
  write_assignment( $cfg, { repos => { "$repo" => ['routed'] } } );
  my $f = foundation($cfg);

  is( ( $f->_resolve_agent( $repo, { agent => 'own' } ) )[0], 'own-cmd',
    'a board that names its own agent is not routed: it has said the most '
    . 'specific thing there is to say about itself' );
  is( ( $f->_resolve_agent( $repo, { command => 'literal' } ) )[0], 'literal',
    'and a literal command still wins over everything' );
  is( ( $f->_resolve_agent( $repo, {} ) )[0], 'routed-cmd',
    'a board that names none is routed by the assignment, which is per '
    . 'repository and therefore beats default_agent, which is per fleet' );

  my $other = make_repo();
  is( ( $f->_resolve_agent( $other, {} ) )[0], 'default-cmd',
    'and a repository the assignment does not name falls through to the '
    . 'fleet default exactly as it did before there was an assignment' );
};

subtest 'an assignment naming an agent this machine has not is not fatal' => sub {
  my $repo = make_repo();
  my $cfg  = write_config( agents => {
    here    => { command => 'here-cmd' },
    planner => { command => 'true', role => 'coordinator' },
  } );
  write_assignment( $cfg,
    { repos => { "$repo" => [ 'elsewhere', 'here' ] } } );

  my $f = foundation($cfg);
  is( ( $f->_resolve_agent( $repo, {} ) )[0], 'here-cmd',
    'an agent this machine does not define is skipped, not refused: agent '
    . 'definitions are local and only local, so a table written where more of '
    . 'them exist is a normal thing to meet' );
  is_deeply [ @{ $f->_coordinator->wanted } ], [],
    'and that is not a deviation either';

  write_assignment( $cfg, { repos => { "$repo" => ['elsewhere'] } } );
  my $f2 = foundation($cfg);
  is( ( $f2->_resolve_agent( $repo, {} ) )[0], undef, 'a chain of nothing but '
    . 'unknown names routes nothing' );
  is scalar @{ $f2->_coordinator->wanted }, 1,
    'and that IS a deviation the coordination agent hears about';
};

# ---------------------------------------------------------------------------
# 3. One call per tick, at the end of it
# ---------------------------------------------------------------------------

subtest 'a tick with no assignment calls the coordination agent once' => sub {
  my $out  = fake_out();
  my $hub  = make_repo();
  my @repo = ( make_repo(), make_repo(), make_repo() );
  seed_board( $_, { status => 'todo' } ) for @repo;

  my $cfg = write_config(
    hub     => "$hub",
    dirs    => [ map { "$_" } @repo ],
    routing => "minimax is cheap and does the routine work.\n"
             . "Never hand it a release.",
    agents  => {
      minimax => { command => 'minimax-cmd', description => 'cheap and fast' },
      planner => { command => write_coordinator($hub), kind => 'claude-code',
                   role => 'coordinator',
                   description => 'the one that thinks' },
    },
  );

  my ( $printed ) = capture( sub { foundation($cfg)->run } );

  is scalar( coordinator_runs() ), 1,
    'THREE boards nobody has routed are ONE call: a tick that met five '
    . 'deviations has learned one thing, and five calls would pay five times '
    . 'to hear it';

  my $prompt = coordinator_prompt();
  like $prompt, qr/\Q$_\E: no assignment names this repository/, "prompt names $_"
    for @repo;
  like $prompt, qr/Never hand it a release/,
    'the operator\'s own prose reaches it -- that prose IS the routing '
    . 'criterion, and karr never parses it';
  like $prompt, qr/cheap and fast/, 'so does each agent\'s description';
  like $prompt, qr/\Qminimax\E\s+kind: shell\s+ok/, 'with what is known about it now';
  like $prompt, qr/assignment\s+\Q@{[ path($cfg)->sibling('assignment.yml') ]}\E/,
    'and the path it is supposed to write';
  like $prompt, qr/never names an agent|Name an agent in a chain step/i,
    'the boundary that keeps routing out of the shared chain is stated';

  my $env = coordinator_env();
  like $env, qr/role=coordinator/,
    'it runs under its own role, so its karr writes are not an agent\'s '
    . 'engagement with a card';
  like $env, qr/task=$/m, 'and it is given no ticket: it is not working a card';
  like $env, qr{cwd=\Q@{[ path($hub)->realpath ]}\E},
    'in the hub, where the chain and the questions it may write live';

  like $printed, qr/calling the coordination agent 'planner' for 3 deviation/,
    'and the tick says it out loud';

  my $log = log_of($hub);
  like $log, qr/START role=coordinator agent=planner/,
    'the run is in the hub\'s log like every other run karr starts';
  like $log, qr/COORDINATION wanted:/, 'together with what it was called for';
};

subtest 'the chain\'s three deviations are one call, after the tick' => sub {
  my $out    = fake_out();
  my $hub    = make_repo();
  my $repo   = make_repo();
  my $marker = path($repo)->child('marker');
  seed_board( $repo, { status => 'done' } );     # nothing actionable left

  my $cfg = write_config(
    hub    => "$hub",
    agents => { planner => { command => write_coordinator($hub),
                             kind => 'claude-code', role => 'coordinator' } },
  );

  chain_store($hub)->write_chain( [
    { id => 1, kind => 'plan', note => 'what next?' },
    { id => 2, kind => 'shell', repo => "$repo", command => "echo x >> '$marker'",
      precheck => 'board_actionable == yes' },
    { id => 3, kind => 'plan', note => 'and then?' },
  ] );

  my ( $printed, $exit ) = capture( sub { foundation($cfg)->run('chain') } );
  is $exit, 0, 'the tick finished';
  ok !$marker->exists, 'the stale step did not run';

  is scalar( coordinator_runs() ), 1,
    'two plan steps and one stale step are ONE call at the end of the tick';
  my $prompt = coordinator_prompt();
  like $prompt, qr/step 1: kind: plan is not executed here/, 'the plan step is named';
  like $prompt, qr/step 3: kind: plan is not executed here/, 'both of them';
  like $prompt, qr/step 2: .*precheck/,
    'and the stale step, with the precheck that stopped holding';
  like $printed, qr/the coordination agent is called at the end of this tick/,
    'the tick says a planner is wanted AND that one exists to be called';
};

subtest 'an overdue escalate_to_ai question is one of the deviations' => sub {
  my $out = fake_out();
  my $hub = make_repo();
  my $cfg = write_config(
    hub    => "$hub",
    agents => { planner => { command => write_coordinator($hub),
                             kind => 'claude-code', role => 'coordinator' } },
  );

  chain_store($hub)->write_chain( [ { id => 1, kind => 'question' } ] );
  my $qid = App::karr::Foundation::Questions->new(
    git => App::karr::Git->new( dir => "$hub" ) )->ask(
      question => 'which registry?', policy => 'escalate_to_ai',
      deadline => '2000-01-01T00:00:00Z', step => 1 );

  my ( $printed ) = capture( sub { foundation($cfg)->run('chain') } );

  is scalar( coordinator_runs() ), 1, 'the policy that names the agent calls it';
  like coordinator_prompt(), qr/step 1: escalate_to_ai on question #\Q$qid\E/,
    'naming the question, not merely the step';
  is chain_store($hub)->step(1)->{state}, 'pending',
    'and the step is left exactly as the planner left it: the question is '
    . 'still open, and nothing here answered it on the agent\'s behalf';
};

# ---------------------------------------------------------------------------
# 4. An agent like any other
# ---------------------------------------------------------------------------

subtest 'a coordination agent that fails is marked failing and then waited for'
=> sub {
  my $out  = fake_out();
  my $hub  = make_repo();
  my $repo = make_repo();
  seed_board( $repo, { status => 'todo' } );
  my $cfg = write_config(
    hub    => "$hub",
    dirs   => [ "$repo" ],
    agents => { planner => { command => write_coordinator($hub),
                             kind => 'claude-code', role => 'coordinator',
                             probe_every => '30m' } },
  );

  {
    local $ENV{FAKE_EXIT} = 3;
    my ( $printed ) = capture( sub { foundation($cfg)->run } );
    like $printed, qr/coordination agent 'planner' failed: exit=3/,
      'a bad exit is a failure like any other agent\'s';
  }
  my $state = agent_record( $cfg, 'planner' );
  is $state->{state}, 'failing',
    'and it goes into the same availability record every board agent uses';
  is $state->{last_error}, 'exit=3', 'with what was seen';
  cmp_ok $state->{next_attempt} // 0, '>', time + 1500,
    'and its own probe_every decides when it is tried again';

  # The second tick: the same deviation, an agent that is failing. The place
  # that wanted it waits -- which is what karr-foundation did before there was
  # a coordination agent at all.
  my ( $again ) = capture( sub { foundation($cfg)->run } );
  is scalar( coordinator_runs() ), 1, 'it is not called again while it fails';
  like $again, qr/the coordination agent 'planner' is failing/,
    'and the tick says why nothing was planned';
  like $again, qr/the plan waits/, 'the deviation simply keeps waiting';
};

subtest 'the run is classified from its result JSON, never from its transcript'
=> sub {
  my $out  = fake_out();
  my $hub  = make_repo();
  my $repo = make_repo();
  seed_board( $repo, { status => 'todo' } );
  my $cfg = write_config(
    hub    => "$hub",
    dirs   => [ "$repo" ],
    agents => { planner => { command => write_coordinator($hub),
                             kind => 'claude-code', role => 'coordinator' } },
  );

  {
    # Exit 0, and a report that says the provider refused. Without the report
    # this run would count as a success.
    local $ENV{FAKE_RESULT} = '{"type":"result","is_error":true,'
      . '"subtype":"error_api","api_error_status":429,"num_turns":2}';
    capture( sub { foundation($cfg)->run } );
  }
  is agent_record( $cfg, 'planner' )->{last_error}, 'api 429',
    'the agent\'s own result object is what says how the run ended';
  like log_of($hub), qr/RESULT api 429/,
    'and the log carries the same reading';

  # Now the recovery: the probe IS the run, and the moment it worked again is
  # recorded for whoever wants to read a rhythm out of it later.
  set_agents_state( $cfg, { planner => { state => 'failing',
    failing_since => time - 600, next_attempt => time - 1,
    last_error => 'api 429' } } );
  {
    local $ENV{FAKE_RESULT} = '{"type":"result","is_error":false,"num_turns":4}';
    my ( $printed ) = capture( sub { foundation($cfg)->run } );
    like $printed, qr/coordination agent 'planner' finished/, 'it ran again';
  }
  my $state = agent_record( $cfg, 'planner' );
  is $state->{state}, 'ok', 'and is back';
  is scalar @{ $state->{recovered} // [] }, 1,
    'with the outage recorded, which is the trail karr leaves instead of '
    . 'learning a rhythm itself';

  # A transcript full of the words the board-run scan looks for, and a report
  # that says the run was fine: the report wins, because this run moved no
  # board and a planner that printed a backlog would trip the scan on it.
  set_agents_state( $cfg, {} );
  {
    local $ENV{FAKE_RESULT} = '{"type":"result","is_error":false}';
    capture( sub { foundation($cfg)->run } );
  }
  is agent_record( $cfg, 'planner' )->{state} // 'ok', 'ok',
    'a clean report leaves it available';
};

# ---------------------------------------------------------------------------
# 5. A fleet without a coordinator is the fleet karr-foundation always had
# ---------------------------------------------------------------------------

subtest 'no marked agent: nothing recorded, nothing called, nothing changed'
=> sub {
  my $out    = fake_out();
  my $hub    = make_repo();
  my $repo   = make_repo();
  my $marker = path($repo)->child('marker');
  seed_board( $repo, { status => 'done' } );

  my $cfg = write_config( hub => "$hub",
    agents => { worker => { command => write_coordinator($hub) } } );
  chain_store($hub)->write_chain( [
    { id => 1, kind => 'plan' },
    { id => 2, kind => 'shell', repo => "$repo", command => "echo x >> '$marker'",
      precheck => 'board_actionable == yes' },
  ] );

  my ( $printed ) = capture( sub { foundation($cfg)->run('chain') } );
  ok !coordinator_runs(), 'nothing is called';
  like $printed, qr/no planner runs from here yet; re-plan the chain/,
    'and the tick says exactly what it said before this existed: the operator '
    . 'is the planner until a fleet marks one';
  my $c = foundation($cfg)->_coordinator;
  is $c->want( reason => 'anything at all' ), 0,
    'a deviation is not even recorded -- the executor has already said it out '
    . 'loud and written it into the run log, and a second record nobody can '
    . 'act on is not a record';
  is_deeply [ @{ $c->wanted } ], [], 'so nothing is carried';

  # And the other half of the same contract, where there IS one: recorded
  # once, however often the tick meets it. _plan_repos and _process_repo both
  # resolve every board, so one board says the same thing twice per tick.
  my $marked = foundation( write_config( hub => "$hub",
    agents => { p => { command => 'true', role => 'coordinator' } } ) )
    ->_coordinator;
  is $marked->want( step => 4, reason => 'same' ), 1, 'the first is recorded';
  is $marked->want( step => 4, reason => 'same' ), 0, 'the second collapses';
  is scalar @{ $marked->wanted }, 1, 'one call carries it once';
};

# ---------------------------------------------------------------------------
# 6. The two ways not to call it
# ---------------------------------------------------------------------------

subtest 'a dry run, a hubless fleet and a busy hub all call nothing' => sub {
  my $out  = fake_out();
  my $hub  = make_repo();
  my $repo = make_repo();
  seed_board( $repo, { status => 'todo' } );
  my $cfg = write_config( hub => "$hub", dirs => [ "$repo" ],
    agents => { planner => { command => write_coordinator($hub),
                             kind => 'claude-code', role => 'coordinator' } } );

  my ( $dry ) = capture( sub { foundation( $cfg, dry_run => 1 )->run } );
  like $dry, qr/would call the coordination agent 'planner'/,
    '--dry-run says what it would have called and why';
  ok !coordinator_runs(), 'and calls nothing';

  my $nohub = write_config( dirs => [ "$repo" ],
    agents => { planner => { command => write_coordinator($hub),
                             kind => 'claude-code', role => 'coordinator' } } );
  my @warnings;
  {
    local $SIG{__WARN__} = sub { push @warnings, $_[0] };
    capture( sub { foundation($nohub)->run } );
  }
  ok !coordinator_runs(),
    'a fleet with no hub cannot call it: a chain and a question live in '
    . 'refs/karr-foundation/*, so there would be nowhere to put the answer';
  like join( '', @warnings ), qr/no hub/, 'and it says so once';

  # One agent per repository is the fleet's one hard rule, and the hub is a
  # repository like any other: a tick whose hub is already held waits instead
  # of putting a second agent into that working tree.
  my $holder = foundation($cfg);
  ok $holder->_acquire_lock( path($hub) ), 'the hub is locked by somebody else';
  my ( $busy ) = capture( sub { foundation($cfg)->run } );
  ok !coordinator_runs(), 'so the coordination agent does not run in it';
  like $busy, qr/is busy/, 'and the tick says the plan waits for the next one';
  $holder->_release_lock( path($hub) );
};
}

done_testing;
