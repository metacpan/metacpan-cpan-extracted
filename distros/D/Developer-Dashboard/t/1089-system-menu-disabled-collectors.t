use strict;
use warnings;
use utf8;

# Item 108 pins: a disabled collector is not a macOS menu member,
# and a menu title's face and counts come from the same state.
#
# A user-reported defect at master ba8b96b0, replicated on the
# macOS menu surface: a collector whose configuration disables it
# (disable 1) and whose indicator sets macmenu true is not kept
# out of the menu. It joins the fleet, appears as a menu entry,
# and the initial projection buckets it by whatever its leftover
# indicator record carries. Worse, when such a collector carries
# an error record, the projected title and the live-refreshed
# title disagree: the two are derived from different records -
# the projection takes each entry's status verbatim from the
# indicator record, while the refresh derives it again from the
# collector's own status record - and 'paused' has no bucket of
# its own, so a title can show the pause glyph while its counts
# place the same collector in the error bucket.
#
# Everywhere else disable is honoured: Config's indicator
# collectors and IndicatorStore's sync both skip a disabled job,
# so a disabled collector's indicator record is always a leftover
# from before the disable. The menu surface is the one place
# membership never settles it: the unified collector set the menu
# projects from carries no disable check, and the summary
# projection admits any job in that set whose indicator hash sets
# macmenu true.
#
# The acceptances these pins hold:
# 1. A disabled collector never appears in the macOS menu - no
#    entry, and no contribution to the title face or the bucket
#    counts - in the initial projection and on every refresh,
#    file-layer and skill-layer alike.
# 2. For every state a collector record can carry, the title
#    face and the bucket counts of any produced summary are
#    derived from the same entries: the counts partition the
#    entries, and the title is exactly the title those counts
#    produce under the documented face order.
# 3. Enabled collectors' menu behaviour is unchanged, macmenu
#    true or false, file-layer and skill alike.
#
# The pins drive the projection (items_for_platform) and the
# four-argument refresh the menu worker runs, fed the unified
# way (one source per member of the unified collector set, the
# item 104 shape). They stop at that level: the native menubar
# itself cannot run on this platform, so the rendered desktop is
# the double-checker's ground, not these pins'. The two-argument
# refresh takes no configuration and so cannot learn of a
# disable; it is outside these pins, as is the lifecycle of a
# disabled collector's leftover indicator record.

use Test::More;
use JSON::XS ();
use File::Path qw(make_path);
use File::Spec;
use File::Temp qw(tempdir);
use FindBin qw($Bin);
use lib "$Bin/lib";
use lib "$Bin/../lib";
use lib "$Bin/../blib/lib";
use lib "$Bin/../blib/arch";

# ----------------------------------------------------------------
# Fixture construction, in the t/1085 shape: a fixture home, the
# merged configuration through Config, the indicator store synced
# over the fleet, the records' state set directly the way a real
# system holds it after real runs.
# ----------------------------------------------------------------

sub _fixture_home {
    my $home = tempdir( CLEANUP => 1 );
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

sub _control_job {
    return {
        name      => 'file.status',
        command   => 'true',
        cwd       => 'home',
        interval  => 60,
        indicator => { label => 'File Status', icon => 'F', macmenu => JSON::XS::true() },
    };
}

# One source in the poll's exact field shape, for one job: the
# source named by the standing record-name rule, its status read
# under the collector's qualified name.
sub _source_for {
    my ( $collectors, $job ) = @_;
    my $record = eval { $collectors->read_status( $job->{name} ) } || {};
    return {
        name              => Developer::Dashboard::SystemMenu::_record_name_for($job),
        running           => $record->{running},
        last_exit_code    => $record->{last_exit_code},
        stopped_at        => $record->{stopped_at},
        last_started_at   => $record->{last_started_at},
        last_completed_at => $record->{last_completed_at},
    };
}

sub _unified_sources {
    my ( $collectors, $merged ) = @_;
    return [ map { _source_for( $collectors, $_ ) }
          @{ Developer::Dashboard::SystemMenu::_menu_collectors($merged) } ];
}

# Set disable on one job inside a merged configuration, file layer
# or skill fragment alike, found by its record name.
sub _disable_job {
    my ( $merged, $record_name ) = @_;
    for my $job ( @{ Developer::Dashboard::SystemMenu::_menu_collectors($merged) } ) {
        next if Developer::Dashboard::SystemMenu::_record_name_for($job) ne $record_name;
        $job->{disable} = 1;
        return 1;
    }
    die "no job in the merged configuration records as $record_name";
}

# Build one fixture: the enabled control plus one subject, synced
# while the subject is enabled (so its indicator record exists the
# production way, as a leftover once disabled), its records set,
# then optionally disabled in the merged configuration.
# Spec: layer ('file' or 'skill'), ind_status, exit (undef for no
# collector record), disabled (0 or 1), macmenu (default true).
sub _build_fixture {
    my (%spec) = @_;
    my ( $home, $paths, $config ) = _fixture_home();

    my $subject_name = $spec{layer} eq 'skill' ? 'offstat' : 'off.status';
    my $record_name  = $spec{layer} eq 'skill' ? "alpha-skill.$subject_name" : $subject_name;
    my $subject_job  = {
        name      => $subject_name,
        command   => 'true',
        cwd       => 'home',
        interval  => 60,
        indicator => {
            label   => 'Off Menu',
            icon    => 'O',
            macmenu => ( exists $spec{macmenu} ? $spec{macmenu} : 1 )
              ? JSON::XS::true()
              : JSON::XS::false(),
        },
    };

    my $global = $config->load_global;
    $global->{collectors} = [ _control_job() ];
    push @{ $global->{collectors} }, $subject_job if $spec{layer} eq 'file';
    $config->save_global($global);

    my $entries =
      $spec{layer} eq 'skill'
      ? [ { skill_name => 'alpha-skill', config => { collectors => [$subject_job] } } ]
      : [];
    my $merged = $config->merged( skill_config_entries => $entries );
    my $fleet  = $config->collectors(
        merged_config        => $merged,
        skill_config_entries => $entries,
    );

    require Developer::Dashboard::Collector;
    require Developer::Dashboard::IndicatorStore;
    require Developer::Dashboard::SystemMenu;
    my $store = Developer::Dashboard::IndicatorStore->new( paths => $paths );
    $store->sync_collectors($fleet);
    _set_indicator_fields( $paths, 'file.status', status => 'ok' );
    _set_indicator_fields( $paths, $record_name, status => $spec{ind_status} )
      if defined $spec{ind_status};

    my $collectors = Developer::Dashboard::Collector->new( paths => $paths );
    $collectors->mark_run_finished( 'file.status', exit_code => 0 );
    $collectors->mark_run_finished( $record_name, exit_code => $spec{exit} )
      if defined $spec{exit};

    my @states = $store->list_indicators;

    _disable_job( $merged, $record_name ) if $spec{disabled};

    my $items = Developer::Dashboard::SystemMenu->items_for_platform(
        config     => $merged,
        indicators => \@states,
        platform   => 'macos',
    );
    return ( $paths, $merged, \@states, $items, $collectors, $record_name );
}

sub _names {
    my ($item) = @_;
    return [ map { $_->{name} } @{ $item->{menu} } ];
}

sub _refresh {
    my ( $merged, $states, $items, $collectors ) = @_;
    return Developer::Dashboard::SystemMenu->refresh_summary(
        $items->[0], _unified_sources( $collectors, $merged ), $states, $merged );
}

my $CONTROL_TITLE = "\x{1F435} \x{1F7E2}1";

sub _is_control_only {
    my ( $item, $label ) = @_;
    is_deeply( _names($item), ['file.status'], "$label: only the enabled control is a member" );
    is( $item->{counts}{good},        1, "$label: the control counts as good" );
    is( $item->{counts}{done},        0, "$label: nothing counts as done" );
    is( $item->{counts}{collecting},  0, "$label: nothing counts as collecting" );
    is( $item->{counts}{not_started}, 0, "$label: nothing counts as not_started" );
    is( $item->{title}, $CONTROL_TITLE, "$label: the title is the control-only title" );
}

# ----------------------------------------------------------------
# Acceptance 1: a disabled collector is not a menu member.
# ----------------------------------------------------------------

subtest 'disabled file-layer collector with macmenu true is not a member' => sub {
    my ( $paths, $merged, $states, $items, $collectors, $record_name ) = _build_fixture(
        layer      => 'file',
        ind_status => 'ok',
        exit       => 0,
        disabled   => 1,
    );
    _is_control_only( $items->[0], 'projection' );
    _is_control_only( _refresh( $merged, $states, $items, $collectors ), 'refresh' );
};

subtest 'disabled skill-layer collector with macmenu true is not a member' => sub {
    my ( $paths, $merged, $states, $items, $collectors, $record_name ) = _build_fixture(
        layer      => 'skill',
        ind_status => 'ok',
        exit       => 0,
        disabled   => 1,
    );
    _is_control_only( $items->[0], 'projection' );
    _is_control_only( _refresh( $merged, $states, $items, $collectors ), 'refresh' );
};

# ----------------------------------------------------------------
# Acceptance 1 with acceptance 2, the named case: a disabled
# collector carrying an error record. The indicator record reads
# paused while the collector record reads error, so at master the
# projection and the refresh derive different titles from the
# same collector, and both include it.
# ----------------------------------------------------------------

subtest 'disabled with an error record: one story, and the collector absent' => sub {
    my ( $paths, $merged, $states, $items, $collectors, $record_name ) = _build_fixture(
        layer      => 'file',
        ind_status => 'paused',
        exit       => 1,
        disabled   => 1,
    );
    my $projected = $items->[0];
    my $refreshed = _refresh( $merged, $states, $items, $collectors );
    _is_control_only( $projected, 'projection' );
    _is_control_only( $refreshed, 'refresh' );
    is( $refreshed->{title}, $projected->{title},
        'projection and refresh tell the same story' );
    ok( index( $refreshed->{title}, "\x{23F8}" ) < 0,
        'refresh: no pause glyph stands over an error count' );
};

subtest 'disabled with both records in error: absent from projection and refresh' => sub {
    my ( $paths, $merged, $states, $items, $collectors, $record_name ) = _build_fixture(
        layer      => 'file',
        ind_status => 'error',
        exit       => 1,
        disabled   => 1,
    );
    _is_control_only( $items->[0], 'projection' );
    _is_control_only( _refresh( $merged, $states, $items, $collectors ), 'refresh' );
};

subtest 'a collector disabled between projection and refresh leaves on that cycle' => sub {
    my ( $paths, $merged, $states, $items, $collectors, $record_name ) = _build_fixture(
        layer      => 'file',
        ind_status => 'ok',
        exit       => 0,
        disabled   => 0,
    );
    is_deeply( _names( $items->[0] ), [ 'file.status', 'off.status' ],
        'projection while enabled: the subject is a member' );
    _disable_job( $merged, $record_name );
    _is_control_only( _refresh( $merged, $states, $items, $collectors ),
        'refresh with the disabling config' );
};

# ----------------------------------------------------------------
# Acceptance 2: for every state a collector record can carry, a
# produced summary's face and counts come from the same entries.
# Driven on hand-built structures, so each record state is exact.
# ----------------------------------------------------------------

my %BUCKET_FOR = ( ok => 'good', error => 'done', running => 'collecting' );

sub _title_from_counts {
    my ($counts) = @_;
    my $face =
        $counts->{done}        ? "\x{1F648}"
      : $counts->{collecting}  ? "\x{1F412}"
      : $counts->{not_started} ? "\x{1F649}"
      : $counts->{good}        ? "\x{1F435}"
      :                          "\x{1F64A}";
    my @parts = ($face);
    push @parts, "\x{1F7E2}$counts->{good}"        if $counts->{good};
    push @parts, "\x{1F534}$counts->{done}"        if $counts->{done};
    push @parts, "\x{1F7E0}$counts->{collecting}"  if $counts->{collecting};
    push @parts, "\x{23F8}\x{FE0F}$counts->{not_started}" if $counts->{not_started};
    return join ' ', @parts;
}

sub _assert_consistent {
    my ( $item, $label ) = @_;
    my $entries = $item->{menu};
    my $counts  = $item->{counts};
    my $sum = 0;
    $sum += $_ for values %{$counts};
    is( $sum, scalar @{$entries}, "$label: the counts partition the entries" );
    my %recount = ( good => 0, done => 0, collecting => 0, not_started => 0 );
    for my $entry ( @{$entries} ) {
        $recount{ $BUCKET_FOR{ $entry->{status} } || 'not_started' }++;
    }
    is_deeply( $counts, \%recount, "$label: every entry is counted in its own bucket" );
    is( $item->{title}, _title_from_counts($counts),
        "$label: the title is the title its own counts produce" );
}

subtest 'face and counts come from the same entries in every record state' => sub {
    require Developer::Dashboard::SystemMenu;
    my @cases = (
        {
            label     => 'no records at all',
            job       => { name => 'sweep.stat', indicator => { macmenu => 1, icon => 'S', label => 'Sweep' } },
            indicator => undef,
            source    => undef,
            status    => 'missing',
        },
        {
            label     => 'a clean run on both records',
            job       => { name => 'sweep.stat', indicator => { macmenu => 1, icon => 'S', label => 'Sweep' } },
            indicator => { name => 'sweep.stat', status => 'ok', icon => 'S', label => 'Sweep' },
            source    => { name => 'sweep.stat', last_exit_code => 0 },
            status    => 'ok',
        },
        {
            label     => 'an error on both records',
            job       => { name => 'sweep.stat', indicator => { macmenu => 1, icon => 'S', label => 'Sweep' } },
            indicator => { name => 'sweep.stat', status => 'error', icon => 'S', label => 'Sweep' },
            source    => { name => 'sweep.stat', last_exit_code => 3 },
            status    => 'error',
        },
        {
            label     => 'a run in flight',
            job       => { name => 'sweep.stat', indicator => { macmenu => 1, icon => 'S', label => 'Sweep' } },
            indicator => { name => 'sweep.stat', status => 'running', icon => 'S', label => 'Sweep' },
            source    => { name => 'sweep.stat', running => 1, last_exit_code => 0 },
            status    => 'running',
        },
        {
            label     => 'timer-paused by its window',
            job       => {
                name      => 'sweep.stat',
                cron      => '0 0 1 1 *',
                indicator => { macmenu => 1, icon => 'S', label => 'Sweep' },
            },
            indicator => { name => 'sweep.stat', status => 'paused', icon => 'S', label => 'Sweep' },
            source    => { name => 'sweep.stat' },
            status    => 'paused',
        },
        {
            label     => 'user-stopped after a clean run',
            job       => { name => 'sweep.stat', indicator => { macmenu => 1, icon => 'S', label => 'Sweep' } },
            indicator => { name => 'sweep.stat', status => 'ok', icon => 'S', label => 'Sweep' },
            source    => {
                name              => 'sweep.stat',
                last_exit_code    => 0,
                last_completed_at => '2026-12-10T00:01:00+0000',
                stopped_at        => '2026-12-10T00:02:00+0000',
            },
            status    => undef,    # removed on refresh; the projection keeps its record word
        },
    );
    for my $case (@cases) {
        my $config = { collectors => [ $case->{job} ] };
        my @indicators = $case->{indicator} ? ( $case->{indicator} ) : ();
        my @sources    = $case->{source}    ? ( $case->{source} )    : ();
        my $items      = Developer::Dashboard::SystemMenu->items_for_platform(
            config     => $config,
            indicators => \@indicators,
            platform   => 'macos',
        );
        _assert_consistent( $items->[0], "$case->{label}, projection" );
        my $refreshed = Developer::Dashboard::SystemMenu->refresh_summary(
            $items->[0], \@sources, \@indicators, $config );
        _assert_consistent( $refreshed, "$case->{label}, refresh" );
        if ( defined $case->{status} ) {
            my ($entry) = grep { $_->{name} eq 'sweep.stat' } @{ $refreshed->{menu} };
            is( $entry && $entry->{status}, $case->{status},
                "$case->{label}, refresh: the entry carries the derived status" );
        }
        else {
            is_deeply( _names($refreshed), [], "$case->{label}, refresh: the stopped entry is removed" );
        }
    }
};

# ----------------------------------------------------------------
# Acceptance 3: enabled collectors behave exactly as today.
# ----------------------------------------------------------------

subtest 'enabled collectors behave as today, macmenu true or false' => sub {
    my ( $paths, $merged, $states, $items, $collectors, $record_name ) = _build_fixture(
        layer      => 'file',
        ind_status => 'ok',
        exit       => 0,
        disabled   => 0,
    );
    is_deeply( _names( $items->[0] ), [ 'file.status', 'off.status' ],
        'projection: both enabled macmenu collectors are members' );
    my $refreshed = _refresh( $merged, $states, $items, $collectors );
    is( $refreshed->{counts}{good}, 2, 'refresh: both count as good' );
    my $wire = Developer::Dashboard::SystemMenu->wire_items( [$refreshed] );
    is( $wire->[0]{icon}, "\x{1F435} \x{1F7E2}2", 'wire: the title is the good-2 title' );
    my ($file) = grep { $_->{name} eq 'file.status' } @{ $wire->[0]{menu} };
    is( $file->{icon}, "\x{2705}FFile Status", 'wire: the control entry renders as today' );

    my ( undef, undef, undef, $items_off ) = _build_fixture(
        layer      => 'file',
        ind_status => 'ok',
        exit       => 0,
        disabled   => 0,
        macmenu    => 0,
    );
    is_deeply( _names( $items_off->[0] ), ['file.status'],
        'projection: an enabled macmenu-false collector stays out, as today' );
};

done_testing();

__END__

=head1 NAME

t/1089-system-menu-disabled-collectors.t - pin that a disabled collector is not a macOS menu member

=head1 PURPOSE

Hold the macOS menu surface to three contracts: a collector whose
configuration disables it never appears in the menu or its title
counts, on the projection or on any refresh; every produced
summary's title face and bucket counts are derived from the same
entries; and enabled collectors behave exactly as before.

=head1 WHY IT EXISTS

A user-reported defect at master ba8b96b0: a disabled collector
whose indicator sets macmenu true joined the menu fleet on the
strength of its leftover indicator record, and where that record
and the collector's own record disagreed, the projected title and
the refreshed title told different stories about the same
collector. Disable is honoured by the indicator fleet and the
store sync; the menu membership was the one place it was never
settled.

=head1 WHEN TO USE

Run this file whenever SystemMenu membership, the summary
projection, the refresh derivation or the title composition
changes, and whenever Config's disable handling changes.

=head1 HOW TO USE

Run it with prove from the repository root after a build:

    prove -Ilib -Iblib/lib -Iblib/arch t/1089-system-menu-disabled-collectors.t

The fixtures build a throwaway home, sync the indicator store
over the fleet while the subject is enabled, set the records'
state directly, and then disable the subject in the merged
configuration, mirroring how a real installation reaches the
state. The state sweep drives the projection and refresh on
hand-built structures so each record state is exact.

=head1 WHAT USES IT

Nothing in the shipped product uses this file; it is a test. The
release metadata test t/15 reads its POD like every test file's.

=head1 EXAMPLES

The disabled-with-error subtest is the worked example: the
indicator record reads paused, the collector record reads error,
and the pin requires the collector to be absent from both the
projection and the refresh, with both titles equal to the
enabled control's title alone.

=head1 EXPECTED STATE

At the master the item was raised against, the disabled cases
fail: the subject stands in the projection and the refresh, and
the error case's two titles disagree. Once membership settles
disable, the whole file passes, and the enabled controls and the
state sweep pass before and after.

=cut
