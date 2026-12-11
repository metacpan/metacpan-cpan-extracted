use strict;
use warnings;
use utf8;

# Item 98 battery: d2 ps1 moves underneath to C with XS, and its visible
# behaviour must not change at all. This file pins today's behaviour byte
# for byte: fixed fixture states are built through the product's own
# writers, the staged helper is run as a subprocess exactly as the shell
# runs it, and its output is compared against the recorded bytes for
# every mode. The one field no run can freeze is the wall-clock
# timestamp the prompt prints; it is normalised to a TIMESTAMP slot on
# both sides and every other byte must match exactly. The battery is
# implementation-agnostic - it drives the helper from outside - so the
# same file verifies the one implementation of the ps1 logic, today
# the Perl helper and the C engine when it replaces it. There is no
# second implementation and no fallback configuration: a machine where
# the compiled piece cannot load is a broken install, the same stance
# as the GoRoutine XS engine. The file also carries the item 98
# security pins (Hugo finding N1): deeply nested state or config input
# must be refused as undecodable, never crash the helper. Item 99
# re-pins the label-less expectations to Michael's name-display
# ruling: the collector name is never displayed - the icon carries
# the identity and only a real label, not equal to the name, shows.

use Test::More;
use Capture::Tiny qw(capture);
use Config ();
use File::Spec;
use File::Path qw(make_path);
use FindBin qw($Bin);
use lib "$Bin/lib";
use lib "$Bin/../lib";
use lib "$Bin/../blib/lib";
use lib "$Bin/../blib/arch";

use Local::WebSocketProbe;

my $REPO   = File::Spec->rel2abs( File::Spec->catdir( $Bin, '..' ) );
my $HELPER = File::Spec->catfile( $REPO, 'share', 'private-cli', 'ps1' );

# The path separator for PERL5LIB comes from Config, as Makefile.PL
# does it - a hardcoded colon is wrong on Windows.
my $PATH_SEP = $Config::Config{path_sep};
my $TS     = qr/\d{4}-\d{2}-\d{2} \d{2}:\d{2}:\d{2}/;

sub _normalise {
    my ($out) = @_;
    $out = defined $out ? $out : '';
    utf8::decode($out) if !utf8::is_utf8($out);
    $out =~ s/$TS/TIMESTAMP/g;
    return $out;
}

sub _run_ps1 {
    my ( $home, %opts ) = @_;
    my @args = @{ $opts{args} || [] };
    my $cwd  = File::Spec->catdir( $home, 'work' );
    my ( $out, $err, $exit );
    {
        local $ENV{HOME} = $home;
        local $ENV{DEVELOPER_DASHBOARD_REPO_LIB} = File::Spec->catdir( $REPO, 'lib' );
        local $ENV{PERL5LIB} = join $PATH_SEP,
          File::Spec->catdir( $REPO, 'blib', 'lib' ),
          File::Spec->catdir( $REPO, 'blib', 'arch' ),
          File::Spec->catdir( $REPO, 'lib' ),
          ( $ENV{PERL5LIB} || '' );
        _run_capture( \@args, $cwd, \$out, \$err, \$exit );
    }
    return ( $out, $err, $exit );
}

sub _run_capture {
    my ( $args, $cwd, $out_r, $err_r, $exit_r ) = @_;
    my ( $o, $e ) = capture {
        my $rc = system( $^X, $HELPER, '--cwd', $cwd, @{$args} );

        # A signal death must not read as exit 0: the shifted code
        # alone loses the signal, so a crashed helper would pass the
        # exit assertion. Report it in the shell convention, 128 plus
        # the signal, as the raw-status runner in the nesting subtest
        # distinguishes it.
        my $signal = $rc & 127;
        ${$exit_r} = $signal ? 128 + $signal : $rc >> 8;
    };
    ${$out_r}  = $o;
    ${$err_r}  = $e;
    return;
}

# Like _run_ps1 but also returns the raw wait status, so a pin can
# tell a signal death (a crash) apart from a clean exit: the shifted
# exit code alone reads 0 for both.
sub _run_ps1_raw {
    my ( $home, %opts ) = @_;
    my @args = @{ $opts{args} || [] };
    my $cwd  = File::Spec->catdir( $home, 'work' );
    my ( $out, $err, $raw );
    {
        local $ENV{HOME} = $home;
        local $ENV{DEVELOPER_DASHBOARD_REPO_LIB} = File::Spec->catdir( $REPO, 'lib' );
        local $ENV{PERL5LIB} = join $PATH_SEP,
          File::Spec->catdir( $REPO, 'blib', 'lib' ),
          File::Spec->catdir( $REPO, 'blib', 'arch' ),
          File::Spec->catdir( $REPO, 'lib' ),
          ( $ENV{PERL5LIB} || '' );
        ( $out, $err ) = capture {
            $raw = system( $^X, $HELPER, '--cwd', $cwd, @args );
        };
    }
    return ( $out, $err, $raw );
}

# Builds a fixture home through d2 init, with the paths constructed the
# way the helper itself constructs them, so fixture state lands in the
# root the helper subprocess reads.
sub _fixture_home {
    my (%opts) = @_;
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
    if ( $opts{jobs} ) {
        my $global = $config->load_global;
        $global->{collectors} = $opts{jobs};
        $config->save_global($global);
    }
    return ( $home, $paths, $config );
}

sub _jobs {
    return [
        map {
            +{
                name      => $_,
                command   => 'true',
                cwd       => 'home',
                interval  => 60,
                indicator => { name => $_, icon => uc( substr( $_, 0, 1 ) ), priority => 1 },
            }
        } qw(alpha beta gamma delta epsilon)
    ];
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

sub _set_collector_fields {
    my ( $paths, $name, %fields ) = @_;
    require Developer::Dashboard::JSON;
    my $file = File::Spec->catfile( $paths->collector_dir($name), 'status.json' );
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

# The full state: alpha ran clean, beta ran and failed, gamma has never
# run, delta is running now, epsilon ran clean and was then stopped by
# the user, so it leaves the prompt line entirely.
sub _full_home {
    my (%opts) = @_;
    my ( $home, $paths, $config ) = _fixture_home( jobs => _jobs() );
    require Developer::Dashboard::Collector;
    require Developer::Dashboard::IndicatorStore;
    my $collector = Developer::Dashboard::Collector->new( paths => $paths );
    $collector->mark_run_started( 'alpha', { last_started_at => '2026-01-01T00:00:00' } );
    $collector->mark_run_finished( 'alpha', exit_code => 0 );
    $collector->mark_run_started( 'beta', { last_started_at => '2026-01-01T00:00:00' } );
    $collector->mark_run_finished( 'beta', exit_code => 1 );
    $collector->mark_run_started( 'delta', { last_started_at => '2026-01-01T00:00:00' } );
    $collector->mark_run_started( 'epsilon', { last_started_at => '2026-01-01T00:00:00' } );
    $collector->mark_run_finished( 'epsilon', exit_code => 0 );
    $collector->record_stopped('epsilon');
    # The stop and the finish can land in the same second; the stop only
    # reads as a stop when it is later than every completion, so the
    # completion is set back to a fixed earlier time.
    _set_collector_fields(
        $paths, 'epsilon',
        last_completed_at => '2026-01-01T00:00:01',
        last_run          => '2026-01-01T00:00:01',
        last_success_at   => '2026-01-01T00:00:01',
    );
    my $store = Developer::Dashboard::IndicatorStore->new( paths => $paths );
    $store->sync_collectors( $config->collectors );
    _set_indicator_fields( $paths, 'alpha',   status => 'ok' );
    _set_indicator_fields( $paths, 'beta',    status => 'error' );
    _set_indicator_fields( $paths, 'delta',   status => 'running' );
    _set_indicator_fields( $paths, 'epsilon', status => 'ok' );
    if ( $opts{stale_alpha} ) {
        my $rec_file = _set_indicator_fields( $paths, 'alpha', status => 'ok' );
        require Developer::Dashboard::JSON;
        open my $fh, '<', $rec_file or die $!;
        local $/;
        my $rec = Developer::Dashboard::JSON::json_decode(<$fh>);
        close $fh;
        _set_indicator_fields( $paths, 'alpha', updated_at => $rec->{updated_at} - 86400 );
    }
    return ( $home, $paths, $config );
}

sub _expect {
    my ( $home, $label, $args, $expected ) = @_;
    my ( $out, $err, $exit ) = _run_ps1( $home, args => $args );
    is( $exit, 0, "$label: exit 0" );
    if ( $exit != 0 ) {

        # A failed run must name its cause in the log: the captured
        # stderr is the evidence, never dropped.
        diag "$label: ps1 exited $exit; stderr: " . ( defined $err && $err ne '' ? $err : '(empty)' );
    }
    is( _normalise($out), $expected, "$label: output matches the recorded bytes" );
    return;
}

subtest 'full state: every mode renders the recorded bytes' => sub {
    my ($home) = _full_home();
    _expect( $home, 'compact', ['--mode', 'compact'],
        "(TIMESTAMP) \x{2705}A \x{1F6A8}B \x{1F6A8}G \x{2705}D [~/work]\n> " );
    _expect( $home, 'extended', ['--mode', 'extended'],
        "(TIMESTAMP) \x{2705}A \x{1F6A8}B \x{1F6A8}G \x{2705}D [~/work]\n> " );
    _expect( $home, 'tmux-status', ['--mode', 'tmux-status'],
        "\x{2705}A \x{1F6A8}B \x{1F6A8}G \x{2705}D \x{1F552}TIMESTAMP" );
    _expect( $home, 'tmux-status-top', ['--mode', 'tmux-status-top'],
        "\x{2705}A \x{1F6A8}B \x{1F6A8}G \x{2705}D \x{1F552}TIMESTAMP" );
    _expect( $home, 'tmux-status-bottom', ['--mode', 'tmux-status-bottom'], '' );
    _expect( $home, 'compact --color', ['--mode', 'compact', '--color'],
        "(TIMESTAMP) \e[32m\x{2705}A\e[0m \e[31m\x{1F6A8}B\e[0m \e[31m\x{1F6A8}G\e[0m \e[36m\x{2705}D\e[0m [~/work]\n> " );
    _expect( $home, 'compact --no-indicators', ['--mode', 'compact', '--no-indicators'],
        "(TIMESTAMP) [~/work]\n> " );
    _expect( $home, 'compact --jobs 2', ['--mode', 'compact', '--jobs', '2'],
        "(TIMESTAMP) \x{2705}A \x{1F6A8}B \x{1F6A8}G \x{2705}D [~/work] (2 jobs)\n> " );
};

subtest 'paused state: the paused indicator renders the pause glyph' => sub {
    # Issue 261: the C engine's own copy of the status sets files paused
    # among the error words, so a paused indicator renders the alarm
    # mark here while the menu title counts the same state as pause.
    # The expectation states the pause glyph literally.
    my ( $home, $paths, $config ) = _fixture_home(
        jobs => [
            map {
                +{
                    name      => $_,
                    command   => 'true',
                    cwd       => 'home',
                    interval  => 60,
                    indicator => { name => $_, icon => uc( substr( $_, 0, 1 ) ), priority => 1 },
                }
            } qw(alpha zeta)
        ]
    );
    require Developer::Dashboard::Collector;
    require Developer::Dashboard::IndicatorStore;
    my $collector = Developer::Dashboard::Collector->new( paths => $paths );
    $collector->mark_run_started( 'alpha', { last_started_at => '2026-01-01T00:00:00' } );
    $collector->mark_run_finished( 'alpha', exit_code => 0 );
    my $store = Developer::Dashboard::IndicatorStore->new( paths => $paths );
    $store->sync_collectors( $config->collectors );
    _set_indicator_fields( $paths, 'alpha', status => 'ok' );
    _set_indicator_fields( $paths, 'zeta',  status => 'paused' );
    _expect( $home, 'paused compact', ['--mode', 'compact'],
        "(TIMESTAMP) \x{2705}A \x{23F8}\x{FE0F}Z [~/work]\n> " );
    _expect( $home, 'paused extended', ['--mode', 'extended'],
        "(TIMESTAMP) \x{2705}A \x{23F8}\x{FE0F}Z [~/work]\n> " );
    _expect( $home, 'paused tmux-status', ['--mode', 'tmux-status'],
        "\x{2705}A \x{23F8}\x{FE0F}Z \x{1F552}TIMESTAMP" );
};

subtest 'stale state: colour marks the stale indicator yellow' => sub {
    my ($home) = _full_home( stale_alpha => 1 );
    _expect( $home, 'stale compact', ['--mode', 'compact'],
        "(TIMESTAMP) \x{2705}A \x{1F6A8}B \x{1F6A8}G \x{2705}D [~/work]\n> " );
    _expect( $home, 'stale compact --color', ['--mode', 'compact', '--color'],
        "(TIMESTAMP) \e[33m\x{2705}A\e[0m \e[31m\x{1F6A8}B\e[0m \e[31m\x{1F6A8}G\e[0m \e[36m\x{2705}D\e[0m [~/work]\n> " );
};

subtest 'empty config: no collectors, no records' => sub {
    my ($home) = _fixture_home();
    _expect( $home, 'empty compact', ['--mode', 'compact'], "(TIMESTAMP) [~/work]\n> " );
    _expect( $home, 'empty extended', ['--mode', 'extended'], "(TIMESTAMP) [~/work]\n> " );
    _expect( $home, 'empty tmux-status', ['--mode', 'tmux-status'], "\x{1F552}TIMESTAMP" );
    _expect( $home, 'empty tmux-status-bottom', ['--mode', 'tmux-status-bottom'], '' );
};

subtest 'missing state: the first run syncs, the second run writes nothing' => sub {
    my ( $home, $paths ) = _fixture_home( jobs => _jobs() );
    my @roots = $paths->indicators_roots;
    my @before = grep { -f } map { File::Spec->catfile( $_, 'alpha', 'status.json' ) } @roots;
    is( scalar @before, 0, 'missing: no indicator records before the first run' );
    _expect( $home, 'missing first run compact', ['--mode', 'compact'],
        "(TIMESTAMP) \x{1F6A8}A \x{1F6A8}B \x{1F6A8}G \x{1F6A8}D \x{1F6A8}E [~/work]\n> " );
    my %bytes;
    for my $name (qw(alpha beta gamma delta epsilon)) {
        my ($file) = grep { -f } map { File::Spec->catfile( $_, $name, 'status.json' ) } @roots;
        ok( $file, "missing: the sync wrote the $name record" );
        open my $fh, '<', $file or die $!;
        local $/;
        $bytes{$name} = <$fh>;
        close $fh;
    }
    _expect( $home, 'missing second run compact', ['--mode', 'compact'],
        "(TIMESTAMP) \x{1F6A8}A \x{1F6A8}B \x{1F6A8}G \x{1F6A8}D \x{1F6A8}E [~/work]\n> " );
    for my $name (qw(alpha beta gamma delta epsilon)) {
        my ($file) = grep { -f } map { File::Spec->catfile( $_, $name, 'status.json' ) } @roots;
        open my $fh, '<', $file or die $!;
        local $/;
        my $now = <$fh>;
        close $fh;
        is( $now, $bytes{$name}, "missing: the second run left the $name record byte-identical" );
    }
};

# The heavy state: eighteen collectors all displayed at once, in the
# four run buckets in rotation (clean, failed, never run, running).
# This is the state whose render cost the item 98 work has to cut.
sub _heavy_home {
    my ( $home, $paths, $config ) = _fixture_home();
    my @names = map { sprintf 'ind%02d', $_ } 1 .. 18;
    my @jobs = map {
        my $i = $_;
        +{
            name      => $names[ $i - 1 ],
            command   => 'true',
            cwd       => 'home',
            interval  => 60,
            indicator => { name => $names[ $i - 1 ], icon => chr( 64 + $i ), priority => 1 },
        }
    } 1 .. 18;
    my $global = $config->load_global;
    $global->{collectors} = \@jobs;
    $config->save_global($global);
    require Developer::Dashboard::Collector;
    require Developer::Dashboard::IndicatorStore;
    my $collector = Developer::Dashboard::Collector->new( paths => $paths );
    for my $i ( 1 .. 18 ) {
        my $name   = $names[ $i - 1 ];
        my $bucket = $i % 4;
        if ( $bucket == 1 ) {
            $collector->mark_run_started( $name, { last_started_at => '2026-01-01T00:00:00' } );
            $collector->mark_run_finished( $name, exit_code => 0 );
        }
        elsif ( $bucket == 2 ) {
            $collector->mark_run_started( $name, { last_started_at => '2026-01-01T00:00:00' } );
            $collector->mark_run_finished( $name, exit_code => 1 );
        }
        elsif ( $bucket == 0 ) {
            $collector->mark_run_started( $name, { last_started_at => '2026-01-01T00:00:00' } );
        }
    }
    my $store = Developer::Dashboard::IndicatorStore->new( paths => $paths );
    $store->sync_collectors( $config->collectors );
    for my $i ( 1 .. 18 ) {
        my $bucket = $i % 4;
        my $status = $bucket == 1 ? 'ok' : $bucket == 2 ? 'error' : $bucket == 0 ? 'running' : undef;
        next if !defined $status;
        _set_indicator_fields( $paths, $names[ $i - 1 ], status => $status );
    }
    return $home;
}

subtest 'heavy state: eighteen indicators render the recorded bytes' => sub {
    my $home = _heavy_home();
    _expect( $home, 'heavy compact', ['--mode', 'compact'],
        "(TIMESTAMP) \x{2705}A \x{1F6A8}B \x{1F6A8}C \x{2705}D \x{2705}E \x{1F6A8}F \x{1F6A8}G \x{2705}H \x{2705}I \x{1F6A8}J \x{1F6A8}K \x{2705}L \x{2705}M \x{1F6A8}N \x{1F6A8}O \x{2705}P \x{2705}Q \x{1F6A8}R [~/work]\n> " );
    _expect( $home, 'heavy extended', ['--mode', 'extended'],
        "(TIMESTAMP) \x{2705}A \x{1F6A8}B \x{1F6A8}C \x{2705}D \x{2705}E \x{1F6A8}F \x{1F6A8}G \x{2705}H \x{2705}I \x{1F6A8}J \x{1F6A8}K \x{2705}L \x{2705}M \x{1F6A8}N \x{1F6A8}O \x{2705}P \x{2705}Q \x{1F6A8}R [~/work]\n> " );
    _expect( $home, 'heavy tmux-status', ['--mode', 'tmux-status'],
        "\x{2705}A \x{1F6A8}B \x{1F6A8}C \x{2705}D \x{2705}E \x{1F6A8}F \x{1F6A8}G \x{2705}H \x{2705}I \x{1F6A8}J \x{1F6A8}K \x{2705}L \x{2705}M \x{1F6A8}N \x{1F6A8}O \x{2705}P \x{2705}Q \x{1F6A8}R \x{1F552}TIMESTAMP" );
    _expect( $home, 'heavy compact --color', ['--mode', 'compact', '--color'],
        "(TIMESTAMP) \e[32m\x{2705}A\e[0m \e[31m\x{1F6A8}B\e[0m \e[31m\x{1F6A8}C\e[0m \e[36m\x{2705}D\e[0m \e[32m\x{2705}E\e[0m \e[31m\x{1F6A8}F\e[0m \e[31m\x{1F6A8}G\e[0m \e[36m\x{2705}H\e[0m \e[32m\x{2705}I\e[0m \e[31m\x{1F6A8}J\e[0m \e[31m\x{1F6A8}K\e[0m \e[36m\x{2705}L\e[0m \e[32m\x{2705}M\e[0m \e[31m\x{1F6A8}N\e[0m \e[31m\x{1F6A8}O\e[0m \e[36m\x{2705}P\e[0m \e[32m\x{2705}Q\e[0m \e[31m\x{1F6A8}R\e[0m [~/work]\n> " );
};

# One engine at every count (Michael's clarification, item 98): the
# smallest and the largest state in the battery are served by the same
# path, with no branch on the number of indicators. From outside, that
# is observable as one rendering contract at every count: the info
# segment is always the per-indicator parts joined by single spaces,
# the line always ends with the same tail, and the number of rendered
# parts equals the number of displayed indicators - no cap, no
# folding, no summary form at any count.
sub _small_home {
    my (@specs) = @_;
    my ( $home, $paths, $config ) = _fixture_home();
    my @jobs = map {
        +{
            name      => $_->[0],
            command   => 'true',
            cwd       => 'home',
            interval  => 60,
            indicator => { name => $_->[0], icon => $_->[1], priority => 1 },
        }
    } @specs;
    my $global = $config->load_global;
    $global->{collectors} = \@jobs;
    $config->save_global($global);
    require Developer::Dashboard::Collector;
    require Developer::Dashboard::IndicatorStore;
    my $collector = Developer::Dashboard::Collector->new( paths => $paths );
    for my $spec (@specs) {
        my ( $name, undef, $status ) = @{$spec};
        next if $status eq 'missing';
        $collector->mark_run_started( $name, { last_started_at => '2026-01-01T00:00:00' } );
        $collector->mark_run_finished( $name, exit_code => $status eq 'error' ? 1 : 0 )
          if $status ne 'running';
    }
    my $store = Developer::Dashboard::IndicatorStore->new( paths => $paths );
    $store->sync_collectors( $config->collectors );
    for my $spec (@specs) {
        my ( $name, undef, $status ) = @{$spec};
        next if $status eq 'missing';
        _set_indicator_fields( $paths, $name, status => $status );
    }
    return $home;
}

sub _compact_parts {
    my ($home) = @_;
    my ( $out, $err, $exit ) = _run_ps1( $home, args => ['--mode', 'compact'] );
    die "ps1 run failed (exit $exit); stderr: $err" if $exit != 0;
    my $line = _normalise($out);
    $line =~ s/^\(TIMESTAMP\)// or die "unexpected prompt head: $line";
    my $info;
    if    ( $line =~ /^ (.*) \[~\/work\]\n> $/s ) { $info = $1 }
    elsif ( $line =~ /^ \[~\/work\]\n> $/ )       { $info = '' }
    else { die "unexpected prompt tail: $line" }
    return $info eq '' ? () : split / /, $info;
}

subtest 'deeply nested input is refused as undecodable, never crashed on' => sub {

    # Hugo finding N1 on item 98: the engine's JSON reader must refuse
    # a document nested past the decoder limit the old flow enforced
    # (the XS decoder's own nesting limit) the same way it refuses any
    # other undecodable input. At this depth - far past that limit -
    # the old flow's decoder refused too. A crash is never an
    # acceptable answer: the prompt draws on every shell prompt.
    my $depth = 100_000;

    # A state file nested that deep: the record takes the existing
    # undecodable path (it renders as missing, exactly as a record
    # holding invalid JSON does today), the rest of the line renders,
    # and the helper exits clean - no signal, no crash.
    my $home = _small_home(
        [ 'alpha', 'A', 'ok' ],
        [ 'beta',  'B', 'ok' ],
    );
    my @roots = grep { -d } map { "$home/$_" } qw(projects src work);
    require Developer::Dashboard::PathRegistry;
    my $paths = Developer::Dashboard::PathRegistry->new(
        home            => $home,
        cwd             => File::Spec->catdir( $home, 'work' ),
        workspace_roots => \@roots,
        project_roots   => \@roots,
    );
    my $deep_record = '{"a":' x $depth . '1' . '}' x $depth;
    for my $root ( $paths->indicators_roots ) {
        my $file = File::Spec->catfile( $root, 'beta', 'status.json' );
        next if !-f $file;
        open my $fh, '>', $file or die "write $file: $!";
        print {$fh} $deep_record;
        close $fh;
    }
    my ( $out, $err, $raw ) = _run_ps1_raw( $home, args => [ '--mode', 'compact' ] );
    is( $raw, 0, 'deep state: the helper exits clean, no signal, no crash' )
      or diag "raw status $raw, stderr: $err";
    is( _normalise($out), "(TIMESTAMP) \x{2705}A \x{1F6A8}B [~/work]\n> ",
        'deep state: the deeply nested record is treated as missing and the rest renders' );

    # A config file nested that deep, on the parser path the engine
    # shares: the config takes its own existing undecodable path -
    # the named refusal, a failure exit, no prompt - and again no
    # crash.
    my $cfg_home = Local::WebSocketProbe::make_home();
    make_path( File::Spec->catdir( $cfg_home, 'work' ) );
    my $cfg_file = File::Spec->catfile( $cfg_home, '.developer-dashboard', 'config', 'config.json' );
    my $deep_config = '{"collectors":' . ( '[' x $depth ) . ( ']' x $depth ) . '}';
    open my $cfh, '>', $cfg_file or die "write $cfg_file: $!";
    print {$cfh} $deep_config;
    close $cfh;
    my ( $cout, $cerr, $craw ) = _run_ps1_raw( $cfg_home, args => [ '--mode', 'compact' ] );
    is( $craw & 127, 0, 'deep config: no signal, no crash' )
      or diag "raw status $craw, stderr: $cerr";
    ok( ( $craw >> 8 ) != 0, 'deep config: refused with a failure exit, like any undecodable config' );
    like( $cerr, qr/Unable to decode .*config\.json/, 'deep config: the refusal is the named undecodable error' );
    is( $cout, '', 'deep config: no prompt is rendered' );
};

subtest 'one engine at every count: the same contract from zero to eighteen' => sub {
    my $one = _small_home( [ 'solo', 'S', 'ok' ] );
    _expect( $one, 'one indicator compact', ['--mode', 'compact'],
        "(TIMESTAMP) \x{2705}S [~/work]\n> " );

    # Item 99 re-pin: this expectation once recorded "Ssolo" - the
    # name after the icon. The fixture's indicator (name solo, icon S,
    # no label) is the label-less shape, so under the name-display
    # ruling the extended render carries nothing after the icon. The
    # subtest's subject is the count contract, not the label; the
    # expectation is re-pinned to the ruling's shape like the full
    # and heavy extended lines.
    _expect( $one, 'one indicator extended', ['--mode', 'extended'],
        "(TIMESTAMP) \x{2705}S [~/work]\n> " );
    my $two = _small_home( [ 'one', 'O', 'ok' ], [ 'two', 'T', 'error' ] );
    _expect( $two, 'two indicators compact', ['--mode', 'compact'],
        "(TIMESTAMP) \x{2705}O \x{1F6A8}T [~/work]\n> " );

    my ($empty) = _fixture_home();
    my ($full)  = _full_home();
    my $heavy   = _heavy_home();
    my @p_empty = _compact_parts($empty);
    my @p_one   = _compact_parts($one);
    my @p_two   = _compact_parts($two);
    my @p_full  = _compact_parts($full);
    my @p_heavy = _compact_parts($heavy);
    is( scalar @p_empty, 0,  'count contract: zero indicators render zero parts' );
    is( scalar @p_one,   1,  'count contract: one indicator renders one part' );
    is( scalar @p_two,   2,  'count contract: two indicators render two parts' );
    is( scalar @p_full,  4,  'count contract: the full state renders its four displayed parts' );
    is( scalar @p_heavy, 18, 'count contract: eighteen indicators render eighteen parts, uncapped' );
};

subtest 'item 99: the collector name is never displayed' => sub {

    # Michael's ruling: the collector name is an identity key, never
    # display text - the icon carries the identity, and a real label
    # (chosen, not equal to the name) still shows. Four collectors:
    # plain (no icon, no label), marked (icon M, label equal to its
    # name), tagged (a real label, no icon), signed (icon S and a
    # real label). Label-less and label-equals-name render with no
    # name and no name-derived character in any mode; the real labels
    # render exactly as they always have.
    my ( $home, $paths, $config ) = _fixture_home();
    my @jobs = map {
        +{
            name      => $_->[0],
            command   => 'true',
            cwd       => 'home',
            interval  => 60,
            indicator => $_->[1],
        }
    } (
        [ 'plain',  { name => 'plain',  priority => 1 } ],
        [ 'marked', { name => 'marked', icon => 'M', label => 'marked', priority => 1 } ],
        [ 'tagged', { name => 'tagged', label => 'Reports', priority => 1 } ],
        [ 'signed', { name => 'signed', icon => 'S', label => 'Status', priority => 1 } ],
    );
    my $global = $config->load_global;
    $global->{collectors} = \@jobs;
    $config->save_global($global);
    require Developer::Dashboard::Collector;
    require Developer::Dashboard::IndicatorStore;
    my $collector = Developer::Dashboard::Collector->new( paths => $paths );
    for my $name (qw(plain marked tagged signed)) {
        $collector->mark_run_started( $name, { last_started_at => '2026-01-01T00:00:00' } );
        $collector->mark_run_finished( $name, exit_code => 0 );
    }
    my $store = Developer::Dashboard::IndicatorStore->new( paths => $paths );
    $store->sync_collectors( $config->collectors );
    for my $name (qw(plain marked tagged signed)) {
        _set_indicator_fields( $paths, $name, status => 'ok' );
    }

    _expect( $home, 'item99 compact', ['--mode', 'compact'],
        "(TIMESTAMP) \x{2705} \x{2705}M \x{2705}R \x{2705}S [~/work]\n> " );
    _expect( $home, 'item99 extended', ['--mode', 'extended'],
        "(TIMESTAMP) \x{2705} \x{2705}M \x{2705}Reports \x{2705}SStatus [~/work]\n> " );
};

subtest 'tmux priming: TICKET_REF is seeded from tmux only when unset' => sub {
    my ($home) = _fixture_home();
    my $bin = File::Spec->catdir( $home, 'fakebin' );
    make_path($bin);
    my $log = File::Spec->catfile( $home, 'tmux-calls.log' );
    my $fake = File::Spec->catfile( $bin, 'tmux' );
    open my $fh, '>', $fake or die $!;
    print {$fh} "#!/bin/sh\nprintf '%s\\n' \"\$@\" >> \"$log\"\nif [ \"\$1\" = \"show-environment\" ]; then printf 'TICKET_REF=ABC-123\\n'; fi\n";
    close $fh;
    chmod 0755, $fake or die $!;
    {
        local $ENV{PATH} = "$bin:$ENV{PATH}";
        local $ENV{TMUX} = '/tmp/fake-tmux,1,0';
        delete local $ENV{TICKET_REF};
        my ( $out, $err, $exit ) = _run_ps1( $home, args => ['--mode', 'compact'] );
        is( $exit, 0, 'tmux priming: exit 0' );
        is( _normalise($out), "(TIMESTAMP) \x{1F3AB}:ABC-123 [~/work]\n> ",
            'tmux priming: the ticket from tmux is rendered' );
        ok( -f $log, 'tmux priming: the fake tmux was consulted' );
    }
    unlink $log;
    {
        local $ENV{PATH} = "$bin:$ENV{PATH}";
        local $ENV{TMUX} = '/tmp/fake-tmux,1,0';
        local $ENV{TICKET_REF} = 'XYZ-9';
        my ( $out, $err, $exit ) = _run_ps1( $home, args => ['--mode', 'compact'] );
        is( $exit, 0, 'tmux preset: exit 0' );
        is( _normalise($out), "(TIMESTAMP) \x{1F3AB}:XYZ-9 [~/work]\n> ",
            'tmux preset: the exported ticket is rendered' );
        ok( !-f $log, 'tmux preset: tmux was not consulted when the ticket is already set' );
    }
};

subtest 'item 101: the Getopt emulation path parses the full option list' => sub {
    my ( $home, $paths, $config ) = _fixture_home();
    # The canonical spelling stays on the fast parser.
    my ( $want_out, $want_err, $want_exit ) = _run_ps1( $home,
        args => [ '--width', '80', '--no-indicators', '--jobs', '2' ] );
    is( $want_exit, 0, 'emulation path: the canonical list exits 0' );
    is( $want_err, '', 'emulation path: the canonical list is silent' );
    # One abbreviated option makes the fast parser refuse the list,
    # so the whole list is re-parsed by the Getopt emulation. The
    # emulation must agree with the fast parser and with real
    # Getopt::Long: a full spec name matches before any "no-"
    # negation reading, and options after --no-indicators are
    # still applied.
    my ( $out, $err, $exit ) = _run_ps1( $home,
        args => [ '--wid', '80', '--no-indicators', '--jobs', '2' ] );
    is( $exit, 0, 'emulation path: the abbreviated list exits 0' );
    is( $err, '', 'emulation path: no option warns as unknown' );
    is( _normalise($out), _normalise($want_out),
        'emulation path: the render is byte-identical to the canonical list' );
    like( $out, qr/ \(2 jobs\)/,
        'emulation path: the option after --no-indicators is applied' );
};

subtest 'item 101: the engine header keeps its Unix-only pieces behind the Windows guard' => sub {
    my $header = File::Spec->catfile( $REPO, 'xlib', 'Ps1Engine.h' );
    open my $fh, '<', $header or die "read Ps1Engine.h: $!";
    local $/;
    my $source = <$fh>;
    close $fh;
    # The guarded regions: an #ifndef _WIN32 (or the equivalent
    # #if !defined form) through its #endif. Every Unix-only piece
    # must live inside one, and none may stand outside the guards:
    # the pwd.h include, the getpwuid fallback, the sys/wait.h
    # include, and the tmux priming spawn body's process calls
    # (pipe, fork, dup2, execlp, waitpid - none has a Windows form;
    # on Windows the priming returns after its environment checks).
    my @guarded = $source =~ /(?:#ifndef _WIN32|#if !defined\(_WIN32\)).*?^#endif[^\n]*$/gms;
    my $guarded = join "\n", @guarded;
    like( $guarded, qr/#include <pwd\.h>/,
        'windows guard: the pwd.h include is inside the guard' );
    like( $guarded, qr/getpwuid/,
        'windows guard: the getpwuid fallback is inside the guard' );
    like( $guarded, qr/#include <sys\/wait\.h>/,
        'windows guard: the sys/wait.h include is inside the guard' );
    for my $call (qw(pipe fork dup2 execlp waitpid)) {
        like( $guarded, qr/\b\Q$call\E\s*\(/,
            "windows guard: the priming body's $call call is inside the guard" );
    }
    my $unguarded = $source;
    $unguarded =~ s/(?:#ifndef _WIN32|#if !defined\(_WIN32\)).*?^#endif[^\n]*$//gms;
    unlike( $unguarded, qr/#include <pwd\.h>/,
        'windows guard: no pwd.h include stands outside the guard' );
    unlike( $unguarded, qr/getpwuid/,
        'windows guard: no getpwuid call stands outside the guard' );
    unlike( $unguarded, qr/#include <sys\/wait\.h>/,
        'windows guard: no sys/wait.h include stands outside the guard' );
    for my $call (qw(pipe fork dup2 execlp waitpid)) {
        unlike( $unguarded, qr/\b\Q$call\E\s*\(/,
            "windows guard: no $call call stands outside the guard" );
    }

    # The helper layer: each remaining platform difference lives
    # in one ps1_* helper defined once near the top of the header,
    # the engine's call sites go through the helpers, and the raw
    # calls appear only inside the helper definitions (or, for
    # the priming body's setenv, inside the Windows guard above).
    # Worked on a comment-stripped copy: the helpers' own comment
    # blocks name the raw calls they wrap.
    my $nc = $source;
    $nc =~ s{/\*.*?\*/}{}gs;
    like( $nc, qr/#define ps1_open_mode\(path, flags, mode\) _open\(path, flags, mode\)/,
        'windows layer: ps1_open_mode maps to _open on Windows' );
    like( $nc, qr/#define ps1_open_mode\(path, flags, mode\) open\(path, flags, mode\)/,
        'windows layer: ps1_open_mode stays the system open elsewhere' );
    like( $nc, qr/struct ps1_dirent \{/,
        'windows layer: the finder carries its own dirent struct' );
    like( $nc, qr/static Ps1Dir \*ps1_opendir\(/,
        'windows layer: the finder opens through ps1_opendir' );
    like( $nc, qr/static struct ps1_dirent \*ps1_readdir\(/,
        'windows layer: the finder reads through ps1_readdir' );
    like( $nc, qr/static int ps1_closedir\(/,
        'windows layer: the finder closes through ps1_closedir' );
    like( $nc, qr/#define opendir ps1_opendir/,
        'windows layer: opendir is retargeted to the finder' );
    like( $nc, qr/#define readdir ps1_readdir/,
        'windows layer: readdir is retargeted to the finder' );
    like( $nc, qr/#define closedir ps1_closedir/,
        'windows layer: closedir is retargeted to the finder' );
    like( $nc, qr/static void ps1_localtime\(/,
        'windows layer: ps1_localtime is defined' );
    like( $nc, qr/static char \*ps1_realpath\(/,
        'windows layer: ps1_realpath is defined' );
    like( $nc, qr/static int ps1_setenv\(/,
        'windows layer: ps1_setenv is defined' );
    my $rest = $nc;
    $rest =~ s/(?:#ifndef _WIN32|#if !defined\(_WIN32\)).*?^#endif[^\n]*$//gms;
    $rest =~ s/static void ps1_localtime\(.*?^\}//gms;
    $rest =~ s/static char \*ps1_realpath\(.*?^\}//gms;
    $rest =~ s/static int ps1_setenv\(.*?^\}//gms;
    unlike( $rest, qr/\blocaltime(?:_r)?\s*\(/,
        'windows layer: no raw localtime call stands outside ps1_localtime' );
    unlike( $rest, qr/\brealpath\s*\(/,
        'windows layer: no raw realpath call stands outside ps1_realpath' );
    unlike( $rest, qr/\bsetenv\s*\(/,
        'windows layer: no raw setenv call stands outside ps1_setenv and the guards' );
    for my $helper (qw(ps1_open_mode ps1_localtime ps1_realpath ps1_setenv)) {
        like( $rest, qr/\b\Q$helper\E\s*\(/,
            "windows layer: the engine calls through $helper" );
    }
};

done_testing();

__END__

=pod

=head1 NAME

t/1081-ps1-output-battery.t - the recorded output battery for the d2 ps1 helper

=head1 PURPOSE

Pins the exact output of the ps1 prompt helper across fixed fixture
states and every render mode, so the item 98 move of the ps1 underneath
to C with XS can be verified byte for byte against today's behaviour.

=head1 WHY IT EXISTS

Item 98 changes the whole implementation underneath d2 ps1 for speed
while promising the visible behaviour does not change at all. A promise
like that is only checkable against a recorded battery: fixed states,
every mode, exact bytes. This file is that battery, plus the two side
behaviours a rewrite could lose silently - the collector sync write at
prompt time and the tmux TICKET_REF priming.

=head1 WHEN TO USE

Run it whenever the ps1 helper, the prompt renderer, the indicator
store, or the C underneath changes. It must pass unchanged against the
current implementation and against the C engine when it replaces it.
There is no fallback path to run it against: the C engine is the only
implementation of the ps1 logic, and a machine where the compiled
piece cannot load is a broken install.

=head1 HOW TO USE

Run it with prove in the usual way. It builds its fixture homes through
d2 init in temporary directories, writes collector and indicator state
through the product's own writers, and runs the staged helper as a
subprocess with the fixture home. The prompt's wall-clock timestamp is
normalised to a TIMESTAMP slot on both sides of each comparison; every
other byte is compared exactly.

=head1 WHAT USES IT

The item 98 work: the tester's before-timing and behaviour pins, the
developer's C implementation proof, and the merge proof set for the
ps1 branch.

=head1 EXAMPLES

  prove -Ilib -Iblib/lib -Iblib/arch t/1081-ps1-output-battery.t

=head1 EXPECTED STATE

All subtests pass: the full state renders the recorded bytes in every
mode with the user-stopped collector absent, the stale indicator takes
the yellow colour wrap, the empty config renders the bare prompt, the
missing state syncs on the first run and writes nothing on the second,
the heavy state renders eighteen indicators byte for byte, the same
rendering contract holds at every indicator count from zero to
eighteen with no cap or folding, and the tmux priming renders the
ticket from tmux only when TICKET_REF is not already exported.

=cut
