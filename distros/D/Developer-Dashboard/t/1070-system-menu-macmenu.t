use strict;
use warnings;

# t/1070-system-menu-macmenu.t
#
# Item 86 (Michael's feature): the System Menu on macOS shows ONE D2
# item in the menu bar, never one per collector. The item carries four
# live counts of the collectors that opted in, and clicking it lists
# every opted-in collector with its icon, label and status.
#
# The switch is per collector and lives in the collector's own
# indicator hash, beside its icon: "indicator": { "macmenu": true,
# "icon": "T" }. The shipped machinery (in since 6.20) reads only a
# top-level indicators array with platform booleans; no macmenu key
# exists anywhere in it, and a collector-side setting never reaches
# the menu - a collector appears only if the user ALSO declares a
# top-level entry with the same name. These pins are written against
# the behaviour Michael specified, so on current master the menu pins
# fail: that failure is the red this file exists to hold.
#
# The pins sit at the seams every surface renders from:
# - Developer::Dashboard::SystemMenu->items_for_platform is the
#   projection the menu Runner consumes. For platform macos and a
#   merged config carrying collectors, it returns either an empty
#   array (no collector opted in, so no D2 item exists at all) or
#   exactly one summary item:
#       { name => 'D2',
#         counts => { good => n, done => n, collecting => n,
#                     not_started => n },
#         menu => [ { name, icon, label, status }, ... ] }
#   The menu list holds the opted-in collectors only, in config
#   order, one entry per collector, so the four counts always sum
#   to the length of the list (criterion I6's agreement, pinned at
#   the data layer).
# - The four buckets read the indicator store's own status words:
#   ok alone is good, error alone is done, running is collecting,
#   missing (a collector that has never run) is not started. The
#   four partition the opted-in collectors: each sits in exactly
#   one bucket and the counts sum to the opted-in total. (The word
#   starting exists in this codebase only as a collector loop
#   state, never as an indicator store status.)
# - The store records come from IndicatorStore->sync_collectors over
#   the real collector declarations, so the records carry exactly
#   the fields production writes, macmenu included.
# - The dashboard and prompt surfaces are pinned through the same
#   store: page_header_items is what the dashboard status renders,
#   and Prompt renders the ps1 fragments. A collector that did not
#   opt in still appears on both, unchanged (I3); a collector with
#   no indicator hash at all has no store record and appears on
#   neither (I4).
# - The Runner's lifecycle is the service's lifecycle seam (I7):
#   start spawns the menu worker exactly when the projection is
#   non-empty, and stop ends it. The desktop truth - the item
#   visible with the terminal and browser closed - is the Mac
#   node's proof, not this file's claim.
# - Windows and Ubuntu keep the shipped behaviour (I8): the
#   collectors route is macOS only, and their top-level projection
#   is unchanged.

use File::Spec;
use File::Temp qw(tempdir);
use Test::More;

use lib 'lib';

use Developer::Dashboard::IndicatorStore;
use Developer::Dashboard::PathRegistry;
use Developer::Dashboard::Prompt;
use Developer::Dashboard::SystemMenu;
use Developer::Dashboard::SystemMenu::Runner;
use JSON::XS ();

my $home = tempdir( CLEANUP => 1 );
local $ENV{HOME} = $home;
chdir $home or die "Unable to chdir to $home: $!";

my $paths = Developer::Dashboard::PathRegistry->new;
my $store = Developer::Dashboard::IndicatorStore->new( paths => $paths );

# Michael's example of record (9 Dec 2026): build.status carries an
# indicator with an icon only; tests.status opts in with macmenu
# true beside its icon T. A third collector, ghost.status, carries
# no indicator hash at all.
my @collectors = (
    {
        name      => 'build.status',
        command   => './build-check',
        cwd       => 'home',
        interval  => 60,
        indicator => { icon => 'B' },
    },
    {
        name      => 'tests.status',
        code      => 'print qq(ok); return 0;',
        cwd       => 'home',
        interval  => 300,
        indicator => { macmenu => JSON::XS::true, icon => 'T' },
    },
    {
        name     => 'ghost.status',
        command  => './ghost-check',
        cwd      => 'home',
        interval => 120,
    },
);

my $config = { collectors => \@collectors };

$store->sync_collectors( \@collectors );

# The store holds a record for each collector that carries an
# indicator hash, and no record for the one that does not (I4's
# store half - the behaviour every surface below inherits).
my %record = map { $_->{name} => $_ } $store->list_indicators;
ok( $record{'build.status'}, 'store holds a record for build.status (indicator hash, no macmenu)' );
ok( $record{'tests.status'}, 'store holds a record for tests.status (macmenu true)' );
ok( !$record{'ghost.status'}, 'store holds no record for ghost.status (no indicator hash at all)' );

# _set_status($name, $status)
# Moves one collector's stored status the way production writes it:
# the full record re-saved with the new status, so the record's
# icon, label and macmenu fields survive the move.
# Input: indicator name and new status string.
# Output: the saved record.
sub _set_status {
    my ( $name, $status ) = @_;
    my $record = $store->get_indicator($name) || {};
    return $store->set_indicator( $name, %{$record}, status => $status );
}

# Set the worked example's moment: tests.status is collecting.
_set_status( 'tests.status', 'running' );
_set_status( 'build.status', 'ok' );
my @states = $store->list_indicators;

# I1 and I2: exactly one D2 item; its counts cover tests.status
# only; the click list shows tests.status and nothing else.
my $items = Developer::Dashboard::SystemMenu->items_for_platform(
    config     => $config,
    indicators => \@states,
    platform   => 'macos',
);
is( scalar( @{$items} ), 1, 'I1: the macOS projection is exactly one item' );
my $summary = $items->[0] || {};
is( $summary->{name}, 'D2', 'I1: the one item is the D2 summary item' );
is_deeply(
    $summary->{counts},
    { good => 0, done => 0, collecting => 1, not_started => 0 },
    'I1: the four counts cover tests.status only (collecting), build.status contributes zero',
);
is( $summary->{title}, "\N{U+1F412} \N{U+1F7E0}1",
    'I1: the item title reads the state face then each non-zero bucket symbol with its count beside it, in bucket order - zero buckets take no space - so the health is visible at a glance without a click' );
is_deeply(
    $summary->{menu},
    [
        {
            name   => 'tests.status',
            icon   => 'T',
            label  => '',
            status => 'running',
        }
    ],
    'I2: the click list shows tests.status with icon T, label and status, and nothing for build.status',
);

# I5: with no macmenu true anywhere, there is no D2 item at all -
# neither when macmenu is absent nor when it is present and false.
my @no_optin_collectors = (
    { name => 'build.status', indicator => { icon => 'B' } },
    { name => 'tests.status', indicator => { icon => 'T' } },
);
my $no_optin_items = Developer::Dashboard::SystemMenu->items_for_platform(
    config     => { collectors => \@no_optin_collectors },
    indicators => \@states,
    platform   => 'macos',
);
is_deeply( $no_optin_items, [], 'I5: no macmenu anywhere means no D2 item' );

my @false_optin_collectors = (
    { name => 'tests.status', indicator => { macmenu => JSON::XS::false, icon => 'T' } },
);
my $false_optin_items = Developer::Dashboard::SystemMenu->items_for_platform(
    config     => { collectors => \@false_optin_collectors },
    indicators => \@states,
    platform   => 'macos',
);
is_deeply( $false_optin_items, [], 'I5: macmenu false is the same as absent - no D2 item' );

# A non-boolean macmenu is a configuration error, mirroring the
# shipped platform-selector validation.
my $bad_ok = eval {
    Developer::Dashboard::SystemMenu->items_for_platform(
        config     => { collectors => [ { name => 'tests.status', indicator => { macmenu => 'yes', icon => 'T' } } ] },
        indicators => \@states,
        platform   => 'macos',
    );
    1;
};
ok( !$bad_ok && $@ =~ /macmenu.*boolean/, 'macmenu with a non-boolean value is rejected as a configuration error' );

# The top-level route no longer feeds the macOS menu on its own:
# a top-level indicators entry with macos true, for a collector
# that has not itself opted in, produces no item. The collector's
# own macmenu is the only switch for the macOS menu.
my $legacy_items = Developer::Dashboard::SystemMenu->items_for_platform(
    config     => {
        collectors => \@no_optin_collectors,
        indicators => [ { name => 'build.status', indicator => { macos => JSON::XS::true } } ],
    },
    indicators => \@states,
    platform   => 'macos',
);
is_deeply( $legacy_items, [], 'a top-level macos entry alone no longer puts a collector in the macOS menu' );

# I6: the counts move as the opted-in collector changes state, and
# after every move the counts still sum to the click list's length
# and the list entry carries the store's new status.
my %bucket_for = (
    missing => 'not_started',
    running => 'collecting',
    ok      => 'good',
    error   => 'done',
);
for my $status (qw(missing running ok error)) {
    _set_status( 'tests.status', $status );
    my @moved_states = $store->list_indicators;
    my $moved = Developer::Dashboard::SystemMenu->items_for_platform(
        config     => $config,
        indicators => \@moved_states,
        platform   => 'macos',
    );
    my $moved_summary = $moved->[0] || {};
    my %expected_counts = ( good => 0, done => 0, collecting => 0, not_started => 0 );
    $expected_counts{ $bucket_for{$status} } = 1;
    is_deeply(
        $moved_summary->{counts},
        \%expected_counts,
        "I6: with tests.status $status, the counts read one $bucket_for{$status} and zero elsewhere",
    );
    my $menu = $moved_summary->{menu} || [];
    my $sum  = 0;
    $sum += $_ for values %{ $moved_summary->{counts} || {} };
    ok( defined $moved_summary->{counts} && $sum == scalar( @{$menu} ),
        "I6: with tests.status $status, the title counts sum to the click list length" );
    is( $menu->[0]{status}, $status, "I6: with tests.status $status, the click list carries the same status" );
}

# I3: build.status, which did not opt in, still appears in the
# browser dashboard status and in d2 ps1, unchanged. The ps1 half is
# read off macOS: on macOS an opted-in collector moves to the menu
# and leaves ps1 (Michael's item 90 amendment, pinned in t/1075);
# the dashboard half stands on every platform. Item 99 re-pin: the
# two ps1 assertions below once matched the collectors' names in
# the prompt line; under the name-display ruling the name is never
# displayed, so appearance in ps1 is now pinned by the icon, with
# the name itself asserted absent. The appearance intent is
# unchanged.
my @header_items = $store->page_header_items;
ok( ( grep { $_->{prog} eq 'build.status' } @header_items ), 'I3: build.status appears in the dashboard status items' );
ok( ( grep { $_->{prog} eq 'tests.status' } @header_items ), 'I3: tests.status appears in the dashboard status items as today' );

my $prompt = Developer::Dashboard::Prompt->new( indicators => $store, paths => $paths );
my $ps1 = $prompt->render( jobs => 0, cwd => $home, mode => 'extended', color => 0 );
like( $ps1, qr/\x{2705}B/, 'I3: build.status appears in the d2 ps1 prompt by its icon (item 99: the name is never displayed)' );
unlike( $ps1, qr/build\.status/, 'I3: the build.status name itself is not displayed in the d2 ps1 prompt (item 99)' );
like( $ps1, qr/\x{1F6A8}T/, 'I3: tests.status appears in the d2 ps1 prompt as today, off macOS, by its icon (item 99)' );
unlike( $ps1, qr/tests\.status/, 'I3: the tests.status name itself is not displayed in the d2 ps1 prompt (item 99)' );

# I4: the collector with no indicator hash appears on neither
# surface, as the store half above already showed for the menu.
ok( !( grep { $_->{prog} eq 'ghost.status' } @header_items ), 'I4: ghost.status appears nowhere in the dashboard status items' );
unlike( $ps1, qr/ghost\.status/, 'I4: ghost.status appears nowhere in the d2 ps1 prompt' );

# I8: the collectors route is macOS only. Windows and Ubuntu
# project nothing from a collectors config, and their shipped
# top-level projection is unchanged.
for my $platform (qw(windows ubuntu)) {
    my $other = Developer::Dashboard::SystemMenu->items_for_platform(
        config     => $config,
        indicators => \@states,
        platform   => $platform,
    );
    is_deeply( $other, [], "I8: the $platform projection takes nothing from the collectors route" );
}
my $windows_legacy = Developer::Dashboard::SystemMenu->items_for_platform(
    config     => { indicators => [ { name => 'build.status', indicator => { windows => JSON::XS::true } } ] },
    indicators => \@states,
    platform   => 'windows',
);
is_deeply(
    $windows_legacy,
    [ { name => 'build.status', icon => 'B' } ],
    'I8: the windows top-level projection is unchanged',
);

# I7, at the lifecycle seam: the Runner starts the menu worker
# exactly when the projection is non-empty, hands the worker the
# one summary item as JSON, and stop ends the worker. When d2
# stops, run_with's stop is what takes the item away.
my $worker_dir = tempdir( CLEANUP => 1 );
my $worker     = File::Spec->catfile( $worker_dir, 'fake-menu-worker.pl' );
my $items_seen = File::Spec->catfile( $worker_dir, 'items.json' );
{
    open my $fh, '>', $worker or die "Unable to write fake menu worker '$worker': $!";
    print {$fh} "use strict;\nuse warnings;\nmy (\$out) = \@ARGV;\nlocal \$/;\nmy \$json = <STDIN>;\nopen my \$ofh, '>', \$out or die \$!;\nprint {\$ofh} \$json;\nclose \$ofh;\nwhile (1) { sleep 5 }\n"
      or die "Unable to write fake menu worker '$worker': $!";
    close $fh or die "Unable to close fake menu worker '$worker': $!";
}

_set_status( 'tests.status', 'running' );
my $runner = Developer::Dashboard::SystemMenu::Runner->new(
    config         => $config,
    store          => $store,
    platform       => 'macos',
    worker_command => [ $^X, $worker, $items_seen ],
);
my $pid = $runner->start;
ok( $pid, 'I7: with an opted-in collector, the runner starts the menu worker while d2 runs' );
my $worker_items;
for my $attempt ( 1 .. 50 ) {
    if ( -f $items_seen ) {
        open my $fh, '<', $items_seen or die "Unable to read worker items '$items_seen': $!";
        local $/;
        my $json = <$fh>;
        close $fh;
        $worker_items = JSON::XS->new->utf8->decode($json) if defined $json && $json ne '';
        last if $worker_items;
    }
    select( undef, undef, undef, 0.1 );
}
is( scalar( @{ $worker_items || [] } ), 1, 'I7: the menu worker receives exactly one item' );
is( ( $worker_items->[0] || {} )->{name}, 'D2', 'I7: the item the worker receives is the D2 summary' );
ok( $runner->stop, 'I7: stop ends the menu worker, as d2 stopping takes the item away' );

my $idle_runner = Developer::Dashboard::SystemMenu::Runner->new(
    config         => { collectors => \@no_optin_collectors },
    store          => $store,
    platform       => 'macos',
    worker_command => [ $^X, $worker, $items_seen ],
);
is( $idle_runner->start, undef, 'I7: with no opt-in, the runner starts no menu worker at all' );

# The click list follows the collectors' configuration order, so
# the menu is stable between opens rather than reshuffling: two
# opted-in collectors appear in the order the config declares
# them, and the counts cover both.
my @ordered_collectors = (
    { name => 'zeta.status',  indicator => { macmenu => JSON::XS::true, icon => 'Z' } },
    { name => 'alpha.status', indicator => { macmenu => JSON::XS::true, icon => 'A' } },
);
# sync_collectors treats its list as the whole collector set and
# retires records for collectors it no longer names, so every
# later sync in this file passes the full set declared so far.
$store->sync_collectors( [ @collectors, @ordered_collectors ] );
_set_status( 'zeta.status',  'ok' );
_set_status( 'alpha.status', 'error' );
my @ordered_states = $store->list_indicators;
my $ordered = Developer::Dashboard::SystemMenu->items_for_platform(
    config     => { collectors => \@ordered_collectors },
    indicators => \@ordered_states,
    platform   => 'macos',
);
my $ordered_summary = $ordered->[0] || {};
is_deeply(
    [ map { $_->{name} } @{ $ordered_summary->{menu} || [] } ],
    [ 'zeta.status', 'alpha.status' ],
    'the click list follows configuration order, not name order',
);
is_deeply(
    $ordered_summary->{counts},
    { good => 1, done => 1, collecting => 0, not_started => 0 },
    'the counts cover both opted-in collectors in their buckets (ok is good, error is done)',
);
is( $ordered_summary->{title}, "\N{U+1F648} \N{U+1F7E2}1 \N{U+1F534}1",
    'the title moves with the counts, and its face follows the state' );

# Collision settlements (ruled with the buckets): the top-level
# array governs the macOS menu in neither direction.
# Case 1: macmenu true with a top-level macos false for the same
# collector - the collector is in the menu; the false neither
# admits nor excludes.
_set_status( 'tests.status', 'running' );
my @collision_states = $store->list_indicators;
my $collision_one = Developer::Dashboard::SystemMenu->items_for_platform(
    config     => {
        collectors => \@collectors,
        indicators => [ { name => 'tests.status', indicator => { macos => JSON::XS::false } } ],
    },
    indicators => \@collision_states,
    platform   => 'macos',
);
is( scalar( @{ $collision_one || [] } ), 1, 'collision 1: macmenu true with a top-level macos false still yields the D2 item' );
is_deeply(
    ( $collision_one->[0] || {} )->{counts},
    { good => 0, done => 0, collecting => 1, not_started => 0 },
    'collision 1: the counts cover tests.status; the top-level false excludes nothing',
);

# Case 3: a top-level entry naming a state no collector owns
# contributes nothing. The projection is built from collector
# records, so a store record with no collector behind it never
# enters the menu, whatever any declaration says.
$store->set_indicator( 'stray.status', status => 'ok', icon => 'S', label => 'stray.status' );
my @stray_states = $store->list_indicators;
my $collision_three = Developer::Dashboard::SystemMenu->items_for_platform(
    config     => {
        collectors => \@collectors,
        indicators => [ { name => 'stray.status', indicator => { macos => JSON::XS::true } } ],
    },
    indicators => \@stray_states,
    platform   => 'macos',
);
is_deeply(
    [ map { $_->{name} } @{ ( $collision_three->[0] || {} )->{menu} || [] } ],
    ['tests.status'],
    'collision 3: a store record no collector owns never enters the menu, top-level declaration or not',
);
is_deeply(
    ( $collision_three->[0] || {} )->{counts},
    { good => 0, done => 0, collecting => 1, not_started => 0 },
    'collision 3: the stray record contributes nothing to the counts',
);

# The partition, whole: four opted-in collectors, one in each
# state, give one in each bucket, and the counts sum to the
# opted-in total, which is the click list's length.
my @partition_collectors = (
    { name => 'p-good.status',    indicator => { macmenu => JSON::XS::true, icon => 'G' } },
    { name => 'p-done.status',    indicator => { macmenu => JSON::XS::true, icon => 'D' } },
    { name => 'p-working.status', indicator => { macmenu => JSON::XS::true, icon => 'W' } },
    { name => 'p-waiting.status', indicator => { macmenu => JSON::XS::true, icon => 'P' } },
);
$store->sync_collectors( [ @collectors, @ordered_collectors, @partition_collectors ] );
_set_status( 'p-good.status',    'ok' );
_set_status( 'p-done.status',    'error' );
_set_status( 'p-working.status', 'running' );
my @partition_states = $store->list_indicators;
my $partition = Developer::Dashboard::SystemMenu->items_for_platform(
    config     => { collectors => \@partition_collectors },
    indicators => \@partition_states,
    platform   => 'macos',
);
my $partition_summary = $partition->[0] || {};
is_deeply(
    $partition_summary->{counts},
    { good => 1, done => 1, collecting => 1, not_started => 1 },
    'partition: one collector in each state gives one in each bucket, a finished-well collector green only and never also red',
);
my $partition_sum = 0;
$partition_sum += $_ for values %{ $partition_summary->{counts} || {} };
is( $partition_sum, 4, 'partition: the four counts sum to the opted-in total' );
is( scalar( @{ $partition_summary->{menu} || [] } ), 4, 'partition: the click list holds all four opted-in collectors' );
is( $partition_summary->{title}, "\N{U+1F648} \N{U+1F7E2}1 \N{U+1F534}1 \N{U+1F7E0}1 \N{U+23F8}\N{U+FE0F}1", 'partition: the title reads the same four counts' );

# Status derivation (ruled after the first desktop proof, and
# re-pinned after the second): under serve, loop outcomes never
# reach the indicator store, so the worker derives each listed
# collector's status from the collector's own status record - the
# record Collector's write_result maintains. The mapping: the
# record's running flag says a run is in flight, and that alone
# means collecting; otherwise the last completed exit code
# decides, zero good and non-zero done; no completed run means
# not started. The loop state is not a source: on a cycling
# collector its record reads running permanently, whatever its
# runs do (the second desktop proof's evidence). The pins feed
# the recompute source records in the record's own fields -
# running and last_exit_code - and the summary's entries keep
# the four status words (running, ok, error, missing).
my @derive_collectors = (
    { name => 'flight.status', indicator => { macmenu => JSON::XS::true, icon => 'F' } },
    { name => 'good.status',   indicator => { macmenu => JSON::XS::true, icon => 'G' } },
    { name => 'bad.status',    indicator => { macmenu => JSON::XS::true, icon => 'B' } },
    { name => 'fresh.status',  indicator => { macmenu => JSON::XS::true, icon => 'N' } },
);
my $derive_config = { collectors => \@derive_collectors };
my $derive_base = Developer::Dashboard::SystemMenu->items_for_platform(
    config     => $derive_config,
    indicators => [],
    platform   => 'macos',
)->[0];
my $derived = Developer::Dashboard::SystemMenu->refresh_summary(
    $derive_base,
    [
        { name => 'flight.status', running => 1, last_exit_code => 0 },
        { name => 'good.status',   running => 0, last_exit_code => 0 },
        { name => 'bad.status',    running => 0, last_exit_code => 3 },
        { name => 'fresh.status',  running => 0 },
    ],
);
is_deeply(
    [ map { $_->{status} } @{ $derived->{menu} } ],
    [ 'running', 'ok', 'error', 'missing' ],
    'derivation: a run in flight collects even over a good last exit; between runs the last completed exit code decides; no completed run is not started',
);
is_deeply(
    $derived->{counts},
    { good => 1, done => 1, collecting => 1, not_started => 1 },
    'derivation: the four derived statuses partition the summary (one under each title symbol)',
);
is( $derived->{title}, "\N{U+1F648} \N{U+1F7E2}1 \N{U+1F534}1 \N{U+1F7E0}1 \N{U+23F8}\N{U+FE0F}1", 'derivation: the title follows the derived counts' );

my $derive_flight = Developer::Dashboard::SystemMenu->refresh_summary(
    $derive_base,
    [ { name => 'flight.status', running => 1 } ],
);
is( $derive_flight->{menu}[0]{status}, 'running',
    'derivation: a first run in flight collects, with no completed run behind it' );
my $derive_absent = Developer::Dashboard::SystemMenu->refresh_summary( $derive_base, [] );
is_deeply(
    [ map { $_->{status} } @{ $derive_absent->{menu} } ],
    [ 'missing', 'missing', 'missing', 'missing' ],
    'derivation: a listed collector with no source record at all is not started',
);

# Live updating (I7's second half): the shipped Runner projects
# once at start and never again, so the updating lives in the menu
# worker: it holds the summary it was spawned with, polls the live
# sources, and recomputes through SystemMenu->refresh_summary -
# membership and order frozen, only statuses, counts and title
# move. The pins drive that recompute seam directly: a source
# move (a collector record or loop state move), a recompute, the
# updated summary.
_set_status( 'tests.status', 'running' );
my @live_states = $store->list_indicators;
my $live_summary = Developer::Dashboard::SystemMenu->items_for_platform(
    config     => $config,
    indicators => \@live_states,
    platform   => 'macos',
)->[0];
is_deeply(
    ( $live_summary || {} )->{counts},
    { good => 0, done => 0, collecting => 1, not_started => 0 },
    'live: the summary starts with tests.status collecting',
);
my $refreshed = Developer::Dashboard::SystemMenu->refresh_summary(
    $live_summary,
    [ { name => 'tests.status', running => 0, last_exit_code => 0 } ],
);
is_deeply(
    $refreshed->{counts},
    { good => 1, done => 0, collecting => 0, not_started => 0 },
    'live: after the run completes with exit code zero, the recompute carries good 1 and collecting 0, with no restart',
);
is( $refreshed->{title}, "\N{U+1F435} \N{U+1F7E2}1", 'live: the recomputed title follows the counts' );
is( $refreshed->{menu}[0]{status}, 'ok', 'live: the listed collector status follows the derived source' );
is_deeply(
    [ map { $_->{name} } @{ $refreshed->{menu} } ],
    ['tests.status'],
    'live: the recompute keeps the membership and order it was given',
);
my $recollecting = Developer::Dashboard::SystemMenu->refresh_summary(
    $refreshed,
    [ { name => 'tests.status', running => 1, last_exit_code => 0 } ],
);
is_deeply(
    $recollecting->{counts},
    { good => 0, done => 0, collecting => 1, not_started => 0 },
    'live: a new run in flight takes the collector back to collecting, over its good last exit',
);
is( $recollecting->{menu}[0]{status}, 'running', 'live: the listed status follows the run in flight' );

# Stale store record (ruled with the live settlements): the
# projection intersects the opted-in collectors with their store
# states, so a store record left behind by a since-removed
# collector - no collector in the config owns it - counts nothing
# and lists nothing.
my $stale = Developer::Dashboard::SystemMenu->items_for_platform(
    config     => $config,
    indicators => [
        { name => 'tests.status',   icon => 'T', label => 'tests.status',   status => 'running' },
        { name => 'removed.status', icon => 'R', label => 'removed.status', status => 'ok' },
    ],
    platform => 'macos',
);
is_deeply(
    ( $stale->[0] || {} )->{counts},
    { good => 0, done => 0, collecting => 1, not_started => 0 },
    'stale record: a store record for a removed collector counts nothing',
);
is_deeply(
    [ map { $_->{name} } @{ ( $stale->[0] || {} )->{menu} || [] } ],
    ['tests.status'],
    'stale record: a store record for a removed collector lists nothing',
);

# Membership is fixed at service start (ruled): the click list
# holds the opted-in set as the service starts. What updates
# live, through the same refresh_summary recompute over the live
# sources, is the title counts and each listed collector's
# status. A mid-service change to the opt-in set - build.status
# gaining macmenu in the config - does not alter the recompute's
# list, even when build.status has a live source record of its
# own; only a fresh projection, the restart, admits it.
my @frozen_collectors = (
    { name => 'build.status', indicator => { icon => 'B' } },
    { name => 'tests.status', indicator => { macmenu => JSON::XS::true, icon => 'T' } },
);
my $frozen_config = { collectors => \@frozen_collectors };
_set_status( 'tests.status', 'running' );
_set_status( 'build.status', 'ok' );
my @frozen_states = $store->list_indicators;
my $frozen_summary = Developer::Dashboard::SystemMenu->items_for_platform(
    config     => $frozen_config,
    indicators => \@frozen_states,
    platform   => 'macos',
)->[0];
is_deeply(
    [ map { $_->{name} } @{ ( $frozen_summary || {} )->{menu} || [] } ],
    ['tests.status'],
    'frozen membership: at start the list holds tests.status only',
);
is_deeply(
    ( $frozen_summary || {} )->{counts},
    { good => 0, done => 0, collecting => 1, not_started => 0 },
    'frozen membership: at start the counts cover the starting set',
);

# Mid-service: build.status gains macmenu in the config and has
# a finished source record; tests.status's loop stops with exit
# code zero. The recompute over the starting summary must move
# the counts and the listed status, and must not admit
# build.status.
$frozen_collectors[0]{indicator}{macmenu} = JSON::XS::true;
my $after_change = Developer::Dashboard::SystemMenu->refresh_summary(
    $frozen_summary,
    [
        { name => 'build.status', running => 0, last_exit_code => 0 },
        { name => 'tests.status', running => 0, last_exit_code => 0 },
    ],
);
is_deeply(
    $after_change->{counts},
    { good => 1, done => 0, collecting => 0, not_started => 0 },
    'frozen membership: the title counts still update live (good 1 after tests.status finishes well)',
);
is_deeply(
    [ map { $_->{name} } @{ $after_change->{menu} } ],
    ['tests.status'],
    'frozen membership: build.status, opted in mid-service with a source record of its own, does not join the list until a restart',
);
is( $after_change->{menu}[0]{status}, 'ok',
    'frozen membership: the listed collector status updates live to ok' );

# The restart: a fresh projection over the changed config lists
# both opted-in collectors, in configuration order, and the new
# summary's first recompute over the live sources carries both
# collectors' derived counts.
my @after_states = $store->list_indicators;
my $restarted = Developer::Dashboard::SystemMenu->items_for_platform(
    config     => $frozen_config,
    indicators => \@after_states,
    platform   => 'macos',
);
is_deeply(
    [ map { $_->{name} } @{ ( $restarted->[0] || {} )->{menu} || [] } ],
    [ 'build.status', 'tests.status' ],
    'frozen membership: after the restart the list holds both opted-in collectors in configuration order',
);
my $restarted_live = Developer::Dashboard::SystemMenu->refresh_summary(
    $restarted->[0],
    [
        { name => 'build.status', running => 0, last_exit_code => 0 },
        { name => 'tests.status', running => 0, last_exit_code => 0 },
    ],
);
is_deeply(
    $restarted_live->{counts},
    { good => 2, done => 0, collecting => 0, not_started => 0 },
    'frozen membership: after the restart the recompute covers both collectors from their sources',
);

# Worker lifetime (ruled with the derivation): the menu worker
# learns the service pid at spawn and exits when that pid dies,
# checked on its poll, so the item never outlives the service.
# The seam pinned here is the spawn contract: the Runner hands
# the worker the pid of the process it serves - in production
# the d2 service, here this test process - as the final argument
# of the worker command. The clean stop path through the Runner
# stands alongside it (the lifecycle blocks above and in t/241).
my $owner_dir    = tempdir( CLEANUP => 1 );
my $owner_worker = File::Spec->catfile( $owner_dir, 'fake-owner-worker.pl' );
my $owner_argv   = File::Spec->catfile( $owner_dir, 'argv.log' );
{
    open my $fh, '>', $owner_worker or die "Unable to write fake owner worker '$owner_worker': $!";
    print {$fh} join( "\n",
        'use strict;',
        'use warnings;',
        'my ($out) = @ARGV;',
        'local $/;',
        'my $json = <STDIN>;',
        'open my $ofh, ">", $out or die $!;',
        'print {$ofh} join("\n", @ARGV), "\n";',
        'close $ofh;',
        'while (1) { sleep 5 }',
        '' )
      or die "Unable to write fake owner worker '$owner_worker': $!";
    close $fh or die "Unable to close fake owner worker '$owner_worker': $!";
}
_set_status( 'tests.status', 'running' );
my $owner_runner = Developer::Dashboard::SystemMenu::Runner->new(
    config         => $config,
    store          => $store,
    platform       => 'macos',
    worker_command => [ $^X, $owner_worker, $owner_argv ],
);
ok( $owner_runner->start, 'lifetime: the menu worker starts for the lifetime pin' );
my @owner_args;
for my $attempt ( 1 .. 50 ) {
    if ( -f $owner_argv ) {
        open my $fh, '<', $owner_argv or die "Unable to read worker argv log '$owner_argv': $!";
        @owner_args = <$fh>;
        close $fh;
        chomp @owner_args;
        last if @owner_args >= 2;
    }
    select( undef, undef, undef, 0.1 );
}
is( $owner_args[-1], $$, 'lifetime: the worker is handed the service pid at spawn, as the final worker argument' );

# The items file (re-pinned with the lifetime path): the
# Runner's stop removes it, and the worker's lifetime exit must
# remove it the same way - so the worker is handed the file's
# path at spawn, the argument before the service pid, and the
# file is there to be removed while the worker lives.
my $handed_file = $owner_args[-2];
ok( defined $handed_file && -f $handed_file, 'lifetime: the worker is handed the items file path at spawn, before the service pid' );
my $handed_items = defined $handed_file && -f $handed_file
  ? eval { JSON::XS->new->utf8->decode( do { open my $hf, '<', $handed_file or die $!; local $/; <$hf> } ) }
  : undef;
is( ref($handed_items) eq 'ARRAY' && ref( $handed_items->[0] ) eq 'HASH' ? $handed_items->[0]{name} : undef,
    'D2', 'lifetime: the handed path names the file carrying the summary items' );
ok( $owner_runner->stop, 'lifetime: the clean stop path still ends the worker' );
ok( defined $handed_file && !-f $handed_file, 'lifetime: the clean stop removes the items file, as the Runner documents' );

done_testing();

__END__

=head1 NAME

t/1070-system-menu-macmenu.t - pins for the macOS system menu opt-in and its D2 summary item

=head1 PURPOSE

Pins item 86's behaviour: one D2 item in the macOS menu bar carrying
four live counts of the collectors that opted in through a macmenu
true key in their own indicator hash, with a click list of those
collectors, and no item at all when nothing opts in.

=head1 WHY IT EXISTS

The shipped system menu machinery reads a top-level indicators
array with platform booleans, so a collector-side setting never
reaches the menu and a collector can appear there only through a
second, separate declaration. These pins hold the specified
behaviour before the implementation moves, so the fix is judged
against them.

=head1 WHEN TO USE

Run when changing the system menu projection, the runner's
lifecycle, the indicator store's collector sync, or the macmenu
opt-in. The deciding desktop proof is separate: it runs on a Mac
with the terminal and browser closed.

=head1 HOW TO USE

Run the file directly with prove from the repository root. It
builds a throwaway indicator store under a temporary home, syncs
Michael's example collectors into it, and drives the projection,
the dashboard and prompt surfaces, and the runner with a fake menu
worker. No native menu is started.

=head1 WHAT USES IT

The item 86 TDD branch carries this file; the implementation is
judged against it on the Linux AMD64 proof leg, and the Mac node
proof covers the desktop visibility this file cannot.

=head1 EXAMPLES

    prove -Ilib t/1070-system-menu-macmenu.t

Against the pre-item-86 code the macOS menu pins fail, because the
projection ignores the collectors' macmenu keys entirely; the
surface pins for the dashboard and prompt pass there too, because
those surfaces already read the store the way the criteria
require.

=cut
