use strict;
use warnings;
use utf8;

# Issue 294: the browser dashboard's top indicator bar follows the
# prompt rule for indicators moved to the system menu. Under issue
# 293 a macmenu-true collector leaves the prompt only where a system
# menu renders its indicator - on macOS - and renders on the prompt
# everywhere else. The top bar must do the same: absent from the bar
# exactly where it is absent from the prompt, present exactly where
# the prompt renders it, under one shared rule.
#
# Every path that puts an indicator on the bar - the server render's
# summary, the live repaint's full snapshot, the live repaint's
# single rows, and the /system/status route - draws on the one
# payload built by IndicatorStore::page_header_payload, so these
# pins stage that payload: the platform supplied as a named value in
# the same vocabulary the prompt's callers use ('macos', 'ubuntu',
# 'linux', 'windows', or no value), the records synced through the
# product's own sync from three fixture collectors - one
# macmenu-true, one without the opt-in, one macmenu-true and
# user-stopped. The array component carries the first render and the
# snapshot repaint; the hash component carries the rows the
# single-row repaint slices from, so both are asserted.

use File::Path qw(make_path);
use File::Spec;
use Test::More;

use FindBin qw($Bin);
use lib "$Bin/lib";
use lib "$Bin/../lib";
use lib "$Bin/../blib/lib";
use lib "$Bin/../blib/arch";

use Local::WebSocketProbe;

require Developer::Dashboard::PathRegistry;
require Developer::Dashboard::Config;
require Developer::Dashboard::Collector;
require Developer::Dashboard::IndicatorStore;

my @JOBS = (
    {   name      => 'macprobe',
        command   => 'true',
        cwd       => 'home',
        interval  => 60,
        indicator => { name => 'macprobe', icon => 'M', label => 'MacProbe', macmenu => 1, priority => 1 },
    },
    {   name      => 'plainprobe',
        command   => 'true',
        cwd       => 'home',
        interval  => 60,
        indicator => { name => 'plainprobe', icon => 'P', label => 'PlainProbe', priority => 1 },
    },
    {   name      => 'stopprobe',
        command   => 'true',
        cwd       => 'home',
        interval  => 60,
        indicator => { name => 'stopprobe', icon => 'S', label => 'StopProbe', macmenu => 1, priority => 1 },
    },
);

my $home = Local::WebSocketProbe::make_home();
make_path( File::Spec->catdir( $home, 'work' ) );
my @roots = grep { -d } map { "$home/$_" } qw(projects src work);
my $paths = Developer::Dashboard::PathRegistry->new(
    home            => $home,
    cwd             => File::Spec->catdir( $home, 'work' ),
    workspace_roots => \@roots,
    project_roots   => \@roots,
);
my $config = Developer::Dashboard::Config->for_path_config($paths);
my $global = $config->load_global;
$global->{collectors} = [@JOBS];
$config->save_global($global);

my $collector = Developer::Dashboard::Collector->new( paths => $paths );
for my $name (qw(macprobe plainprobe stopprobe)) {
    $collector->mark_run_started( $name, { last_started_at => '2026-01-01T00:00:00' } );
    $collector->mark_run_finished( $name, exit_code => 0 );
}
$collector->record_stopped('stopprobe');

my $store = Developer::Dashboard::IndicatorStore->new( paths => $paths );
$store->sync_collectors( $config->collectors );
for my $name (qw(macprobe plainprobe stopprobe)) {
    my $rec = $store->get_indicator($name);
    $store->set_indicator( $name, %{ $rec || {} }, status => 'ok' );
}
my @records = $store->list_indicators;

my $mac_rec = $store->get_indicator('macprobe');
ok( $mac_rec && $mac_rec->{macmenu}, 'premise: the synced record carries macmenu true' );

sub _progs {
    my ($payload) = @_;
    return map { $_->{prog} } @{ $payload->{array} || [] };
}

sub _payload {
    my (%args) = @_;
    return $store->page_header_payload( indicators => [@records], %args );
}

# macOS: the opted-in collector is on neither the prompt nor the
# bar. The plain collector and the user-stopped collector stand
# exactly as they do today.
{
    my $payload = _payload( platform => 'macos' );
    my @progs = _progs($payload);
    ok( !( grep { $_ eq 'macprobe' } @progs ),
        'top bar (macos): the macmenu collector is absent from the payload array' );
    ok( !exists $payload->{hash}{macprobe},
        'top bar (macos): the macmenu collector is absent from the payload hash (the row path)' );
    ok( ( grep { $_ eq 'plainprobe' } @progs ),
        'top bar (macos): the plain collector still renders' );
    ok( ( grep { $_ eq 'stopprobe' } @progs ),
        'top bar (macos): the user-stopped collector stands as today' );
    ok( $payload->{status} && ref( $payload->{status} ) eq 'HASH',
        'top bar (macos): the payload status map is intact' );
}

# Every other platform supply, and no supply at all: the opted-in
# collector renders on the bar exactly as a collector without the
# opt-in does, because nothing else renders it there.
for my $platform ( 'ubuntu', 'linux', 'windows', undef ) {
    my $label = defined $platform ? $platform : 'no platform';
    my %args = defined $platform ? ( platform => $platform ) : ();
    my $payload = _payload(%args);
    my @progs = _progs($payload);
    ok( ( grep { $_ eq 'macprobe' } @progs ),
        "top bar ($label): the macmenu collector renders in the payload array" );
    ok( $payload->{hash}{macprobe},
        "top bar ($label): the macmenu collector renders in the payload hash (the row path)" );
    ok( ( grep { $_ eq 'plainprobe' } @progs ),
        "top bar ($label): the plain collector renders" );
    ok( ( grep { $_ eq 'stopprobe' } @progs ),
        "top bar ($label): the user-stopped collector stands as today" );
}

done_testing();

__END__

=pod

=head1 NAME

t/1105-topbar-macmenu-rule.t - the browser top bar follows the prompt rule for indicators moved to the system menu

=head1 PURPOSE

Pins issue 294: the browser dashboard's top indicator bar applies
the same rule as the d2 ps1 prompt, as settled by issue 293 - a
macmenu-true collector is absent from the bar exactly where it is
absent from the prompt (macOS, where a system menu renders it) and
present exactly where the prompt renders it (every other platform).

=head1 WHY IT EXISTS

Every path that puts an indicator on the bar - the server render,
the live repaint's full snapshot, the live repaint's single rows,
and the /system/status route - draws on the one payload built by
IndicatorStore::page_header_payload, whose builder applied no
macmenu or platform rule at all: a collector that had moved to the
macOS system menu still stood on the browser top bar, and a fix
applied to only one consumer would let the single-row repaint put
it back. These pins hold the shared payload, array and hash alike,
to the prompt's rule so no path can diverge.

=head1 WHEN TO USE

Run this file when changing IndicatorStore::page_header_items or
page_header_payload, the platform supply any caller passes to
them, the collector sync that carries the macmenu key into the
indicator record, or any consumer of the page-header payload
(the page chrome summary, the WebSocket collectors producer, the
/system/status route).

=head1 HOW TO USE

Run it under prove from the repository root:

  prove -Ilib -Iblib/lib -Iblib/arch t/1105-topbar-macmenu-rule.t

The file builds its own fixture home through the product's init,
syncs three fixture collectors (macmenu-true, plain, and
macmenu-true user-stopped), and reads the page-header payload
under each platform supply.

=head1 WHAT USES IT

The release metadata suite (t/15) requires the full POD heads this
file carries. The neighbouring prompt and web suites (t/1104,
t/1090, t/1060, t/1071) cover the adjacent surfaces.

=head1 EXAMPLES

Example: under platform 'macos' the payload carries no macprobe
row in either its array or its hash, while under 'ubuntu' the same
payload carries macprobe alongside the plain and stopped
collectors, exactly as the prompt renders them.

=cut
