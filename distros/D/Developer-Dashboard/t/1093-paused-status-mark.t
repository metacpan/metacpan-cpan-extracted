use strict;
use warnings;
use utf8;

# Issue 261 pins: a paused collector is counted by the menu title in its
# pause bucket, with the pause glyph, but every surface that draws a mark
# for the same status - the menu entries, the Perl prompt, the browser
# page's status icons and (in t/1081's battery) the C prompt engine -
# renders the error alarm mark for it, because the status classification
# files the paused word among the error words in every copy it keeps.
# These pins state the paused mark as a literal expectation - the pause
# glyph itself, never composed through the helper under test, so the
# classification cannot drift silently again - and they pin the error
# and ok classes exactly as they stand today, so the fix moves the one
# word and nothing else. The C engine's render of the same state is
# pinned in t/1081-ps1-output-battery.t's paused case.

use Test::More;
use File::Path qw(make_path);
use File::Spec;
use FindBin qw($Bin);
use lib "$Bin/lib";
use lib "$Bin/../lib";
use lib "$Bin/../blib/lib";
use lib "$Bin/../blib/arch";

use Local::WebSocketProbe;

my $PAUSE = "\x{23F8}\x{FE0F}";
my $ALARM = "\x{1F6A8}";
my $TICK  = "\x{2705}";

my $PAUSE_ENTITY = '&#x23F8;&#xFE0F;';
my $ALARM_ENTITY = '&#x1F6A8;';

sub _fixture_home {
    my $home = Local::WebSocketProbe::make_home();
    make_path( File::Spec->catdir( $home, 'work' ) );
    my @roots = grep { -d } map { "$home/$_" } qw(projects src work);
    require Developer::Dashboard::PathRegistry;
    require Developer::Dashboard::Config;
    my $paths = Developer::Dashboard::PathRegistry->new(
        home            => $home,
        cwd             => File::Spec->catdir( $home, 'work' ),
        workspace_roots => \@roots,
        project_roots   => \@roots,
    );
    my $config = Developer::Dashboard::Config->for_path_config($paths);
    my $global = $config->load_global;
    $global->{collectors} = [
        { name => 'menupaused', command => 'true', cwd => 'home', interval => 60,
          indicator => { icon => 'P', macmenu => 1 } },
        { name => 'menuerror', command => 'true', cwd => 'home', interval => 60,
          indicator => { icon => 'E', macmenu => 1 } },
        { name => 'menuok', command => 'true', cwd => 'home', interval => 60,
          indicator => { icon => 'G', macmenu => 1 } },
        { name => 'promptpaused', command => 'true', cwd => 'home', interval => 60,
          indicator => { icon => 'P' } },
        { name => 'prompterror', command => 'true', cwd => 'home', interval => 60,
          indicator => { icon => 'E' } },
        { name => 'promptok', command => 'true', cwd => 'home', interval => 60,
          indicator => { icon => 'G' } },
        { name => 'plainnote', command => 'true', cwd => 'home', interval => 60,
          indicator => { icon => 'N' } },
    ];
    $config->save_global($global);
    return ( $home, $paths, $config );
}

sub _set_indicator_fields {
    my ( $paths, $name, %fields ) = @_;
    require Developer::Dashboard::JSON;
    for my $root ( $paths->indicators_roots ) {
        my $file = File::Spec->catfile( $root, $name, 'status.json' );
        next if !-f $file;
        open my $fh, '<', $file or die $!;
        local $/;
        my $rec = Developer::Dashboard::JSON::json_decode(<$fh>);
        close $fh;
        $rec->{$_} = $fields{$_} for keys %fields;
        open my $out, '>', $file or die $!;
        print {$out} Developer::Dashboard::JSON::json_encode($rec);
        close $out;
        return $file;
    }
    die "no indicator record file for $name";
}

my ( $home, $paths, $config ) = _fixture_home();
require Developer::Dashboard::IndicatorStore;
my $store = Developer::Dashboard::IndicatorStore->new( paths => $paths );
$store->sync_collectors( $config->collectors );
_set_indicator_fields( $paths, 'menupaused',   status => 'paused' );
_set_indicator_fields( $paths, 'menuerror',    status => 'error' );
_set_indicator_fields( $paths, 'menuok',       status => 'ok' );
_set_indicator_fields( $paths, 'promptpaused', status => 'paused' );
_set_indicator_fields( $paths, 'prompterror',  status => 'error' );
_set_indicator_fields( $paths, 'promptok',     status => 'ok' );
_set_indicator_fields( $paths, 'plainnote',    status => 'error', managed_by_collector => 0 );
my @records = $store->list_indicators;
my %record = map { $_->{name} => $_ } @records;

subtest 'the classification itself: paused is the pause glyph, literally' => sub {
    is( Developer::Dashboard::IndicatorStore->prompt_status_icon( $record{promptpaused} ),
        $PAUSE, 'paused resolves to the pause glyph, stated literally' );
    for my $word (qw(error stopped down dirty insecure reloading missing wrong)) {
        is( Developer::Dashboard::IndicatorStore->prompt_status_icon( { status => $word, icon => 'X' } ),
            $ALARM, "error class unchanged: $word keeps the alarm mark" );
    }
    for my $word (qw(ok running secure clean yes)) {
        is( Developer::Dashboard::IndicatorStore->prompt_status_icon( { status => $word, icon => 'X' } ),
            $TICK, "ok class unchanged: $word keeps the tick" );
    }
};

subtest 'menu entries: the paused entry carries the pause glyph' => sub {
    require Developer::Dashboard::SystemMenu;
    my $items = Developer::Dashboard::SystemMenu->items_for_platform(
        config     => $config->merged,
        indicators => \@records,
        platform   => 'macos',
    );
    my $wire = Developer::Dashboard::SystemMenu->wire_items($items);
    my %entry = map { $_->{name} => $_ } @{ $wire->[0]{menu} };
    is( $entry{menupaused}{icon}, $PAUSE . 'P',
        'menu: the paused entry is the pause glyph before its icon' );
    is( $entry{menuerror}{icon}, $ALARM . 'E',
        'menu: the error entry keeps the alarm mark' );
    is( $entry{menuok}{icon}, $TICK . 'G',
        'menu: the ok entry keeps the tick' );
    is( $wire->[0]{icon}, "\x{1F648} \x{1F7E2}1 \x{1F534}1 \x{23F8}\x{FE0F}1",
        'menu: the title counts, buckets and face are unchanged' );
};

subtest 'the Perl prompt: the paused indicator carries the pause glyph' => sub {
    require Developer::Dashboard::Prompt;
    my $prompt = Developer::Dashboard::Prompt->new(
        paths      => $paths,
        indicators => $store,
        config     => $config,
    );
    my $rendered = $prompt->render( platform => 'macos', mode => 'compact' );
    ok( index( $rendered, $PAUSE . 'P' ) >= 0,
        'prompt: the paused indicator renders the pause glyph before its icon' );
    ok( index( $rendered, $ALARM . 'E' ) >= 0,
        'prompt: the error indicator keeps the alarm mark' );
    ok( index( $rendered, $TICK . 'G' ) >= 0,
        'prompt: the ok indicator keeps the tick' );
    ok( index( $rendered, $ALARM . 'P' ) < 0,
        'prompt: no paused indicator carries the alarm mark' );
};

subtest 'browser status icons: the paused collector carries the pause glyph' => sub {
    my @items = $store->page_header_items( \@records );
    my %item = map { $_->{prog} => $_ } @items;
    is( $item{promptpaused}{status}, $PAUSE_ENTITY,
        'browser: the paused collector status icon is the pause glyph entity' );
    is( $item{prompterror}{status}, '&#x1F534;',
        'browser: a collector-managed error record keeps its red circle' );
    is( $item{plainnote}{status}, $ALARM_ENTITY,
        'browser: an unmanaged error record keeps the alarm entity' );
    my $payload = $store->page_header_payload( indicators => \@records );
    isnt( $payload->{status}{error}{paused} // $ALARM_ENTITY, $ALARM_ENTITY,
        'browser: the shared status map no longer files paused as an error' );
};

done_testing();

__END__

=head1 NAME

t/1093-paused-status-mark.t - issue 261 pins for the paused status mark

=head1 PURPOSE

Pins the paused state's mark as the pause glyph on the menu entries, the
Perl prompt and the browser status icons, with the error and ok classes
unchanged and the menu title's counts, buckets and face unchanged.

=head1 WHY IT EXISTS

The menu title counted a paused collector as paused while every entry
mark for the same status rendered the error alarm, because the status
classification filed paused among the error words in each of its copies.
The replication behind issue 261 observed the alarm on all four surfaces
for one staged paused record.

=head1 WHEN TO USE

Run when the status-icon classification, the prompt render, the page
header items or the menu wire text changes.

=head1 HOW TO USE

Run with prove in the usual way. The fixture states are set through the
product's own writers; the paused expectations are stated as literals.

=head1 WHAT USES IT

Nothing in the product uses this file; it is a test.

=head1 EXAMPLES

    prove -Ilib -Iblib/lib -Iblib/arch t/1093-paused-status-mark.t

=cut
