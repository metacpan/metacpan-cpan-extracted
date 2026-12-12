use strict;
use warnings;

# t/1102-mac-menu-interactivity.t
#
# Issue 287 (Michael's feature): make the macOS menu entries
# interactive when a collector opts in with macmenu true.
#
#   1. Click to run: clicking a menu entry runs that entry's
#      collector once, and the entry then updates with the fresh
#      result (value, status and capture time).
#   2. Hover hint: hovering an entry fades in a hint showing a
#      summary of the LAST CAPTURED result for that collector.
#   3. Hint click: clicking the hint opens a modal detail window
#      with the full last captured detail, scrollable, with a
#      close button.
#
# With macmenu unset or false, everything behaves exactly as
# today: entries are display only, the click is the shared no-op,
# and no hint or detail exists.
#
# What this file pins is the Perl-side contract the native helper
# is handed, at the seams every surface renders from:
#
# - Developer::Dashboard::SystemMenu->items_for_platform is the
#   projection the menu Runner consumes; ->wire_items is the
#   translation into the helper's wire form, and the per-collector
#   behaviour is selected at wire time from the same macmenu gate
#   that builds the entry (the seat Ryan confirmed for this item).
# - Developer::Dashboard::System::Menu is the event loop that
#   builds the helper spec from the wire form and dispatches the
#   helper's click events to the entries' click handlers. The
#   dispatch is driven in-process here with the native side
#   stubbed at the XS subs, the shape t/1079 established.
#
# A wire entry today carries exactly name, icon and click. The
# pins therefore read an entry's PAYLOAD as every string value on
# the entry outside the name, icon and click fields: at master
# the payload is empty, so every payload pin is red for the right
# reason, and the pins do not dictate the field names the payload
# travels under - only that the content reaches the wire entry
# and, through System::Menu's build, the JSON handed to the
# helper.
#
# The click pin is behavioural, not structural: the fixture
# collector's command appends to a counter file on every run, so
# a click driven through the real dispatch must move the counter
# by exactly one, for that collector only, and a rebuilt wire
# entry must then present the fresh captured value. At master
# the click is a no-op and the counter never moves.
#
# A later pin block covers Q's blocking finding on the first
# implementation: the click ran the collector but never updated
# the live menu item, so the visible entry kept its pre-click
# state. Given a live item, the click must set the item's icon
# from the fresh capture after the run - on success and on
# failure alike - to exactly what a wire rebuild would present.
#
# The last pin blocks cover the payload-refresh addition
# (Marco's finding, Option A ruled): the menu worker's poll
# recomputes every entry's hint and detail from the capture
# store every two seconds and then discards them - the live
# channel carried only the icon op and the Item held no hint
# or detail, so the helper kept its spawn-time payloads until
# a respawn. The ruled contract: the Item stores hint and
# detail and gains a payloads setter beside the icon setter,
# sending one {op => 'payloads', name, hint, detail} command
# through the same path; the poll compares hint and detail
# beside the icon and calls the setter on a difference only;
# and _entry_click sets the payloads through the same setter
# at once after a click-run, as it already does the icon.
#
# What this file cannot prove, and does not claim: the helper's
# live UI behaviour on a real Mac - that AppKit delivers the
# click, that the hover hint fades in and out, and that the
# detail window opens as a modal, scrolls, and dismisses from
# its close button. Those are Peter's Mac rig proofs, as the
# earlier menu items were proven. These pins cover the data and
# routing the helper is handed.

use File::Spec;
use File::Temp qw(tempdir);
use FindBin qw($Bin);
use Test::More;

use lib 't/lib';

use Developer::Dashboard::Collector       ();
use Developer::Dashboard::CollectorRunner ();
use Developer::Dashboard::FileRegistry    ();
use Developer::Dashboard::IndicatorStore  ();
use Developer::Dashboard::PathRegistry    ();
use Developer::Dashboard::SystemMenu      ();
use Developer::Dashboard::System::Menu    ();
use JSON::XS                              ();

my $home = tempdir( CLEANUP => 1 );
local $ENV{HOME} = $home;
chdir $home or die "Unable to chdir to $home: $!";

my $paths      = Developer::Dashboard::PathRegistry->new;
my $files      = Developer::Dashboard::FileRegistry->new( paths => $paths );
my $collectors = Developer::Dashboard::Collector->new(
    files => $files, paths => $paths );
my $store = Developer::Dashboard::IndicatorStore->new(
    files => $files, paths => $paths );
my $runner = Developer::Dashboard::CollectorRunner->new(
    collectors => $collectors,
    files      => $files,
    indicators => $store,
    paths      => $paths,
);

sub _write_file {
    my ( $path, $content ) = @_;
    open my $fh, '>', $path or die "Unable to write $path: $!";
    print {$fh} $content;
    close $fh or die "Unable to close $path: $!";
    return;
}

sub _count_lines {
    my ($path) = @_;
    return 0 if !-e $path;
    open my $fh, '<', $path or die "Unable to read $path: $!";
    my $n = 0;
    $n++ while <$fh>;
    close $fh or die "Unable to close $path: $!";
    return $n;
}

# Fixture collectors. cpu.status renders its value from a JSON
# capture through an icon template and counts its own runs;
# lines.status captures three plain lines so the full detail is
# distinguishable from any summary; fail.status fails with a
# marker on stderr; fresh.status never runs; off.status opts
# out with macmenu false and must not appear at all.
my $value_file   = File::Spec->catfile( $home, 'value.json' );
my $cpu_counter  = File::Spec->catfile( $home, 'cpu.runs' );
my $fail_counter = File::Spec->catfile( $home, 'fail.runs' );
_write_file( $value_file, '{"cpu":{"load":7}}' );

my $cpu_job = {
    name    => 'cpu.status',
    command => "echo run >> $cpu_counter; cat $value_file",
    cwd     => $home,
    indicator =>
      { macmenu => 1, icon => '[% cpu.load %] CPU', label => 'CPU load' },
};
my $lines_job = {
    name    => 'lines.status',
    command => 'echo FIRST_LINE; echo SECOND_LINE; echo THIRD_LINE_MARKER',
    cwd     => $home,
    indicator => { macmenu => 1, icon => 'L', label => 'Lines' },
};
my $fail_job = {
    name    => 'fail.status',
    command => "echo run >> $fail_counter; echo FAILURE_MARKER_287 >&2; exit 3",
    cwd     => $home,
    indicator => { macmenu => 1, icon => 'F', label => 'Failing' },
};
my $fresh_job = {
    name      => 'fresh.status',
    command   => 'echo never seen',
    cwd       => $home,
    indicator => { macmenu => 1, icon => 'N', label => 'Fresh' },
};
my $off_job = {
    name      => 'off.status',
    command   => 'echo opted out',
    cwd       => $home,
    indicator => { macmenu => 0, icon => 'O', label => 'Off' },
};

# toggle.status runs clean until a flag file exists, then
# fails: it gives the live-item pin below a success-to-failure
# transition on one entry, which a static failure cannot show.
my $toggle_value = File::Spec->catfile( $home, 'toggle.json' );
my $toggle_flag  = File::Spec->catfile( $home, 'toggle.fail' );
_write_file( $toggle_value, '{"tog":{"value":5}}' );
my $toggle_job = {
    name    => 'toggle.status',
    command => "if [ -f $toggle_flag ]; then "
      . "echo TOGGLE_FAILURE_MARKER >&2; exit 3; "
      . "else cat $toggle_value; fi",
    cwd       => $home,
    indicator =>
      { macmenu => 1, icon => '[% tog.value %] TOG', label => 'Toggle' },
};
my $config = {
    collectors =>
      [ $cpu_job, $lines_job, $fail_job, $fresh_job, $off_job, $toggle_job ]
};
$store->sync_collectors( $config->{collectors} );

# Premise captures: cpu, lines and fail have each run once
# through the real runner; fresh has never run; off ran too, so
# its absence from the menu is the macmenu gate, not a missing
# capture.
my $cpu_run = $runner->run_once($cpu_job);
is( $cpu_run->{exit_code}, 0, 'premise: the cpu collector run succeeds' );
my $lines_run = $runner->run_once($lines_job);
is( $lines_run->{exit_code}, 0, 'premise: the lines collector run succeeds' );
my $fail_run = $runner->run_once($fail_job);
is( $fail_run->{exit_code}, 3, 'premise: the failing collector run fails' );
my $off_run = $runner->run_once($off_job);
is( $off_run->{exit_code}, 0, 'premise: the opted-out collector run succeeds' );
my $toggle_run = $runner->run_once($toggle_job);
is( $toggle_run->{exit_code}, 0, 'premise: the toggle collector run succeeds' );
is( _count_lines($cpu_counter), 1, 'premise: cpu has run exactly once' );

sub _wire {
    my $items = Developer::Dashboard::SystemMenu->items_for_platform(
        config     => $config,
        indicators => [ $store->list_indicators ],
        platform   => 'macos',
    );
    my $summary = $items->[0];
    die "premise failure: no macOS summary item was projected\n"
      if !defined $summary;
    my $wire = Developer::Dashboard::SystemMenu->wire_items( [$summary] );
    my %entry  = map { $_->{name} => $_ } @{ $wire->[0]{menu} };
    my %source = map { $_->{name} => $_ } @{ $summary->{menu} };
    return ( $summary, $wire, \%entry, \%source );
}

# An entry's payload: every string it carries outside the name,
# icon and click fields - where the hint summary and the full
# detail must travel to reach the helper.
sub _payload {
    my ($entry) = @_;
    return join "\n",
      grep { defined && !ref }
      map  { $entry->{$_} }
      grep { $_ ne 'name' && $_ ne 'icon' && $_ ne 'click' }
      keys %{$entry};
}

my ( $summary, $wire, $entry, $source ) = _wire();

# --- Guards: the shipped shape stands (AC7, AC2) ---------------

is_deeply(
    [ map { $_->{name} } @{ $summary->{menu} } ],
    [qw(cpu.status lines.status fail.status fresh.status toggle.status)],
    'guard: the menu lists the opted-in collectors in config order, '
      . 'and the macmenu-false collector is absent'
);
ok( $entry->{'cpu.status'}, 'guard: the cpu entry is present in the wire form' );
is( ref( $entry->{'cpu.status'}{click} ), 'CODE',
    'guard: the cpu entry click is a code reference, as shipped' );
like( $entry->{'cpu.status'}{icon}, qr/7/,
    'guard: the cpu entry presents the captured value 7' );
is( $source->{'fail.status'}{status}, 'error',
    'guard: the failing collector projects the error status' );
is( $source->{'fresh.status'}{status}, 'missing',
    'guard: the never-run collector projects the missing status' );

# --- Payloads are built from captured state, and building them
# --- runs nothing (AC3, AC4 data half; AC1's data premise) ----

my $cpu_payload = _payload( $entry->{'cpu.status'} );
like( $cpu_payload, qr/\Q{"cpu":{"load":7}}\E/,
    'detail: the cpu entry carries the full last captured output' );
like( $cpu_payload, qr/\bok\b/,
    'hint: the cpu entry carries a summary naming the ok status' );
is( _count_lines($cpu_counter), 1,
    'no run: building the wire payloads ran no collector' );

my $lines_payload = _payload( $entry->{'lines.status'} );
like( $lines_payload, qr/THIRD_LINE_MARKER/,
    'detail: the lines entry carries the full captured output, '
      . 'down to its last line' );

# --- Failure surfaces in the payloads (AC5, data half) --------

my $fail_payload = _payload( $entry->{'fail.status'} );
like( $fail_payload, qr/FAILURE_MARKER_287/,
    'failure: the failing entry carries the error summary from '
      . 'its last captured run' );
like( $fail_payload, qr/\berror\b/,
    'failure: the failing entry summary names the error status' );

# --- No capture yet: a plain statement (AC6) -------------------

my $fresh_payload = _payload( $entry->{'fresh.status'} );
ok( length $fresh_payload,
    'no capture: the never-run entry still carries a hint and detail' );
ok( $fresh_payload =~ /no/i && $fresh_payload =~ /captur|result/i,
    'no capture: the statement says in plain words that there is '
      . 'no captured result yet' );
unlike( $fresh_payload, qr/THIRD_LINE_MARKER|FAILURE_MARKER_287/,
    'no capture: the statement carries no other collector\'s data' );

# --- The payloads reach the helper spec (AC3, AC4 wire half) --

my @ops;
my $menu = Developer::Dashboard::System::Menu->menu();
{
    no warnings 'redefine';
    local *Developer::Dashboard::System::Menu::_start = sub { 1 };
    local *Developer::Dashboard::System::Menu::_command_json = sub {
        push @ops, JSON::XS->new->utf8->decode( $_[0] );
        return 1;
    };
    local *Developer::Dashboard::System::Menu::_read_events = sub { q{} };
    my $checks = 0;
    local *Developer::Dashboard::System::Menu::_running = sub {
        return ++$checks <= 1 ? 1 : 0;
    };
    $menu->run($wire);
}
my ($run_op) = grep { ( $_->{op} // '' ) eq 'run' } @ops;
ok( $run_op, 'helper spec: the menu run command reached the helper seam' );
my %helper_entry =
  map { $_->{name} => $_ } @{ $run_op->{items}[0]{menu} // [] };
is( $helper_entry{'cpu.status'}{click} // '', 'callback',
    'helper spec: the cpu entry still reaches the helper as a callback' );
my $helper_cpu = join "\n",
  grep { defined && !ref } values %{ $helper_entry{'cpu.status'} // {} };
like( $helper_cpu, qr/\Q{"cpu":{"load":7}}\E/,
    'helper spec: the full captured detail reaches the helper '
      . 'for the cpu entry' );
my $helper_fresh = join "\n",
  grep { defined && !ref } values %{ $helper_entry{'fresh.status'} // {} };
ok( $helper_fresh =~ /no/i && $helper_fresh =~ /captur|result/i,
    'helper spec: the plain no-result statement reaches the helper' );

# --- Click runs the collector once, and only that one (AC1) ---

_write_file( $value_file, '{"cpu":{"load":42}}' );

# The payloads in $wire2 still reflect the earlier capture (load
# 7): the value file has moved on, but the collector has not yet
# run with the new value at this point. The click below is what
# runs it, and the later payload check rebuilds the wire form
# after that click run, which is where load 42 is asserted.
my ( undef, $wire2 ) = _wire();
my $click_menu = Developer::Dashboard::System::Menu->menu();
my $reads = 0;
{
    no warnings 'redefine';
    local *Developer::Dashboard::System::Menu::_start = sub { 1 };
    local *Developer::Dashboard::System::Menu::_command_json = sub { 1 };
    local *Developer::Dashboard::System::Menu::_read_events = sub {
        $reads++;
        return q{} if $reads == 1;
        return JSON::XS->new->utf8->encode(
            { event => 'click', name => 'cpu.status' } ) . "\n";
    };
    my $checks = 0;
    local *Developer::Dashboard::System::Menu::_running = sub {
        return ++$checks <= 2 ? 1 : 0;
    };
    $click_menu->run($wire2);
}
is( _count_lines($cpu_counter), 2,
    'click: one click ran the cpu collector exactly once more' );
is( _count_lines($fail_counter), 1,
    'click: the click ran no other collector' );
my ( undef, undef, $entry3, $source3 ) = _wire();
like( $entry3->{'cpu.status'}{icon}, qr/42/,
    'click: the rebuilt entry presents the fresh value 42' );
like( _payload( $entry3->{'cpu.status'} ), qr/\Q{"cpu":{"load":42}}\E/,
    'click: the rebuilt entry payload carries the fresh capture' );
is( $source3->{'fresh.status'}{status}, 'missing',
    'click: the never-run collector still has no capture' );

# --- A failed click-run keeps the menu whole (AC5) ------------

my $fail_click_menu = Developer::Dashboard::System::Menu->menu();
$reads = 0;
{
    no warnings 'redefine';
    local *Developer::Dashboard::System::Menu::_start = sub { 1 };
    local *Developer::Dashboard::System::Menu::_command_json = sub { 1 };
    local *Developer::Dashboard::System::Menu::_read_events = sub {
        $reads++;
        return q{} if $reads == 1;
        return JSON::XS->new->utf8->encode(
            { event => 'click', name => 'fail.status' } ) . "\n";
    };
    my $checks = 0;
    local *Developer::Dashboard::System::Menu::_running = sub {
        return ++$checks <= 2 ? 1 : 0;
    };
    $fail_click_menu->run($wire2);
}
is( _count_lines($fail_counter), 2,
    'failed click: the click ran the failing collector once more' );
my ( $summary4, undef, $entry4, $source4 ) = _wire();
is( scalar @{ $summary4->{menu} }, 5,
    'failed click: the menu still lists every opted-in collector' );
is( $source4->{'fail.status'}{status}, 'error',
    'failed click: the entry shows the failure as a scheduled '
      . 'failure is shown' );
like( _payload( $entry4->{'fail.status'} ), qr/FAILURE_MARKER_287/,
    'failed click: the payload still carries the error summary' );

# --- The click updates the LIVE item (Q's blocking finding) ---
#
# Running the collector is not enough: the item the user is
# looking at must itself take the fresh capture's composition -
# value, status and capture rendering - on success and on
# failure alike. (The hint and detail payloads need no such
# pin: they refresh at the next wire rebuild, as ruled on the
# ticket.) At e4c11d34 the click runs the collector but never
# touches the live item, so the built items below keep their
# pre-click icons while a wire rebuild moves on - the equality
# pins are red for exactly that reason.

_write_file( $value_file, '{"cpu":{"load":99}}' );
my ( undef, $wire6 ) = _wire();
my $live_menu = Developer::Dashboard::System::Menu->menu();
my ( $built_cpu, $built_toggle );
my ( $pre_cpu_icon, $pre_toggle_icon );
$reads = 0;
{
    no warnings 'redefine';
    local *Developer::Dashboard::System::Menu::_start = sub { 1 };
    local *Developer::Dashboard::System::Menu::_command_json = sub { 1 };
    local *Developer::Dashboard::System::Menu::_read_events = sub {
        $reads++;
        if ( $reads == 1 ) {
            $built_cpu    = $live_menu->item('cpu.status');
            $built_toggle = $live_menu->item('toggle.status');
            $pre_cpu_icon    = $built_cpu    ? $built_cpu->icon    : undef;
            $pre_toggle_icon = $built_toggle ? $built_toggle->icon : undef;
            return q{};
        }
        if ( $reads == 2 ) {
            return JSON::XS->new->utf8->encode(
                { event => 'click', name => 'cpu.status' } ) . "\n";
        }
        _write_file( $toggle_flag, "fail\n" );
        return JSON::XS->new->utf8->encode(
            { event => 'click', name => 'toggle.status' } ) . "\n";
    };
    my $checks = 0;
    local *Developer::Dashboard::System::Menu::_running = sub {
        return ++$checks <= 3 ? 1 : 0;
    };
    $live_menu->run($wire6);
}
ok( $built_cpu && $built_toggle,
    'live item: the built cpu and toggle items were reached (premise)' );
is( _count_lines($cpu_counter), 3,
    'live item: the cpu click ran the collector (premise)' );
my ( undef, undef, $entry7, $source7 ) = _wire();
is( $source7->{'toggle.status'}{status}, 'error',
    'live item: the toggle click run failed (premise)' );
isnt( $built_cpu->icon, $pre_cpu_icon,
    'live item: a successful click moves the live entry off its '
      . 'pre-click text' );
is( $built_cpu->icon, $entry7->{'cpu.status'}{icon},
    'live item: after a successful click the live entry presents '
      . 'exactly what a wire rebuild presents from the fresh capture' );
isnt( $built_toggle->icon, $pre_toggle_icon,
    'live item: a failed click moves the live entry off its '
      . 'pre-click text' );
is( $built_toggle->icon, $entry7->{'toggle.status'}{icon},
    'live item: after a failed click the live entry presents '
      . 'exactly what a wire rebuild presents from the fresh capture' );

# --- The Item stores payloads, with a payloads setter ---------
#
# Option A's seam: beside icon(), the Item holds the hint and
# detail it was built with, reads them back as a pair, and a
# payloads setter taking both values stores the pair and sends
# exactly one payloads command - op, name, hint, detail, no
# other keys - through the same JSON command path the icon
# setter uses. At a45c1f4c the Item has no payloads method at
# all, so every pin in this block is red for that reason.

my ( undef, $wireA ) = _wire();
my ($wire_cpu) =
  grep { $_->{name} eq 'cpu.status' } @{ $wireA->[0]{menu} };
my $seam_menu = Developer::Dashboard::System::Menu->menu();
my @seam_ops;
my $seam_item;
$reads = 0;
{
    no warnings 'redefine';
    local *Developer::Dashboard::System::Menu::_start = sub { 1 };
    local *Developer::Dashboard::System::Menu::_command_json = sub {
        push @seam_ops, JSON::XS->new->utf8->decode( $_[0] );
        return 1;
    };
    local *Developer::Dashboard::System::Menu::_read_events = sub {
        $reads++;
        $seam_item = $seam_menu->item('cpu.status') if $reads == 1;
        return q{};
    };
    my $checks = 0;
    local *Developer::Dashboard::System::Menu::_running = sub {
        return ++$checks <= 1 ? 1 : 0;
    };
    $seam_menu->run($wireA);
    ok( $seam_item, 'payloads seam: the built cpu item was reached (premise)' );
    my @held = eval { $seam_item->payloads };
    ok( !$@ && @held == 2,
        'payloads seam: the item reads its payloads back as a pair' );
    is_deeply(
        \@held,
        [ $wire_cpu->{hint}, $wire_cpu->{detail} ],
        'payloads seam: the item holds the hint and detail '
          . 'it was built with'
    );
    @seam_ops = ();
    my $set_ok = eval {
        $seam_item->payloads( 'HINT_MARKER_287', 'DETAIL_MARKER_287' );
        1;
    };
    ok( $set_ok, 'payloads seam: the payloads setter accepts the pair' );
    my @payload_ops =
      grep { ( $_->{op} // '' ) eq 'payloads' } @seam_ops;
    is( scalar @payload_ops, 1,
        'payloads seam: the setter sends exactly one payloads command' );
    is_deeply(
        $payload_ops[0],
        {   op     => 'payloads',
            name   => 'cpu.status',
            hint   => 'HINT_MARKER_287',
            detail => 'DETAIL_MARKER_287',
        },
        'payloads seam: the command carries exactly op, name, '
          . 'hint and detail'
    );
    my @now = eval { $seam_item->payloads };
    is_deeply(
        \@now,
        [ 'HINT_MARKER_287', 'DETAIL_MARKER_287' ],
        'payloads seam: after the set the item reads back the new pair'
    );
}

# --- The poll compares payloads beside the icon ---------------
#
# The poll is a closure inside the _dashboard-core script - its
# menu needs the native helper, so the foreground process
# cannot run in a test on this platform. Following t/1085, the
# construction itself is source-pinned: the poll block must
# read the wire entries' hint and detail, compare them between
# the current and next wire sets, and call the item's payloads
# setter with the comparison standing guard before the call,
# so an unchanged cycle emits no payloads command. The
# behavioural premise below is what the comparison reads: a
# fresh capture changes the rebuilt wire entry's payloads. At
# a45c1f4c the poll block never mentions hint or detail and
# never calls a payloads setter - the source pins are red.

_write_file( $value_file, '{"cpu":{"load":123}}' );
my $cpu_run2 = $runner->run_once($cpu_job);
is( $cpu_run2->{exit_code}, 0,
    'poll payloads: the premise run succeeds (premise)' );
my ( undef, undef, $entryB ) = _wire();
like( $entryB->{'cpu.status'}{detail}, qr/\Q{"cpu":{"load":123}}\E/,
    'poll payloads: a wire rebuild after a fresh capture carries '
      . 'the fresh detail (premise)' );
isnt( $entryB->{'cpu.status'}{detail}, $wire_cpu->{detail},
    'poll payloads: the rebuilt detail differs from the earlier '
      . 'wire build, so a comparison has a difference to find (premise)' );

my $core_path =
  File::Spec->catfile( $Bin, '..', 'share', 'private-cli', '_dashboard-core' );
open my $core_fh, '<', $core_path or die "read _dashboard-core: $!";
my $core_source = do { local $/; <$core_fh> };
close $core_fh or die "close _dashboard-core: $!";
my ($poll_block) = $core_source =~
  /(\$poll = sub \{.*?\$current_wire = \$next_wire;\s*\};)/s;
ok( $poll_block, 'poll payloads: the foreground poll block is found (premise)' );
SKIP: {
    skip 'poll block not found', 4 if !$poll_block;
    like( $poll_block, qr/\{hint\}/,
        'poll payloads: the poll reads the wire entries hint' );
    like( $poll_block, qr/\{detail\}/,
        'poll payloads: the poll reads the wire entries detail' );
    like( $poll_block, qr/->payloads\s*\(/,
        'poll payloads: the poll calls the items payloads setter' );
    my $hint_at = index( $poll_block, '{hint}' );
    my $call_at = index( $poll_block, '->payloads(' );
    my $guard_region =
      ( $hint_at >= 0 && $call_at > $hint_at )
      ? substr( $poll_block, $hint_at, $call_at - $hint_at )
      : q{};
    like( $guard_region, qr/\b(?:ne|eq)\b/,
        'poll payloads: a difference comparison on the payloads '
          . 'stands before the setter call, so an unchanged cycle '
          . 'emits no payloads command' );
}

# --- The click sets the payloads at once, too -----------------
#
# After a click-run the live item must take the fresh capture's
# payloads through the same setter, at once, beside the icon
# update - on success and on failure alike. The commands are
# captured at the JSON seam while two clicks are driven through
# the real dispatch: cpu with a fresh value waiting, then the
# toggle collector with its failure flag set. At a45c1f4c the
# click sets only the icon, so no payloads command follows
# either click and the count pins are red.

unlink $toggle_flag;
my $toggle_run2 = $runner->run_once($toggle_job);
is( $toggle_run2->{exit_code}, 0,
    'click payloads: the toggle premise run succeeds (premise)' );
_write_file( $value_file, '{"cpu":{"load":555}}' );
my ( undef, $wireC ) = _wire();
my $click2_menu = Developer::Dashboard::System::Menu->menu();
my @click_ops;
$reads = 0;
{
    no warnings 'redefine';
    local *Developer::Dashboard::System::Menu::_start = sub { 1 };
    local *Developer::Dashboard::System::Menu::_command_json = sub {
        push @click_ops, JSON::XS->new->utf8->decode( $_[0] );
        return 1;
    };
    local *Developer::Dashboard::System::Menu::_read_events = sub {
        $reads++;
        return q{} if $reads == 1;
        if ( $reads == 2 ) {
            return JSON::XS->new->utf8->encode(
                { event => 'click', name => 'cpu.status' } ) . "\n";
        }
        _write_file( $toggle_flag, "fail\n" );
        return JSON::XS->new->utf8->encode(
            { event => 'click', name => 'toggle.status' } ) . "\n";
    };
    my $checks = 0;
    local *Developer::Dashboard::System::Menu::_running = sub {
        return ++$checks <= 3 ? 1 : 0;
    };
    $click2_menu->run($wireC);
}
is( _count_lines($cpu_counter), 5,
    'click payloads: the cpu click ran the collector (premise)' );
my ( undef, undef, $entryC, $sourceC ) = _wire();
is( $sourceC->{'toggle.status'}{status}, 'error',
    'click payloads: the toggle click run failed (premise)' );
my @cpu_payload_ops = grep {
         ( $_->{op} // '' ) eq 'payloads'
      && ( $_->{name} // '' ) eq 'cpu.status'
} @click_ops;
is( scalar @cpu_payload_ops, 1,
    'click payloads: exactly one payloads command follows '
      . 'the successful click' );
is_deeply(
    $cpu_payload_ops[0],
    {   op     => 'payloads',
        name   => 'cpu.status',
        hint   => $entryC->{'cpu.status'}{hint},
        detail => $entryC->{'cpu.status'}{detail},
    },
    'click payloads: the successful click sets the fresh '
      . 'capture payloads at once'
);
my @toggle_payload_ops = grep {
         ( $_->{op} // '' ) eq 'payloads'
      && ( $_->{name} // '' ) eq 'toggle.status'
} @click_ops;
is( scalar @toggle_payload_ops, 1,
    'click payloads: exactly one payloads command follows '
      . 'the failed click' );
is_deeply(
    $toggle_payload_ops[0],
    {   op     => 'payloads',
        name   => 'toggle.status',
        hint   => $entryC->{'toggle.status'}{hint},
        detail => $entryC->{'toggle.status'}{detail},
    },
    'click payloads: the failed click sets the fresh failure '
      . 'payloads at once'
);
my @cpu_icon_ops = grep {
         ( $_->{op} // '' ) eq 'icon'
      && ( $_->{name} // '' ) eq 'cpu.status'
} @click_ops;
ok( @cpu_icon_ops,
    'click payloads: the icon command still accompanies the '
      . 'click, beside the payloads command (premise)' );

done_testing();

__END__

=head1 NAME

t/1102-mac-menu-interactivity.t - pins for issue 287: interactive
macOS menu entries (click to run, hover hint, modal detail).

=head1 PURPOSE

Hold the acceptance criteria of issue 287 at the Perl wire seams:
macmenu-true entries carry a click that runs their collector
once, a hint summary and the full last captured detail; macmenu
off changes nothing; failures and the no-capture case surface in
the same payloads.

=head1 WHY IT EXISTS

The macOS menu entries were display only: a user seeing a stale
or interesting value had no way to act from the menu itself.
Michael asked for click-to-run, a hover hint with the last
captured summary, and a modal detail window behind the hint.
Without pins at the wire seams, the payloads the helper needs
could silently stop being built while the menu still renders.

=head1 WHEN TO USE

Run this file when changing SystemMenu's projection or wire
translation, System::Menu's spec building or event dispatch, or
the collector capture store the payloads are built from.

=head1 HOW TO USE

Run it with prove from the repository root:

  prove -Ilib -Iblib/lib -Iblib/arch t/1102-mac-menu-interactivity.t

The fixtures are real collectors in a temporary home, run
through the real CollectorRunner, so the captured state the
payloads are built from is the state production writes.

=head1 WHAT USES IT

Nothing in production uses this file; it is a test. The Jenkins
proof set runs it with the rest of the suite on the Linux AMD64
leg. The helper's live UI behaviour (hover fade, the modal
window itself) is proven separately on the Mac rig.

=head1 EXAMPLES

The click pins drive a click event for cpu.status through
System::Menu's own dispatch with the native side stubbed, and
read the fixture collector's run counter file to prove exactly
one run happened.

=cut
