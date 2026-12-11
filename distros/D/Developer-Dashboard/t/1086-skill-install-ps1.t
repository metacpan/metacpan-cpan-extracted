use strict;
use warnings;
use utf8;

# Skill install to ps1 pins: a skill installed through the product's own
# install path, shipping a collector with an indicator, renders that
# collector on d2 ps1 from the installed state. This is the permanent
# pin for the chain exercised once by hand on the Mac node on
# 10 Dec 2026 (install, collector run and ps1 render passed there; the
# menu half of that check is pinned separately in
# t/1083-skill-collector-menu.t). Nothing here writes a collector into
# the user's own config: the collector arrives only through the
# installed skill's config, joins the fleet under its qualified name,
# earns its status through the product's own collector runner, and the
# staged ps1 helper is then run as a subprocess exactly as the shell
# runs it, its output compared byte for byte in the style of
# t/1081-ps1-output-battery.t (the wall-clock timestamp is normalised
# to a TIMESTAMP slot; every other byte must match).

use Test::More;
use Capture::Tiny qw(capture);
use Config ();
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

my $REPO   = File::Spec->rel2abs( File::Spec->catdir( $Bin, '..' ) );
my $HELPER = File::Spec->catfile( $REPO, 'share', 'private-cli', 'ps1' );
my $PATH_SEP = $Config::Config{path_sep};
my $TS       = qr/\d{4}-\d{2}-\d{2} \d{2}:\d{2}:\d{2}/;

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

# Builds the skill source repository: a git checkout whose config
# declares one collector with an indicator, and a .env carrying the
# VERSION the installer requires - the same minimal shape a real skill
# ships.
sub _skill_repo {
    my $root = tempdir( CLEANUP => 1 );
    my $repo = File::Spec->catdir( $root, 'alpha-skill' );
    make_path( File::Spec->catdir( $repo, 'config' ) );
    require Developer::Dashboard::JSON;
    Developer::Dashboard::JSON->import('json_encode');
    my $config = {
        skill_name => 'alpha-skill',
        collectors => [
            {
                name     => 'status',
                command  => 'perl -e "exit 0"',
                cwd      => 'home',
                interval => 60,
                indicator =>
                  { label => 'Alpha Status', icon => 'A' },
            },
        ],
    };
    _write_file(
        File::Spec->catfile( $repo, 'config', 'config.json' ),
        json_encode($config) . "\n",
    );
    _write_file( File::Spec->catfile( $repo, '.env' ), "VERSION=1.0.0\n" );
    my $cwd = getcwd();
    chdir $repo or die "Unable to chdir to $repo: $!";
    my $built = eval {
        _run_or_die(qw(git init --quiet));
        _run_or_die(qw(git config user.email test@example.com));
        _run_or_die(qw(git config user.name Test));
        _run_or_die(qw(git add .));
        _run_or_die( 'git', 'commit', '-q', '-m', 'Initial alpha-skill' );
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

sub _normalise {
    my ($out) = @_;
    $out = defined $out ? $out : '';
    utf8::decode($out) if !utf8::is_utf8($out);
    $out =~ s/$TS/TIMESTAMP/g;
    return $out;
}

sub _run_ps1 {
    my ( $home, @args ) = @_;
    my $cwd = File::Spec->catdir( $home, 'work' );
    my ( $out, $err, $exit );
    {
        local $ENV{HOME} = $home;
        local $ENV{DEVELOPER_DASHBOARD_REPO_LIB} =
          File::Spec->catdir( $REPO, 'lib' );
        local $ENV{PERL5LIB} = join $PATH_SEP,
          File::Spec->catdir( $REPO, 'blib', 'lib' ),
          File::Spec->catdir( $REPO, 'blib', 'arch' ),
          File::Spec->catdir( $REPO, 'lib' ),
          ( $ENV{PERL5LIB} || '' );
        my ( $o, $e ) = capture {
            my $rc = system( $^X, $HELPER, '--cwd', $cwd, @args );
            my $signal = $rc & 127;
            $exit = $signal ? 128 + $signal : $rc >> 8;
        };
        $out = $o;
        $err = $e;
    }
    return ( $out, $err, $exit );
}

my $home = Local::WebSocketProbe::make_home();
my $repo = _skill_repo();

subtest 'the skill installs through the product install path' => sub {
    my ( $paths, undef ) = _paths_and_config($home);
    require Developer::Dashboard::SkillManager;
    my $manager = Developer::Dashboard::SkillManager->new( paths => $paths );
    my $install = $manager->install( 'file://' . $repo );
    ok( !$install->{error}, 'install: no error' ) or diag $install->{error};
    is( $install->{repo_name}, 'alpha-skill',
        'install: the repo-derived skill name' );
    ok(
        -f File::Spec->catfile(
            $paths->skills_root, 'alpha-skill', 'config', 'config.json'
        ),
        'install: the skill config is in the installed state'
    );
};

my ( $paths, $config ) = _paths_and_config($home);
my $fleet = $config->collectors;
my ($job) = grep { $_->{name} eq 'alpha-skill.status' } @{$fleet};

subtest 'the installed collector joins the fleet with its indicator' => sub {
    ok( $job, 'fleet: alpha-skill.status is a fleet collector' );
    SKIP: {
        skip 'no skill collector in the fleet', 2 if !$job;
        is( $job->{indicator}{icon}, 'A',
            'fleet: the configured icon survives' );
        is( $job->{indicator}{label}, 'Alpha Status',
            'fleet: the configured label survives' );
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

subtest 'the collector run earns the indicator its live status' => sub {
    SKIP: {
        skip 'no skill collector in the fleet', 3 if !$job;
        my $before = $store->get_indicator('alpha-skill.status');
        ok( $before, 'run: the sync created the indicator record' );
        my $result = $runner->run_once($job);
        is( $result->{exit_code}, 0, 'run: the collector command succeeds' );
        my $after = $store->get_indicator('alpha-skill.status');
        is( $after->{status}, 'ok',
            'run: the indicator carries the live ok status' );
    }
};

subtest 'ps1 renders the installed collector, byte for byte' => sub {
    SKIP: {
        skip 'no skill collector in the fleet', 6 if !$job;
        my ( $compact, $cerr, $cexit ) = _run_ps1( $home, '--mode', 'compact' );
        is( $cexit, 0, 'ps1 compact: the helper exits cleanly' ) or diag $cerr;
        is(
            _normalise($compact),
            "(TIMESTAMP) \x{2705}A [~/work]\n> ",
            'ps1 compact: mark and icon for the installed collector'
        );
        my ( $extended, $eerr, $eexit ) =
          _run_ps1( $home, '--mode', 'extended' );
        is( $eexit, 0, 'ps1 extended: the helper exits cleanly' ) or diag $eerr;
        is(
            _normalise($extended),
            "(TIMESTAMP) \x{2705}AAlpha Status [~/work]\n> ",
            'ps1 extended: mark, icon and label for the installed collector'
        );
        ok( index( _normalise($compact), 'alpha-skill' ) < 0,
            'ps1 compact: the skill name is displayed nowhere' );
        ok( index( _normalise($extended), 'alpha-skill' ) < 0,
            'ps1 extended: the skill name is displayed nowhere' );
    }
};

done_testing();

__END__

=pod

=head1 NAME

t/1086-skill-install-ps1.t - pin the skill install to collector to ps1 chain end to end

=head1 PURPOSE

Pin that a skill installed through the product's own install path,
shipping a collector with an indicator, renders that collector on
d2 ps1 from the installed state.

=head1 WHY IT EXISTS

The chain was exercised once by hand on the Mac node on 10 Dec 2026
and passed, but a one-off check is not a regression pin: a later
change could break the install, the fleet join or the render with
nothing in the suite noticing. The menu half of that check is pinned
in t/1083-skill-collector-menu.t; this file pins the ps1 half.

=head1 WHEN TO USE

Run it whenever the skill install path, the collector fleet assembly,
the indicator sync or the ps1 render changes.

=head1 HOW TO USE

Run it with prove the same way as the rest of the suite; it builds its
own fixture home and skill repository and needs no network.

=head1 WHAT USES IT

Nothing in the product uses this file; it is a test in the suite run
by prove.

=head1 EXAMPLES

    prove -lr t/1086-skill-install-ps1.t

=cut
