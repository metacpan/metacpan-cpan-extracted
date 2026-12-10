use strict;
use warnings;

# t/1075-system-menu-icon-live-path.t - item 90 fix pins. Two defects
# the desktop proof found in the shipped rendering, pinned through
# the live arrival path and against ps1's own output:
#
# 1. A templated collector's entry carried the raw template. The
#    projection fell back to the collector's configured icon when the
#    record held none, and at serve start no run has materialized the
#    record yet, so the fallback fired in the normal state; and the
#    refresh re-derived statuses alone, freezing the entry's icon for
#    the life of the service. ps1 does the opposite at both points:
#    it reads the record live, with no configured fallback.
#
# 2. Michael's amendment: a macmenu-true collector is MOVED to the
#    menu on macOS - it no longer appears in the d2 ps1 prompt line.
#    Off macOS ps1 keeps it, and the dashboard is untouched.

use Test::More;
use File::Temp qw(tempdir);
use File::Spec ();
use FindBin qw($Bin);
use lib "$Bin/../lib";
use lib "$Bin/lib";

use Developer::Dashboard::Collector       ();
use Developer::Dashboard::CollectorRunner ();
use Developer::Dashboard::FileRegistry    ();
use Developer::Dashboard::IndicatorStore  ();
use Developer::Dashboard::PathRegistry    ();
use Developer::Dashboard::Prompt          ();
use Developer::Dashboard::RuntimeManager  ();
use Developer::Dashboard::SystemMenu      ();

my $TEMPLATE = '[% cpu.load %] CPU';
my $GREEN  = "\N{U+1F7E2}";
my $RED    = "\N{U+1F534}";
my $ORANGE = "\N{U+1F7E0}";
my $PAUSE  = "\N{U+23F8}\N{U+FE0F}";

sub _write_file {
    my ( $path, $content ) = @_;
    open my $fh, '>', $path or die "Unable to write $path: $!";
    print {$fh} $content;
    close $fh or die "Unable to close $path: $!";
    return;
}

# -------------------------------------------------------------------
# Cases 1-3: the templated icon through the live arrival path.
# -------------------------------------------------------------------
my $home = tempdir( CLEANUP => 1 );
local $ENV{HOME} = $home;
chdir $home or die "Unable to chdir to $home: $!";

my $paths = Developer::Dashboard::PathRegistry->new(
    home            => $home,
    workspace_roots => [ File::Spec->catdir( $home, 'workspace' ) ],
);
my $files     = Developer::Dashboard::FileRegistry->new( paths => $paths );
my $collector_store = Developer::Dashboard::Collector->new( paths => $paths );
my $store     = Developer::Dashboard::IndicatorStore->new( paths => $paths );
my $runner    = Developer::Dashboard::CollectorRunner->new(
    collectors => $collector_store,
    files      => $files,
    indicators => $store,
    paths      => $paths,
);

my $cpu_job = {
    name    => 'cpu.status',
    command => q{printf '{"cpu":{"load":7}}'},
    cwd     => $home,
    indicator => { macmenu => 1, icon => $TEMPLATE },
};
my $plain_job = {
    name      => 'plain.status',
    indicator => { macmenu => 1, icon => 'P', label => 'Plain' },
};
my $config = { collectors => [ $cpu_job, $plain_job ] };

sub _project {
    my ($indicators) = @_;
    return Developer::Dashboard::SystemMenu->items_for_platform(
        config     => $config,
        indicators => $indicators,
        platform   => 'macos',
    )->[0];
}

sub _entry {
    my ( $summary, $name ) = @_;
    my ($entry) = grep { $_->{name} eq $name } @{ $summary->{menu} // [] };
    return $entry // {};
}

# --- Case 1: the before state ---------------------------------------
my $at_start = _project( [] );
is( _entry( $at_start, 'cpu.status' )->{icon}, q{},
    'before: with no record at projection time the entry icon is empty, as the record will hold it' );
unlike( _entry( $at_start, 'cpu.status' )->{icon} // q{}, qr/\[%/,
    'before: the entry icon is never the raw template' );
is( _entry( $at_start, 'plain.status' )->{icon}, 'P',
    'before: a plain configured icon keeps its standing with no record' );

my $iconless = _project( [ { name => 'cpu.status', status => 'missing', label => 'CPU' } ] );
is( _entry( $iconless, 'cpu.status' )->{icon}, q{},
    'before: a record with no defined icon projects an empty entry icon, not the configured template' );

my $wire_start = eval { Developer::Dashboard::SystemMenu->wire_items( [$at_start] ) };
my ($wire_cpu) = grep { $_->{name} eq 'cpu.status' } @{ $wire_start->[0]{menu} // [] };
unlike( $wire_cpu->{icon} // q{}, qr/\[%/,
    'before: the text handed to the helper carries no raw template' );

# --- Case 2: the after state, through sync and a real run -----------
$store->sync_collectors( $config->{collectors} );
my $synced = $store->get_indicator('cpu.status');
is( $synced->{icon_template}, $TEMPLATE,
    'after: sync holds the template as icon_template (premise)' );
my $run = $runner->run_once($cpu_job);
is( $run->{exit_code}, 0, 'after: the collector run succeeds (premise)' );
my $live_record = $store->get_indicator('cpu.status');
is( $live_record->{icon}, '7 CPU',
    'after: the run materializes the rendered icon into the record (premise)' );

my $after = _project( [ $store->list_indicators ] );
is( _entry( $after, 'cpu.status' )->{icon}, '7 CPU',
    'after: the projected entry icon is the rendered value from the record' );

my $prompt = Developer::Dashboard::Prompt->new( indicators => $store, paths => $paths );
my $ps1_line = $prompt->render( mode => 'extended' );
my $wire_after = eval { Developer::Dashboard::SystemMenu->wire_items( [$after] ) };
my ($wire_cpu_after) = grep { $_->{name} eq 'cpu.status' } @{ $wire_after->[0]{menu} // [] };
ok( defined $wire_cpu_after->{icon} && index( $ps1_line, $wire_cpu_after->{icon} ) >= 0,
    'after: the entry text handed to the helper is found in what d2 ps1 itself renders for that collector' );

# --- Case 3: refresh follows successive change, no restart ----------
# Michael's live-update standard: if anything changes, the menu items
# change too. The refresh must follow the record at every cycle, not
# land one update: serve-start entry, first refresh after the first
# run, second refresh after a second run renders a different figure.
# The refresh has two feeds per entry, because the fields live on
# two records: the derived status comes from the collector record
# (running, last_exit_code), as in the standing pins, while the icon
# and label ps1 renders sit on the indicator record and are re-read
# from it each cycle.
sub _status_sources {
    return [
        { name => 'cpu.status',   running => 0, last_exit_code => 0 },
        { name => 'plain.status', running => 0, last_exit_code => undef },
    ];
}

my $refreshed = Developer::Dashboard::SystemMenu->refresh_summary(
    $at_start, _status_sources(), [ $store->list_indicators ] );
is( _entry( $refreshed, 'cpu.status' )->{icon}, '7 CPU',
    'refresh: the entry icon is re-derived from the current record on the refresh cycle' );

my $second_job = {
    %$cpu_job,
    command   => q{printf '{"cpu":{"load":42}}'},
    indicator => { macmenu => 1, icon => $TEMPLATE, label => 'CPU load' },
};
$runner->run_once($second_job);
$live_record = $store->get_indicator('cpu.status');
is( $live_record->{icon}, '42 CPU',
    'refresh: the second run renders a different figure into the record (premise)' );
is( $live_record->{label}, 'CPU load',
    'refresh: the second run moves the record label (premise)' );
$ps1_line = $prompt->render( mode => 'extended' );

my $refreshed2 = Developer::Dashboard::SystemMenu->refresh_summary(
    $refreshed, _status_sources(), [ $store->list_indicators ] );
is( _entry( $refreshed2, 'cpu.status' )->{icon}, '42 CPU',
    'refresh: a successive change moves the entry to the new figure on the next cycle, without a restart' );
is( _entry( $refreshed2, 'cpu.status' )->{label}, 'CPU load',
    'refresh: the entry label is re-derived from the current record on the refresh cycle' );
my $wire_refreshed = eval { Developer::Dashboard::SystemMenu->wire_items( [$refreshed2] ) };
my ($wire_cpu_refreshed) = grep { $_->{name} eq 'cpu.status' } @{ $wire_refreshed->[0]{menu} // [] };
ok( defined $wire_cpu_refreshed->{icon} && index( $ps1_line, $wire_cpu_refreshed->{icon} ) >= 0,
    'refresh: the refreshed entry text matches what d2 ps1 renders for that collector' );

# -------------------------------------------------------------------
# Case 4: the ps1 move - macmenu-true leaves ps1 on macOS only.
# -------------------------------------------------------------------
my $home2 = tempdir( CLEANUP => 1 );
local $ENV{HOME} = $home2;
chdir $home2 or die "Unable to chdir to $home2: $!";
my $paths2 = Developer::Dashboard::PathRegistry->new(
    home            => $home2,
    workspace_roots => [ File::Spec->catdir( $home2, 'workspace' ) ],
);
my $store2 = Developer::Dashboard::IndicatorStore->new( paths => $paths2 );
my @collectors2 = (
    { name => 'mv.status',   indicator => { macmenu => 1, icon => 'M', label => 'Moved' } },
    { name => 'stay.status', indicator => { macmenu => 0, icon => 'S', label => 'Stay' } },
    { name => 'bare.status', indicator => { icon => 'N', label => 'Bare' } },
);
$store2->sync_collectors( \@collectors2 );
for my $name (qw(mv.status stay.status bare.status)) {
    my $record = $store2->get_indicator($name) || {};
    $store2->set_indicator( $name, %$record, status => 'ok' );
}
my $prompt2 = Developer::Dashboard::Prompt->new( indicators => $store2, paths => $paths2 );

my @mac_parts = $prompt2->_indicator_parts( mode => 'extended', platform => 'macos' );
ok( !grep { index( $_, 'Moved' ) >= 0 } @mac_parts,
    'ps1 move: on macOS the prompt parts omit the macmenu-true collector' );
ok( scalar grep { index( $_, 'Stay' ) >= 0 } @mac_parts,
    'ps1 move: on macOS a macmenu-false collector stays in the prompt' );
ok( scalar grep { index( $_, 'Bare' ) >= 0 } @mac_parts,
    'ps1 move: on macOS a collector with no macmenu key stays in the prompt' );

# The move reaches the terminal prompt only: the browser-shell
# status (the page header payload the WebSocket host serves) is
# built from the same store and is NOT filtered, on any platform.
my @header_items = $store2->page_header_items;
ok( ( grep { $_->{prog} eq 'mv.status' } @header_items ),
    'ps1 move: the browser-shell status still carries the macmenu-true collector while ps1 omits it on macOS' );

my @win_parts = $prompt2->_indicator_parts( mode => 'extended', platform => 'windows' );
ok( scalar grep { index( $_, 'Moved' ) >= 0 } @win_parts,
    'ps1 move: off macOS the macmenu-true collector still renders in the prompt' );
ok( scalar grep { index( $_, 'Stay' ) >= 0 } @win_parts,
    'ps1 move: off macOS the macmenu-false collector renders as today' );
ok( scalar grep { index( $_, 'Bare' ) >= 0 } @win_parts,
    'ps1 move: off macOS the collector with no macmenu key renders as today' );

# -------------------------------------------------------------------
# Case 5: membership follows the lifecycle and the config, live.
# Item 86's fixed membership is superseded: stop removes a collector
# from the menu entirely, start and restart bring it back, a cron
# collector outside its window sits in the pause bucket, and config
# changes land on the refresh cycle - no service restart anywhere.
# -------------------------------------------------------------------
my $home3 = tempdir( CLEANUP => 1 );
local $ENV{HOME} = $home3;
chdir $home3 or die "Unable to chdir to $home3: $!";
my $paths3 = Developer::Dashboard::PathRegistry->new(
    home            => $home3,
    workspace_roots => [ File::Spec->catdir( $home3, 'workspace' ) ],
);
my $files3 = Developer::Dashboard::FileRegistry->new( paths => $paths3 );
my $collectors3 = Developer::Dashboard::Collector->new( paths => $paths3 );
my $store3 = Developer::Dashboard::IndicatorStore->new( paths => $paths3 );
my $runner3 = Developer::Dashboard::CollectorRunner->new(
    collectors => $collectors3,
    files      => $files3,
    indicators => $store3,
    paths      => $paths3,
);

# A cron expression two hours and half an hour away from now: outside
# its window at any moment this file runs.
my @now_parts = localtime;
my $outside_expr = sprintf '%d %d * * *',
  ( $now_parts[1] + 30 ) % 60, ( $now_parts[2] + 2 ) % 24;

my $life_job = {
    name      => 'life.status',
    command   => q{printf 'ok'},
    cwd       => $home3,
    indicator => { macmenu => 1, icon => 'L', label => 'Life' },
};
my $never_job = {
    name      => 'never.status',
    indicator => { macmenu => 1, icon => 'V', label => 'Never' },
};
my $cronout_job = {
    name      => 'cronout.status',
    command   => q{printf 'ok'},
    cwd       => $home3,
    cron      => $outside_expr,
    indicator => { macmenu => 1, icon => 'C', label => 'CronOut' },
};
my $cronin_job = {
    name      => 'cronin.status',
    command   => q{printf 'ok'},
    cwd       => $home3,
    cron      => '* * * * *',
    indicator => { macmenu => 1, icon => 'I', label => 'CronIn' },
};
my $config3 = { collectors => [ $life_job, $never_job, $cronout_job, $cronin_job ] };

$store3->sync_collectors( $config3->{collectors} );
$runner3->run_once($life_job);
$runner3->run_once($cronout_job);
$runner3->run_once($cronin_job);

# The stops in this case are user stops, driven through the
# command layer's stop (stop_target, the entry d2 collector
# stop takes), as in Case 7 - item 94's ruling: the bare
# mark_stopped contract pinned in t/14 and t/89 does not
# create a record, and the fresh-record write for a stop on a
# never-run collector lives at this layer.
my $manager3 = Developer::Dashboard::RuntimeManager->new(
    app_builder => sub { return },
    collectors  => $collectors3,
    config      => $config3,
    files       => $files3,
    paths       => $paths3,
    runner      => $runner3,
);

sub _collector_source {
    my ($name) = @_;
    my $record = $collectors3->read_status($name) || {};
    return {
        name            => $name,
        running         => $record->{running} // 0,
        last_exit_code  => $record->{last_exit_code},
        stopped_at      => $record->{stopped_at},
        last_started_at => $record->{last_started_at},
        last_completed_at => $record->{last_completed_at},
    };
}

sub _refresh3 {
    my ( $summary, $config ) = @_;
    return Developer::Dashboard::SystemMenu->refresh_summary(
        $summary,
        [ map { _collector_source($_) } qw(life.status never.status cronout.status cronin.status) ],
        [ $store3->list_indicators ],
        $config,
    );
}

my $start3 = Developer::Dashboard::SystemMenu->items_for_platform(
    config     => $config3,
    indicators => [ $store3->list_indicators ],
    platform   => 'macos',
)->[0];

my $cycle1 = _refresh3( $start3, $config3 );
is( _entry( $cycle1, 'cronout.status' )->{status}, 'paused',
    'membership: a cron collector outside its window sits in the pause bucket, not good off its last exit' );
is( _entry( $cycle1, 'cronin.status' )->{status}, 'ok',
    'membership: a cron collector inside its window keeps the status its runs produced' );
is( _entry( $cycle1, 'never.status' )->{status}, 'missing',
    'membership: a never-started collector reads missing, distinct from timer pause' );
is( $cycle1->{title}, "\N{U+1F649} ${GREEN}2 ${PAUSE}2",
    'membership: the title counts the two paused apart from the two good' );

# Stop removes, on the refresh cycle and in ps1 on every platform.
# The timed writes are a second apart so the later-than comparisons
# in the stopped rule are deterministic at second resolution.
sleep 1;
$manager3->stop_target( scope => 'collector', name => 'life.status' );
my $stopped_record = $collectors3->read_status('life.status');
ok( $stopped_record && $stopped_record->{stopped_at},
    'membership: the stop lands on the collector record (premise)' );
my $cycle2 = _refresh3( $cycle1, $config3 );
my $life_after_stop = grep { $_->{name} eq 'life.status' } @{ $cycle2->{menu} };
is( $life_after_stop, 0,
    'membership: a user-stopped collector is removed from the menu on the refresh cycle' );
is( $cycle2->{counts}{good}, 1,
    'membership: a stopped collector is uncounted - the good count drops to the inside-window cron alone' );
my $prompt3 = Developer::Dashboard::Prompt->new( indicators => $store3, paths => $paths3 );
for my $platform (qw(windows macos)) {
    my @parts = $prompt3->_indicator_parts( mode => 'extended', platform => $platform );
    ok( !grep { index( $_, 'Life' ) >= 0 } @parts,
        "membership: a stopped collector is skipped in the ps1 parts on $platform" );
}

# Restart restores.
sleep 1;
$runner3->run_once($life_job);
my $cycle3 = _refresh3( $cycle2, $config3 );
is( _entry( $cycle3, 'life.status' )->{status}, 'ok',
    'membership: a stop older than a later start is a member again - the restarted collector returns, good' );

# The gap case: stopping a never-run collector records the stop.
$manager3->stop_target( scope => 'collector', name => 'never.status' );
my $never_record = $collectors3->read_status('never.status');
ok( $never_record && $never_record->{stopped_at},
    'membership: a stop on a never-run collector lands stopped_at on a fresh record' );
my $cycle4 = _refresh3( $cycle3, $config3 );
my $never_after_stop = grep { $_->{name} eq 'never.status' } @{ $cycle4->{menu} };
is( $never_after_stop, 0,
    'membership: the never-run collector, once stopped, is removed from the menu' );

# Config changes land live: a toggle off, then a removal.
my $config3_off = {
    collectors => [
        { %$life_job, indicator => { icon => 'L', label => 'Life' } },
        $never_job, $cronout_job, $cronin_job,
    ],
};
my $cycle5 = _refresh3( $cycle4, $config3_off );
my $life_after_toggle = grep { $_->{name} eq 'life.status' } @{ $cycle5->{menu} };
is( $life_after_toggle, 0,
    'membership: a macmenu toggle written into the config removes the entry on the refresh cycle, no restart' );
my $config3_gone = {
    collectors => [
        { %$life_job, indicator => { icon => 'L', label => 'Life' } },
        $never_job, $cronout_job,
    ],
};
my $cycle6 = _refresh3( $cycle5, $config3_gone );
my $cronin_after_removal = grep { $_->{name} eq 'cronin.status' } @{ $cycle6->{menu} };
is( $cronin_after_removal, 0,
    'membership: a collector removed from the config leaves the menu on the refresh cycle' );
is( _entry( $cycle6, 'cronout.status' )->{status}, 'paused',
    'membership: through every change the cron collector outside its window stays present as pause - gone and paused never blur' );

# The title's all-zero case: with the last member stopped, every
# bucket is zero and the title is the speak-no-evil face alone.
sleep 1;
$manager3->stop_target( scope => 'collector', name => 'cronout.status' );
my $cycle7 = _refresh3( $cycle6, $config3_gone );
is( scalar @{ $cycle7->{menu} }, 0,
    'title: with every member gone the menu is empty' );
is( $cycle7->{title}, "\N{U+1F64A}",
    'title: when all four counts are zero the title is the speak-no-evil face alone' );

# --- Case 6: the production round trip keeps the indicator ----------
# Desktop seam 1: run_once rewrites the stored job from a fixed field
# list that omits the indicator, while the loop's own write keeps the
# whole job - so after the first tick the stored job has no indicator
# hash, and every later tick reads a job that never materializes
# again; the menu keeps the first icon for the life of the serve.
# The pin drives the production round trip: run, re-read the stored
# job, run again against the re-read job - the second run's new value
# must materialize into the record.
my $home4 = tempdir( CLEANUP => 1 );
local $ENV{HOME} = $home4;
chdir $home4 or die "Unable to chdir to $home4: $!";
my $paths4 = Developer::Dashboard::PathRegistry->new;
my $files4 = Developer::Dashboard::FileRegistry->new( paths => $paths4 );
my $collectors4 = Developer::Dashboard::Collector->new(
    files => $files4, paths => $paths4 );
my $store4 = Developer::Dashboard::IndicatorStore->new(
    files => $files4, paths => $paths4 );
my $runner4 = Developer::Dashboard::CollectorRunner->new(
    collectors => $collectors4,
    files      => $files4,
    indicators => $store4,
    paths      => $paths4,
);
my $value_file = File::Spec->catfile( $home4, 'value.json' );
_write_file( $value_file, '{"cpu":{"load":7}}' );
my $rt_job = {
    name      => 'rt.status',
    command   => "cat $value_file",
    cwd       => $home4,
    indicator => { macmenu => 1, icon => $TEMPLATE, label => 'RT' },
};
$store4->sync_collectors( [$rt_job] );
my $rt_run1 = $runner4->run_once($rt_job);
is( $rt_run1->{exit_code}, 0, 'round trip: the first run succeeds (premise)' );
is( $store4->get_indicator('rt.status')->{icon}, '7 CPU',
    'round trip: the first run materializes the rendered icon (premise)' );
my $reread_job = $collectors4->read_job('rt.status');
ok( $reread_job && $reread_job->{indicator} && ( $reread_job->{indicator}{icon} // '' ) eq $TEMPLATE,
    'round trip: the stored job still carries its indicator after run_once rewrites it' );
_write_file( $value_file, '{"cpu":{"load":42}}' );
my $rt_run2 = $runner4->run_once( $reread_job || $rt_job );
is( $rt_run2->{exit_code}, 0, 'round trip: the second run succeeds (premise)' );
is( $store4->get_indicator('rt.status')->{icon}, '42 CPU',
    'round trip: the second run, against the re-read job, materializes the new value into the record' );

# --- Case 7: the stop path reaches configured collectors with no loop -
# Desktop seam 2: the stop path builds its targets from loop evidence
# only (a pidfile or a live loop state), so a configured collector
# with no loop is silently never stopped and no stopped_at ever
# lands. Both kinds are pinned through the command layer's stop -
# stop_target with scope collector, the entry d2 collector stop
# itself takes: a never-run collector, and one added to the config
# after the service started. The mark lives at that layer, not in
# stop_loop: internal runtime paths call stop_loop for rollbacks and
# housekeeping, and a mark there would record user stops that never
# happened. The fix shape: at the command layer's stop, a configured
# target with no loop evidence is marked stopped; loop evidence
# decides only whether a loop is killed.
my $home5 = tempdir( CLEANUP => 1 );
local $ENV{HOME} = $home5;
chdir $home5 or die "Unable to chdir to $home5: $!";
my $paths5 = Developer::Dashboard::PathRegistry->new;
my $files5 = Developer::Dashboard::FileRegistry->new( paths => $paths5 );
my $collectors5 = Developer::Dashboard::Collector->new(
    files => $files5, paths => $paths5 );
my $store5 = Developer::Dashboard::IndicatorStore->new(
    files => $files5, paths => $paths5 );
my $runner5 = Developer::Dashboard::CollectorRunner->new(
    collectors => $collectors5,
    files      => $files5,
    indicators => $store5,
    paths      => $paths5,
);
my $never2_job = {
    name      => 'never2.status',
    command   => q{printf 'ok'},
    indicator => { macmenu => 1, icon => 'N', label => 'Never2' },
};
my $added_job = {
    name      => 'added.status',
    command   => q{printf 'ok'},
    indicator => { macmenu => 1, icon => 'A', label => 'Added' },
};
# The service started with never2 alone; added joins the config later.
$store5->sync_collectors( [$never2_job] );
my $config5 = { collectors => [ $never2_job, $added_job ] };
$store5->sync_collectors( $config5->{collectors} );
my $manager5 = Developer::Dashboard::RuntimeManager->new(
    app_builder => sub { return },
    collectors  => $collectors5,
    config      => $config5,
    files       => $files5,
    paths       => $paths5,
    runner      => $runner5,
);
my $before_stop = Developer::Dashboard::SystemMenu->items_for_platform(
    config     => $config5,
    indicators => [ $store5->list_indicators ],
    platform   => 'macos',
)->[0];
ok( _entry( $before_stop, 'never2.status' ) && _entry( $before_stop, 'added.status' ),
    'stop path: both no-loop collectors stand in the menu before the stop (premise)' );
$manager5->stop_target( scope => 'collector', name => 'never2.status' );
$manager5->stop_target( scope => 'collector', name => 'added.status' );
my $never2_record = $collectors5->read_status('never2.status');
ok( $never2_record && $never2_record->{stopped_at},
    'stop path: stopping a never-run collector lands stopped_at on its record' );
my $added_record = $collectors5->read_status('added.status');
ok( $added_record && $added_record->{stopped_at},
    'stop path: stopping a collector added by a live config edit lands stopped_at on its record' );
my $after_stop = Developer::Dashboard::SystemMenu->refresh_summary(
    $before_stop,
    [
        map {
            my $s = $collectors5->read_status($_) || {};
            +{
                name              => $_,
                running           => $s->{running} ? 1 : 0,
                last_exit_code    => $s->{last_exit_code},
                stopped_at        => $s->{stopped_at},
                last_started_at   => $s->{last_started_at},
                last_completed_at => $s->{last_completed_at},
            }
        } qw(never2.status added.status)
    ],
    [ $store5->list_indicators ],
    $config5,
);
my $never2_after = grep { $_->{name} eq 'never2.status' } @{ $after_stop->{menu} };
my $added_after  = grep { $_->{name} eq 'added.status' } @{ $after_stop->{menu} };
is( $never2_after + $added_after, 0,
    'stop path: both stopped collectors leave the menu on the refresh cycle' );


done_testing();

__END__

=head1 NAME

t/1075-system-menu-icon-live-path.t - item 90 fix pins for the templated icon and the ps1 move

=head1 PURPOSE

Pin the two fixes the item 90 desktop proof called for: a templated
collector's menu entry follows the record ps1 reads (never the raw
template, and refreshed live), and a macmenu-true collector leaves
the ps1 prompt line on macOS only.

=head1 WHY IT EXISTS

The shipped projection fell back to the configured icon, which for a
templated collector is the template text, and the refresh froze the
entry's icon for the life of the service; Michael's amendment then
moved opted-in collectors out of ps1 on macOS. Both behaviours are
pinned here through the live arrival path.

=head1 WHEN TO USE

Run when the macOS menu projection, the summary refresh, the icon
materialization or the prompt indicator parts change.

=head1 HOW TO USE

Run with prove from the repository root:

    prove -Ilib t/1075-system-menu-icon-live-path.t

=head1 WHAT USES IT

The item 90 fix branch; Owen's implementation of the projection,
refresh and prompt fixes is measured against it.

=head1 EXAMPLES

The cpu collector configured with the template "[% cpu.load %] CPU"
projects an empty entry icon before any run, and the rendered
"7 CPU" after a run, in the projection and on the refresh cycle.

=cut
