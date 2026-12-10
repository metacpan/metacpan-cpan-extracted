use strict;
use warnings;

# t/1072-system-menu-symbols.t - item 90 pins: the macOS menu bar item
# renders the four counts as symbols, its menu entries are live items,
# and each entry shows the collector the way d2 ps1 shows it. Item 86
# pinned the behaviour (opt-in, buckets, live counts, membership at
# start); what shipped rendered the title as bare numbers and the
# entries as greyed text, which is not what was asked for. These pins
# hold the rendering: the title string the helper is handed, the
# enabled state of the entries, and the entry text against the ps1
# rendering of the same collector in the same state.

use Test::More;
use File::Temp qw(tempdir);
use FindBin qw($Bin);
use lib "$Bin/../lib";
use lib "$Bin/lib";

use Developer::Dashboard::IndicatorStore ();
use Developer::Dashboard::PathRegistry   ();
use Developer::Dashboard::SystemMenu     ();

my $GREEN = "\N{U+1F7E2}";
my $RED   = "\N{U+1F534}";
my $ORANGE = "\N{U+1F7E0}";
my $PAUSE = "\N{U+23F8}\N{U+FE0F}";

sub _title {
    my ( $good, $done, $collecting, $not_started ) = @_;
    my $face =
        $done >= 1        ? "\N{U+1F648}"
      : $collecting >= 1  ? "\N{U+1F412}"
      : $not_started >= 1 ? "\N{U+1F649}"
      : $good >= 1        ? "\N{U+1F435}"
      :                     "\N{U+1F64A}";
    my @pairs = (
        ( $good       ? "$GREEN$good"             : () ),
        ( $done       ? "$RED$done"               : () ),
        ( $collecting ? "$ORANGE$collecting"       : () ),
        ( $not_started ? "$PAUSE$not_started"      : () ),
    );
    return @pairs ? join( ' ', $face, @pairs ) : $face;
}

sub _config {
    return {
        collectors => [
            { name => 'build.status', indicator => { icon => 'B' } },
            { name => 'tests.status', indicator => { macmenu => 1, icon => 'T' } },
            { name => 'alpha.status', indicator => { macmenu => 1, icon => 'A' } },
            { name => 'beta.status',  indicator => { macmenu => 1, icon => 'E' } },
            { name => 'gamma.status', indicator => { macmenu => 1, icon => 'G' } },
        ],
    };
}

sub _ps1_part {
    my ( $store, $name ) = @_;
    my $record = $store->get_indicator($name);
    my $icon  = defined $record->{icon}  ? $record->{icon}  : q{};
    my $label = defined $record->{label} ? $record->{label} : $record->{name};
    return join( q{}, grep { defined && $_ ne q{} }
        $store->prompt_status_icon($record), $icon, $label );
}

my $home = tempdir( CLEANUP => 1 );
local $ENV{HOME} = $home;
chdir $home or die "Unable to chdir to $home: $!";
my $paths = Developer::Dashboard::PathRegistry->new;
my $store = Developer::Dashboard::IndicatorStore->new( paths => $paths );
my $config = _config();
$store->sync_collectors( $config->{collectors} );

sub _save {
    my ( $name, %fields ) = @_;
    my $record = $store->get_indicator($name) || {};
    $store->set_indicator( $name, %$record, %fields );
}

# Settled states: tests ok, alpha running, beta error, gamma untouched.
_save( 'tests.status', status => 'ok',    label => 'Tests' );
_save( 'alpha.status', status => 'running', label => 'Alpha' );
_save( 'beta.status',  status => 'error', label => 'Beta' );
_save( 'gamma.status', label => 'Gamma' );

my $summary = Developer::Dashboard::SystemMenu->items_for_platform(
    config     => $config,
    indicators => [ $store->list_indicators ],
    platform   => 'macos',
)->[0];

my $wire = eval {
    Developer::Dashboard::SystemMenu->wire_items( [$summary] );
};
my $wire_error = $@ // q{};

# --- A1 at the helper: the root item carries the symbol title -------
ok( $wire && !$wire_error, 'wire: the summary translates for the helper without error' )
    or diag "wire_items error: $wire_error";
is( $wire->[0]{name}, 'D2', 'wire: the root item is the D2 item' );
is( $wire->[0]{icon}, _title( 1, 1, 1, 1 ),
    'A1: the title the helper is handed is the state face then each non-zero symbol with its count beside it' );

# --- A3: the entries are live items, not greyed text ----------------
my @entries = @{ $wire->[0]{menu} // [] };
is( scalar @entries, 4, 'A3: one entry per opted-in collector' );
my %wire_entry = map { $_->{name} => $_ } @entries;
for my $summary_entry ( @{ $summary->{menu} } ) {
    my $entry = $wire_entry{ $summary_entry->{name} } // {};
    ok( exists $entry->{click} && defined $entry->{click} && $entry->{click} ne q{},
        "A3: the entry for $summary_entry->{name} carries a click, so it renders as a live menu item" );
}

# --- A4: each entry shows the collector as d2 ps1 shows it ----------
for my $summary_entry ( @{ $summary->{menu} } ) {
    my $entry = $wire_entry{ $summary_entry->{name} } // {};
    is( $entry->{icon}, _ps1_part( $store, $summary_entry->{name} ),
        "A4: the entry for $summary_entry->{name} reads as d2 ps1 renders that collector" );
}
is_deeply( [ map { $_->{name} } @entries ],
    [qw(tests.status alpha.status beta.status gamma.status)],
    'A4: the entries stay in configuration order' );

# --- A2 at the helper: movement moves the symbol counts and text ----
_save( 'beta.status', status => 'ok' );
my %by_name = map { $_->{name} => $_ } $store->list_indicators;
my $states = [
    map {
        my $record = $by_name{ $_->{name} };
        +{
            name           => $_->{name},
            running        => $record->{status} eq 'running' ? 1 : 0,
            last_exit_code => $record->{status} eq 'ok' ? 0
              : $record->{status} eq 'error' ? 1 : undef,
        }
    } @{ $summary->{menu} }
];
my $moved = Developer::Dashboard::SystemMenu->refresh_summary( $summary, $states );
my $moved_wire = eval { Developer::Dashboard::SystemMenu->wire_items( [$moved] ) };
is( $moved_wire->[0]{icon}, _title( 2, 0, 1, 1 ),
    'A2: when a collector moves, its count moves between the symbols in the title the helper is handed' );
my ($beta_entry) = grep { $_->{name} eq 'beta.status' } @{ $moved_wire->[0]{menu} };
_save( 'beta.status', status => 'ok' );
is( $beta_entry->{icon}, _ps1_part( $store, 'beta.status' ),
    'A2: the moved entry text follows the collector into its new state, as ps1 renders it' );

# --- A4, the templated icon Michael actually runs -------------------
# A collector's configured icon can be a template ("[% cpu.load %]
# CPU"): sync stores it as the record's icon_template with the icon
# itself empty, and a run writes the rendered text into the icon.
# ps1 reads the icon, so the entry must read the rendered text too,
# never the template.
my $home2 = tempdir( CLEANUP => 1 );
local $ENV{HOME} = $home2;
chdir $home2 or die "Unable to chdir to $home2: $!";
my $store2 = Developer::Dashboard::IndicatorStore->new(
    paths => Developer::Dashboard::PathRegistry->new );
my $config2 = {
    collectors => [
        {   name      => 'cpu.status',
            indicator => { macmenu => 1, icon => '[% cpu.load %] CPU' },
        },
    ],
};
$store2->sync_collectors( $config2->{collectors} );
my $cpu_record = $store2->get_indicator('cpu.status');
is( $cpu_record->{icon_template}, '[% cpu.load %] CPU',
    'A4 template: sync holds the configured template as icon_template' );
$store2->set_indicator( 'cpu.status', %$cpu_record,
    status => 'ok', label => 'CPU', icon => '7 CPU' );
my $summary2 = Developer::Dashboard::SystemMenu->items_for_platform(
    config     => $config2,
    indicators => [ $store2->list_indicators ],
    platform   => 'macos',
)->[0];
my $wire2 = eval { Developer::Dashboard::SystemMenu->wire_items( [$summary2] ) };
my ($cpu_entry) = @{ $wire2->[0]{menu} // [] };
is( $cpu_entry->{icon}, _ps1_part( $store2, 'cpu.status' ),
    'A4 template: the entry for a templated collector reads as ps1 renders it, from the rendered icon' );
unlike( $cpu_entry->{icon} // q{}, qr/\[%/,
    'A4 template: the entry text never carries the raw template' );

# --- The paused-only face: hear-no-evil -----------------------------
my $home3 = tempdir( CLEANUP => 1 );
local $ENV{HOME} = $home3;
chdir $home3 or die "Unable to chdir to $home3: $!";
my $store3 = Developer::Dashboard::IndicatorStore->new(
    paths => Developer::Dashboard::PathRegistry->new );
my $config3 = {
    collectors => [
        { name => 'solo.status', indicator => { macmenu => 1, icon => 'O' } },
    ],
};
$store3->sync_collectors( $config3->{collectors} );
my $solo = Developer::Dashboard::SystemMenu->items_for_platform(
    config     => $config3,
    indicators => [ $store3->list_indicators ],
    platform   => 'macos',
)->[0];
my $solo_wire = eval { Developer::Dashboard::SystemMenu->wire_items( [$solo] ) };
is( $solo_wire->[0]{icon}, _title( 0, 0, 0, 1 ),
    'face: with only the paused bucket non-zero the title face is hear-no-evil, over the pause count alone' );

done_testing();

__END__

=head1 NAME

t/1072-system-menu-symbols.t - item 90 rendering pins for the macOS menu item

=head1 PURPOSE

Pin the rendering Michael asked for on the macOS menu bar item: the
title carries the four bucket symbols with their counts, the opened
menu entries are live items rather than greyed text, and each entry
shows its collector the way d2 ps1 shows it.

=head1 WHY IT EXISTS

Item 86 shipped the behaviour with a plain-text title of bare numbers
and greyed entries, losing the symbols from the original request.
These pins hold the symbol title, the entries' enabled state and the
ps1 entry text so the rendering cannot drift back.

=head1 WHEN TO USE

Run when the macOS menu projection, the helper translation or the
prompt status rendering changes.

=head1 HOW TO USE

Run with prove from the repository root:

    prove -Ilib t/1072-system-menu-symbols.t

=head1 WHAT USES IT

The item 90 TDD branch; Owen's implementation on the foreground and
helper side is measured against it, and the Mac desktop proof grades
the visible result against the same strings.

=head1 EXAMPLES

The settled four-collector case hands the helper a root item whose
title reads the see-no-evil face (a red count is present), then the
green symbol with 1, the red symbol with 1, the orange symbol with
1 and the pause symbol with 1.

=cut
