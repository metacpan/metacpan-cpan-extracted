use strict;
use warnings;
use utf8;

# Item 102 pins: a skill-shipped collector must reach the macOS menu.
#
# The chain that found it (Nora, Mac node, master b36dfa89): a skill
# "alpha-skill" declaring a collector "menustat" with indicator icon M,
# label "Alpha Menu" and macmenu true installs, runs, and renders on d2
# ps1 - but no D2 menu item ever appears. The cause, reproduced here
# with the product's own construction: web-foreground hands the menu
# Runner $config->merged, and _macos_summary_items reads only the
# top-level $config->{collectors}; load_global namespaces every skill's
# config under _<skill_name>, so merged->{collectors} holds only the
# file-layer collectors. Skill collectors join the fleet only through
# Config->collectors(), which the indicator sync uses and the menu path
# never calls. The pins below hand items_for_platform the merged view
# exactly as the service builds it (skill entries supplied through the
# product's own merged/collectors pair) and require the skill collector
# to reach the item set with the item 90/95 behaviours intact.
#
# The seam the fix must land on: the menu path takes its membership
# from the unified collector set - the same set the indicator sync
# uses - so the prompt, the browser top nav and the menu can never
# disagree about which collectors exist again. A pin that handed the
# fleet directly to items_for_platform would already pass at master;
# the red below is the merged view the Runner actually receives.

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

# The skill-layer collector, exactly as the chain installed it: the
# indicator carries the macmenu opt-in, the icon and the label.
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

sub _projected {
    my ( $home, $paths, $config ) = _fixture_home();

    # One file-layer collector in the global config, macmenu true, so
    # the pins also prove the file layer behaves exactly as today and
    # the two layers sit in configuration order (file first, skill
    # after, the order the unified collector set returns them in).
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

    require Developer::Dashboard::JSON;
    require Developer::Dashboard::IndicatorStore;
    require Developer::Dashboard::SystemMenu;
    my $store = Developer::Dashboard::IndicatorStore->new( paths => $paths );
    $store->sync_collectors($fleet);
    _set_indicator_fields( $paths, 'file.status',        status => 'ok' );
    _set_indicator_fields( $paths, 'alpha-skill.menustat', status => 'ok' );
    my @states = $store->list_indicators;

    my $items = Developer::Dashboard::SystemMenu->items_for_platform(
        config     => $merged,
        indicators => \@states,
        platform   => 'macos',
    );
    return ( $fleet, $merged, \@states, $items );
}

subtest 'the unified collector set carries the skill collector' => sub {
    my ( $fleet ) = _projected();
    is_deeply(
        [ map { $_->{name} } @{$fleet} ],
        [ 'housekeeper', 'file.status', 'alpha-skill.menustat' ],
        'fleet: built-ins, then file-layer, then skill collectors',
    );
    my ($skill) = grep { $_->{name} eq 'alpha-skill.menustat' } @{$fleet};
    ok( $skill, 'fleet: the skill collector is present' );
    is( $skill->{indicator}{macmenu}, JSON::XS::true(), 'fleet: macmenu survives the qualification' );
};

subtest 'a skill-layer macmenu collector reaches the menu item set' => sub {
    my ( undef, undef, undef, $items ) = _projected();
    is( scalar( @{$items} ), 1, 'menu: one D2 summary item is projected' );
    SKIP: {
        skip 'no summary item projected', 6 if !@{$items};
        my $summary = $items->[0];
        is( $summary->{name}, 'D2', 'menu: the summary item is the D2 item' );
        is_deeply(
            [ map { $_->{name} } @{ $summary->{menu} } ],
            [ 'file.status', 'alpha-skill.menustat' ],
            'menu: file-layer then skill collector, in configuration order',
        );
        my ($skill) = grep { $_->{name} eq 'alpha-skill.menustat' } @{ $summary->{menu} };
        ok( $skill, 'menu: the skill collector is listed' );
        is( $skill->{icon},  'M',          'menu: skill entry icon is the configured icon' );
        is( $skill->{label}, 'Alpha Menu', 'menu: skill entry label is the configured label' );
        is( $skill->{status}, 'ok',        'menu: skill entry status is the live status' );
    }
};

subtest 'the skill entry keeps the item 90/95 settled behaviours' => sub {
    my ( undef, undef, undef, $items ) = _projected();
    SKIP: {
        skip 'no summary item projected', 5 if !@{$items};
        require Developer::Dashboard::SystemMenu;
        my $wire = Developer::Dashboard::SystemMenu->wire_items($items);
        my $root = $wire->[0];
        is( $root->{icon}, "\x{1F435} \x{1F7E2}2", 'wire: two good collectors give the monkey face and green 2' );
        my ($skill) = grep { $_->{name} eq 'alpha-skill.menustat' } @{ $root->{menu} };
        ok( $skill, 'wire: the skill entry is present' );
        is( $skill->{icon}, "\x{2705}MAlpha Menu", 'wire: entry text is the ps1-shaped text (mark, icon, label)' );
        ok( index( $skill->{icon}, 'alpha-skill' ) < 0, 'wire: the collector name appears nowhere in the entry text' );
        ok( index( $skill->{icon}, 'menustat' ) < 0,    'wire: the bare collector name appears nowhere either' );
        ok( ref( $skill->{click} ) eq 'CODE', 'wire: the click is the shared no-op code, dispatched by name' );
    }
};

subtest 'the file-layer entry is unchanged' => sub {
    my ( undef, undef, undef, $items ) = _projected();
    SKIP: {
        skip 'no summary item projected', 2 if !@{$items};
        require Developer::Dashboard::SystemMenu;
        my $wire = Developer::Dashboard::SystemMenu->wire_items($items);
        my ($file) = grep { $_->{name} eq 'file.status' } @{ $wire->[0]{menu} };
        ok( $file, 'wire: the file-layer entry is present' );
        is( $file->{icon}, "\x{2705}FFile Status", 'wire: file-layer entry text is exactly as today' );
    }
};

done_testing();

__END__

=pod

=head1 NAME

t/1083-skill-collector-menu.t - item 102 pins: a skill-shipped collector reaches the macOS menu

=head1 PURPOSE

This file pins the item 102 defect, found by Nora's end-to-end
verification of an installed skill on the Mac: a skill-shipped
collector with macmenu true and a live indicator never reaches the
macOS menu, because the menu path reads its membership from the merged
configuration's top-level collectors, where skill collectors never
appear. The test hands items_for_platform the merged view exactly as
the service builds it and requires the skill collector to be projected
with the settled menu behaviours intact.

=head1 WHY IT EXISTS

It exists so the gap cannot survive another menu change unnoticed: the
item 86/90/95 fixtures all declared their collectors in the user's own
config file, which is the one path the projection already read, so the
skill layer was never exercised against the menu. The pins use the
product's own merged and fleet assembly, so they fail only when the
menu's membership disagrees with the collector set the indicator sync
uses.

=head1 WHEN TO USE

Use this file when changing how the menu, the merged configuration, or
the skill layer decides which collectors exist, or when verifying the
item 102 fix. Run it with the rest of the menu set (t/1070, t/1072,
t/1075, t/1079, t/239, t/241, t/15) to confirm the file layer is
unchanged.

=head1 HOW TO USE

Run it through prove from the repository root, with the worktree's own
blib built first:

  perl Makefile.PL && make
  prove -Ilib -Iblib/lib -Iblib/arch t/1083-skill-collector-menu.t

The test builds a temporary home, saves one file-layer collector with
macmenu true, supplies one skill-layer collector through the product's
own skill-entry seam, syncs the indicator store from the unified fleet,
and projects the macOS menu from the merged configuration.

=head1 WHAT USES IT

It is used by the item 102 workflow: Nora's pins, Robin's fix on top,
Faye's double-check, and the proof over the branch. Nothing in the
product reads this file; the suite runs it.

=head1 EXAMPLES

Example 1:

  prove -Ilib -Iblib/lib -Iblib/arch t/1083-skill-collector-menu.t

At master the projection returns no summary item and the menu
subtests report it; after the fix the skill collector is listed
alongside the file-layer collector, with the ps1-shaped entry text,
no collector name anywhere, and a code click dispatched by name.

=cut
