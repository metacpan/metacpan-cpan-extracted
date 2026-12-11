use strict;
use warnings;
use utf8;

# Issue 260 pins: a skill can contain a child skill - a skill folder
# inside the parent skill's own skills tree, with its own config - but
# the child's collectors never join the fleet. The install copies the
# child's tree in, and the nested-skill enumeration can see the child
# (it lends folder and path definitions), yet the skill-collector
# collection takes root-level collectors only, so the child's collectors
# never run, earn no records and reach no surface. These pins install a
# parent skill carrying one child skill through the product's own
# install path and pin the child's collectors behaving exactly as
# root-level collectors do: fleet membership under the dotted name the
# nested enumeration already uses for the child, records from the sync
# and from their runs, the menu opt-in honoured in the menu and kept
# off the prompt, and the plain child collector present on the prompt.
# Root-level behaviour is pinned alongside as the unchanged guard.

use Test::More;
use Cwd qw(getcwd);
use File::Path qw(make_path);
use File::Spec;
use File::Temp qw(tempdir);
use FindBin qw($Bin);
use lib "$Bin/lib";
use lib "$Bin/../lib";
use lib "$Bin/../blib/lib";
use lib "$Bin/../blib/arch";

use Local::WebSocketProbe;

sub _write_file {
    my ( $path, $body ) = @_;
    open my $fh, '>', $path or die "Cannot write $path: $!";
    binmode $fh;
    print {$fh} $body;
    close $fh or die "Cannot close $path: $!";
    return;
}

sub _run_or_die {
    my (@cmd) = @_;
    my $rc = system(@cmd);
    die "Command failed (rc $rc): @cmd\n" if $rc != 0;
    return;
}

# The parent skill source: a git checkout whose config declares one
# root collector, and whose skills tree carries one child skill with a
# config of its own declaring two collectors.
sub _skill_repo {
    my $root = tempdir( CLEANUP => 1 );
    my $repo = File::Spec->catdir( $root, 'parentskill' );
    make_path( File::Spec->catdir( $repo, 'config' ) );
    make_path( File::Spec->catdir( $repo, 'skills', 'childskill', 'config' ) );
    require Developer::Dashboard::JSON;
    Developer::Dashboard::JSON->import('json_encode');
    my $parent_config = {
        skill_name => 'parentskill',
        collectors => [
            {
                name      => 'rootstat',
                command   => 'perl -e "exit 0"',
                cwd       => 'home',
                interval  => 60,
                indicator => { label => 'Root Status', icon => 'R', macmenu => 1 },
            },
        ],
    };
    _write_file(
        File::Spec->catfile( $repo, 'config', 'config.json' ),
        json_encode($parent_config) . "\n",
    );
    my $child_config = {
        skill_name => 'childskill',
        collectors => [
            {
                name      => 'childmenu',
                command   => 'perl -e "exit 0"',
                cwd       => 'home',
                interval  => 60,
                indicator => { label => 'Child Menu', icon => 'C', macmenu => 1 },
            },
            {
                name      => 'childplain',
                command   => 'perl -e "exit 0"',
                cwd       => 'home',
                interval  => 60,
                indicator => { label => 'Child Plain', icon => 'D' },
            },
        ],
    };
    _write_file(
        File::Spec->catfile( $repo, 'skills', 'childskill', 'config', 'config.json' ),
        json_encode($child_config) . "\n",
    );
    _write_file( File::Spec->catfile( $repo, '.env' ), "VERSION=1.0.0\n" );
    my $cwd = getcwd();
    chdir $repo or die "Unable to chdir to $repo: $!";
    my $built = eval {
        _run_or_die(qw(git init --quiet));
        _run_or_die(qw(git config user.email test@example.com));
        _run_or_die(qw(git config user.name Test));
        _run_or_die(qw(git add .));
        _run_or_die( 'git', 'commit', '-q', '-m', 'Initial parentskill' );
        1;
    };
    my $build_error = $@;
    chdir $cwd or die "Unable to chdir back to $cwd: $!";
    die $build_error if !$built;
    return $repo;
}

sub _paths_and_config {
    my ($home) = @_;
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
    return ( $paths, $config );
}

my $home = Local::WebSocketProbe::make_home();
my $repo = _skill_repo();

subtest 'the parent installs and the child tree is copied in' => sub {
    my ( $paths, undef ) = _paths_and_config($home);
    require Developer::Dashboard::SkillManager;
    my $manager = Developer::Dashboard::SkillManager->new( paths => $paths );
    my $install = $manager->install( 'file://' . $repo );
    ok( !$install->{error}, 'install: no error' ) or diag $install->{error};
    ok(
        -f File::Spec->catfile(
            $paths->skills_root, 'parentskill', 'skills', 'childskill',
            'config', 'config.json'
        ),
        'install: the child config is in the installed tree'
    );
};

my ( $paths, $config ) = _paths_and_config($home);
my $fleet = $config->collectors;
my %job = map { $_->{name} => $_ } @{$fleet};
my $CHILD_MENU  = 'parentskill.childskill.childmenu';
my $CHILD_PLAIN = 'parentskill.childskill.childplain';

subtest 'the child collectors join the fleet beside the root collector' => sub {
    ok( $job{'parentskill.rootstat'}, 'fleet: the root collector is present' );
    ok( $job{$CHILD_MENU},  "fleet: $CHILD_MENU is a fleet collector" );
    ok( $job{$CHILD_PLAIN}, "fleet: $CHILD_PLAIN is a fleet collector" );
    SKIP: {
        skip 'child collectors not in the fleet', 2 if !$job{$CHILD_MENU};
        is( $job{$CHILD_MENU}{indicator}{icon}, 'C',
            'fleet: the child menu icon survives' );
        ok( $job{$CHILD_MENU}{indicator}{macmenu},
            'fleet: the child menu opt-in survives' );
    }
};

require Developer::Dashboard::Collector;
require Developer::Dashboard::CollectorRunner;
require Developer::Dashboard::FileRegistry;
require Developer::Dashboard::IndicatorStore;
my $store = Developer::Dashboard::IndicatorStore->new( paths => $paths );
$store->sync_collectors($fleet);
my $runner = Developer::Dashboard::CollectorRunner->new(
    collectors => Developer::Dashboard::Collector->new( paths => $paths ),
    files      => Developer::Dashboard::FileRegistry->new( paths => $paths ),
    indicators => $store,
    paths      => $paths,
);

subtest 'the child collectors earn records from the sync and their runs' => sub {
    ok( $store->get_indicator('parentskill.rootstat'),
        'records: the root collector has a sync record' );
    ok( $store->get_indicator($CHILD_MENU),
        'records: the child menu collector has a sync record' );
    ok( $store->get_indicator($CHILD_PLAIN),
        'records: the child plain collector has a sync record' );
    SKIP: {
        skip 'child menu collector not in the fleet', 2 if !$job{$CHILD_MENU};
        my $result = $runner->run_once( $job{$CHILD_MENU} );
        is( $result->{exit_code}, 0, 'run: the child collector command succeeds' );
        my $after = $store->get_indicator($CHILD_MENU);
        is( $after->{status}, 'ok',
            'run: the child indicator carries the live ok status' );
    }
};

subtest 'the child menu collector reaches the menu and stays off the prompt' => sub {
    require Developer::Dashboard::SystemMenu;
    my @records = $store->list_indicators;
    my $items = Developer::Dashboard::SystemMenu->items_for_platform(
        config     => $config->merged,
        indicators => \@records,
        platform   => 'macos',
    );
    my @menu_entries =
      ( $items->[0] && $items->[0]{menu} ) ? @{ $items->[0]{menu} } : ();
    my %member = map { $_->{name} => $_ } @menu_entries;
    ok( $member{'parentskill.rootstat'}, 'menu: the root collector is a member' );
    ok( $member{$CHILD_MENU}, 'menu: the child menu collector is a member' );
    ok( !$member{$CHILD_PLAIN}, 'menu: the plain child collector is not a member' );
    SKIP: {
        skip 'child menu collector not in the menu', 1 if !$member{$CHILD_MENU};
        is( $member{$CHILD_MENU}{status}, 'ok',
            'menu: the child entry sits in its settled ok state' );
    }
    require Developer::Dashboard::Prompt;
    my $prompt = Developer::Dashboard::Prompt->new(
        paths      => $paths,
        indicators => $store,
        config     => $config,
    );
    my $rendered = $prompt->render( platform => 'macos', mode => 'compact' );
    ok( index( $rendered, 'D' ) >= 0,
        'prompt: the plain child collector renders on the prompt' );
    ok( index( $rendered, 'C' ) < 0,
        'prompt: the menu child collector stays off the prompt' );
    ok( index( $rendered, 'R' ) < 0,
        'prompt: the menu root collector stays off the prompt' );
};

done_testing();

__END__

=head1 NAME

t/1094-child-skill-fleet.t - issue 260 pins for child skill collectors

=head1 PURPOSE

Pins a child skill's collectors joining the fleet on install, earning
indicator records from the sync and from their runs, and reaching the
menu and prompt surfaces under the same rules as root-level collectors.

=head1 WHY IT EXISTS

The replication behind issue 260 showed a nested skill's collectors
absent at every stage - install, fleet, records and both surfaces -
while the nested enumeration could see the child for folder and path
definitions. The drop sits in the skill-collector collection, which
takes root-level collectors only.

=head1 WHEN TO USE

Run when skill installation, the collector fleet build, the indicator
sync or the menu and prompt projections change.

=head1 HOW TO USE

Run with prove in the usual way. The parent and child skills are built
as a real git skill source and installed through the product's own
install path.

=head1 WHAT USES IT

Nothing in the product uses this file; it is a test.

=head1 EXAMPLES

    prove -Ilib -Iblib/lib -Iblib/arch t/1094-child-skill-fleet.t

=cut
