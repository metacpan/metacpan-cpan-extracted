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
# t/71-legacy-encoding-repair.t
{
package P_71_legacy_encoding_repair;

use strict;
use warnings;
use Test::More;
use lib 't/lib';
use TestGit qw( require_git_c );
use TestShell ();
require_git_c();
use TestKarr qw( run_karr );
use File::Temp qw( tempdir );
use YAML::XS ();
use JSON::MaybeXS qw( encode_json decode_json );
use Encode qw( encode_utf8 decode );

use App::karr::Git;
use App::karr::Encoding qw( BOARD_ENCODING_VERSION );

# Ticket #53, the half that is about boards that already exist.
#
# karr up to 0.402 fed YAML::XS::Dump the *octets* of every frontmatter value
# (because @ARGV was never decoded) and Dump encoded them a second time, so
# every board written by those versions carries double-encoded UTF-8 in its task
# frontmatter, its config, and its activity log. Task bodies do not: they were
# concatenated onto the document verbatim and are singly encoded. Fixing the
# encoding without accounting for that would have turned every existing board's
# titles into visible mojibake.
#
# The decision, and what this file pins:
#
#   * refs/karr/meta/encoding is the discriminator. Absent => a board written
#     by 0.402 or earlier,
#     read through App::karr::Encoding::repair_mojibake. Present and >= 2 =>
#     hands off, no guessing, forever.
#   * `karr init` and `karr import --yes` stamp it; `karr repair --yes` migrates
#     an old board and stamps it.
#   * The repair is idempotent and never touches a ref whose payload is ASCII.
#
# The legacy fixtures below are not an approximation. _legacy_task_doc was
# checked byte-for-byte against what karr 0.402 actually wrote for the same
# input before this test was committed.

# Failure diagnostics compare character strings; without this they would warn
# "Wide character in print" and render the mojibake and the repaired text
# identically, which is exactly the confusion this file exists to resolve.
binmode( Test::More->builder->$_, ':encoding(UTF-8)' )
  for qw( output failure_output todo_output );

my $TITLE = "Legacy \x{dc}nicode \x{2014} task";
my $BODY  = "Body caf\x{e9} \x{2014} na\x{ef}ve";
my $TAG   = "gr\x{fc}n";
my $NAME  = "Legacy B\x{f6}";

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

sub _blob {
  my ( $repo, $ref ) = @_;
  return TestShell::capture_raw( 'git', '-C', $repo, 'cat-file', '-p', "$ref:data" );
}

sub _oid {
  my ( $repo, $ref ) = @_;
  my $out = `git -C $repo rev-parse $ref 2>/dev/null`;
  chomp $out;
  return $out;
}

# Store an exact byte payload in a ref -- the only way to plant something the
# current code would never produce. write_ref encodes its argument as UTF-8, so
# it is handed the UTF-8 decoding of the bytes we want and writes them back
# verbatim. A double-encoded document is still structurally valid UTF-8, which
# is exactly why this works (and why the corruption was invisible for so long).
sub _plant {
  my ( $git, $ref, $bytes ) = @_;
  my $chars = decode( 'UTF-8', $bytes, Encode::FB_CROAK | Encode::LEAVE_SRC );
  $git->write_ref( $ref, $chars );
  die "planted payload for $ref did not round-trip" unless _blob_matches( $git, $ref, $bytes );
  return 1;
}

# read_ref chomps one trailing newline, so compare through git itself.
sub _blob_matches {
  my ( $git, $ref, $bytes ) = @_;
  return _blob( $git->dir->stringify, $ref ) eq $bytes;
}

# Exactly what karr 0.402 wrote: Dump over octets (double encode) for the
# frontmatter, the body appended as raw octets (single encode).
sub _legacy_task_doc {
  my (%args) = @_;
  my %fm = (
    id       => $args{id},
    title    => encode_utf8( $args{title} ),
    status   => $args{status} // 'backlog',
    priority => 'medium',
    class    => 'standard',
    created  => '2026-01-01T00:00:00Z',
    updated  => '2026-01-02T03:04:05Z',
  );
  $fm{tags} = [ map { encode_utf8($_) } @{ $args{tags} } ] if $args{tags};
  my $yaml = YAML::XS::Dump( \%fm );
  $yaml =~ s/\A---\n//;
  my $doc = "---\n${yaml}---\n";
  $doc .= "\n" . encode_utf8( $args{body} ) . "\n" if defined $args{body};
  return $doc;
}

sub _legacy_config_doc {
  my ($name) = @_;
  return YAML::XS::Dump( { version => 1, board => { name => encode_utf8($name) } } );
}

sub _legacy_log_doc {
  my ($detail) = @_;
  return encode_json(
    { ts => '2026-01-01T00:00:00Z', agent => 'legacy', action => 'edit', detail => encode_utf8($detail) } );
}

# A board exactly as 0.402 left it: no refs/karr/meta/encoding, one non-ASCII
# task, one pure-ASCII task, a non-ASCII config and a non-ASCII log entry.
sub _legacy_board {
  my $repo = _init_repo();
  my $git  = App::karr::Git->new( dir => $repo );
  _plant( $git, 'refs/karr/config', _legacy_config_doc($NAME) );
  $git->write_ref( 'refs/karr/meta/next-id', "3\n" );
  _plant( $git, 'refs/karr/tasks/1/data',
    _legacy_task_doc( id => 1, title => $TITLE, body => $BODY, tags => [$TAG] ) );
  _plant( $git, 'refs/karr/tasks/2/data',
    _legacy_task_doc( id => 2, title => 'Pure ascii task', body => 'plain body' ) );
  _plant( $git, 'refs/karr/log/agent/legacy', _legacy_log_doc("blocked on \x{fc}bergang") );
  return ( $repo, $git );
}

# A card in a file view, written the way any correct tool writes one: singly
# encoded UTF-8 octets on disk. This is what import reads back into refs.
sub _write_view_card {
  my ( $repo, $id, $title, $body ) = @_;
  mkdir "$repo/tasks" unless -d "$repo/tasks";
  my $doc = <<"MD";
---
id: $id
title: $title
status: backlog
priority: medium
class: standard
created: 2026-01-01T00:00:00Z
updated: 2026-01-01T00:00:00Z
---

$body
MD
  open my $fh, '>', "$repo/tasks/$id-card.md" or die "open: $!";
  binmode $fh;
  print {$fh} encode_utf8($doc);
  close $fh;
  return 1;
}

subtest 'the legacy fixture really is double-encoded' => sub {
  my ( $repo, $git ) = _legacy_board();

  my $blob = _blob( $repo, 'refs/karr/tasks/1/data' );
  is( index( $blob, encode_utf8($TITLE) ), -1,
    'the title is not in the ref as singly-encoded UTF-8' );
  ok( index( $blob, encode_utf8($BODY) ) >= 0,
    'but the body is -- bodies never went through Dump' );

  ok( !$git->ref_exists('refs/karr/meta/encoding'), 'and there is no encoding marker' );
  is( $git->board_encoding_version, 1, 'so the board reads as encoding version 1' );
  ok( $git->board_is_legacy_encoded, 'and is treated as legacy' );
};

subtest 'a legacy board still reads correctly before any migration' => sub {
  my ( $repo, $git ) = _legacy_board();

  my $task = $git->load_task_ref(1);
  is( $task->title, $TITLE, 'title is repaired on read' );
  is( $task->body,  $BODY,  'body is passed through untouched (it was never broken)' );
  is_deeply( $task->tags, [$TAG], 'tags are repaired on read' );

  is( $git->read_config_ref->{board}{name}, $NAME, 'config is repaired on read' );

  my $show = _run_karr( $repo, 'show', '1', '--json' );
  is( $show->{exit}, 0, 'show --json exits 0' ) or diag $show->{stderr};
  my $data = decode_json( $show->{stdout} );
  is( $data->{title}, $TITLE, 'and --json hands out the right characters' );
  is( $data->{body},  $BODY,  'body too' );

  my $log = _run_karr( $repo, 'log', '--json' );
  is( $log->{exit}, 0, 'log --json exits 0' );
  is( decode_json( $log->{stdout} )->[0]{detail}, "blocked on \x{fc}bergang",
    'log entries are repaired on read as well' );
};

subtest 'karr repair reports before it writes' => sub {
  my ( $repo, $git ) = _legacy_board();
  my %before = map { $_ => _oid( $repo, $_ ) } $git->list_refs('refs/karr/');

  my $rv = _run_karr( $repo, 'repair' );
  is( $rv->{exit}, 0, 'the dry run exits 0' ) or diag $rv->{stderr};
  like( $rv->{stdout}, qr/Would repair 3 ref\(s\)/, 'it names how many refs it would touch' );
  like( $rv->{stdout}, qr{refs/karr/config},            'the config ref is listed' );
  like( $rv->{stdout}, qr{refs/karr/tasks/1/data},      'the non-ASCII task is listed' );
  like( $rv->{stdout}, qr{refs/karr/log/agent/legacy},  'the log ref is listed' );
  unlike( $rv->{stdout}, qr{refs/karr/tasks/2/data},    'the ASCII task is not' );
  like( $rv->{stdout}, qr/--yes/, 'and it says how to apply' );

  my %after = map { $_ => _oid( $repo, $_ ) } $git->list_refs('refs/karr/');
  is_deeply( \%after, \%before, 'a dry run changes nothing at all' );
};

subtest 'karr repair --yes migrates the board and leaves ASCII alone' => sub {
  my ( $repo, $git ) = _legacy_board();
  my $ascii_before = _oid( $repo, 'refs/karr/tasks/2/data' );
  my $updated_before = $git->load_task_ref(1)->updated;

  my $rv = _run_karr( $repo, 'repair', '--yes' );
  is( $rv->{exit}, 0, 'repair --yes exits 0' ) or diag $rv->{stderr};
  like( $rv->{stdout}, qr/Repaired 3 ref\(s\)/, 'it reports what it did' );

  is( _oid( $repo, 'refs/karr/tasks/2/data' ), $ascii_before,
    'the ASCII task ref is byte-identical -- not even re-serialized' );

  my $blob = _blob( $repo, 'refs/karr/tasks/1/data' );
  ok( index( $blob, encode_utf8($TITLE) ) >= 0, 'the repaired ref holds singly-encoded UTF-8' );
  is( index( $blob, encode_utf8( encode_utf8($TITLE) ) ), -1, 'and no trace of the double encode' );

  my $fresh = App::karr::Git->new( dir => $repo );
  is( $fresh->board_encoding_version, BOARD_ENCODING_VERSION, 'the board is stamped' );
  ok( !$fresh->board_is_legacy_encoded, 'so nothing repairs on read any more' );

  my $task = $fresh->load_task_ref(1);
  is( $task->title, $TITLE, 'the title still reads as the same characters' );
  is( $task->body,  $BODY,  'and so does the body' );
  is_deeply( $task->tags, [$TAG], 'and the tags' );
  is( $task->updated, $updated_before, 'the migration did not bump the updated timestamp' );

  is( $fresh->read_config_ref->{board}{name}, $NAME, 'the config still reads correctly' );

  my $log = _run_karr( $repo, 'log', '--json' );
  is( decode_json( $log->{stdout} )->[0]{detail}, "blocked on \x{fc}bergang",
    'and so does the log' );
};

subtest 'karr repair is idempotent' => sub {
  my ( $repo, $git ) = _legacy_board();
  is( _run_karr( $repo, 'repair', '--yes' )->{exit}, 0, 'first run migrates' );
  my %after_first = map { $_ => _oid( $repo, $_ ) } $git->list_refs('refs/karr/');

  my $second = _run_karr( $repo, 'repair', '--yes' );
  is( $second->{exit}, 0, 'second run exits 0' );
  like( $second->{stdout}, qr/already at version 2/, 'and says there is nothing to do' );

  my %after_second = map { $_ => _oid( $repo, $_ ) } $git->list_refs('refs/karr/');
  is_deeply( \%after_second, \%after_first, 'the second run changes nothing' );

  my $dry = _run_karr( $repo, 'repair' );
  is( $dry->{exit}, 0, 'a later dry run exits 0 too' );
  like( $dry->{stdout}, qr/already at version 2/, 'and reports the board as current' );
};

subtest 'a card whose only non-ASCII is in the body is not rewritten' => sub {
  # Bodies were never double-encoded -- they were appended to the document
  # verbatim, outside YAML::XS::Dump -- so such a card needs no repair at all.
  # It is also the case that is easy to get wrong: read_ref chomps a trailing
  # newline and the re-serialized document has one, so a naive comparison marks
  # every one of them as changed. On karr's own board that was 63 refs to
  # rewrite instead of 18.
  my $repo = _init_repo();
  my $git  = App::karr::Git->new( dir => $repo );
  _plant( $git, 'refs/karr/config', _legacy_config_doc('Ascii Titles') );
  $git->write_ref( 'refs/karr/meta/next-id', "2\n" );
  _plant( $git, 'refs/karr/tasks/1/data',
    _legacy_task_doc( id => 1, title => 'Ascii title', body => $BODY ) );
  my $before = _oid( $repo, 'refs/karr/tasks/1/data' );

  my $dry = _run_karr( $repo, 'repair' );
  unlike( $dry->{stdout}, qr{refs/karr/tasks/1/data},
    'the dry run does not list a body-only card' );

  is( _run_karr( $repo, 'repair', '--yes' )->{exit}, 0, 'repair --yes exits 0' );
  is( _oid( $repo, 'refs/karr/tasks/1/data' ), $before, 'and the card ref is untouched' );

  is( App::karr::Git->new( dir => $repo )->load_task_ref(1)->body, $BODY,
    'the body still reads correctly afterwards' );
};

subtest 'an all-ASCII legacy board comes out bit-identical' => sub {
  my $repo = _init_repo();
  my $git  = App::karr::Git->new( dir => $repo );
  _plant( $git, 'refs/karr/config', _legacy_config_doc('Plain Board') );
  $git->write_ref( 'refs/karr/meta/next-id', "2\n" );
  _plant( $git, 'refs/karr/tasks/1/data',
    _legacy_task_doc( id => 1, title => 'Plain task', body => 'plain body' ) );

  my %before = map { $_ => _oid( $repo, $_ ) } $git->list_refs('refs/karr/');

  my $rv = _run_karr( $repo, 'repair', '--yes' );
  is( $rv->{exit}, 0, 'repair --yes exits 0' );
  like( $rv->{stdout}, qr/No double-encoded payloads found/, 'nothing needed repairing' );

  my %after = map { $_ => _oid( $repo, $_ ) } $git->list_refs('refs/karr/');
  delete $after{'refs/karr/meta/encoding'};
  is_deeply( \%after, \%before, 'every payload ref is untouched; only the marker was added' );
  is( App::karr::Git->new( dir => $repo )->board_encoding_version, BOARD_ENCODING_VERSION,
    'and the board is stamped so it is never guessed at again' );
};

subtest 'init and import stamp only a board they create themselves' => sub {
  my $repo = _init_repo();
  is( _run_karr( $repo, 'init', '--name', 'Fresh Board' )->{exit}, 0, 'board initialized' );

  my $git = App::karr::Git->new( dir => $repo );
  is( $git->board_encoding_version, BOARD_ENCODING_VERSION, 'karr init stamps the marker' );

  my $rv = _run_karr( $repo, 'repair' );
  like( $rv->{stdout}, qr/already at version 2/, 'a fresh board needs no migration' );

  # Import's other half: on a repository with nothing under refs/karr/ it is a
  # board-birth path, and there the claim is true -- every ref the board has
  # came out of this import's character-level file reads.
  my $bootstrap = _init_repo();
  _write_view_card( $bootstrap, 1, $TITLE, $BODY );
  is( _run_karr( $bootstrap, 'import', '.', '--yes' )->{exit}, 0, 'import bootstraps a board' );

  my $born = App::karr::Git->new( dir => $bootstrap );
  is( $born->board_encoding_version, BOARD_ENCODING_VERSION,
    'and stamps the board it just created' );
  is( $born->load_task_ref(1)->title, $TITLE, 'with the card intact' );

  # But not on a board that was already there. Import replaces the task refs and
  # leaves everything else alone -- the activity log above all -- so on a 0.402
  # board the marker would declare double-encoded payloads clean and turn off
  # the read repair that is the only reason they still read right (#132).
  my ( $legacy_repo, $legacy_git ) = _legacy_board();
  is( _run_karr( $legacy_repo, 'materialize', '.' )->{exit}, 0, 'legacy board materializes' );
  is( _run_karr( $legacy_repo, 'import', '.', '--yes' )->{exit}, 0, 'and imports back' );

  my $after = App::karr::Git->new( dir => $legacy_repo );
  ok( $after->board_is_legacy_encoded,
    'import does not stamp a board it merely wrote into' );
  is( $after->load_task_ref(1)->title, $TITLE, 'the card survived the trip' );
  ok( index( _blob( $legacy_repo, 'refs/karr/tasks/1/data' ), encode_utf8($TITLE) ) >= 0,
    'and its ref is singly encoded afterwards' );
  is( decode_json( _run_karr( $legacy_repo, 'log', '--json' )->{stdout} )->[0]{detail},
    "blocked on \x{fc}bergang",
    'while the log ref import never touched still reads correctly' );

  # And the command that may stamp -- because it rewrites every ref -- still can.
  is( _run_karr( $legacy_repo, 'repair', '--yes' )->{exit}, 0, 'karr repair --yes runs' );
  my $migrated = App::karr::Git->new( dir => $legacy_repo );
  ok( !$migrated->board_is_legacy_encoded, 'and finishes the migration import left open' );
  is( $migrated->load_task_ref(1)->title, $TITLE, 'card still correct' );
  is( decode_json( _run_karr( $legacy_repo, 'log', '--json' )->{stdout} )->[0]{detail},
    "blocked on \x{fc}bergang", 'log still correct' );
};

subtest 'init on a legacy half-board does not claim its payloads are current' => sub {
  # Ticket #132. init completes a half-board -- task refs present,
  # refs/karr/config missing (#62) -- and used to stamp the encoding marker on
  # the way out regardless. On a board written by 0.402 that assertion is false:
  # the cards it adopts are double-encoded, the marker switches the read repair
  # off, and `karr repair` then calls the board up to date and declines. Nothing
  # in the refs changes, which is why this asserts on what the board *reads* as.
  my $repo = _init_repo();
  my $git  = App::karr::Git->new( dir => $repo );
  $git->write_ref( 'refs/karr/meta/next-id', "2\n" );
  _plant( $git, 'refs/karr/tasks/1/data',
    _legacy_task_doc( id => 1, title => $TITLE, body => $BODY, tags => [$TAG] ) );
  _plant( $git, 'refs/karr/log/agent/legacy', _legacy_log_doc("blocked on \x{fc}bergang") );

  ok( !$git->ref_exists('refs/karr/config'), 'setup: a half-board, no config ref' );
  is( decode_json( _run_karr( $repo, 'show', '1', '--json' )->{stdout} )->{title},
    $TITLE, 'setup: and it reads correctly before init' );

  my $init = _run_karr( $repo, 'init', '--name', 'Completed' );
  is( $init->{exit}, 0, 'init completes the half-board rather than refusing it (#62)' )
    or diag $init->{stderr};
  like( $init->{stdout}, qr/Completed a half-board/, 'and says that is what it did' );
  is( _run_karr( $repo, 'config', 'get', 'board.name' )->{stdout}, "Completed\n",
    'the config it was there to write is written' );

  my $after = App::karr::Git->new( dir => $repo );
  ok( !$after->ref_exists('refs/karr/meta/encoding'), 'no encoding marker was stamped' );
  ok( $after->board_is_legacy_encoded, 'so the board is still treated as legacy' );

  my $show = _run_karr( $repo, 'show', '1', '--json' );
  is( $show->{exit}, 0, 'show --json still exits 0' ) or diag $show->{stderr};
  my $data = decode_json( $show->{stdout} );
  is( $data->{title}, $TITLE, 'and the card reads exactly as it did before init' );
  is( $data->{body},  $BODY,  'body too' );
  is_deeply( $data->{tags}, [$TAG], 'and the tags' );
  is( decode_json( _run_karr( $repo, 'log', '--json' )->{stdout} )->[0]{detail},
    "blocked on \x{fc}bergang", 'the activity log still reads correctly as well' );

  # The recovery path stays open: repair used to answer "already at version 2".
  my $dry = _run_karr( $repo, 'repair' );
  is( $dry->{exit}, 0, 'karr repair exits 0' );
  unlike( $dry->{stdout}, qr/already at version/,
    'and does not report the board as up to date' );
  like( $dry->{stdout}, qr{refs/karr/tasks/1/data}, 'it still sees the legacy card' );
  like( $dry->{stdout}, qr{refs/karr/log/agent/legacy}, 'and the legacy log entry' );

  is( _run_karr( $repo, 'repair', '--yes' )->{exit}, 0, 'karr repair --yes runs' );
  my $migrated = App::karr::Git->new( dir => $repo );
  ok( !$migrated->board_is_legacy_encoded, 'the board is migrated and stamped' );
  is( $migrated->load_task_ref(1)->title, $TITLE, 'with the card still correct' );
};

subtest 'a stamped board is never second-guessed, even when its text looks like mojibake' => sub {
  # This is the whole reason the repair is gated on a marker instead of running
  # on every read: "\x{c3}\x{a9}" is a legitimate two-character string that also
  # happens to be the UTF-8 bytes of "\x{e9}". On a stamped board karr must
  # store and return it verbatim.
  my $repo = _init_repo();
  is( _run_karr( $repo, 'init', '--name', 'Literal Board' )->{exit}, 0, 'board initialized' );

  my $looks_broken = "caf\x{c3}\x{a9} \x{c3}\x{bc}ber";
  is( _run_karr( $repo, 'create', encode_utf8($looks_broken) )->{exit}, 0, 'task created' );

  my $git = App::karr::Git->new( dir => $repo );
  is( $git->load_task_ref(1)->title, $looks_broken,
    'the mojibake-looking title is returned exactly as it was given' );

  my $show = _run_karr( $repo, 'show', '1', '--json' );
  is( decode_json( $show->{stdout} )->{title}, $looks_broken, 'and --json agrees' );

  # And the marker is what makes that true, not luck. Drop it and the same,
  # correctly written ref is read as if it were double-encoded -- which is the
  # exact cost of the heuristic, and the reason it is gated instead of
  # permanent. (A real 0.402 board cannot hit this: everything non-ASCII it
  # wrote genuinely was double-encoded, so undoing that is always right there.)
  system( 'git', '-C', $repo, 'update-ref', '-d', 'refs/karr/meta/encoding' );
  my $unstamped = App::karr::Git->new( dir => $repo );
  ok( $unstamped->board_is_legacy_encoded, 'without the marker the board reads as legacy' );
  isnt( $unstamped->load_task_ref(1)->title, $looks_broken,
    'and the literal string is then "repaired" into something else' );

  $unstamped->write_encoding_version;
  is( App::karr::Git->new( dir => $repo )->load_task_ref(1)->title, $looks_broken,
    'putting the marker back makes it verbatim again' );
};

subtest 'repair says so when it cannot parse a ref instead of skipping quietly' => sub {
  my ( $repo, $git ) = _legacy_board();
  my $junk = "this is not a task document, \x{fc}\n";
  _plant( $git, 'refs/karr/tasks/5/data', encode_utf8($junk) );
  my $junk_oid = _oid( $repo, 'refs/karr/tasks/5/data' );

  my $rv = _run_karr( $repo, 'repair', '--yes' );
  is( $rv->{exit}, 0, 'repair still completes' );
  like( $rv->{stderr}, qr/Left 1 ref\(s\) unchanged/, 'the unparseable ref is reported' );
  like( $rv->{stderr}, qr{refs/karr/tasks/5/data},     'and named' );

  is( _oid( $repo, 'refs/karr/tasks/5/data' ), $junk_oid, 'and left exactly as it was' );
  is( App::karr::Git->new( dir => $repo )->load_task_ref(1)->title, $TITLE,
    'the refs it could parse were still repaired' );
};

subtest 'repair refuses on a repo without a board' => sub {
  my $repo = _init_repo();
  my $rv = _run_karr( $repo, 'repair' );
  isnt( $rv->{exit}, 0, 'repair on an uninitialized repo fails' );
  like( $rv->{stderr}, qr/No karr board found/, 'and says why' );
};
}

##############################################################################
# t/139-repair-started-clamp.t
{
package P_139_repair_started_clamp;

# t/139-repair-started-clamp.t - ticket #138: `karr repair` raises a `started`
# stamp that precedes its own card's `created` up to that `created`.
#
# karr wrote `started` as a bare YYYY-MM-DD date until ticket #68. A bare date
# reads as midnight UTC, so a card filed at 16:11 and picked up the same day
# carries a start earlier than its own creation -- 75 of the 116 finished cards
# on karr's own board. `karr metrics` can measure nothing from such a stamp and
# leaves those cards out of its averages entirely.
#
# What this file pins, beyond "the number goes up":
#
#   * The criterion. Only the *known* bug is migrated: a bare-date `started`
#     under a `created` in karr's own YYYY-MM-DDTHH:MM:SSZ spelling, whose
#     midnight really does precede it. A start that precedes its card while
#     carrying a time of day is a different, unknown fault, and clamping it
#     would erase the only evidence that it happened -- so it is reported and
#     left exactly as it is. Two boards would look identical afterwards
#     otherwise.
#   * The two findings stay apart. `repair` had one job before this; a board
#     can need either migration without the other, and a run that merged the
#     two reports would leave a user unable to see which one concerns them.
#     In particular an encoding-current board no longer returns early.
#   * The price is in the output, not only in the POD. A clamped card asserts
#     zero queue time and no longer records that its stamp was ever
#     day-granular; neither is readable from the data afterwards. And where
#     `completed` is itself a bare date falling before the new `started` -- 42
#     of those 75 cards -- the clamp *creates* an ordering that was not there
#     before, so it is named by the run that does it rather than discovered on
#     the next invocation.
#   * `updated` is not bumped. A migration that re-dated every card it touched
#     would destroy more history than it repaired.
use strict;
use warnings;
use Test::More;
use lib 't/lib';
use TestGit qw( require_git_c );
require_git_c();
use TestKarr qw( run_karr );
use File::Temp qw( tempdir );
use JSON::MaybeXS qw( decode_json );
use YAML::XS ();
use Encode qw( encode_utf8 decode );

use App::karr::Git;
use App::karr::Task;

# Failure diagnostics compare character strings; without this the legacy
# subtest would warn "Wide character in print" and render the mojibake and the
# repaired text identically.
binmode( Test::More->builder->$_, ':encoding(UTF-8)' )
  for qw( output failure_output todo_output );

# In-process runner (t/lib/TestKarr.pm): same ($cwd, @argv) signature and
# { exit, stdout, stderr } return as the open3 helper this file used to carry,
# dispatched through the shared App::karr::Dispatch path. KARR_TEST_SUBPROC=1
# restores the old open3 path.
sub _run_karr { return run_karr(@_) }

# A repository of its own every time, and never a remote: `repair --yes`
# rewrites refs and then pushes, and the board under test must not be able to
# reach anybody's real one.
sub _board {
  my $repo = tempdir( CLEANUP => 1 );
  system( 'git', 'init', '-q', $repo );
  system( 'git', '-C', $repo, 'config', 'user.email', 'test@example.com' );
  system( 'git', '-C', $repo, 'config', 'user.name',  'Test User' );
  my $rv = _run_karr( $repo, 'init', '--name', 'Clamp Board' );
  die "init failed: $rv->{stderr}" if $rv->{exit};
  is( scalar `git -C $repo remote 2>/dev/null`, '', 'the board under test has no remote' );
  return $repo;
}

sub _plant {
  my ( $repo, $id, %stamp ) = @_;
  my $task = App::karr::Task->new(
    id      => $id,
    title   => "card $id",
    status  => $stamp{status} // 'done',
    created => $stamp{created},
    updated => $stamp{updated} // $stamp{created},
  );
  $task->started( $stamp{started} )     if defined $stamp{started};
  $task->completed( $stamp{completed} ) if defined $stamp{completed};
  App::karr::Git->new( dir => $repo )->save_task_ref($task);
  return $task;
}

sub _card {
  my ( $repo, $id ) = @_;
  return App::karr::Git->new( dir => $repo )->load_task_ref($id);
}

sub _oids {
  my ($repo) = @_;
  my %oid;
  for my $line ( split /\n/, `git -C $repo for-each-ref --format='%(objectname) %(refname)' refs/karr/` ) {
    my ( $o, $r ) = split ' ', $line, 2;
    $oid{$r} = $o;
  }
  return \%oid;
}

# The population every criterion subtest below reasons about.
sub _mixed_board {
  my $repo = _board();
  # 1: the pre-#68 bug itself -- bare date, same day, midnight before creation.
  _plant( $repo, 1,
    created => '2026-07-02T02:03:51Z', started => '2026-07-02',
    completed => '2026-07-03T10:00:00Z' );
  # 2: bare date, but a *later* day. The start really did happen then; there is
  #    nothing wrong with it beyond its granularity, and clamping it back to
  #    creation would invent two days of work that never happened.
  _plant( $repo, 2,
    created => '2026-07-02T16:11:50Z', started => '2026-07-04',
    completed => '2026-07-05T10:00:00Z' );
  # 3: a full timestamp before creation -- not the #68 bug, cause unknown.
  _plant( $repo, 3,
    created => '2026-07-02T16:11:50Z', started => '2026-07-01T09:00:00Z',
    completed => '2026-07-05T10:00:00Z' );
  # 4: healthy.
  _plant( $repo, 4,
    created => '2026-07-02T10:00:00Z', started => '2026-07-02T11:00:00Z',
    completed => '2026-07-03T10:00:00Z' );
  # 5: never started.
  _plant( $repo, 5, created => '2026-07-02T10:00:00Z', status => 'backlog' );
  # 6: a bare date whose midnight *is* the creation instant. Nothing precedes
  #    anything here, so there is nothing to repair -- rewriting it would only
  #    change the stamp's spelling.
  _plant( $repo, 6,
    created => '2026-07-02T00:00:00Z', started => '2026-07-02',
    completed => '2026-07-03T10:00:00Z' );
  return $repo;
}

subtest 'the clamp criterion: only the pre-#68 bare-date stamp' => sub {
  my $repo = _mixed_board();

  my $rv = _run_karr( $repo, 'repair', '--yes' );
  is( $rv->{exit}, 0, 'repair --yes exits 0' ) or diag $rv->{stderr};

  is( _card( $repo, 1 )->started, '2026-07-02T02:03:51Z',
    'the bug case is raised to its own created, to the second' );

  is( _card( $repo, 2 )->started, '2026-07-04',
    'a bare date on a later day is left exactly as it was' );
  is( _card( $repo, 3 )->started, '2026-07-01T09:00:00Z',
    'a full timestamp before creation is left alone -- a different, unknown fault' );
  is( _card( $repo, 4 )->started, '2026-07-02T11:00:00Z', 'a healthy start is untouched' );
  ok( !_card( $repo, 5 )->has_started, 'a card that never started gains no start' );
  is( _card( $repo, 6 )->started, '2026-07-02',
    'a bare date equal to the creation instant precedes nothing and is not rewritten' );

  like( $rv->{stdout}, qr/Board encoding is already at version \d+; nothing to repair\./,
    'an encoding-current board is still surveyed, the encoding finding stated on its own' );
  like( $rv->{stdout}, qr/Raised 'started' to 'created' on 1 card\(s\): 1\b/,
    'and the run says it touched exactly the one card' );
};

subtest 'the unclamped start before creation is reported, not swallowed' => sub {
  my $repo = _mixed_board();
  my $rv = _run_karr( $repo, 'repair' );
  is( $rv->{exit}, 0, 'the dry run exits 0' ) or diag $rv->{stderr};
  like( $rv->{stdout}, qr/Found and NOT repaired/, 'the survey section is printed' );
  like( $rv->{stdout},
    qr/1 card\(s\) with 'started' precedes 'created' in a shape this repair does not recognise[^\n]*: 3\n/,
    'and names the card it deliberately did not clamp' );
};

subtest 'a dry run reports and writes nothing' => sub {
  my $repo   = _mixed_board();
  my $before = _oids($repo);

  my $rv = _run_karr( $repo, 'repair' );
  is( $rv->{exit}, 0, 'exits 0' ) or diag $rv->{stderr};
  like( $rv->{stdout}, qr/Would raise 'started' to 'created' on 1 card\(s\): 1\b/,
    'it says what it would do' );
  like( $rv->{stdout}, qr/^  karr repair --yes$/m, 'and how to do it (k263)' );

  is_deeply( _oids($repo), $before, 'and not one ref moved' );
  is( _card( $repo, 1 )->started, '2026-07-02', 'the stamp is still the bare date' );
};

subtest 'the clamp does not bump updated, and is idempotent' => sub {
  my $repo = _board();
  _plant( $repo, 1,
    created => '2026-07-02T02:03:51Z', updated => '2026-07-09T18:00:00Z',
    started => '2026-07-02', completed => '2026-07-03T10:00:00Z' );

  is( _run_karr( $repo, 'repair', '--yes' )->{exit}, 0, 'first run exits 0' );
  my $card = _card( $repo, 1 );
  is( $card->started, '2026-07-02T02:03:51Z', 'the stamp is clamped' );
  is( $card->updated, '2026-07-09T18:00:00Z',
    'and updated is left alone -- a migration is not an edit' );

  my $after_first = _oids($repo);
  my $second = _run_karr( $repo, 'repair', '--yes' );
  is( $second->{exit}, 0, 'a second run exits 0' );
  like( $second->{stdout},
    qr/No card carries a bare-date 'started' that precedes its own 'created'/,
    'and finds nothing left to clamp' );
  is_deeply( _oids($repo), $after_first, 'so it changes nothing at all' );
};

subtest 'both migrations run in one pass on a legacy board' => sub {
  # A 0.402 board has no refs/karr/meta/encoding, so its frontmatter is read
  # through repair_mojibake. The clamp writes the card back, and must write the
  # *repaired* document -- otherwise migrating the stamp would re-break the
  # encoding of every card it touches.
  my $repo = tempdir( CLEANUP => 1 );
  system( 'git', 'init', '-q', $repo );
  system( 'git', '-C', $repo, 'config', 'user.email', 'test@example.com' );
  system( 'git', '-C', $repo, 'config', 'user.name',  'Test User' );

  my $git = App::karr::Git->new( dir => $repo );
  $git->write_ref( 'refs/karr/config',       "version: 1\n" );
  $git->write_ref( 'refs/karr/meta/next-id', "2\n" );

  # Double-encoded UTF-8, exactly as 0.402 produced it: YAML::XS::Dump handed
  # octets and encoding them a second time. write_ref takes characters and
  # encodes once, so it is given the decoding of the bytes that must land in
  # the ref (the same trick t/71-legacy-encoding-repair.t plants with).
  my $title = "Gr\x{fc}n \x{2014} card";
  my $yaml  = YAML::XS::Dump( {
    id      => 1,
    title   => encode_utf8($title),
    status  => 'done',
    priority => 'medium',
    class   => 'standard',
    created => '2026-07-02T02:03:51Z',
    updated => '2026-07-02T02:03:51Z',
    started => '2026-07-02',
  } );
  $yaml =~ s/\A---\n//;
  $git->write_ref( 'refs/karr/tasks/1/data',
    decode( 'UTF-8', "---\n${yaml}---\n", Encode::FB_CROAK | Encode::LEAVE_SRC ) );

  ok( $git->board_is_legacy_encoded, 'setup: the board reads as legacy' );
  is( _card( $repo, 1 )->title, $title, 'setup: and its title reads correctly through the repair' );
  my $before = _card( $repo, 1 )->title;

  my $rv = _run_karr( $repo, 'repair', '--yes' );
  is( $rv->{exit}, 0, 'repair --yes exits 0' ) or diag $rv->{stderr};
  like( $rv->{stdout}, qr/Repaired 1 ref\(s\)/, 'the encoding finding is reported' );
  like( $rv->{stdout}, qr/Raised 'started' to 'created' on 1 card\(s\)/,
    'and the stamp finding separately' );

  my $fresh = App::karr::Git->new( dir => $repo );
  ok( !$fresh->board_is_legacy_encoded, 'the board is stamped as migrated' );
  my $card = $fresh->load_task_ref(1);
  is( $card->started, '2026-07-02T02:03:51Z', 'the stamp is clamped' );
  is( $card->title, $before,
    'and the title still reads as the same characters it did before the run' );
  unlike( $card->title, qr/\x{c3}/,
    'the clamp wrote the repaired document, not the double-encoded one' );
};

subtest 'the clamp names the ordering it creates, in the run that creates it' => sub {
  # `completed` was written day-granular by the same old karr and this command
  # does not touch it, so raising `started` to a `created` later that day steps
  # over it: the card's cycle time reads negative where before it was merely
  # absent. 42 of the 75 clamped cards on karr's own board are like this.
  my $repo = _board();
  _plant( $repo, 1,
    created => '2026-07-02T16:11:50Z', started => '2026-07-02',
    completed => '2026-07-02' );
  _plant( $repo, 2,
    created => '2026-07-02T02:03:51Z', started => '2026-07-02',
    completed => '2026-07-03T10:00:00Z' );

  my $dry = _run_karr( $repo, 'repair' );
  like( $dry->{stdout},
    qr/1 of them carries a bare-date 'completed' that would fall before the new 'started'/,
    'the dry run warns before anything is written' );
  like( $dry->{stdout}, qr/cycle time would read negative: 1\n/, 'and names the card' );
  like( $dry->{stdout}, qr/1 card\(s\) with 'completed' precedes 'started': 1\n/,
    'the survey counts the board as it would stand after --yes, not as it stands now' );

  my $rv = _run_karr( $repo, 'repair', '--yes' );
  like( $rv->{stdout},
    qr/1 of them carries a bare-date 'completed' that falls before the new 'started'/,
    'and the applying run states it in the indicative' );
  like( $rv->{stdout}, qr/cycle time reads negative: 1\n/, 'naming the same card' );

  is( _card( $repo, 1 )->started, '2026-07-02T16:11:50Z',
    'the card is clamped all the same -- the cost is reported, not avoided' );
};

subtest 'stamps this command does not repair are surveyed and named' => sub {
  my $repo = _board();
  # completed before created, and no start at all: nothing here is clampable.
  _plant( $repo, 1,
    created => '2026-07-02T16:11:50Z', completed => '2026-07-02' );
  # updated before created.
  _plant( $repo, 2,
    created => '2026-07-02T16:11:50Z', updated => '2026-07-01T09:00:00Z',
    status => 'backlog' );
  # A stamp shape karr cannot put in order against its own: kanban-md writes
  # RFC3339 with a local offset, and string order stops meaning time order the
  # moment two stamps sit in different zones.
  _plant( $repo, 3,
    created => '2026-07-02T18:11:03.449764553+02:00', started => '2026-07-02',
    completed => '2026-07-03T10:00:00Z' );
  # A ref that is not a card at all. A repair run must count it and carry on --
  # dying here would leave the board half-migrated.
  App::karr::Git->new( dir => $repo )->write_ref( 'refs/karr/tasks/4/data', "junk\n" );

  my $rv = _run_karr( $repo, 'repair' );
  is( $rv->{exit}, 0, 'the run completes despite the unparseable ref' ) or diag $rv->{stderr};
  like( $rv->{stdout}, qr/1 card\(s\) with 'completed' precedes 'created': 1\n/,   'completed before created' );
  like( $rv->{stdout}, qr/1 card\(s\) with 'updated' precedes 'created': 2\n/,     'updated before created' );
  like( $rv->{stdout}, qr/1 card\(s\) with a stamp in a shape karr cannot compare: 3\n/,
    'a stamp karr cannot compare' );
  like( $rv->{stdout}, qr/1 card\(s\) with a ref that does not parse as a card at all[^\n]*: 4\n/,
    'and a ref whose stamps were never examined -- not a silent "nothing found"' );

  is( _card( $repo, 3 )->started, '2026-07-02',
    'none of them is rewritten: this command clamps started only' );
};

subtest '--json keeps the two findings apart' => sub {
  my $repo = _mixed_board();

  my $dry = _run_karr( $repo, 'repair', '--json' );
  is( $dry->{exit}, 0, 'exits 0' ) or diag $dry->{stderr};
  my $data = decode_json( $dry->{stdout} );

  is_deeply( $data->{started_clamped}, [1], 'started_clamped carries the ids' );
  is( $data->{applied}, JSON::MaybeXS::false(), 'applied is false on a dry run' );
  is( $data->{up_to_date}, JSON::MaybeXS::true(),
    'up_to_date still answers for the encoding migration alone' );
  is_deeply( $data->{repaired}, [], 'which is why repaired is empty beside a non-empty clamp' );
  is_deeply( $data->{stamp_anomalies}{started_before_created_unclamped}, [3],
    'the unclamped fault is its own key' );
  is_deeply( $data->{started_clamped_over_completed}, [],
    'and nothing here steps over a completion' );

  my $applied = decode_json( _run_karr( $repo, 'repair', '--yes', '--json' )->{stdout} );
  is( $applied->{applied}, JSON::MaybeXS::true(), 'applied is true when the run wrote' );
  is_deeply( $applied->{started_clamped}, [1], 'and the same ids are reported as done' );

  my $again = decode_json( _run_karr( $repo, 'repair', '--json' )->{stdout} );
  is_deeply( $again->{started_clamped}, [], 'a later run has nothing left to clamp' );
  is_deeply( $again->{stamp_anomalies}{started_before_created_unclamped}, [3],
    'while the fault it refuses to touch is still reported every time' );
};
}

##############################################################################
# t/157-encoding-user-name.t
{
package P_157_encoding_user_name;

use strict;
use warnings;
use utf8;        # source has UTF-8 string literals, see ticket #157
use Test::More;
use lib 't/lib';
use TestGit qw( require_git_c );
use TestShell ();
require_git_c();
use TestKarr qw( run_karr );
use TestHttpStub qw( closed_port );
use File::Temp qw( tempdir );
use Path::Tiny qw( path );
use Encode qw( encode_utf8 decode FB_CROAK LEAVE_SRC );
use JSON::MaybeXS qw( decode_json );

use App::karr::Git;
use App::karr::BoardStore;
use App::karr::ActivityLog;
use App::karr::Task;
use App::karr::Cmd::Create;

# Ticket #157: _config_string returned the raw bytes libgit2 hands back,
# without the from_octets crossing every other octet edge in Git.pm has.
# A non-ASCII user.name entered the program as a byte string treated as
# characters, was JSON-encoded into the activity log, and to_octets then
# encoded those bytes a second time on the way to the ref. The task ref
# written by the same command came out correctly (because Task::to_markdown
# round-trips through YAML which goes through from_octets on the read), so
# the corruption was specific to the identity and permanent: board_is_legacy
# was false, repair_mojibake never ran, and `karr repair` answered "already at
# version 2; nothing to repair". There was no path back from inside karr.
#
# git_user_email had the same gap, and _run_git's captured stderr (used as
# the body of last_error on a CLI transport failure) was the same class of
# raw octets printed straight to a :encoding(UTF-8) handle.
#
# The fix is one line each: _config_string runs through from_octets, and
# _run_git decodes the merged stderr buffer before it leaves.

# Wide character in print would noise the diagnostics on an encoding test, so
# pin the UTF-8 layer here too.
binmode( Test::More->builder->$_, ':encoding(UTF-8)' )
  for qw( output failure_output todo_output );

my $NAME = "Ünicode Tester";   # U+00DC; octet-sequence c3 9c
my $EMAIL = 'tëst@example.com';  # contains U+00EB
my $RAW_NAME_OCTETS  = encode_utf8($NAME);
my $RAW_EMAIL_OCTETS = encode_utf8($EMAIL);

# In-process runner (t/lib/TestKarr.pm): same ($cwd, @argv) signature and
# { exit, stdout, stderr } return as the open3 helper this file used to carry,
# dispatched through the shared App::karr::Dispatch path. KARR_TEST_SUBPROC=1
# restores the old open3 path.
sub _run_karr { return run_karr(@_) }

sub _init_repo {
    my $repo = tempdir( CLEANUP => 1 );
    system( 'git', 'init', '-q', $repo ) == 0 or BAIL_OUT('git init failed');
    # `git config` itself takes the value as bytes, so the libgit2 read above
    # gets exactly the UTF-8 octets we want to spot on the way back.
    if ( $^O eq 'MSWin32' ) {
        # There the octets would reach git through the ANSI code page and be
        # stored as something else; write them into the config file as they
        # are (k328).
        open my $fh, '>>', "$repo/.git/config" or BAIL_OUT("git config: $!");
        binmode $fh;
        print {$fh} "[user]
	email = $RAW_EMAIL_OCTETS
	name = $RAW_NAME_OCTETS
";
        close $fh or BAIL_OUT("git config: $!");
        return $repo;
    }
    system( 'git', '-C', $repo, 'config', 'user.email', $RAW_EMAIL_OCTETS ) == 0 or BAIL_OUT('git config failed');
    system( 'git', '-C', $repo, 'config', 'user.name',  $RAW_NAME_OCTETS )  == 0 or BAIL_OUT('git config failed');
    return $repo;
}

# Read the raw bytes git stores for one ref, untouched by karr's layer.
sub _blob {
    my ( $repo, $ref ) = @_;
    return TestShell::capture_raw( 'git', '-C', $repo, 'cat-file', '-p', "$ref:data" );
}

# "Encoded exactly once" as an assertion: the UTF-8 octets are present, the
# double-encode is not, and the whole payload is valid UTF-8.
sub is_single_utf8 {
    my ( $bytes, $text, $name ) = @_;
    my $ok = 1;
    $ok &&= ok( index( $bytes, encode_utf8($text) ) >= 0, "$name: present as UTF-8 octets" );
    $ok &&= is( index( $bytes, encode_utf8( encode_utf8($text) ) ), -1, "$name: not double-encoded" );
    $ok &&= ok( defined eval { decode( 'UTF-8', $bytes, FB_CROAK | LEAVE_SRC ) },
        "$name: payload is valid UTF-8" );
    diag( "offending bytes: " . unpack( 'H*', $bytes ) ) unless $ok;
    return $ok;
}

subtest 'git_user_name returns decoded characters, not raw octets' => sub {
    my $repo = _init_repo();
    my $git  = App::karr::Git->new( dir => $repo );

    is( $git->git_user_name,  $NAME,
        'git_user_name returns the characters, not the UTF-8 octets' );
    ok( utf8::is_utf8( $git->git_user_name ),
        '...and the string is flagged as characters' );

    is( $git->git_user_email, $EMAIL,
        'git_user_email returns the characters' );
    is( $git->git_user_identity, "$NAME <$EMAIL>",
        'git_user_identity combines both halves as characters' );
};

subtest 'the activity log stores the identity as singly-encoded UTF-8' => sub {
    # The reproduction in ticket #157: a non-ASCII user.name written to the
    # log ref came out as the mojibake of the correct text, because the value
    # went into json_encode as bytes, was treated as characters, and to_octets
    # encoded those bytes a second time on the way to the ref.
    my $repo = _init_repo();
    is( _run_karr( $repo, 'init', '--name', 'Identity Board' )->{exit}, 0, 'board initialized' );

    my $git = App::karr::Git->new( dir => $repo );
    my $store = App::karr::BoardStore->new( git => $git );
    $git->write_ref( 'refs/karr/meta/next-id', "1\n" );

    my $cmd = App::karr::Cmd::Create->new( store => $store );
    my $err = do {
        local $@;
        eval {
            local *STDOUT;
            open STDOUT, '>', \my $null or die $!;
            $cmd->execute( ['task one'], [] );
        };
        $@;
    };
    is( $err, '', 'create executes cleanly' ) or diag("died with: $err");

    # ls the log ref, not the config.ref content (which is metadata).
    my $git_log = `git -C $repo for-each-ref --format='%(refname)' refs/karr/log/`;
    my ($log_ref) = split /\n/, $git_log;
    ok( $log_ref, 'a log ref was written' );

    my $raw = _blob( $repo, $log_ref );
    is_single_utf8( $raw, $NAME, 'log ref name field' );

    # The email is part of the log ref path (percent-encoded in the ref name),
    # not the JSON payload. The log entry's only identity field is the agent
    # name, so this is the right place to look.

    # And the characters read back through the normal activity log path.
    my $log = App::karr::ActivityLog->new( git => $git );
    my @entries = $log->entries;
    is( scalar @entries, 1, 'one entry was logged' );
    is( $entries[0]{agent}, $NAME, 'the entry records the characters, not bytes' );
};

subtest 'show --json reports the identity as characters' => sub {
    # The other side of the bug: the same bytes that corrupted the log ref
    # could have shown up in the task ref via Task::to_json_hash had the
    # frontmatter taken them. The task itself doesn't carry an agent field,
    # so the test here is "the JSON round-trips as valid UTF-8 with no
    # double-encoded bytes sneaking in via the title" -- which is also where
    # the bytes from user.name would have shown up if the encoding pipeline
    # had leaked.
    my $repo = _init_repo();
    is( _run_karr( $repo, 'init', '--name', 'JSON Board' )->{exit}, 0, 'board initialized' );
    is( _run_karr( $repo, 'create', 'first task' )->{exit}, 0, 'task created' );

    my $json = _run_karr( $repo, 'show', '1', '--json' );
    is( $json->{exit}, 0, 'show --json exits 0' );
    ok( defined eval { decode( 'UTF-8', $json->{stdout}, FB_CROAK | LEAVE_SRC ) },
        'show --json stdout is valid UTF-8' );
    ok( index( $json->{stdout}, encode_utf8( encode_utf8("Ü") ) ) == -1,
        'show --json stdout does not double-encode the agent' );

    my $data = decode_json( $json->{stdout} );
    is( $data->{title}, 'first task', '...and parses back to the right task' );
};

subtest 'karr log renders the identity correctly' => sub {
    my $repo = _init_repo();
    is( _run_karr( $repo, 'init', '--name', 'Log Board' )->{exit}, 0, 'board initialized' );
    is( _run_karr( $repo, 'create', 'first task' )->{exit}, 0, 'task created' );

    my $log = _run_karr( $repo, 'log' );
    is( $log->{exit}, 0, 'log exits 0' );
    is_single_utf8( $log->{stdout}, $NAME, 'log stdout name field' );
    # The handle was binned without an encoding layer, so the captured stdout
    # is bytes, not characters. The regex pattern has to be the same kind of
    # string -- $NAME is a char string under `use utf8`, but the bytes karr
    # wrote are the UTF-8 encoding of it, which is what we want to match.
    like( $log->{stdout}, qr/\Q$RAW_NAME_OCTETS\E/,
        'the right characters appear in the log' );
    unlike( $log->{stdout}, qr/\xc3\x83\xc2\x9c/,
        '...and the mojibake of them does not' );
};

subtest 'CLI transport stderr lands on the :encoding(UTF-8) handle, not as raw octets' => sub {
    # The other gap called out in the ticket: _run_git captured stderr into
    # result.err as raw bytes, _cli_transport used that as the message body,
    # and the message reached the user through the :encoding(UTF-8) layer App::
    # karr::Encoding::enable_std_utf8 put on STDERR. The bytes that came back
    # through the transport from a non-ASCII command were then encoded a
    # second time on their way out -- a third path to the same mojibake.
    subtest 'a CLI transport failure message is round-trippable UTF-8' => sub {
        # Easiest seam: a push to a remote that does not exist. The fallback
        # path runs the system git; if it ever does, the stderr it returns
        # has to round-trip cleanly through the encoding layer.
        my $repo = _init_repo();
        is( _run_karr( $repo, 'init', '--name', 'STDERR Board' )->{exit}, 0, 'board initialized' );

        # Point origin at a URL whose hostname part contains non-ASCII. The
        # git CLI's own error message will include the URL verbatim, so the
        # reported text now has to round-trip through the encoding boundary.
        # A closed local port: no name lookup in an offline suite (k402).
        my $port = closed_port() or plan skip_all => 'no local port';
        my $url = encode_utf8("http://127.0.0.1:$port/üd/nowhere.git");
        system( 'git', '-C', $repo, 'remote', 'add', 'origin', $url ) == 0
            or BAIL_OUT('remote add failed');

        my $rv = _run_karr( $repo, 'sync', '--push' );
        isnt( $rv->{exit}, 0, 'sync --push fails without a real remote' );

        # Whatever the message says, it has to be valid UTF-8 and not a
        # double-encode. The actual text content depends on the system git
        # and on the network, so we assert on the bytes, not the prose.
        for my $text ( $rv->{stdout}, $rv->{stderr} ) {
            next unless length $text;
            ok( defined eval { decode( 'UTF-8', $text, FB_CROAK | LEAVE_SRC ) },
                'a CLI transport failure message is valid UTF-8' );
        }
    };
};

subtest '_config_string still returns the empty string for missing keys' => sub {
    # The contract _config_string answers is "empty string, never undef". A
    # from_octets('') round-trip is fine, but a from_octets(undef) is not what
    # the caller pattern expects.
    my $repo = _init_repo();
    my $git  = App::karr::Git->new( dir => $repo );
    is( $git->_config_string('nonexistent.key'), '',
        'an unset config value reads back as the empty string' );
};
}

done_testing;
