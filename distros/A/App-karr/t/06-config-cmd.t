#!/usr/bin/env perl
# `karr config` and the board settings behind it: the file round trip, `get
# --json` wrapping (k131), falsy values in `show` (k255), disable/enable (k32)
# and options before the action (k17). Each was a file of its own (k402).
use strict;
use warnings;
use Test::More;
use lib 't/lib';
use TestGit ();    # each git part skips itself; the rest runs without git

#### from t/06-config-cmd.t ####
{
  package T06;
  use Test::More;

use File::Temp qw( tempdir );
use Path::Tiny;
use YAML::XS qw( DumpFile );

use App::karr::Config;

# The file round trip of App::karr::Config, and the only test of Config->save.
# `config show|get|set` through the command is the k255 part below.
subtest 'config values survive save and reload' => sub {
  my $dir = tempdir(CLEANUP => 1);
  my $file = path($dir)->child('config.yml');
  DumpFile($file->stringify, App::karr::Config->default_config);

  my $config = App::karr::Config->new(file => $file);
  is $config->data->{board}{name}, 'Kanban Board', 'default board name';
  is $config->claim_timeout, '1h', 'default timeout';

  $config->data->{board}{name} = 'My Board';
  $config->data->{claim_timeout} = '30m';
  $config->save;

  my $config2 = App::karr::Config->new(file => $file);
  is $config2->data->{board}{name}, 'My Board', 'name persisted';
  is $config2->claim_timeout, '30m', 'timeout updated';
};
}

#### from t/138-config-get-json-wrapping.t ####
SKIP: {
  Test::More::skip( 'git older than 2.4', 1 ) unless TestGit::git_at_least( 2, 4 );
  package T138;
  use Test::More;

use TestKarr qw( run_karr );
use File::Temp qw( tempdir );
use JSON::MaybeXS qw( decode_json );

# Ticket #131: `karr config get KEY --json` wrapped a scalar in its key and
# handed a list or mapping over bare:
#
#     karr config get claim_timeout --json  -> {"claim_timeout":"1h"}
#     karr config get board --json          -> {"name":"App::karr"}
#     karr config get statuses --json       -> ["backlog", ...]
#
# The middle line is the whole problem: it is byte-identical to the wrapped
# form of a scalar key called `name`, and nothing in the payload says which of
# the two it is. A consumer that reads $data->{board} gets undef from a board
# answer and a value from a mapping that happens to have a `board` member, with
# no way to tell the shapes apart.
#
# This is a deliberate break of a machine-readable interface, decided rather
# than fixed: `get` now always wraps, so the key asked for is always in the
# payload and the answer is a one-key subset of the `config show --json`
# object. Consumers reading the bare list or mapping must index the key first.
#
# RED before the change: every "wrapped" assertion below on a ref-valued key
# failed (the payload was the bare array/hash); the scalar ones were already
# green and are pinned here as the half of the contract that did not move.
#
# Driven through the real binary -- the shape is what a caller piping `karr
# config get --json` into a JSON parser sees, and only a subprocess produces
# that.

# In-process runner (t/lib/TestKarr.pm): same ($cwd, @argv) signature and
# { exit, stdout, stderr } return as the open3 helper this file used to carry,
# dispatched through the shared App::karr::Dispatch path. KARR_TEST_SUBPROC=1
# restores the old open3 path.
sub _run_karr { return run_karr(@_) }

# A throwaway board, never the developer's own.
sub _fresh_board_repo {
    my $repo = tempdir( CLEANUP => 1 );
    system( 'git', 'init', '-q', $repo ) == 0 or die 'git init';
    system( 'git', '-C', $repo, 'config', 'user.email', 'test@example.com' ) == 0
        or die 'git config';
    system( 'git', '-C', $repo, 'config', 'user.name', 'Test User' ) == 0
        or die 'git config';
    is( _run_karr( $repo, 'init', '--name', 'Wrapping Board' )->{exit},
        0, 'setup: karr init exits 0' );
    return $repo;
}

# One board for the block (k402): the refused and reading calls leave it as it is.
my $SHARED_REPO;
sub _board_repo {
    return $SHARED_REPO //= _fresh_board_repo(@_);
}

sub _json_of {
    my ( $repo, @argv ) = @_;
    my $rv = _run_karr( $repo, @argv, '--json' );
    is( $rv->{exit}, 0, "@argv --json exits 0" ) or diag $rv->{stderr};
    my $data = eval { decode_json( $rv->{stdout} ) };
    ok( $data, "@argv --json is valid JSON" ) or diag "stdout: $rv->{stdout}";
    return $data;
}

subtest 'scalar value: wrapped in its key (unchanged half of the contract)' => sub {
    my $repo = _board_repo();

    is_deeply( _json_of( $repo, 'config', 'get', 'claim_timeout' ),
        { claim_timeout => '1h' }, 'a scalar is the key mapped to its value' );

    # A dotted key wraps under the dotted name it was asked for, not nested --
    # `get` echoes the key as given, so a caller can always look it up by the
    # string it passed in.
    is_deeply( _json_of( $repo, 'config', 'get', 'board.name' ),
        { 'board.name' => 'Wrapping Board' }, 'a dotted key wraps under the dotted key' );
};

subtest 'mapping value: wrapped too, so it cannot be read as a scalar answer (RED, #131)' => sub {
    my $repo = _board_repo();

    my $data = _json_of( $repo, 'config', 'get', 'board' );

    # The exact confusion the ticket names: before the break this printed
    # {"name":"Wrapping Board"}, which is what `config get name --json` would
    # legitimately look like for a scalar key called `name`.
    is_deeply( $data, { board => { name => 'Wrapping Board' } },
        'the mapping sits under the key that was asked for' );
    ok( !exists $data->{name}, 'the mapping members are not at the top level any more' );
};

subtest 'the key is in the payload whatever the value type is (#131)' => sub {
    my $repo = _board_repo();

    # The one property a consumer may rely on, stated once over all three value
    # shapes: whatever `get KEY --json` answers, it is an object whose single
    # key is KEY. That is what the bare forms made impossible.
    for my $key (qw( claim_timeout lock_timeout version tasks_dir
                     board defaults statuses classes priorities )) {
        my $rv   = _run_karr( $repo, 'config', 'get', $key, '--json' );
        my $data = eval { decode_json( $rv->{stdout} ) };
        is( ref $data, 'HASH', "get $key --json is a JSON object" )
            or next;
        is_deeply( [ keys %$data ], [$key],
            "get $key --json carries exactly the requested key" );
    }
};

subtest 'get --json is a one-key subset of show --json (#131)' => sub {
    my $repo = _board_repo();

    my $show = _json_of( $repo, 'config', 'show' );

    # The point of wrapping: the two surfaces speak one schema, so a caller can
    # switch between the whole config and a single key without reshaping.
    for my $key (qw( board statuses classes claim_timeout )) {
        is_deeply( _json_of( $repo, 'config', 'get', $key ),
            { $key => $show->{$key} },
            "get $key --json equals the $key slice of show --json" );
    }

    # `show` itself did not move: still the whole config as one object, keys at
    # the top level and not wrapped in anything.
    is( $show->{version}, 1, 'show --json still carries version at the top level' );
    is( $show->{board}{name}, 'Wrapping Board', 'and the board mapping nested under board' );

    # Bare `karr config --json` is `show`, so it must not drift either.
    is_deeply( _json_of( $repo, 'config' ), $show,
        'bare config --json is still the show payload' );
};

subtest '--defaults answers in the same wrapped shape' => sub {
    my $dir = tempdir( CLEANUP => 1 );   # no board, no repository: --defaults needs neither

    is_deeply( _json_of( $dir, 'config', 'get', 'claim_timeout', '--defaults' ),
        { claim_timeout => '1h' }, 'scalar default is wrapped' );

    my $statuses = _json_of( $dir, 'config', 'get', 'statuses', '--defaults' );
    is( ref $statuses, 'HASH', 'the defaults payload is an object' ) or return;
    is( ref $statuses->{statuses}, 'ARRAY',
        'a list default is wrapped in its key too -- --defaults is not a second schema' );
};

subtest 'an unknown key still fails, it does not answer an empty wrapper' => sub {
    my $repo = _board_repo();

    my $rv = _run_karr( $repo, 'config', 'get', 'no_such_key', '--json' );
    isnt( $rv->{exit}, 0, 'exits non-zero' );
    is( $rv->{stdout}, '', 'nothing on stdout -- no {"no_such_key":null}' );
    like( $rv->{stderr}, qr/Unknown key/, 'stderr says Unknown key' );
};
}

#### from t/255-config-show-defined-values.t ####
SKIP: {
  Test::More::skip( 'git older than 2.4', 1 ) unless TestGit::git_at_least( 2, 4 );
  package T255;
  use Test::More;

use TestKarr qw( run_karr );
use File::Temp qw( tempdir );
use JSON::MaybeXS qw( decode_json );
use Path::Tiny;

# Ticket #255: `karr config show` filtered its six optional rows by truth, so a
# key a board really set to `0` vanished from the plain-text table while the
# other two surfaces of the same command reported it:
#
#     karr config set board.name 0   -> Set board.name = 0
#     karr config show               -> no board.name row
#     karr config get board.name     -> 0
#     karr config show --json        -> {"board":{"name":"0"}, ...}
#
# Same root as #244 (truth where length/defined was meant) but a different
# site: a rendering filter, not an argument guard, and what it splits is not
# exit code 1 from 2 but `show` from `get` and `--json`.
#
# It also falsified this command's own POD, which promises that
#
#     diff <(karr config show) <(karr config show --defaults)
#
# is exactly the set of keys this board overrides. `board.description` and
# `foundation.reason` have no default row at all, so an override worth `0` fell
# out of both sides and the diff reported agreement where there was none.
#
# The fix is `defined` on all six rows -- not `defined && length`, because the
# empty string is the same disagreement with a different value: `config get`
# prints an empty line at exit 0 for it and `--json` carries "", so the table
# must carry a row too. `config set` refuses an empty argument (#243), but
# `karr import` writes one, which is the path the last subtest takes.
#
# Driven through the real binary: the bug is in the command's renderer, and an
# in-process assertion on App::karr::Config would have stayed green throughout.

# In-process runner (t/lib/TestKarr.pm): same ($cwd, @argv) signature and
# { exit, stdout, stderr } return as the open3 helper this file used to carry,
# dispatched through the shared App::karr::Dispatch path. KARR_TEST_SUBPROC=1
# restores the old open3 path.
sub _run_karr { return run_karr(@_) }

# A throwaway board, never the developer's own.
sub _fresh_board_repo {
    my $repo = tempdir( CLEANUP => 1 );
    system( 'git', 'init', '-q', $repo ) == 0 or die 'git init';
    system( 'git', '-C', $repo, 'config', 'user.email', 'test@example.com' ) == 0
        or die 'git config';
    system( 'git', '-C', $repo, 'config', 'user.name', 'Test User' ) == 0
        or die 'git config';
    is( _run_karr( $repo, 'init', '--name', 'Zero Board' )->{exit},
        0, 'setup: karr init exits 0' );
    return $repo;
}

# One board for the block (k402): the refused and reading calls leave it as it is.
my $SHARED_REPO;
sub _board_repo {
    return $SHARED_REPO //= _fresh_board_repo(@_);
}

# One row of `config show` as key => rendered value, trailing padding removed.
sub _rows {
    my ($text) = @_;
    my %row;
    for my $line ( split /\n/, $text ) {
        next unless $line =~ /\A(\S+)\s*(.*?)\s*\z/;
        $row{$1} = $2;
    }
    return \%row;
}

sub _has_row {
    my ($text, $key) = @_;
    return scalar grep { /\A\Q$key\E(?:\s|\z)/ } split /\n/, $text;
}

# One board (k402), so the order matters: "never set" first, the diff before
# foundation.enabled is overridden too, the import last.
subtest 'a key the board never set stays out of all three (#255 is not "always print")' => sub {
    my $repo = _board_repo();

    my $show = _run_karr( $repo, 'config', 'show' );
    ok( !_has_row( $show->{stdout}, 'board.description' ),
        'no board.description row on a board that never set one' )
        or diag $show->{stdout};
    ok( !_has_row( $show->{stdout}, 'foundation.reason' ),
        'no foundation.reason row either' );

    my $get = _run_karr( $repo, 'config', 'get', 'board.description' );
    is( $get->{exit}, 1, 'config get board.description exits 1' );
    like( $get->{stderr}, qr/Unknown key/, 'and says the key is unknown' );

    my $data = decode_json( _run_karr( $repo, 'config', 'show', '--json' )->{stdout} );
    ok( !exists $data->{board}{description}, '--json has no description member' );

    # The --defaults side renders through the same filter, so it must not have
    # grown rows either.
    my $defaults = _run_karr( $repo, 'config', 'show', '--defaults' );
    ok( !_has_row( $defaults->{stdout}, 'board.description' ),
        'config show --defaults still lists no board.description' );
    ok( !_has_row( $defaults->{stdout}, 'foundation.reason' ),
        'config show --defaults still lists no foundation.reason' );
};

subtest 'a board.name of 0 reads the same through show, get and --json (RED, #255)' => sub {
    my $repo = _board_repo();

    my $set = _run_karr( $repo, 'config', 'set', 'board.name', '0' );
    is( $set->{exit}, 0, 'config set board.name 0 exits 0' ) or diag $set->{stderr};

    my $show = _run_karr( $repo, 'config', 'show' );
    is( $show->{exit}, 0, 'config show exits 0' ) or diag $show->{stderr};
    ok( _has_row( $show->{stdout}, 'board.name' ),
        'config show keeps the board.name row for a value of 0' )
        or diag $show->{stdout};
    is( _rows( $show->{stdout} )->{'board.name'}, '0',
        'and renders it as 0' );

    my $get = _run_karr( $repo, 'config', 'get', 'board.name' );
    is( $get->{exit},   0,     'config get board.name exits 0' );
    is( $get->{stdout}, "0\n", 'config get board.name answers 0' );

    my $json = _run_karr( $repo, 'config', 'show', '--json' );
    is( $json->{exit}, 0, 'config show --json exits 0' ) or diag $json->{stderr};
    my $data = decode_json( $json->{stdout} );
    is( $data->{board}{name}, '0', 'config show --json carries board.name 0' );

    # The point of the ticket: not that any one of the three is right, but that
    # they agree. The table row, the bare `get` line and the JSON member are one
    # value read three ways.
    is( _rows( $show->{stdout} )->{'board.name'},
        $data->{board}{name},
        'show and --json agree about board.name' );
    is( _rows( $show->{stdout} )->{'board.name'},
        do { my $t = $get->{stdout}; chomp $t; $t },
        'show and get agree about board.name' );
};

subtest 'the POD diff promise: an override of 0 appears in the diff (#255)' => sub {
    my $repo = _board_repo();

    is( _run_karr( $repo, 'config', 'set', 'board.name', '0' )->{exit}, 0, 'set board.name 0' );
    is( _run_karr( $repo, 'config', 'set', 'foundation.reason', '0' )->{exit},
        0, 'set foundation.reason 0' );

    my $board    = _run_karr( $repo, 'config', 'show' );
    my $defaults = _run_karr( $repo, 'config', 'show', '--defaults' );
    is( $board->{exit},    0, 'config show exits 0' );
    is( $defaults->{exit}, 0, 'config show --defaults exits 0' );

    # What `diff <(karr config show) <(karr config show --defaults)` prints on
    # the `<` side: the lines this board has and the defaults do not.
    my %default_line = map { $_ => 1 } split /\n/, $defaults->{stdout};
    my @only_here = grep { !$default_line{$_} } split /\n/, $board->{stdout};

    ok( ( grep { /\Aboard\.name\s/ } @only_here ),
        'board.name = 0 is in the diff -- the default is "Kanban Board"' )
        or diag join "\n", @only_here;
    ok( ( grep { /\Afoundation\.reason\s/ } @only_here ),
        'foundation.reason = 0 is in the diff -- the defaults have no such key' )
        or diag join "\n", @only_here;

    # Every line the diff reports really is an overridden key, and nothing else
    # drifted into it.
    my %overridden = map { /\A(\S+)/ ? ( $1 => 1 ) : () } @only_here;
    is_deeply( [ sort keys %overridden ],
        [ sort qw( board.name foundation.reason ) ],
        'the diff is exactly the two keys this board overrides' );
};

subtest 'foundation.reason of 0 shows up too -- and beside foundation.enabled' => sub {
    my $repo = _board_repo();

    is( _run_karr( $repo, 'config', 'set', 'foundation.reason', '0' )->{exit},
        0, 'config set foundation.reason 0 exits 0' );

    my $show = _run_karr( $repo, 'config', 'show' );
    my $rows = _rows( $show->{stdout} );
    is( $rows->{'foundation.reason'}, '0', 'foundation.reason row says 0' )
        or diag $show->{stdout};

    # foundation.enabled has always printed a bare 0 -- it goes through
    # $c->foundation_enabled with no filter in front of it. That is the proof
    # that a zero row was never a problem for this output, only for the six
    # rows that were filtered.
    is( _run_karr( $repo, 'config', 'set', 'foundation.enabled', 'false' )->{exit},
        0, 'config set foundation.enabled false exits 0' );
    is( _rows( _run_karr( $repo, 'config', 'show' )->{stdout} )->{'foundation.enabled'},
        '0', 'foundation.enabled prints 0 unfiltered, as it always did' );

    my $get = _run_karr( $repo, 'config', 'get', 'foundation.reason' );
    is( $get->{stdout}, "0\n", 'config get foundation.reason answers 0' );
    my $data = decode_json( _run_karr( $repo, 'config', 'show', '--json' )->{stdout} );
    is( $data->{foundation}{reason}, '0', '--json carries foundation.reason 0' );
};

subtest 'an empty board.description is present in all three, blank in the table' => sub {
    my $repo = _board_repo();

    # `config set` refuses an empty argument (#243), so the only ways to a
    # defined-but-empty value are `karr import` and a hand-edited config.yml.
    # This is the import path, with one card so the import is not an emptying.
    is( _run_karr( $repo, 'create', 'seed card' )->{exit}, 0, 'setup: one card exists' );
    is( _run_karr( $repo, 'materialize', '.' )->{exit}, 0, 'setup: materialize' );

    my $cfg = path( $repo, 'config.yml' );
    ok( $cfg->is_file, 'setup: materialized config.yml' ) or return;
    my $yaml = $cfg->slurp_utf8;
    $yaml =~ s/^board:\n/board:\n  description: ''\n/m
        or do { fail 'setup: could not patch config.yml'; return };
    $cfg->spew_utf8($yaml);

    my $import = _run_karr( $repo, 'import', '.', '--yes' );
    is( $import->{exit}, 0, 'setup: import --yes exits 0' ) or diag $import->{stderr};

    my $show = _run_karr( $repo, 'config', 'show' );
    ok( _has_row( $show->{stdout}, 'board.description' ),
        'config show has a board.description row for an empty value' )
        or diag $show->{stdout};
    is( _rows( $show->{stdout} )->{'board.description'}, '',
        'and its right-hand side is blank' );

    my $get = _run_karr( $repo, 'config', 'get', 'board.description' );
    is( $get->{exit},   0,    'config get board.description exits 0, not "Unknown key"' );
    is( $get->{stdout}, "\n", 'and prints an empty line -- the same nothing' );

    my $data = decode_json( _run_karr( $repo, 'config', 'show', '--json' )->{stdout} );
    ok( exists $data->{board}{description}, '--json carries the description member' );
    is( $data->{board}{description}, '', 'as the empty string' );
};
}

#### from t/64-disable-enable-cmd.t ####
SKIP: {
  Test::More::skip( 'git older than 2.4', 1 ) unless TestGit::git_at_least( 2, 4 );
  package T64;
  use Test::More;

use TestKarr qw( run_karr );
use File::Temp qw( tempdir );
use JSON::MaybeXS qw( decode_json );

# Ticket #32: `karr disable [--reason]` / `karr enable`, and the same state
# through `karr config get|set|show foundation.enabled|foundation.reason`.
# Driven through the real CLI binary (like t/43, t/57) against throwaway git
# repos -- never the developer's real board.

# In-process runner (t/lib/TestKarr.pm): same ($cwd, @argv) signature and
# { exit, stdout, stderr } return as the open3 helper this file used to carry,
# dispatched through the shared App::karr::Dispatch path. KARR_TEST_SUBPROC=1
# restores the old open3 path.
sub _run_karr { return run_karr(@_) }

sub _git_ok {
    my (@cmd) = @_;
    my $rc = system(@cmd);
    is( $rc, 0, "@cmd" );
}

sub _fresh_board_repo {
    my $repo = tempdir( CLEANUP => 1 );
    _git_ok( 'git', 'init', '-q', $repo );
    _git_ok( 'git', '-C', $repo, 'config', 'user.email', 'test@example.com' );
    _git_ok( 'git', '-C', $repo, 'config', 'user.name',  'Test User' );
    is( _run_karr( $repo, 'init', '--name', 'Disable Board' )->{exit},
        0, 'setup: karr init exits 0' );
    return $repo;
}

# One board for the block (k402): the refused and reading calls leave it as it is.
my $SHARED_REPO;
sub _board_repo {
    return $SHARED_REPO //= _fresh_board_repo(@_);
}

# One board (k402), so the order matters: the never-disabled cases first.
subtest 'karr config get foundation.enabled: default true on a fresh board' => sub {
    my $repo = _board_repo();
    my $rv   = _run_karr( $repo, 'config', 'get', 'foundation.enabled' );
    is( $rv->{exit}, 0, 'exit 0' ) or diag $rv->{stderr};
    like( $rv->{stdout}, qr/^1\s*$/, 'defaults to 1' );

    my $json = _run_karr( $repo, 'config', 'get', 'foundation.enabled', '--json' );
    is( $json->{exit}, 0, 'exit 0' ) or diag $json->{stderr};
    is_deeply( eval { decode_json( $json->{stdout} ) }, { 'foundation.enabled' => 1 },
        '--json payload' )
      or diag $json->{stdout};
};

subtest 'karr enable: text output and --json, harmless no-op on a never-disabled board' => sub {
    my $repo = _board_repo();
    my $rv   = _run_karr( $repo, 'enable' );
    is( $rv->{exit}, 0, 'exit 0 even though the board was already enabled' ) or diag $rv->{stderr};
    like( $rv->{stdout}, qr/Board enabled for automated agent runs/, 'confirms enable' );

    my $repo2 = _board_repo();
    my $json  = _run_karr( $repo2, 'enable', '--json' );
    is( $json->{exit}, 0, 'exit 0' ) or diag $json->{stderr};
    my $data = eval { decode_json( $json->{stdout} ) };
    is_deeply( $data, { foundation => { enabled => 1 } }, 'enable --json payload' )
      or diag $json->{stdout};
};

subtest 'karr config show: foundation.enabled always listed, foundation.reason only when set' => sub {
    my $repo = _board_repo();
    my $fresh = _run_karr( $repo, 'config', 'show' );
    is( $fresh->{exit}, 0, 'exit 0' ) or diag $fresh->{stderr};
    like( $fresh->{stdout}, qr/^foundation\.enabled\s+1\s*$/m,
        'foundation.enabled listed on a never-touched board' );
    unlike( $fresh->{stdout}, qr/^foundation\.reason/m,
        'foundation.reason not listed while unset' );

    is( _run_karr( $repo, 'disable', '--reason', 'abandoned driver' )->{exit}, 0,
        'setup: disable with a reason' );

    my $after = _run_karr( $repo, 'config', 'show' );
    is( $after->{exit}, 0, 'exit 0' ) or diag $after->{stderr};
    like( $after->{stdout}, qr/^foundation\.enabled\s+0\s*$/m, 'now shows 0' );
    like( $after->{stdout}, qr/^foundation\.reason\s+abandoned driver\s*$/m,
        'foundation.reason now listed' );
};

subtest 'karr config set foundation.enabled bogus: dies, does not silently coerce truthy' => sub {
    my $repo = _board_repo();
    is( _run_karr( $repo, 'enable' )->{exit}, 0, 'setup: board enabled' );
    my $rv   = _run_karr( $repo, 'config', 'set', 'foundation.enabled', 'bogus' );
    isnt( $rv->{exit}, 0, 'non-zero exit' );
    like( $rv->{stderr}, qr/Invalid boolean/, 'stderr explains why' );

    my $get = _run_karr( $repo, 'config', 'get', 'foundation.enabled' );
    like( $get->{stdout}, qr/^1\s*$/, 'value unchanged -- still the default' );
};

subtest "karr config set foundation.enabled false: stores 0, the real footgun case" => sub {
    my $repo = _board_repo();
    my $set  = _run_karr( $repo, 'config', 'set', 'foundation.enabled', 'false' );
    is( $set->{exit}, 0, 'exit 0' ) or diag $set->{stderr};

    my $get = _run_karr( $repo, 'config', 'get', 'foundation.enabled' );
    is( $get->{exit}, 0, 'exit 0' ) or diag $get->{stderr};
    like( $get->{stdout}, qr/^0\s*$/,
        q{stored value is the number 0, not Perl's truthy string "false"} );
};

subtest 'karr disable: text output, no reason given' => sub {
    my $repo = _board_repo();
    is( _run_karr( $repo, 'enable' )->{exit}, 0, 'setup: board enabled' );
    my $rv   = _run_karr( $repo, 'disable' );
    is( $rv->{exit}, 0, 'exit 0' ) or diag $rv->{stderr};
    like( $rv->{stdout}, qr/Board disabled for automated agent runs/,
        'confirms disable' );
    unlike( $rv->{stdout}, qr/Reason:/, 'no Reason: line when none given' );

    my $get = _run_karr( $repo, 'config', 'get', 'foundation.enabled' );
    is( $get->{exit}, 0, 'config get exits 0' );
    like( $get->{stdout}, qr/^0\s*$/, 'foundation.enabled is 0' );
};

subtest 'karr disable --json: enabled=>0, reason present only when given' => sub {
    my $repo = _board_repo();

    my $bare = _run_karr( $repo, 'disable', '--json' );
    is( $bare->{exit}, 0, 'exit 0' ) or diag $bare->{stderr};
    my $data = eval { decode_json( $bare->{stdout} ) };
    is_deeply( $data, { foundation => { enabled => 0 } } ),
      'no reason key when none was given'
      or diag $bare->{stdout};

    my $repo2  = _board_repo();
    is( _run_karr( $repo2, 'enable' )->{exit}, 0, 'setup: board enabled' );
    is( _run_karr( $repo2, 'disable' )->{exit}, 0, 'setup: disabled, no reason' );
    my $reason = _run_karr( $repo2, 'disable', '--reason', 'parked', '--json' );
    is( $reason->{exit}, 0, 'exit 0' ) or diag $reason->{stderr};
    my $data2 = eval { decode_json( $reason->{stdout} ) };
    is_deeply( $data2, { foundation => { enabled => 0, reason => 'parked' } },
        'reason key present and correct' )
      or diag $reason->{stdout};
};

subtest 'karr disable --reason: text output carries the reason' => sub {
    my $repo = _board_repo();
    my $rv   = _run_karr( $repo, 'disable', '--reason', 'abandoned driver' );
    is( $rv->{exit}, 0, 'exit 0' ) or diag $rv->{stderr};
    like( $rv->{stdout}, qr/Board disabled for automated agent runs/, 'confirms disable' );
    like( $rv->{stdout}, qr/Reason:\s+abandoned driver/, 'reason echoed' );
};

subtest 'karr disable (no --reason) after a prior disable --reason clears the stored reason' => sub {
    my $repo = _board_repo();
    is( _run_karr( $repo, 'disable', '--reason', 'first reason' )->{exit}, 0,
        'setup: disable with a reason' );

    my $get_before = _run_karr( $repo, 'config', 'get', 'foundation.reason' );
    is( $get_before->{exit}, 0, 'reason readable while set' );
    like( $get_before->{stdout}, qr/first reason/, 'reason is what we set' );

    my $rv = _run_karr( $repo, 'disable' );
    is( $rv->{exit}, 0, 'exit 0' ) or diag $rv->{stderr};
    unlike( $rv->{stdout}, qr/Reason:/, 'no Reason: line reported this time' );

    # Still disabled -- only the reason was cleared.
    my $enabled = _run_karr( $repo, 'config', 'get', 'foundation.enabled' );
    like( $enabled->{stdout}, qr/^0\s*$/, 'still disabled' );

    my $get_after = _run_karr( $repo, 'config', 'get', 'foundation.reason' );
    is( $get_after->{exit}, 1, 'foundation.reason now unresolvable -- exit 1, a runtime failure' );
    like( $get_after->{stderr}, qr/Unknown key/, 'stderr says Unknown key' );
};

subtest 'karr disable / karr enable: surplus positional is a usage error (exit 2, ADR 0002)' => sub {
    my $repo = _board_repo();

    my $d = _run_karr( $repo, 'disable', 'extra' );
    is( $d->{exit}, 2, 'karr disable extra exits 2' );
    like( $d->{stderr}, qr/unexpected extra argument/, 'stderr names the extra positional' );

    my $e = _run_karr( $repo, 'enable', 'extra' );
    is( $e->{exit}, 2, 'karr enable extra exits 2' );
    like( $e->{stderr}, qr/unexpected extra argument/, 'stderr names the extra positional' );
};
}

#### from t/49-config-skill-options-first.t ####
SKIP: {
  Test::More::skip( 'git older than 2.4', 1 ) unless TestGit::git_at_least( 2, 4 );
  package T49Config;
  use Test::More;

use TestKarr qw( run_karr );
use File::Temp qw( tempdir );
use JSON::MaybeXS qw( decode_json );

# Regression tests for karr board ticket #17.
#
# BUG: `karr config` and `karr skill` read their action/key/value straight from
#     raw argv ($args_ref->[0]/[1]/[2]). MooX::Options runs with protect_argv,
#     so an option flag keeps its original position in argv; a flag placed
#     before the action makes $args_ref->[0] the flag, not the action:
#         karr config --json show   -> "Unknown action: --json"
#         karr skill  --json check  -> "Unknown action: --json"
#     even though the action-first forms (`config show --json`) work. Same class
#     as the already-fixed #13, whose option-aware extractor now lives in
#     App::karr::Role::CliArgs.
#
# FIX: both commands read positionals through positional_args (option-aware) and
#     enforce arity via check_positional_args. Config keeps action-dependent
#     arity (show=1, get KEY=2, set KEY VALUE=3); skill takes exactly one
#     positional (the action). `skill --agent NAME check` needs the real parser
#     because --agent (format=s) swallows its value -- a naive dash-filter would
#     read the agent value as the action.
#
# These subtests drive the real bin/karr via a subprocess, so they exercise the
# actual MooX::Cmd protect_argv argv echo that causes the bug (same harness as
# the #11/#13 regressions in t/43). RED before the fix: every
# "options-first" subtest died with "Unknown action: --<flag>"; the surplus-arg
# subtests did not reject (config) / had no arity guard (skill).
#
# JSON equality is checked against the *decoded* structure, not raw bytes:
# print_json is not canonical, so two separate processes can emit the same
# config with different hash key order.

# In-process runner (t/lib/TestKarr.pm): same ($cwd, @argv) signature and
# { exit, stdout, stderr } return as the open3 helper this file used to carry,
# dispatched through the shared App::karr::Dispatch path. KARR_TEST_SUBPROC=1
# restores the old open3 path.
sub _run_karr { return run_karr(@_) }

sub _git_ok {
    my (@cmd) = @_;
    my $rc = system(@cmd);
    is( $rc, 0, "@cmd" );
}

# An isolated temp board, never the developer's real board.
sub _fresh_setup_config_repo {
    my $repo = tempdir( CLEANUP => 1 );
    _git_ok( 'git', 'init', '-q', $repo );
    _git_ok( 'git', '-C', $repo, 'config', 'user.email', 'test@example.com' );
    _git_ok( 'git', '-C', $repo, 'config', 'user.name', 'Test User' );

    my $init = _run_karr( $repo, 'init', '--name', 'Config-Options Board' );
    is( $init->{exit}, 0, 'karr init succeeds' ) or diag $init->{stderr};

    return $repo;
}

# One board for the block (k402): the refused and reading calls leave it as it is.
my $SHARED_REPO;
sub _setup_config_repo {
    return $SHARED_REPO //= _fresh_setup_config_repo(@_);
}

# ------------------------------------------------------------------ config ---

subtest 'config --json show: flag before action still runs show (RED, #17)' => sub {
    my $repo = _setup_config_repo();

    my $rv = _run_karr( $repo, 'config', '--json', 'show' );

    is( $rv->{exit}, 0, 'exit 0' ) or diag $rv->{stderr};
    unlike( $rv->{stderr}, qr/Unknown action/, 'no "Unknown action: --json" error' );

    my $data = eval { decode_json( $rv->{stdout} ) };
    ok( $data, 'stdout is valid JSON' )
        or diag "stdout: $rv->{stdout}\nstderr: $rv->{stderr}";
    is( ref $data, 'HASH', 'JSON is the whole-config object' );
    is( $data->{board}{name}, 'Config-Options Board', 'JSON carries the board name' );
};

subtest 'config --json show and config show --json behave identically (#17)' => sub {
    my $repo = _setup_config_repo();

    my $flag_first = _run_karr( $repo, 'config', '--json', 'show' );
    my $flag_last  = _run_karr( $repo, 'config', 'show', '--json' );

    is( $flag_first->{exit}, 0, 'flag-first exits 0' ) or diag $flag_first->{stderr};
    is( $flag_last->{exit},  0, 'flag-last exits 0' )  or diag $flag_last->{stderr};

    my $d1 = eval { decode_json( $flag_first->{stdout} ) };
    my $d2 = eval { decode_json( $flag_last->{stdout} ) };
    is_deeply( $d1, $d2, 'both option positions produce the same config JSON' );
};

subtest 'config --json get claim_timeout: key read from positionals, not argv[1] (RED, #17)' => sub {
    my $repo = _setup_config_repo();

    my $rv = _run_karr( $repo, 'config', '--json', 'get', 'claim_timeout' );

    is( $rv->{exit}, 0, 'exit 0' ) or diag $rv->{stderr};
    unlike( $rv->{stderr}, qr/Unknown action/, 'action parsed as get, not "--json"' );

    my $data = eval { decode_json( $rv->{stdout} ) };
    ok( $data, 'stdout is valid JSON' ) or diag "stdout: $rv->{stdout}";
    is( $data->{claim_timeout}, '1h',
        'get read the key from the real positionals even with --json first' );
};

subtest 'config get claim_timeout extra: surplus positional rejected (per-action arity) (#17)' => sub {
    my $repo = _setup_config_repo();

    my $rv = _run_karr( $repo, 'config', 'get', 'claim_timeout', 'extra' );

    isnt( $rv->{exit}, 0, 'exits non-zero' );
    like( $rv->{stderr}, qr/\bextra\b|usage/i, 'STDERR names the extra arg or the usage' );
};
}

done_testing;
