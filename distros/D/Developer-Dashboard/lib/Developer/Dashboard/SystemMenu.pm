package Developer::Dashboard::SystemMenu;

use strict;
use warnings;
use JSON::XS ();
use Developer::Dashboard::Collector       ();
use Developer::Dashboard::CollectorRunner ();
use Developer::Dashboard::CronSchedule    ();
use Developer::Dashboard::FileRegistry    ();
use Developer::Dashboard::IndicatorStore  ();
use Developer::Dashboard::PathRegistry    ();

our $VERSION = '6.58';

my %BUCKET_FOR_STATUS = (
    ok      => 'good',
    error   => 'done',
    running => 'collecting',
);

# _is_boolean($value)
# Reports whether a configuration value is an accepted boolean: a JSON
# boolean or the plain scalars 0 and 1, mirroring the platform selector
# validation the shipped projection has always applied.
# Input: the value to test.
# Output: true when the value is an accepted boolean.
sub _is_boolean {
    my ($value) = @_;
    return 0 if !defined $value;
    return JSON::XS::is_bool($value) if ref($value);
    return $value =~ /\A(?:0|1)\z/ ? 1 : 0;
}

# _bucket_counts(@entries)
# Counts menu entries into the four summary buckets by their status word:
# ok is good, error is done, running is collecting, and anything else -
# including missing, the store's word for a collector that has never run -
# is not started. The four buckets partition the entries, so the counts
# always sum to the number of entries.
# Input: menu entry hashes carrying a status.
# Output: hash reference with good, done, collecting and not_started counts.
sub _bucket_counts {
    my (@entries) = @_;
    my %counts = ( good => 0, done => 0, collecting => 0, not_started => 0 );
    for my $entry (@entries) {
        my $status = defined $entry->{status} ? $entry->{status} : '';
        $counts{ $BUCKET_FOR_STATUS{$status} || 'not_started' }++;
    }
    return \%counts;
}

# _summary_title($counts)
# Renders the summary item's title (item 90, Michael's title
# amendments): a face chosen by the bucket state leads, and the
# bucket symbols follow it in bucket order (good, done, collecting,
# not started), each with its count beside it - but only for the
# buckets whose count is non-zero: a zero-count bucket does not
# show at all. The face, in Michael's own order: done at least 1
# is see-no-evil; else collecting at least 1 is the monkey, green
# counting for nothing; else not started at least 1 is
# hear-no-evil, green counting for nothing there too; else good at
# least 1 is the plain monkey face; else - all four zero -
# speak-no-evil, alone.
# Input: bucket counts hash reference.
# Output: the title string.
sub _summary_title {
    my ($counts) = @_;
    my $face =
        $counts->{done}        ? "\N{U+1F648}"
      : $counts->{collecting}  ? "\N{U+1F412}"
      : $counts->{not_started} ? "\N{U+1F649}"
      : $counts->{good}        ? "\N{U+1F435}"
      :                          "\N{U+1F64A}";
    my @parts = ($face);
    push @parts, "\N{U+1F7E2}$counts->{good}"        if $counts->{good};
    push @parts, "\N{U+1F534}$counts->{done}"        if $counts->{done};
    push @parts, "\N{U+1F7E0}$counts->{collecting}"  if $counts->{collecting};
    push @parts, "\N{U+23F8}\N{U+FE0F}$counts->{not_started}" if $counts->{not_started};
    return join ' ', @parts;
}

# _wire_entry_text($entry)
# Composes one summary entry's helper text the way d2 ps1 renders
# the same collector: the store's prompt status icon for the
# entry's state, then the entry's icon, then its label, with empty
# parts skipped. The entry carries the record's own fields (status,
# icon, label), and the prompt status icon reads only the record it
# is handed, so the composition needs no store. The icon is the
# record's icon - the rendered text for a templated collector -
# never the icon_template.
# Input: one summary menu entry.
# Output: the entry's helper text.
sub _wire_entry_text {
    my ($entry) = @_;
    my $label = defined $entry->{label} && !ref( $entry->{label} )
      && $entry->{label} ne '' && $entry->{label} ne $entry->{name}
      ? $entry->{label}
      : '';
    return join q{},
      grep { defined && $_ ne q{} }
      Developer::Dashboard::IndicatorStore->prompt_status_icon($entry),
      $entry->{icon}, $label;
}

# _capture_collector()
# Builds the collector store the wire payloads and click handlers
# read through, over the ambient dashboard home (the menu worker
# runs inside the dashboard's own home, so the registry resolves
# the same roots the service writes to).
# Input: none.
# Output: a Developer::Dashboard::Collector object.
sub _capture_collector {
    my $paths = Developer::Dashboard::PathRegistry->new;
    my $files = Developer::Dashboard::FileRegistry->new( paths => $paths );
    return Developer::Dashboard::Collector->new(
        files => $files,
        paths => $paths,
    );
}

# _entry_payloads($entry, $collector)
# Builds one macOS entry's hover hint and detail payloads from the
# collector's last captured state only - building them never runs
# anything. The detail is the full captured output (stdout with
# stderr appended, the collector store's own combined shape); the
# hint is a summary naming the entry's status and capture time
# with the first captured line. A collector with no capture yet
# gets one plain statement for both payloads.
# Input: one summary menu entry and the collector store.
# Output: (hint, detail) strings.
sub _entry_payloads {
    my ( $entry, $collector ) = @_;
    my $output = eval { $collector->read_output( $entry->{name} ) } // {};
    my $last_run = $output->{last_run};
    if ( !defined $last_run || $last_run eq '' ) {
        my $statement = 'No captured result yet.';
        return ( $statement, $statement );
    }
    my $stdout = defined $output->{stdout} ? $output->{stdout} : '';
    my $stderr = defined $output->{stderr} ? $output->{stderr} : '';
    my $detail = $stdout . $stderr;
    my $first = '';
    for my $line ( split /\n/, $stdout ne '' ? $stdout : $stderr ) {
        next if $line !~ /\S/;
        $first = $line;
        $first =~ s/\A\s+//;
        $first =~ s/\s+\z//;
        last;
    }
    my $status = defined $entry->{status} && !ref( $entry->{status} ) && $entry->{status} ne ''
      ? $entry->{status}
      : 'missing';
    my $hint = "$status - captured $last_run";
    $hint .= ": $first" if $first ne '';
    return ( $hint, $detail );
}

# _entry_click($name)
# Builds one macOS entry's click handler: a click runs that
# entry's collector once, on demand, through the real runner -
# the persisted job is re-read and run exactly as a scheduled run
# runs it, so the run lands in the same capture and indicator
# records every surface reads. After the run, success or failure
# alike, the handler sets the live item's icon to the entry's
# wire text recomposed from the fresh capture: the entry is
# built from the collector's indicator record - the fields the
# summary build itself prefers for a run collector - and passed
# through the wire build's own text composition, so the entry
# the user is looking at presents exactly what a wire rebuild
# presents, at once - the same in-place update System::Menu
# applies to a scalar click and the menu worker's poll applies
# when a rebuilt icon differs. The entry's hint and detail
# payloads are set through the item's payloads setter in the
# same pass, recomposed from the fresh capture by the same
# _entry_payloads the wire build uses, so the live entry's
# hover and detail are as fresh as its text.
# The run changes nothing about the collector's schedule or
# configuration, and a collector with no persisted job has
# nothing to run. System::Menu's dispatch already guards the
# loop against a dying click, and a failed run records its own
# error state, so a click can never take the menu down.
# Input: collector record name.
# Output: click code reference.
sub _entry_click {
    my ($name) = @_;
    return sub {
        my ($item) = @_;
        my $paths = Developer::Dashboard::PathRegistry->new;
        my $files = Developer::Dashboard::FileRegistry->new( paths => $paths );
        my $collectors = Developer::Dashboard::Collector->new(
            files => $files,
            paths => $paths,
        );
        my $job = $collectors->read_job($name);
        return if !$job;
        my $indicators = Developer::Dashboard::IndicatorStore->new(
            files => $files,
            paths => $paths,
        );
        my $runner = Developer::Dashboard::CollectorRunner->new(
            collectors => $collectors,
            files      => $files,
            indicators => $indicators,
            paths      => $paths,
        );
        $runner->run_once($job);
        return if !$item;
        my ($state) = grep {
            ref($_) eq 'HASH' && defined $_->{name} && $_->{name} eq $name
        } $indicators->list_indicators;
        return if !$state;
        my $entry = {
            name => $name,
            icon => defined $state->{icon} && !ref( $state->{icon} )
              ? $state->{icon}
              : '',
            label => defined $state->{label} && !ref( $state->{label} )
              ? $state->{label}
              : '',
            status => defined $state->{status} && !ref( $state->{status} )
              && $state->{status} ne '' ? $state->{status} : 'missing',
        };
        $item->icon( _wire_entry_text($entry) );
        my ( $hint, $detail ) = _entry_payloads( $entry, $collectors );
        $item->payloads( $hint, $detail );
        return;
    };
}

# wire_items($items)
# Translates projected items into the helper's wire form. A macOS
# summary item becomes the root D2 item carrying the symbol title
# and one live entry per listed collector - each entry's icon is
# its ps1-shaped text and each carries a click, so the helper
# renders it as a live menu item rather than greyed text. The
# summary item exists only for collectors that opted in through
# the macmenu gate, so the interactive behaviour is selected here,
# at wire time, from that same gate: each entry's click runs its
# own collector once (see _entry_click), and each entry carries
# the hint and detail payloads built from its collector's last
# captured state (see _entry_payloads) for the helper's hover
# hint and detail window. The click stays a code reference:
# System::Menu's event loop calls a code click with the item and
# writes nothing itself, so a click never replaces the entry's
# text - the text stands at whatever the last icon update set,
# and no stored click value exists to freeze at build time and
# go stale behind a later correction. (A scalar click value
# would be written back as the item's replacement icon under
# Menu's documented contract, which stays untouched for its
# other callers.) The helper takes the click event's target
# from the name field and enables the item on the callback
# marker the code click produces, exactly as it did on the
# text marker. Any other item passes through unchanged, so the
# one translation serves every platform's payload.
# Input: array reference of projected items.
# Output: array reference of wire items.
sub wire_items {
    my ( $class, $items ) = @_;
    die "items must be an array reference\n" if ref($items) ne 'ARRAY';
    my @wire;
    my $collector;
    for my $item ( @{$items} ) {
        if ( ref($item) eq 'HASH'
            && ref( $item->{counts} ) eq 'HASH'
            && ref( $item->{menu} ) eq 'ARRAY' )
        {
            $collector ||= _capture_collector();
            push @wire,
              {
                name => $item->{name},
                icon => $item->{title},
                menu => [
                    map {
                        my ( $hint, $detail ) = _entry_payloads( $_, $collector );
                        +{
                            name   => $_->{name},
                            icon   => _wire_entry_text($_),
                            click  => _entry_click( $_->{name} ),
                            hint   => $hint,
                            detail => $detail,
                        }
                    } @{ $item->{menu} }
                ],
              };
        }
        else {
            push @wire, $item;
        }
    }
    return \@wire;
}

# _macos_summary_items($config, $states)
# Builds the macOS menu from the collectors themselves (item 86): the
# collectors that opted in through a true macmenu key inside their own
# indicator hash, joined with their current indicator states. The
# top-level indicators array plays no part on this platform in either
# direction. Returns an empty array when no collector opted in, so no
# D2 item exists at all, and otherwise exactly one summary item whose
# menu lists the opted-in collectors in configuration order.
# Input: merged config hash and indicator-state array.
# Output: ordered array reference holding zero or one summary item.
# _record_name_for($collector)
# The name a collector's records are filed under: its indicator's own
# name when the indicator carries a non-empty one, otherwise the
# collector's configuration name. The projection and the membership
# refresh resolve it identically, so an entry and its job never drift.
# Input: collector configuration hash reference.
# Output: the record name string.
sub _record_name_for {
    my ($collector) = @_;
    my $indicator = $collector->{indicator};
    return $indicator->{name}
      if ref($indicator) eq 'HASH'
      && defined $indicator->{name} && !ref( $indicator->{name} ) && $indicator->{name} ne '';
    return $collector->{name};
}

# _is_template_text($text)
# Reports whether a configured icon is Template Toolkit source rather
# than a display value, by the store's own test (the text carries a
# "[%" marker). A template is never a display value: the record holds
# it as icon_template, and its icon field carries the rendered text,
# or nothing before the first run materializes it.
# Input: text or undef.
# Output: 1 when the text is template source, otherwise 0.
sub _is_template_text {
    my ($text) = @_;
    return 0 if !defined $text || $text eq '';
    return index( $text, '[%' ) >= 0 ? 1 : 0;
}

# _menu_collectors($config)
# The collector set the menu projects from: the unified collector set
# the indicator sync uses (item 102) - the file-layer collectors from
# the merged configuration's top-level collectors key, followed by the
# skill-layer collectors carried in the merged view under their
# underscored skill namespaces (load_global namespaces every skill's
# config under _<skill_name>), each qualified with its skill name
# exactly as Config::_skill_collectors qualifies the fleet. A skill
# collector naming a collector already in the file layer replaces it
# in place, the same identity merge the fleet applies, so the menu
# can never list a collector the sync does not know, and the prompt,
# the browser top nav and the menu agree about which collectors
# exist. Built-ins carry no indicator and can never opt into the
# menu, so they are not part of this set.
# The set carries the configuration's own job hashes, the skill
# qualification written onto the job itself rather than onto a copy:
# membership reads the job's own fields, so a state settled on the
# job - a disable above all - must be visible through the set.
# Membership settles disable (item 108): a job whose configuration
# disables it is not a member of this set at all, on either layer,
# so it can join no projection and no refresh built from the set,
# and contributes nothing to any title the surface produces.
# Input: merged config hash reference.
# Output: ordered array reference of collector job hash references.
sub _menu_collectors {
    my ($config) = @_;
    my $collectors = $config->{collectors};
    die "collectors configuration must be an array reference\n"
      if defined $collectors && ref($collectors) ne 'ARRAY';
    my @jobs = @{ $collectors // [] };
    my %position;
    for my $i ( 0 .. $#jobs ) {
        next if ref( $jobs[$i] ) ne 'HASH';
        next if !defined $jobs[$i]{name} || ref( $jobs[$i]{name} ) || $jobs[$i]{name} eq '';
        $position{ $jobs[$i]{name} } = $i;
    }

    # Skill namespaces arrive in the merged view as _<skill_name>
    # keys; sort them so the projection order is stable, since a
    # merged hash carries no installation order.
    for my $key ( sort grep { /\A_(.+)\z/ } keys %{$config} ) {
        my ($skill_name) = $key =~ /\A_(.+)\z/;
        my $fragment = $config->{$key};
        next if ref($fragment) ne 'HASH';
        my $skill_collectors = $fragment->{collectors};
        next if !defined $skill_collectors;
        next if ref($skill_collectors) ne 'ARRAY';
        for my $job ( @{$skill_collectors} ) {
            next if ref($job) ne 'HASH';
            next if !defined $job->{name} || ref( $job->{name} ) || $job->{name} eq '';
            $job->{name} = "$skill_name.$job->{name}"
              if $job->{name} !~ /^\Q$skill_name\E\./;
            my $qualified = $job->{name};
            if ( defined $position{$qualified} ) {
                $jobs[ $position{$qualified} ] = $job;
            }
            else {
                $position{$qualified} = scalar @jobs;
                push @jobs, $job;
            }
        }
    }
    return [ grep { ref($_) ne 'HASH' || !$_->{disable} } @jobs ];
}

sub _macos_summary_items {
    my ( $config, $states ) = @_;

    my $collectors = _menu_collectors($config);
    return [] if !@{$collectors};

    my %state_by_name;
    for my $state ( @{$states} ) {
        next if ref($state) ne 'HASH';
        next if !defined $state->{name} || ref( $state->{name} ) || $state->{name} eq '';
        $state_by_name{ $state->{name} } = $state;
    }

    my @entries;
    my %included;
    for my $collector ( @{$collectors} ) {
        die "collector configuration entries must be hash references\n"
          if ref($collector) ne 'HASH';
        my $name = $collector->{name};
        die "collector configuration name must be a non-empty string\n"
          if !defined $name || ref($name) || $name eq '';
        my $indicator = $collector->{indicator};
        next if !defined $indicator;
        die "collector '$name' indicator settings must be a hash reference\n"
          if ref($indicator) ne 'HASH';
        next if !exists $indicator->{macmenu} || !defined $indicator->{macmenu};
        die "collector '$name' macmenu selector must be boolean\n"
          if !_is_boolean( $indicator->{macmenu} );
        next if !$indicator->{macmenu};

        my $record_name = _record_name_for($collector);
        next if $included{$record_name}++;
        my $state = $state_by_name{$record_name};
        push @entries,
          {
            name => $record_name,
            icon => $state && defined $state->{icon} && !ref( $state->{icon} )
              ? $state->{icon}
              : defined $indicator->{icon} && !ref( $indicator->{icon} )
              && !_is_template_text( $indicator->{icon} ) ? $indicator->{icon} : '',
            label => $state && defined $state->{label} && !ref( $state->{label} ) && $state->{label} ne '' && $state->{label} ne $record_name
              ? $state->{label}
              : defined $indicator->{label} && !ref( $indicator->{label} ) && $indicator->{label} ne '' && $indicator->{label} ne $record_name
              ? $indicator->{label}
              : '',
            status => $state && defined $state->{status} && !ref( $state->{status} ) && $state->{status} ne ''
              ? $state->{status}
              : 'missing',
          };
    }
    return [] if !@entries;

    my $counts = _bucket_counts(@entries);
    return [
        {
            name   => 'D2',
            counts => $counts,
            title  => _summary_title($counts),
            menu   => \@entries,
        }
    ];
}

# _derived_status($source)
# Derives one collector's summary status word from its live source
# record - the collector's own status record, in its own shape
# (running, last_exit_code). The record's running flag says a run
# is in flight, and that alone means collecting, whatever the last
# completed run did; otherwise the last completed exit code
# decides, zero for ok and non-zero for error; with no completed
# run the collector has not started. (The loop state is not a
# source: on a cycling collector it reads running permanently,
# whatever its runs do.)
# Input: source record hash reference, or undef when none exists.
# Output: one of running, ok, error, missing.
sub _derived_status {
    my ($source) = @_;
    return 'missing' if ref($source) ne 'HASH';
    if ( defined $source->{running} && $source->{running} ) {
        return 'running' if !ref( $source->{running} ) ? $source->{running} ne '0' : 1;
    }
    return 'missing'
      if !defined $source->{last_exit_code} || ref( $source->{last_exit_code} )
      || $source->{last_exit_code} !~ /\A\d+\z/;
    return $source->{last_exit_code} == 0 ? 'ok' : 'error';
}

# refresh_summary($summary, $sources, $records?, $config?)
# Recomputes a macOS summary item against the listed collectors' live
# state. Each listed collector's derived status comes from its source
# record (the collector's own status record), and through it the
# counts and the title move. When the caller also hands the indicator
# records as the third argument, each listed entry's icon and label
# are re-derived from its current indicator record on the same cycle,
# exactly as ps1 reads them, so a run that materializes a new icon or
# moves a label shows in the menu without a restart; a two-argument
# call keeps its standing meaning and leaves icon and label as they
# are. When the caller also hands the current configuration as the
# fourth argument, membership itself is rebuilt on the cycle in the
# lifecycle order described in the body: config membership first, a
# user stop removes, a timer window pauses, and the run state derives
# for what remains. The menu worker uses this to follow state changes
# while the service runs.
# Input: a summary item from items_for_platform, a source-record
# array, and optionally the indicator-record array and the current
# configuration hash.
# Output: a new summary item hash reference.
sub refresh_summary {
    my ( $class, $summary, $sources, $records, $config ) = @_;
    die "summary must be a hash reference\n" if ref($summary) ne 'HASH';
    die "source records must be an array reference\n" if ref($sources) ne 'ARRAY';
    die "summary menu must be an array reference\n" if ref( $summary->{menu} ) ne 'ARRAY';
    die "indicator records must be an array reference\n"
      if defined $records && ref($records) ne 'ARRAY';
    die "configuration must be a hash reference\n"
      if defined $config && ref($config) ne 'HASH';

    my %source_by_name;
    for my $source ( @{$sources} ) {
        next if ref($source) ne 'HASH';
        next if !defined $source->{name} || ref( $source->{name} ) || $source->{name} eq '';
        $source_by_name{ $source->{name} } = $source;
    }

    my %record_by_name;
    if ($records) {
        for my $record ( @{$records} ) {
            next if ref($record) ne 'HASH';
            next if !defined $record->{name} || ref( $record->{name} ) || $record->{name} eq '';
            $record_by_name{ $record->{name} } = $record;
        }
    }

    # With the current configuration handed as the fourth feed,
    # membership itself is rebuilt on the cycle: the summary is
    # re-projected from the config and the indicator records, so a
    # collector added, removed or toggled in the config lands on this
    # cycle, and each surviving member's status is settled in the
    # lifecycle order - a user stop removes it, a timer window pauses
    # it, and only then does its run state derive.
    if ($config) {
        my %job_by_name;
        for my $collector ( @{ _menu_collectors($config) } ) {
            next if ref($collector) ne 'HASH';
            next if !defined $collector->{name} || ref( $collector->{name} ) || $collector->{name} eq '';
            $job_by_name{ _record_name_for($collector) } = $collector;
        }
        my $projected = _macos_summary_items( $config, $records // [] );
        my $projected_menu = @{$projected} ? $projected->[0]{menu} : [];
        my @entries;
        for my $entry ( @{$projected_menu} ) {
            my $source = $source_by_name{ $entry->{name} };
            next if _source_is_stopped($source);
            my $status = _job_paused_by_window( $job_by_name{ $entry->{name} }, $source )
              ? 'paused'
              : _derived_status($source);
            push @entries, { %{$entry}, status => $status };
        }
        my $counts = _bucket_counts(@entries);
        return {
            name   => 'D2',
            counts => $counts,
            title  => _summary_title($counts),
            menu   => \@entries,
        };
    }

    my @entries;
    for my $entry ( @{ $summary->{menu} } ) {
        my %next = (
            %{$entry},
            status => _derived_status( $source_by_name{ $entry->{name} } ),
        );
        if ( $records && ( my $record = $record_by_name{ $entry->{name} } ) ) {
            $next{icon} = defined $record->{icon} && !ref( $record->{icon} )
              ? $record->{icon}
              : '';
            $next{label} = defined $record->{label} && !ref( $record->{label} )
              && $record->{label} ne '' && $record->{label} ne $entry->{name}
              ? $record->{label}
              : '';
        }
        push @entries, \%next;
    }

    my $counts = _bucket_counts(@entries);
    return {
        name   => 'D2',
        counts => $counts,
        title  => _summary_title($counts),
        menu   => \@entries,
    };
}

# _source_is_stopped($source)
# Reports whether a collector stands user-stopped on its status
# record: stopped_at is written by exactly one writer (the stop
# path's mark_stopped) and is never cleared, and the stop stands
# under the settled tie rule (issue 294, one rule on every surface):
# a stop stands unless a start or completion is stamped strictly
# later than it - which is how a restarted collector is a member
# again - and a stop stamped in the same second as the last
# completion stands, because the stop is the later write. The
# timestamps are one writer's ISO strings, so they compare as text.
# Input: source record hash reference, or undef when none exists.
# Output: 1 when the collector stands stopped, otherwise 0.
sub _source_is_stopped {
    my ($source) = @_;
    return 0 if ref($source) ne 'HASH';
    my $stopped = $source->{stopped_at};
    return 0 if !defined $stopped || ref($stopped) || $stopped eq '';
    for my $field (qw(last_started_at last_completed_at)) {
        my $later = $source->{$field};
        return 0 if defined $later && !ref($later) && $later gt $stopped;
    }
    return 1;
}

# _job_paused_by_window($job, $source)
# Reports whether a collector is timer-paused at this moment: it is
# cron-scheduled and either outside its window now, by the pure
# matcher, or inside its window with no run yet on its source record
# - the store's own paused rule (item 57), computed at refresh time
# rather than trusted from any record. No other schedule mode pauses.
# Input: collector configuration hash reference and its source record.
# Output: 1 when the collector is timer-paused, otherwise 0.
sub _job_paused_by_window {
    my ( $job, $source ) = @_;
    return 0 if ref($job) ne 'HASH' || $job->{disable};
    my $mode = $job->{schedule}
      || ( $job->{cron} ? 'cron' : $job->{interval} ? 'interval' : 'manual' );
    return 0 if $mode ne 'cron' || !$job->{cron};
    return 1
      if !Developer::Dashboard::CronSchedule::cron_expression_matches_now( $job->{cron} );
    return 1
      if ref($source) ne 'HASH'
      || ( !defined $source->{last_started_at} && !defined $source->{last_completed_at} );
    return 0;
}

# items_for_platform(%args)
# Projects configured indicator declarations and current indicator states into
# the platform menu entries, without loading any native UI dependency.
# Input: config hash, indicator-state array, and platform name string.
# Output: ordered array reference of { name, icon } menu entries.
sub items_for_platform {
    my ( $class, %args ) = @_;
    die "config must be a hash reference\n" if ref( $args{config} ) ne 'HASH';
    die "indicators must be an array reference\n" if ref( $args{indicators} ) ne 'ARRAY';
    die "platform must be a non-empty string\n"
      if !defined $args{platform} || ref( $args{platform} ) || $args{platform} eq '';

    # On macOS the menu is the collectors' own summary (item 86): the
    # per-collector macmenu opt-in is the sole route in, and the
    # top-level indicators array governs the other platforms only.
    return _macos_summary_items( $args{config}, $args{indicators} )
      if $args{platform} eq 'macos';

    my $configured = $args{config}{indicators};
    die "indicators configuration must be an array reference\n"
      if defined $configured && ref($configured) ne 'ARRAY';
    return [] if !defined $configured;

    my @validated;
    my %seen;
    for my $entry ( @{$configured} ) {
        die "indicator configuration entries must be hash references\n" if ref($entry) ne 'HASH';
        my $name = $entry->{name};
        die "indicator configuration name must be a non-empty string\n"
          if !defined $name || ref($name) || $name eq '';
        die "duplicate indicator configuration name '$name'\n" if $seen{$name}++;
        my $platforms = $entry->{indicator};
        die "indicator '$name' settings must be a hash reference\n" if ref($platforms) ne 'HASH';
        my $selected;
        for my $platform (qw(macos windows ubuntu)) {
            my $enabled = $platforms->{$platform};
            next if !defined $enabled;
            my $valid_boolean = ref($enabled)
              ? JSON::XS::is_bool($enabled)
              : $enabled =~ /\A(?:0|1)\z/;
            die "indicator '$name' $platform selector must be boolean\n"
              if !$valid_boolean;
            $selected = $enabled ? 1 : 0 if $platform eq $args{platform};
        }
        push @validated, [ $name, $selected ];
    }
    my $platform = $args{platform};
    return [] if $platform ne 'macos' && $platform ne 'windows' && $platform ne 'ubuntu';

    my %states;
    for my $state ( @{ $args{indicators} } ) {
        die "indicator state entries must be hash references\n" if ref($state) ne 'HASH';
        die "indicator state name must be a non-empty string\n"
          if !defined $state->{name} || ref( $state->{name} ) || $state->{name} eq '';
        die "indicator state icon must be a defined scalar\n"
          if !defined $state->{icon} || ref( $state->{icon} );
        $states{ $state->{name} } = $state;
    }

    my @items;
    for my $validated (@validated) {
        my ( $name, $enabled ) = @{$validated};
        next if !$enabled;
        next if !exists $states{$name};
        push @items, { name => $name, icon => $states{$name}{icon} };
    }

    return \@items;
}

1;

__END__

=head1 NAME

Developer::Dashboard::SystemMenu - project indicators into an operating-system menu

=head1 PURPOSE

This module is the configuration and presentation boundary between the
Developer Dashboard indicator store and an operating-system menu adapter. It
keeps menu selection deterministic and testable without loading a native
framework during ordinary command startup.

=head1 WHY IT EXISTS

The Dashboard already records named indicators and their current display
icons. The foreground web service can show the enabled indicators in a native
operating-system menu while leaving the existing terminal prompt indicator
path unchanged. Separating this configuration projection from the native
adapter keeps Linux tests able to validate selection without pretending to
display a desktop menu.

=head1 WHEN TO USE

Use C<items_for_platform> from C<Developer::Dashboard::SystemMenu::Runner>
after loading merged Dashboard configuration and current indicator records.
The runner supports C<macos>, C<windows>, and C<ubuntu> selectors and owns the
native menu's blocking event loop on a controlled GoRoutine worker. The
foreground service must stop and join that worker during shutdown. Ordinary
commands must not start a blocking menu loop.

=head1 HOW TO USE

    my $items = Developer::Dashboard::SystemMenu->items_for_platform(
        config     => $config,
        indicators => \@indicator_states,
        platform   => 'windows',
    );

The method returns an ordered array reference containing C<name> and C<icon>
for each configured indicator whose selector for the requested C<windows> or
C<ubuntu> platform is enabled and has a current state. A missing or false
selector disables that item. Other platform names return an empty array
reference. Invalid configuration types and non-boolean values for any
supported platform selector are errors, even when the current host is not that
platform.

For C<macos> the projection is the collectors' own summary instead: the
collectors that opted in through a true C<macmenu> key inside their own
indicator hash, joined with their current states. The top-level indicators
array plays no part on macOS in either direction. The result is an empty
array when no collector opted in, and otherwise exactly one summary item,
C<{ name =E<gt> 'D2', counts =E<gt> {...}, title =E<gt> 'D2 ...', menu =E<gt>
[...] }>, whose menu lists the opted-in collectors in configuration order
with their icon, label and status. The counts bucket the listed collectors
by the store's status words: C<ok> is good, C<error> is done, C<running> is
collecting, and C<missing> is not started. The summary's title carries the
four bucket symbols in the same order, each with its count beside it.
C<refresh_summary> recomputes such
a summary against the listed collectors' live source records - their own
status records' running flags and last completed exit codes - with its
membership unchanged, which is how the running menu worker follows state
changes between service starts. C<wire_items> translates projected items
into the native helper's wire form: a summary item becomes the root D2 item
carrying the symbol title, with one live entry per listed collector whose
text renders that collector the way C<d2 ps1> renders it.

Pass the already merged configuration, current indicator records from
C<Developer::Dashboard::IndicatorStore>, and the platform key. The returned
array preserves declaration order and contains only currently available,
enabled indicators. To run a native menu, pass the merged configuration and
indicator store to C<Developer::Dashboard::SystemMenu::Runner> and use
C<run_with> around the foreground service callback.

=head1 EXAMPLES

    {
        indicators => [
            { name => 'build', indicator => { macos => 1, windows => 1 } },
            { name => 'tests', indicator => { ubuntu => 1 } },
        ],
    }

Given current states C<{ name =E<gt> 'build', icon =E<gt> 'OK' }> and
C<{ name =E<gt> 'tests', icon =E<gt> 'FAIL' }>, a C<macos> or C<windows> call
contains the C<build> entry, while an C<ubuntu> call contains C<tests>. This is
configuration projection only; it does not assert that any native menu is
started or visible. Native integration is opt-in per platform; Ubuntu requires
Ayatana AppIndicator3 and GTK3 development packages to build its helper.

=head1 WHAT USES IT

Configuration tests use this module on Linux to verify platform selection and
validation without launching a graphical process. The foreground service's
SystemMenu runner uses the projection before starting the bundled native
adapter. The projection module itself has no native dependencies and can be
loaded by commands on every platform.

=cut
