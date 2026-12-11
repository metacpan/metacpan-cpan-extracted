use strict;
use warnings;
use utf8;

# Item 104 pins: the foreground menu poll must feed every projected
# member a status source.
#
# Peter's item 102 desktop proof at master fd5a93af: a skill-shipped
# collector appears in the live menu (the item 102 membership fix
# works), but its rendered mark is the error siren and the title
# counts it as not_started, against a healthy collector whose record
# reads ok. Owen's diagnosis, accepted: PR 244 unified the
# projection side only. The foreground's own poll, in
# _dashboard-core's system-menu-foreground branch, builds its
# collector-status sources from @{ $merged->{collectors} // [] } -
# the file layer only. On the first poll cycle refresh_summary
# projects the skill collector from the unified set, finds no
# source for it, and _derived_status(undef) returns 'missing',
# which buckets into not_started and composes the siren. Every
# cycle re-derives it, so it never recovers.
#
# The ruled fix is one place: the poll's source builder iterates
# the same unified collector set the projection uses - one source
# per _menu_collectors job, named by the standing record-name
# rule, its status read under the collector's qualified name. No
# SystemMenu change; the derivation is correct when fed.
#
# The pins come in three parts. The behavioural cycle, fed the
# unified way the fix builds it, states the D1/D2 contract: after
# a poll cycle the skill entry keeps status ok and the title
# counts it good. The mechanism cycle, fed the file-layer way the
# branch builds its feed today, shows the failure follows from
# the feed and not the derivation. And because the builder itself
# is a closure inside the _dashboard-core script - its menu needs
# the native helper, so the foreground process cannot run in a
# test on this platform - a source pin holds the construction
# itself: it is red at master and passes when the builder
# iterates the unified set.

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

my $REPO = File::Spec->rel2abs( File::Spec->catdir( $Bin, '..' ) );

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

# The skill-layer collector, exactly as t/1083's chain installed it.
sub _skill_entries {
    return [
        {
            skill_name => 'alpha-skill',
            config     => {
                collectors => [
                    {
                        name      => 'menustat',
                        command   => 'true',
                        cwd       => 'home',
                        interval  => 60,
                        indicator => { label => 'Alpha Menu', icon => 'M', macmenu => JSON::XS::true() },
                    },
                ],
            },
        },
    ];
}

# The fixture: one file-layer collector and one skill-layer
# collector, both macmenu, both with records reading ok - the
# projection (items_for_platform) plus everything a poll cycle
# reads.
sub _projected {
    my ( $home, $paths, $config ) = _fixture_home();

    my $global = $config->load_global;
    $global->{collectors} = [
        {
            name      => 'file.status',
            command   => 'true',
            cwd       => 'home',
            interval  => 60,
            indicator => { label => 'File Status', icon => 'F', macmenu => JSON::XS::true() },
        },
    ];
    $config->save_global($global);

    my $entries = _skill_entries();
    my $merged  = $config->merged( skill_config_entries => $entries );
    my $fleet   = $config->collectors(
        merged_config        => $merged,
        skill_config_entries => $entries,
    );

    require Developer::Dashboard::Collector;
    require Developer::Dashboard::IndicatorStore;
    require Developer::Dashboard::SystemMenu;
    my $store = Developer::Dashboard::IndicatorStore->new( paths => $paths );
    $store->sync_collectors($fleet);
    _set_indicator_fields( $paths, 'file.status',        status => 'ok' );
    _set_indicator_fields( $paths, 'alpha-skill.menustat', status => 'ok' );
    my @states = $store->list_indicators;

    # The collectors' own status records, both reading a completed
    # clean run - the raw material the poll's sources are built
    # from. The skill collector's record is filed under its
    # qualified name, as the fleet files it.
    my $collectors = Developer::Dashboard::Collector->new( paths => $paths );
    $collectors->mark_run_finished( 'file.status',        exit_code => 0 );
    $collectors->mark_run_finished( 'alpha-skill.menustat', exit_code => 0 );

    my $items = Developer::Dashboard::SystemMenu->items_for_platform(
        config     => $merged,
        indicators => \@states,
        platform   => 'macos',
    );
    return ( $paths, $merged, \@states, $items, $collectors );
}

# One source in the branch's exact field shape, for one job: the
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

subtest 'a poll cycle fed the unified way keeps the skill entry ok' => sub {
    my ( $paths, $merged, $states, $items, $collectors ) = _projected();
    my $summary = $items->[0];

    # The feed the ruled fix builds: one source per job in the
    # unified collector set the projection uses.
    my @sources = map { _source_for( $collectors, $_ ) }
      @{ Developer::Dashboard::SystemMenu::_menu_collectors($merged) };

    # D2: every projected member has a source in the feed.
    is_deeply(
        [ sort map { $_->{name} } @sources ],
        [ sort map { $_->{name} } @{ $summary->{menu} } ],
        'poll feed: one source per projected member, skill layer included',
    );

    my $next = Developer::Dashboard::SystemMenu->refresh_summary(
        $summary, \@sources, $states, $merged );
    my ($skill) = grep { $_->{name} eq 'alpha-skill.menustat' } @{ $next->{menu} };
    my ($file)  = grep { $_->{name} eq 'file.status' } @{ $next->{menu} };
    is( $skill->{status}, 'ok', 'refreshed: the skill entry keeps status ok after a poll cycle' );
    is( $file->{status},  'ok', 'refreshed: the file-layer control keeps status ok' );
    is( $next->{counts}{good},        2, 'title counts: both members count as good' );
    is( $next->{counts}{not_started}, 0, 'title counts: nothing counts as not_started' );

    my $wire = Developer::Dashboard::SystemMenu->wire_items( [$next] );
    my ($wire_skill) = grep { $_->{name} eq 'alpha-skill.menustat' } @{ $wire->[0]{menu} };
    is( $wire_skill->{icon}, "\x{2705}MAlpha Menu",
        'wire: the skill entry renders the ok mark, not the siren' );
    is( $wire->[0]{icon}, "\x{1F435} \x{1F7E2}2",
        'wire: the title is the good-2 title' );
};

subtest 'the mechanism: a file-layer-only feed derives the skill entry as missing' => sub {
    my ( $paths, $merged, $states, $items, $collectors ) = _projected();
    my $summary = $items->[0];

    # The feed as the branch builds it at master: sources for the
    # merged configuration's top-level collectors only.
    my @sources;
    for my $collector ( @{ $merged->{collectors} // [] } ) {
        next if ref($collector) ne 'HASH' || !defined $collector->{name};
        push @sources, _source_for( $collectors, $collector );
    }

    my $next = Developer::Dashboard::SystemMenu->refresh_summary(
        $summary, \@sources, $states, $merged );
    my ($skill) = grep { $_->{name} eq 'alpha-skill.menustat' } @{ $next->{menu} };
    is( $skill->{status}, 'missing',
        'mechanism: with no source in the feed, the skill entry derives as missing' );
    is( $next->{counts}{not_started}, 1,
        'mechanism: the missing entry buckets into not_started' );
    my ($file) = grep { $_->{name} eq 'file.status' } @{ $next->{menu} };
    is( $file->{status}, 'ok',
        'mechanism: the file-layer member is unaffected - it is in both sets' );
};

subtest 'the foreground poll builds its sources from the unified collector set' => sub {
    my $script = File::Spec->catfile( $REPO, 'share', 'private-cli', '_dashboard-core' );
    open my $fh, '<', $script or die "read _dashboard-core: $!";
    local $/;
    my $source = <$fh>;
    close $fh;

    my ($poll) = $source =~ /(\$poll = sub \{.*?refresh_summary\( \$current, \\\@sources, \\\@records, \$merged \);.*?\} or return;)/s;
    ok( $poll, 'source pin: the foreground poll block is found' );
    SKIP: {
        skip 'poll block not found', 3 if !$poll;
        like( $poll, qr/_menu_collectors\s*\(/,
            'source pin: the source builder iterates the unified collector set' );
        unlike( $poll, qr/for my \$collector \( \@\{ \$merged->\{collectors\}/,
            'source pin: the source builder no longer iterates the file layer only' );
        like( $poll, qr/refresh_summary\( \$current, \\\@sources, \\\@records, \$merged \)/,
            'source pin: the poll still refreshes from its four feeds' );
    }
};

done_testing();

__END__

=pod

=head1 NAME

t/1085-system-menu-foreground-poll.t - the foreground menu poll's source feed

=head1 PURPOSE

Pins item 104: the foreground menu poll must build its
collector-status sources from the unified collector set, so a
skill-shipped collector whose record reads ok keeps status ok in
the refreshed entry and the title counts it as good.

=head1 WHY IT EXISTS

Item 102 unified the menu's membership on the projection side, but
the foreground's own poll kept building its status sources from
the file layer only, so every skill-layer member refreshed to
missing - the error siren, counted not_started - on every cycle.

=head1 WHEN TO USE

Run it when the system-menu-foreground branch of _dashboard-core,
the SystemMenu refresh, or the unified collector set changes.

=head1 HOW TO USE

Run with prove in the usual way. The behavioural cycles run
against fixture homes; the source pin reads the shipped
_dashboard-core script as text, because the poll builder is a
closure inside it and its menu needs the native helper.

=head1 WHAT USES IT

Nothing in the product uses this file; it is a test.

=head1 EXAMPLES

    prove -Ilib -Iblib/lib -Iblib/arch t/1085-system-menu-foreground-poll.t

=head1 EXPECTED STATE

At the item 104 fix: all tests pass. At the master the item opened
on, the source pin's first two assertions fail - the builder
iterates the file layer only - while the behavioural cycles pass:
the derivation is correct when fed, and the mechanism cycle shows
the failure follows from the feed.

=cut
