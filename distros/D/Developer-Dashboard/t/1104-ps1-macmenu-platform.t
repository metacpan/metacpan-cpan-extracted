use strict;
use warnings;
use utf8;

# Issue 293: a macmenu-true collector leaves the ps1 prompt only
# where a system menu renders its indicator. On macOS the opt-in is
# a move: the collector leaves the prompt line and the system menu
# carries it. On every other platform - Ubuntu, any other Linux,
# Windows, any platform with no system menu rendering it - nothing
# renders the indicator anywhere else, so the collector must render
# on the prompt exactly as a collector without the opt-in does.
#
# These pins stage three fixture collectors in an init-built home -
# one macmenu-true, one without the opt-in, one macmenu-true and
# user-stopped - and render them through both prompt surfaces: the
# Perl renderer (Developer::Dashboard::Prompt) with the platform
# values the surfaces and callers use, and the compiled C ps1
# engine through the staged helper, the way t/1081 drives it. The
# macOS shape is pinned at the Perl seam and at the menu
# projection, because the C engine's own platform answer is
# compile-time and on this leg is always the Linux one. Whatever
# stands red is the fault's seat; whatever stands green is the
# locked guarantee.

use Config ();
use File::Path qw(make_path);
use File::Spec;
use Test::More;

use FindBin qw($Bin);
use lib "$Bin/lib";
use lib "$Bin/../lib";
use lib "$Bin/../blib/lib";
use lib "$Bin/../blib/arch";

use Local::WebSocketProbe;

my $REPO   = File::Spec->rel2abs( File::Spec->catdir( $Bin, '..' ) );
my $HELPER = File::Spec->catfile( $REPO, 'share', 'private-cli', 'ps1' );
my $PATH_SEP = $Config::Config{path_sep};

require Developer::Dashboard::PathRegistry;
require Developer::Dashboard::Config;
require Developer::Dashboard::Collector;
require Developer::Dashboard::IndicatorStore;
require Developer::Dashboard::Prompt;
require Developer::Dashboard::SystemMenu;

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

sub _fixture_home {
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
    # The stop reads as a stop only when it is later than every
    # completion, as in t/1081's epsilon: set the completion back.
    require Developer::Dashboard::JSON;
    my $stop_file = File::Spec->catfile( $paths->collector_dir('stopprobe'), 'status.json' );
    open my $sfh, '<', $stop_file or die $!;
    local $/;
    my $srec = Developer::Dashboard::JSON::json_decode(<$sfh>);
    close $sfh;
    $srec->{last_completed_at} = '2026-01-01T00:00:01';
    $srec->{last_run}          = '2026-01-01T00:00:01';
    open my $sofh, '>', $stop_file or die $!;
    print {$sofh} Developer::Dashboard::JSON::json_encode($srec);
    close $sofh;

    my $store = Developer::Dashboard::IndicatorStore->new( paths => $paths );
    $store->sync_collectors( $config->collectors );
    for my $name (qw(macprobe plainprobe stopprobe)) {
        my $rec = $store->get_indicator($name);
        $store->set_indicator( $name, %{ $rec || {} }, status => 'ok' );
    }
    return ( $home, $paths, $config, $store );
}

sub _run_ps1 {
    my ( $home, @args ) = @_;
    my $cwd = File::Spec->catdir( $home, 'work' );
    my $out = do {
        local $ENV{HOME} = $home;
        local $ENV{DEVELOPER_DASHBOARD_REPO_LIB} = File::Spec->catdir( $REPO, 'lib' );
        local $ENV{PERL5LIB} = join $PATH_SEP,
          File::Spec->catdir( $REPO, 'blib', 'lib' ),
          File::Spec->catdir( $REPO, 'blib', 'arch' ),
          File::Spec->catdir( $REPO, 'lib' ),
          ( $ENV{PERL5LIB} || '' );
        my $raw;
        my $pid = open my $fh, '-|', $^X, $HELPER, '--cwd', $cwd, @args;
        die "cannot run ps1 helper: $!" if !$pid;
        binmode $fh, ':raw';
        { local $/; $raw = <$fh>; }
        close $fh;
        $raw;
    };
    # The helper's output is raw UTF-8 bytes; decode it so the
    # fragment matchers compare characters, as they do against the
    # Perl renderer's character string.
    utf8::decode($out) if defined $out && !utf8::is_utf8($out);
    return defined $out ? $out : '';
}

my ( $home, $paths, $config, $store ) = _fixture_home();

my $mac_rec = $store->get_indicator('macprobe');
ok( $mac_rec && $mac_rec->{macmenu}, 'premise: the synced record carries macmenu true' );

my $prompt = Developer::Dashboard::Prompt->new(
    paths      => $paths,
    indicators => $store,
);
my $cwd = File::Spec->catdir( $home, 'work' );

# The matchers below assert the composed fragment - the ok status
# glyph plus the collector's icon - never a single letter: the
# rendered line carries the fixture home's random path, and a lone
# capital could collide with it and let a cell pass or fail on the
# path instead of the prompt.

# The Perl renderer under every platform value the surfaces and
# callers use. Only 'macos' may hide the opted-in collector.
for my $platform ( 'ubuntu', 'linux', 'windows', undef ) {
    my $label = defined $platform ? $platform : 'no platform';
    my $out = $prompt->render( cwd => $cwd, platform => $platform );
    like( $out, qr/✅M/, "perl prompt ($label): the macmenu collector renders" );
    like( $out, qr/✅P/, "perl prompt ($label): the plain collector renders" );
    unlike( $out, qr/✅S/, "perl prompt ($label): the stopped collector stays off the line" );
}
{
    my $out = $prompt->render( cwd => $cwd, platform => 'macos' );
    unlike( $out, qr/✅M/, 'perl prompt (macos): the macmenu collector leaves the line' );
    like( $out, qr/✅P/, 'perl prompt (macos): the plain collector still renders' );
    unlike( $out, qr/✅S/, 'perl prompt (macos): the stopped collector stays off the line' );
}

# The C engine through the staged helper, the production supply on
# this leg: its own platform answer, no caller-supplied value.
{
    my $out = _run_ps1( $home, '--mode', 'compact' );
    like( $out, qr/✅M/, 'C ps1 (compact): the macmenu collector renders' );
    like( $out, qr/✅P/, 'C ps1 (compact): the plain collector renders' );
    unlike( $out, qr/✅S/, 'C ps1 (compact): the stopped collector stays off the line' );
}
{
    my $out = _run_ps1( $home, '--mode', 'tmux-status-top', '--width', '200' );
    like( $out, qr/✅M/, 'C ps1 (tmux status): the macmenu collector renders' );
    like( $out, qr/✅P/, 'C ps1 (tmux status): the plain collector renders' );
}

# The macOS shape at the menu seam: on macOS the moved collector is
# carried by the menu projection; on Ubuntu nothing is projected
# for it, which is exactly why the prompt must keep it there.
{
    my @states = map { $store->get_indicator($_) } qw(macprobe plainprobe stopprobe);
    my $mac_items = Developer::Dashboard::SystemMenu->items_for_platform(
        config     => $config->merged,
        indicators => \@states,
        platform   => 'macos',
    );
    my ($summary) = grep { ( $_->{name} || '' ) eq 'D2' } @{$mac_items};
    ok( $summary, 'menu (macos): a summary item stands' );
    my @names = map { $_->{name} || '' } @{ $summary->{menu} || [] };
    ok( ( grep { $_ eq 'macprobe' } @names ), 'menu (macos): the macmenu collector is carried' );

    my $ubuntu_items = Developer::Dashboard::SystemMenu->items_for_platform(
        config     => $config->merged,
        indicators => \@states,
        platform   => 'ubuntu',
    );
    my $flat = join( ' ', map { $_->{name} || '' } @{$ubuntu_items} );
    unlike( $flat, qr/macprobe/, 'menu (ubuntu): no menu item carries the macmenu collector' );
}

done_testing();

__END__

=pod

=head1 NAME

t/1104-ps1-macmenu-platform.t - a macmenu-true collector leaves the ps1 prompt only where a system menu renders it

=head1 PURPOSE

Pins issue 293: the macmenu opt-in is a move to the system menu on
macOS only. On every platform with no system menu rendering the
indicator, the collector renders on the d2 ps1 prompt exactly as a
collector without the opt-in does, in both the Perl prompt
renderer and the compiled C ps1 engine.

=head1 WHY IT EXISTS

Both renderers carry a macOS-only gate on their face, so a fault
here sits in how the surfaces and their callers compose - the
platform vocabulary differs across surfaces (the menu layer names
Linux 'ubuntu', the C engine's own platform function names it
'linux'), and several callers supply the platform value. Without
pins at the composition, a change to any caller or vocabulary can
silently hide a collector on platforms where nothing else renders
it, leaving it invisible everywhere.

=head1 WHEN TO USE

Run this file when changing Prompt.pm's indicator parts, the C
ps1 engine's indicator parts or its platform function,
SystemMenu's platform projection, the platform values any caller
supplies to a renderer, or the collector sync that carries the
macmenu key into the indicator record.

=head1 HOW TO USE

Run it under prove from the repository root:

  prove -Ilib -Iblib/lib -Iblib/arch t/1104-ps1-macmenu-platform.t

The file builds its own fixture home through the product's init,
syncs three fixture collectors (macmenu-true, plain, and
macmenu-true user-stopped), and renders through the Perl renderer
under each platform value and through the staged ps1 helper.

=head1 WHAT USES IT

The release metadata suite (t/15) requires the full POD heads this
file carries. The neighbouring prompt and menu suites (t/1081,
t/1070, t/1079, t/1085, t/74) cover the adjacent surfaces.

=head1 EXAMPLES

Example: the Perl renderer under platform 'ubuntu' shows the
macmenu collector's fragment on the prompt line, while under
'macos' the same render omits it and the menu projection for
'macos' carries the collector instead.

=cut
