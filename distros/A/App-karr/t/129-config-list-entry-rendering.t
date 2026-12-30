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
# t/129-config-list-entry-rendering.t
{
package P_129_config_list_entry_rendering;

use strict;
use warnings;
use Test::More;
use lib 't/lib';
use TestGit qw( require_git_c );
require_git_c();
use TestKarr qw( run_karr );
use File::Temp qw( tempdir );
use JSON::MaybeXS qw( decode_json );
use App::karr::Git;

# Ticket #130: `karr config get statuses` printed
#
#     backlog, todo, HASH(0x558580cd1688), HASH(0x558582ac9348), done, archived
#
# The statuses and classes lists allow both a bare name and the mapping form
# ({ name => 'in-progress', require_claim => 1 }), and the default board uses
# both: two statuses carry require_claim, and every class is a mapping. The
# renderer joined the raw list, so every mapping came out as its address.
# `classes` was worse than `statuses` -- all four entries are mappings, so the
# answer was four addresses and no names at all. (The default classes carried
# wip_limit and bypass_column_wip when this was written; #227 removed the two
# dead keys, and the last subtest below keeps a board that still carries one.)
#
# Not cosmetic: this is the output a reader consults to learn which columns a
# board has, and two unreadable entries invite invention -- the ticket was filed
# after an agent claimed a board ran an "extended status set" with a `closed`
# status that no board in the tree configures.
#
# The fix renders an entry as its name plus its per-entry settings in
# parentheses, in `get` and in `show` alike, so the two surfaces cannot disagree
# about what the board's columns are. --json keeps carrying the entries exactly
# as configured -- it was already faithful, and is pinned here so a rendering
# fix can never be "helpfully" pushed into the machine-readable payload. That
# assurance is about the entries, not about the envelope: #131 later wrapped
# every `config get --json` answer in its key, so the expectations here are
# `{ statuses => [...] }` where they used to be a bare array. t/06-config-cmd.t owns the
# envelope.
#
# Driven through the real binary: the bug lived in the command's renderer, and
# an in-process assertion on Config->statuses (t/01, t/53 below) stayed green
# throughout -- those accessors normalize to names and are exactly what `config
# get` was not using.

# In-process runner (t/lib/TestKarr.pm): same ($cwd, @argv) signature and
# { exit, stdout, stderr } return as the open3 helper this file used to carry,
# dispatched through the shared App::karr::Dispatch path. KARR_TEST_SUBPROC=1
# restores the old open3 path.
sub _run_karr { return run_karr(@_) }

# Fresh throwaway board per subtest -- never the developer's own.
sub _build_board_repo {
    my $repo = tempdir( CLEANUP => 1 );
    system( 'git', 'init', '-q', $repo ) == 0 or die 'git init';
    system( 'git', '-C', $repo, 'config', 'user.email', 'test@example.com' ) == 0
        or die 'git config';
    system( 'git', '-C', $repo, 'config', 'user.name', 'Test User' ) == 0
        or die 'git config';
    is( _run_karr( $repo, 'init', '--name', 'Rendering Board' )->{exit},
        0, 'setup: karr init exits 0' );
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
    return $copy;
}

sub _line {
    my ($text) = @_;
    $text =~ s/\s+\z//;
    return $text;
}

subtest 'config get statuses names every column and no address (RED, #130)' => sub {
    my $repo = _board_repo();

    my $rv = _run_karr( $repo, 'config', 'get', 'statuses' );
    is( $rv->{exit}, 0, 'exit 0' ) or diag $rv->{stderr};
    unlike( $rv->{stdout}, qr/HASH\(0x/, 'no stringified hash ref' );

    is( _line( $rv->{stdout} ),
        'backlog, todo, in-progress (require_claim: 1), review (require_claim: 1), done, archived',
        'every status is named, and the two that need a claim say so' );
};

subtest 'config get classes names every class and its settings (RED, #130)' => sub {
    my $repo = _board_repo();

    my $rv = _run_karr( $repo, 'config', 'get', 'classes' );
    is( $rv->{exit}, 0, 'exit 0' ) or diag $rv->{stderr};
    unlike( $rv->{stdout}, qr/HASH\(0x/, 'no stringified hash ref' );

    # All four default classes are mappings, so before the fix this line was
    # four addresses -- the board's classes were unreadable outright. Since #227
    # a default class is a mapping carrying nothing but its name, so the settings
    # half of the rendering is pinned on the custom board further down instead.
    is( _line( $rv->{stdout} ),
        'expedite, fixed-date, standard, intangible',
        'every class is named, and a name-only mapping renders bare' );
};

subtest 'config get priorities is unchanged -- a plain list stays plain' => sub {
    my $repo = _board_repo();

    my $rv = _run_karr( $repo, 'config', 'get', 'priorities' );
    is( $rv->{exit}, 0, 'exit 0' ) or diag $rv->{stderr};
    is( _line( $rv->{stdout} ), 'low, medium, high, critical',
        'no parentheses appear where no entry has settings' );
};

subtest 'config show renders the same lists as config get (#130)' => sub {
    my $repo = _board_repo();

    my $show = _run_karr( $repo, 'config', 'show' );
    is( $show->{exit}, 0, 'exit 0' ) or diag $show->{stderr};
    unlike( $show->{stdout}, qr/HASH\(0x|ARRAY\(0x/, 'no stringified ref anywhere' );

    for my $key (qw( statuses priorities classes )) {
        my ($shown) = $show->{stdout} =~ /^\Q$key\E\s+(.*?)\s*$/m;
        my $got = _line( _run_karr( $repo, 'config', 'get', $key )->{stdout} );
        is( $shown, $got, "config show agrees with config get $key" );
    }
};

subtest '--json carries the entries as configured, not the rendering (#130)' => sub {
    my $repo = _board_repo();

    # The payload is wrapped in the requested key since #131 -- what this
    # subtest guards is the *value*: the entries as configured, never the
    # `name (setting: 1)` rendering above.
    my $statuses = _run_karr( $repo, 'config', 'get', 'statuses', '--json' );
    is( $statuses->{exit}, 0, 'exit 0' ) or diag $statuses->{stderr};
    is_deeply(
        eval { decode_json( $statuses->{stdout} ) },
        {   statuses => [
                'backlog',
                'todo',
                { name => 'in-progress', require_claim => 1 },
                { name => 'review',      require_claim => 1 },
                'done',
                'archived',
            ]
        },
        'statuses --json is the configured structure, mappings and all'
    ) or diag $statuses->{stdout};

    my $classes = _run_karr( $repo, 'config', 'get', 'classes', '--json' );
    is( $classes->{exit}, 0, 'exit 0' ) or diag $classes->{stderr};
    is_deeply(
        eval { decode_json( $classes->{stdout} ) },
        {   classes => [
                { name => 'expedite' },
                { name => 'fixed-date' },
                { name => 'standard' },
                { name => 'intangible' },
            ]
        },
        'classes --json is the configured structure, mappings and all'
    ) or diag $classes->{stdout};

    my $priorities = _run_karr( $repo, 'config', 'get', 'priorities', '--json' );
    is_deeply( eval { decode_json( $priorities->{stdout} ) },
        { priorities => [qw( low medium high critical )] },
        'priorities --json is a plain array' )
        or diag $priorities->{stdout};

    my $whole = _run_karr( $repo, 'config', 'show', '--json' );
    is( $whole->{exit}, 0, 'exit 0' ) or diag $whole->{stderr};
    my $data = eval { decode_json( $whole->{stdout} ) };
    is_deeply( $data->{statuses}[2], { name => 'in-progress', require_claim => 1 },
        'config show --json carries the same mapping' )
        or diag $whole->{stdout};
};

subtest 'a board that names its own columns renders them, not the defaults' => sub {
    my $repo = _board_repo();

    # Written straight into the config ref: karr's statuses are not settable
    # from the CLI, so a non-default list only ever arrives through import of a
    # kanban-md config -- and that is exactly the board whose column names a
    # reader cannot guess.
    ok( App::karr::Git->new( dir => $repo )->write_ref(
            'refs/karr/config',
            join( "\n",
                '---',
                'version: 1',
                'board:',
                '  name: Custom',
                'tasks_dir: tasks',
                'statuses:',
                '  - inbox',
                '  - name: doing',
                '    require_claim: 1',
                '  - shipped',
                'priorities:',
                '  - low',
                '  - high',
                'classes:',
                '  - name: rush',
                '    wip_limit: 2',
                '  - name: normal',
                '' )
        ),
        'setup: a board with its own statuses and classes'
    );

    is( _line( _run_karr( $repo, 'config', 'get', 'statuses' )->{stdout} ),
        'inbox, doing (require_claim: 1), shipped',
        q{the board's own status names, with the one that needs a claim marked} );
    is( _line( _run_karr( $repo, 'config', 'get', 'classes' )->{stdout} ),
        'rush (wip_limit: 2), normal', q{the board's own classes} );
};

subtest '#78 still holds: a broken statuses list prints nothing, not an error' => sub {
    my $repo = _board_repo();

    ok( App::karr::Git->new( dir => $repo )->write_ref(
            'refs/karr/config',
            "---\nversion: 1\nboard:\n  name: B\nstatuses: 42\n" ),
        'setup: forged a config with a scalar where the status list belongs' );

    # `config show` is how a broken board is diagnosed, so the renderer must not
    # die dereferencing the very key that is wrong -- pinned again here because
    # the fix moved show off the normalizing Config accessors onto the raw list.
    my $show = _run_karr( $repo, 'config', 'show' );
    is( $show->{exit}, 0, 'config show still exits 0' ) or diag $show->{stderr};
    unlike( $show->{stderr}, qr/ARRAY ref|strict refs/,
        'no raw Perl dereference error leaks out' );
    like( $show->{stdout}, qr/^board\.name\s+B$/m, 'and it prints what it can' );
    like( $show->{stdout}, qr/^statuses\s*$/m, 'the unusable list renders empty' );
};
}

##############################################################################
# t/227-class-wip-removed.t
{
package P_227_class_wip_removed;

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

use App::karr::Config;
use App::karr::Git;

# Regression tests for karr board ticket #227.
#
# WHAT WAS WRONG: every board karr ever created carried
#
#     classes:
#       - name: expedite
#         wip_limit: 1
#         bypass_column_wip: 1
#
# from App::karr::Config::default_config, and Config->validate checked the
# value ("class NAME wip_limit must be >= 0"). Nothing else in the tree read
# either key -- no command, no role, no mutation path. The board therefore
# advertised a live-looking limit that could never take effect, and rejected a
# value for it. The maintainer chose removal over enforcement: karr has no WIP
# limits, per-status or per-class, and now says so instead of half-modelling
# one.
#
# THE PART THAT NEEDED CARE was the boards that already carry the key -- which
# is every board initialised before this change, including karr's own. What
# the change had to guarantee, and what this file pins:
#
#   (a) the defaults no longer carry it, at the CLI surface and in --json;
#   (b) a board that carries it keeps working -- validate ignores keys it does
#       not model, so nothing that used to save starts failing, and a value the
#       old check REJECTED (wip_limit: -1) is now simply passed through;
#   (c) the key is not scrubbed: it rides along in refs/karr/config through an
#       ordinary config write, because karr does not delete what it stopped
#       reading;
#   (d) but it cannot come BACK in through a kanban-md file view -- adopting
#       another tool's default as a per-board override is the #88 failure, and
#       the class keys now get the same pruning `wip_limits` and
#       `show_duration` already get. t/387 owns the whole-config round trip;
#       what is pinned here is the direction: stored keys survive, view keys
#       are not adopted.

# In-process runner (t/lib/TestKarr.pm): same ($cwd, @argv) signature and
# { exit, stdout, stderr } return as the open3 helper this file used to carry,
# dispatched through the shared App::karr::Dispatch path. KARR_TEST_SUBPROC=1
# restores the old open3 path.
sub _run_karr { return run_karr(@_) }

# Fresh throwaway board per subtest -- never the developer's own, which is one
# of the boards carrying the removed key.
sub _build_board_repo {
    my $repo = tempdir( CLEANUP => 1 );
    system( 'git', 'init', '-q', $repo ) == 0 or die 'git init';
    system( 'git', '-C', $repo, 'config', 'user.email', 'test@example.com' ) == 0
        or die 'git config';
    system( 'git', '-C', $repo, 'config', 'user.name', 'Test User' ) == 0
        or die 'git config';
    is( _run_karr( $repo, 'init', '--name', 'WIP Board' )->{exit},
        0, 'setup: karr init exits 0' );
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

sub _overrides {
    my ($repo) = @_;
    return App::karr::Git->new( dir => $repo )->read_config_ref;
}

# A board as it looked before #227: the key sits in refs/karr/config, because
# its classes were customised (a bare default board never stored them -- they
# matched the defaults and were diffed away). `wip_limit: -1` is deliberate:
# that exact value is what the removed check refused, so a board carrying it
# proves the check is gone rather than merely relaxed.
sub _legacy_board {
    my ($repo) = @_;
    ok( App::karr::Git->new( dir => $repo )->write_ref(
            'refs/karr/config',
            join( "\n",
                '---',
                'version: 1',
                'board:',
                '  name: WIP Board',
                'tasks_dir: tasks',
                'classes:',
                '  - name: expedite',
                '    wip_limit: -1',
                '    bypass_column_wip: 1',
                '  - name: standard',
                '' )
        ),
        'setup: a board carrying the removed class keys'
    );
    return $repo;
}

subtest '(a) a new board advertises no class WIP limit' => sub {
    my $repo = _board_repo();

    my $rv = _run_karr( $repo, 'config', 'get', 'classes', '--json' );
    is( $rv->{exit}, 0, 'exit 0' ) or diag $rv->{stderr};
    is_deeply(
        eval { decode_json( $rv->{stdout} ) },
        {   classes => [
                { name => 'expedite' },
                { name => 'fixed-date' },
                { name => 'standard' },
                { name => 'intangible' },
            ]
        },
        'not one default class carries wip_limit or bypass_column_wip'
    ) or diag $rv->{stdout};

    my $show = _run_karr( $repo, 'config', 'show' );
    unlike( $show->{stdout}, qr/wip_limit|bypass_column/i,
        'and nothing in config show mentions a WIP limit' );

    # The in-process half of the same claim: whatever a caller reaches for --
    # the CLI above or the class method -- there is no WIP key left to find.
    my $defaults = App::karr::Config->default_config;
    ok( !exists $defaults->{wip_limits}, 'no per-status wip_limits either' );
    is_deeply(
        [ grep { ref $_ eq 'HASH' && ( exists $_->{wip_limit} || exists $_->{bypass_column_wip} ) }
                @{ $defaults->{classes} } ],
        [], 'default_config classes are names and nothing else' );
};

subtest '(b) validate no longer rejects a class WIP limit it cannot enforce' => sub {
    # Straight at validate, because save_config is where it bites: the old
    # check ran on the *effective* config, so a stored -1 made every later
    # config write die on a setting the board could not act on anyway.
    my $data = App::karr::Config->effective_config(
        {   board   => { name => 'Legacy' },
            classes => [
                { name => 'expedite', wip_limit => -1, bypass_column_wip => 1 },
                { name => 'standard' },
            ],
        }
    );
    ok( eval { App::karr::Config->validate($data) },
        'a class carrying wip_limit: -1 validates' )
        or diag $@;

    # The removal must loosen, never tighten: an entry that is not a mapping,
    # and a class list karr does model wrongly, are still refused.
    ok( !eval {
            App::karr::Config->validate(
                App::karr::Config->effective_config(
                    { board => { name => 'X' }, classes => [ { wip_limit => 1 } ] } ) );
        },
        'a class entry with no name is still invalid'
    );
    like( $@, qr/every class needs a name/, 'and says which check failed' );
};

subtest '(b+c) a board that carries the key keeps working, and keeps the key' => sub {
    my $repo = _legacy_board( _board_repo() );

    my $show = _run_karr( $repo, 'config', 'show' );
    is( $show->{exit}, 0, 'config show exits 0' ) or diag $show->{stderr};
    like( $show->{stdout}, qr/^classes\s+expedite \(bypass_column_wip: 1, wip_limit: -1\), standard$/m,
        'the stored keys are shown as configured, not hidden' );

    is( _run_karr( $repo, 'create', '--title', 'Legacy card', '--class', 'expedite' )->{exit},
        0, 'a card can still be created on such a board' );
    is( _run_karr( $repo, 'list' )->{exit}, 0, 'list still works' );
    is( _run_karr( $repo, 'move', '1', 'todo' )->{exit}, 0, 'a status change still works' );

    # The config write path is the one that runs validate.
    my $set = _run_karr( $repo, 'config', 'set', 'claim_timeout', '2h' );
    is( $set->{exit}, 0, 'a config write on such a board still succeeds' )
        or diag $set->{stderr};
    unlike( $set->{stderr}, qr/wip_limit/, 'no complaint about the leftover key' );

    my $after = _overrides($repo);
    is( $after->{claim_timeout}, '2h', 'the write landed' );
    is_deeply(
        $after->{classes},
        [   { name => 'expedite', wip_limit => -1, bypass_column_wip => 1 },
            { name => 'standard' },
        ],
        'and the leftover keys ride along untouched -- karr does not scrub what it stopped reading'
    ) or diag explain $after;

    # And it is still typed correctly on the way out: bypass_column_wip stays in
    # the boolean list even though karr no longer writes it, because a board that
    # carries it materializes it -- and go-yaml refuses to unmarshal `1` into a
    # Go bool, which would make the whole view unreadable to kanban-md (#60).
    is( _run_karr( $repo, 'materialize', '.' )->{exit}, 0, 'materialize exits 0' );
    my $raw = path($repo)->child('config.yml')->slurp_utf8;
    like( $raw, qr/^\s*(?:-\s*)?bypass_column_wip:\s*true\s*$/m,
        'the leftover boolean is written as a YAML boolean, not as 1' );
    like( $raw, qr/^\s*(?:-\s*)?wip_limit:\s*-1\s*$/m,
        'and the leftover number goes out as it went in' );
};

subtest '(d) a file view cannot put the key back in' => sub {
    my $repo = _board_repo();
    # Import refuses an empty file view outright, so the board needs a card
    # before the round trip can say anything about its config.
    is( _run_karr( $repo, 'create', '--title', 'A card' )->{exit}, 0, 'setup: one card' );
    my $before = _overrides($repo);

    is( _run_karr( $repo, 'materialize', '.' )->{exit}, 0, 'materialize exits 0' );
    my $config = path($repo)->child('config.yml');
    my $yaml   = $config->slurp_utf8;
    unlike( $yaml, qr/wip/, 'the view karr writes carries no WIP key of its own' );

    # What kanban-md leaves behind: it regenerates the class list from its own
    # defaults on every load, so the two keys reappear in the view even though
    # karr never wrote them.
    $yaml =~ s/^- name: expedite$/- name: expedite\n  wip_limit: 1\n  bypass_column_wip: true/m
        or die 'fixture no longer carries a bare expedite class';
    $config->spew_utf8($yaml);

    is( _run_karr( $repo, 'import', '.', '--yes' )->{exit}, 0, 'import --yes exits 0' );
    is_deeply( _overrides($repo), $before,
        "kanban-md's class WIP defaults are not adopted as a board override" )
        or diag explain _overrides($repo);
};
}

##############################################################################
# t/53-config-semantics.t
{
package P_53_config_semantics;

use strict;
use warnings;
use Test::More;
use lib 't/lib';
use TestGit qw( require_git_c );
require_git_c();
use File::Temp qw( tempdir );

use App::karr::Config;
use App::karr::Git;
use App::karr::BoardStore;

# is_terminal_status, status_requires_claim and _merge_hashes now live once in
# Config; BoardStore keeps thin delegating wrappers (ticket #26). These tests
# lock the canonical semantics and prove the wrappers cannot silently drift.
#
# Deliberate resolution recorded here: a bare-string status does NOT require a
# claim. Only statuses explicitly flagged require_claim => 1 do. This matches
# the behaviour Move.pm has always relied on via BoardStore (and the test
# MockStore double); Config's private copy previously returned the opposite for
# bare strings but had no caller, so folding it in fixes that latent divergence.

subtest 'is_terminal_status recognises done and archived only' => sub {
  ok(  App::karr::Config->is_terminal_status('done'),        'done is terminal' );
  ok(  App::karr::Config->is_terminal_status('archived'),    'archived is terminal' );
  ok( !App::karr::Config->is_terminal_status('backlog'),     'backlog is not terminal' );
  ok( !App::karr::Config->is_terminal_status('in-progress'), 'in-progress is not terminal' );
  ok( !App::karr::Config->is_terminal_status('nonsense'),    'unknown status is not terminal' );
};

subtest 'status_requires_claim: bare strings never require a claim' => sub {
  my $config = App::karr::Config->from_merged( App::karr::Config->default_config );

  is $config->status_requires_claim('backlog'),     0, 'bare backlog does not require claim';
  is $config->status_requires_claim('todo'),        0, 'bare todo does not require claim';
  is $config->status_requires_claim('in-progress'), 1, 'in-progress requires claim';
  is $config->status_requires_claim('review'),      1, 'review requires claim';
  is $config->status_requires_claim('done'),        0, 'bare done does not require claim';
  is $config->status_requires_claim('archived'),    0, 'bare archived does not require claim';
  is $config->status_requires_claim('missing'),     0, 'unknown status does not require claim';
};

subtest 'status_requires_claim honours require_claim flag on custom statuses' => sub {
  my $config = App::karr::Config->from_merged({
    statuses => [
      'open',
      { name => 'gated',        require_claim => 1 },
      { name => 'ungated' },
      { name => 'explicit-off', require_claim => 0 },
    ],
  });

  is $config->status_requires_claim('open'),         0, 'bare custom status does not require claim';
  is $config->status_requires_claim('gated'),        1, 'require_claim => 1 requires claim';
  is $config->status_requires_claim('ungated'),      0, 'hashref without require_claim does not';
  is $config->status_requires_claim('explicit-off'), 0, 'require_claim => 0 does not require claim';
};

# status_requires_claim used to walk `statuses` itself, next to status_config
# doing the same walk for no caller at all (ticket #121). It now reads
# status_config's entry, so both are pinned here: the entry each status shape
# resolves to, and the boolean derived from it. The pair matters more than
# either half -- the fold is only safe because a bare status synthesizes an
# entry with no require_claim key, which is exactly the bare-string rule this
# file records above.
subtest 'status_config resolves one status to what the board says about it' => sub {
  my $config = App::karr::Config->from_merged( App::karr::Config->default_config );

  is_deeply $config->status_config('in-progress'),
    { name => 'in-progress', require_claim => 1 },
    'mapping status comes back as configured, require_claim included';
  is_deeply $config->status_config('backlog'), { name => 'backlog' },
    'bare status is synthesized into an entry carrying only its name';
  ok !exists $config->status_config('backlog')->{require_claim},
    '...and no require_claim key, which is what makes it need no claim';
  is $config->status_config('missing'), undef, 'unknown status has no entry';

  my $custom = App::karr::Config->from_merged({
    statuses => [
      'open',
      { name => 'gated',        require_claim => 1 },
      { name => 'ungated' },
      { name => 'explicit-off', require_claim => 0 },
    ],
  });
  is_deeply $custom->status_config('open'), { name => 'open' },
    'bare custom status synthesizes an entry';
  is_deeply $custom->status_config('ungated'), { name => 'ungated' },
    'mapping without require_claim keeps its shape';
  is_deeply $custom->status_config('explicit-off'),
    { name => 'explicit-off', require_claim => 0 },
    'an explicit false is preserved in the entry, not dropped';
  is $custom->status_config('gated')->{require_claim}, 1,
    'the flag status_requires_claim reads is on the entry';
};

subtest 'status_requires_claim is status_config require_claim as a boolean' => sub {
  my $config = App::karr::Config->from_merged({
    statuses => [
      'open',
      { name => 'gated',        require_claim => 1 },
      { name => 'ungated' },
      { name => 'explicit-off', require_claim => 0 },
    ],
  });

  # Re-inlining the lookup, or reintroducing the old "a bare string requires a
  # claim" answer status_config never gave, breaks this loop.
  for my $status (qw( open gated ungated explicit-off backlog missing )) {
    my $entry = $config->status_config($status);
    is $config->status_requires_claim($status),
      ( $entry && $entry->{require_claim} ) ? 1 : 0,
      "status_requires_claim('$status') agrees with its status_config entry";
  }

  my $default = App::karr::Config->from_merged( App::karr::Config->default_config );
  for my $status ( $default->statuses, 'nonexistent' ) {
    my $entry = $default->status_config($status);
    is $default->status_requires_claim($status),
      ( $entry && $entry->{require_claim} ) ? 1 : 0,
      "default board: '$status' agrees with its status_config entry";
  }
};

subtest 'the MockStore double answers status_requires_claim like Config' => sub {
  require MockStore;

  my $ec = App::karr::Config->effective_config({
    statuses => [
      'inbox',
      { name => 'doing',   require_claim => 1 },
      { name => 'waiting' },
      'shipped',
    ],
  });
  my $mock      = MockStore->new( ec => $ec );
  my $canonical = App::karr::Config->from_merged($ec);

  for my $status (qw( inbox doing waiting shipped in-progress unknown )) {
    is $mock->status_requires_claim($status),
       $canonical->status_requires_claim($status),
       "mock: status_requires_claim('$status') matches Config";
  }
  is $mock->status_requires_claim('doing'), 1, 'mock: require_claim status needs a claim';
  is $mock->status_requires_claim('inbox'), 0, 'mock: bare status does not';
};

subtest 'BoardStore wrappers match canonical Config on the production path' => sub {
  my $repo = tempdir( CLEANUP => 1 );
  system( 'git', 'init', '-q', $repo ) == 0
    or plan skip_all => 'git init failed';

  my $git   = App::karr::Git->new( dir => $repo );
  my $store = App::karr::BoardStore->new( git => $git );

  # Absolute values through the interface Move.pm actually calls.
  is $store->status_requires_claim('backlog'),     0, 'store: bare backlog no claim';
  is $store->status_requires_claim('in-progress'), 1, 'store: in-progress needs claim';
  is $store->status_requires_claim('review'),      1, 'store: review needs claim';
  is $store->status_requires_claim('done'),        0, 'store: bare done no claim';
  ok  $store->is_terminal_status('done'),     'store: done is terminal';
  ok !$store->is_terminal_status('backlog'),  'store: backlog is not terminal';

  # The wrappers must equal the canonical Config computed from the same
  # effective config, so they cannot re-diverge.
  my $canonical = App::karr::Config->from_merged( $store->effective_config );
  for my $status (qw( backlog todo in-progress review done archived unknown )) {
    is $store->status_requires_claim($status),
       $canonical->status_requires_claim($status),
       "status_requires_claim('$status') matches Config";
    is !!$store->is_terminal_status($status),
       !!App::karr::Config->is_terminal_status($status),
       "is_terminal_status('$status') matches Config";
  }

  # load_config is the surviving _merge_hashes consumer; it must equal the
  # canonical effective_config merge now that the duplicate merger is gone.
  is_deeply
    $store->load_config,
    App::karr::Config->effective_config( $store->load_config_overrides ),
    'load_config equals Config->effective_config(overrides)';
};
}

done_testing;
