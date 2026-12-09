use strict;
use warnings;

use FindBin qw($Bin);
use lib "$Bin/..";
use lib "$Bin/../blib/lib";
use lib "$Bin/../blib/arch";
use lib "$Bin/lib";

use Test::More;
use File::Path qw(make_path);
use File::Spec;
use File::Temp qw(tempdir);
use POSIX qw(strftime);
use Time::HiRes qw(sleep time);
use Time::Local qw(timegm timelocal);

use Developer::Dashboard::Collector;
use Developer::Dashboard::CollectorRunner;
use Developer::Dashboard::FileRegistry;
use Developer::Dashboard::GoRoutine qw(spawn process_exited wait_process terminate_process);
use Developer::Dashboard::IndicatorStore;
use Developer::Dashboard::JSON qw(json_decode json_encode);
use Developer::Dashboard::PathRegistry;
use Local::NativeCommand qw(run_shell_command);

# The build 663 diagnosis pins (testing-v1 663, 8 Dec 2026): on the
# Windows x64 leg, t/1028 test 12 caught the recreated-after-loss
# state rendering the recorded backdate (6m 46s) instead of the
# loop's real age. The mechanism, read from CollectorRunner: each
# tick fixes its write's started_at at the top of the iteration -
# the recorded state's started_at when one is recorded, the loop's
# own seed only when the recorded state has lost it - so a tick
# that read the recorded state BEFORE loop.json was removed and
# writes AFTER the removal recreates the file carrying the recorded
# value across the loss. The restoration the item 66 comment
# promises only happens on a tick that begins after the loss.
#
# These pins reproduce that interleave DETERMINISTICALLY. A helper
# process runs the product's own single-tick loop body
# (_run_loop_child with daemonize 0 and single_tick 1) with one
# fixture wrapper: the tick's main state write pauses between the
# tick's read and its write, signalling the parent, and the parent
# removes loop.json inside exactly that window. The product's read,
# its started_at choice and its write all run for real; only the
# timing is held. The loss pin is red at the master head for the
# named reason; the carry pin beside it (a recorded started_at
# preserved while the file lives) is green at the master head and
# must stay green under any fix - the pair is the spec, because one
# started_at slot serves both behaviours today.

# _dashboard_script()
# Resolves the repository's own d2 entrypoint, the t/1028 shape.
# Input: none.
# Output: absolute path string.
sub _dashboard_script {
    my $script = File::Spec->catfile( $Bin, '..', 'bin', 'd2' );
    return $script if -f $script;
    my $from_path = `command -v d2 2>/dev/null`;
    chomp $from_path if defined $from_path;
    return $from_path if defined $from_path && $from_path ne '' && -f $from_path;
    die "Unable to locate the dashboard command for the recreated-tick pins\n";
}

my $dashboard = _dashboard_script();
my $perl      = $^X;
my $lib       = File::Spec->catdir( $Bin, '..', 'lib' );

my $home = tempdir( CLEANUP => 1 );
local $ENV{HOME} = $home;

my ( $init_stdout, $init_stderr, $init_exit ) = run_shell_command(
    "\"$perl\" -I'$lib' '$dashboard' init",
    { timeout => 150 },
);
is( $init_exit, 0, 'the recreated-tick home initialises' ) or diag $init_stderr;

my $paths      = Developer::Dashboard::PathRegistry->new_from_all_folders;
my $store      = Developer::Dashboard::Collector->new( paths => $paths );
my $files      = Developer::Dashboard::FileRegistry->new( paths => $paths );
my $indicators = Developer::Dashboard::IndicatorStore->new( paths => $paths );
my $runner     = Developer::Dashboard::CollectorRunner->new(
    collectors => $store,
    files      => $files,
    indicators => $indicators,
    paths      => $paths,
);

# _iso_local($epoch)
# Mints a timestamp in the exact shape the loop state writer emits:
# local wall components plus a numeric offset (the t/1028 helper).
# Input: epoch seconds.
# Output: ISO-8601 local timestamp string.
sub _iso_local {
    my ($epoch) = @_;
    my @local          = localtime($epoch);
    my $offset_seconds = timegm(@local) - $epoch;
    my $sign           = $offset_seconds < 0 ? '-' : '+';
    my $absolute       = abs($offset_seconds);
    my $offset         = sprintf '%s%02d%02d', $sign, int( $absolute / 3600 ), int( ( $absolute % 3600 ) / 60 );
    return strftime( '%Y-%m-%dT%H:%M:%S', @local ) . $offset;
}

# _iso_epoch($stamp)
# Parses one state-writer timestamp back to epoch seconds.
# Input: ISO-8601 local timestamp string with a numeric offset.
# Output: epoch seconds, or undef for an unrecognised shape.
sub _iso_epoch {
    my ($stamp) = @_;
    return undef if !defined $stamp;
    return undef if $stamp !~ /\A(\d{4})-(\d{2})-(\d{2})T(\d{2}):(\d{2}):(\d{2})([+-])(\d{2})(\d{2})\z/;
    my ( $year, $month, $day, $hour, $minute, $second, $sign, $off_h, $off_m ) =
        ( $1, $2, $3, $4, $5, $6, $7, $8, $9 );
    my $wall_as_utc = timegm( $second, $minute, $hour, $day, $month - 1, $year );
    my $offset = ( $off_h * 3600 + $off_m * 60 ) * ( $sign eq '-' ? -1 : 1 );
    return $wall_as_utc - $offset;
}

# _seed_state($name, $stamp)
# Writes one recorded loop state holding the given started_at, the
# state a living loop's tick would read.
# Input: loop name, started_at stamp.
# Output: the state file path.
sub _seed_state {
    my ( $name, $stamp ) = @_;
    my $dir = $paths->collector_dir($name);
    make_path($dir) if !-d $dir;
    $runner->_write_loop_state(
        $name,
        {   pid          => $$,
            process_name => "d2 collector loop: $name",
            status       => 'running',
            started_at   => $stamp,
            heartbeat_at => $stamp,
        }
    );
    return File::Spec->catfile( $dir, 'loop.json' );
}

# _read_state($file)
# Reads and decodes one loop state file.
# Input: file path.
# Output: hash reference, or undef.
sub _read_state {
    my ($file) = @_;
    return undef if !-f $file;
    open my $fh, '<', $file or return undef;
    local $/;
    my $raw = <$fh>;
    close $fh;
    return undef if !defined $raw;
    return eval { json_decode($raw) };
}

# _write_helper($path)
# Writes the single-tick helper the pins drive. The helper builds
# the same runner against the same home, optionally installs the
# pause wrapper (loss mode), and runs one real tick of the product
# loop body.
# Input: path to write.
# Output: true.
sub _write_helper {
    my ($path) = @_;
    my $source = <<'HELPER';
use strict;
use warnings;
use File::Spec;
use Time::HiRes qw(sleep);
use Developer::Dashboard::Collector;
use Developer::Dashboard::CollectorRunner;
use Developer::Dashboard::FileRegistry;
use Developer::Dashboard::IndicatorStore;
use Developer::Dashboard::PathRegistry;

my ( $name, $mode, $signal_file, $go_file ) = @ARGV;

my $paths      = Developer::Dashboard::PathRegistry->new_from_all_folders;
my $store      = Developer::Dashboard::Collector->new( paths => $paths );
my $files      = Developer::Dashboard::FileRegistry->new( paths => $paths );
my $indicators = Developer::Dashboard::IndicatorStore->new( paths => $paths );
my $runner     = Developer::Dashboard::CollectorRunner->new(
    collectors => $store,
    files      => $files,
    indicators => $indicators,
    paths      => $paths,
);

if ( $mode eq 'loss' ) {
    my $original = \&Developer::Dashboard::CollectorRunner::_write_loop_state;
    my $fired    = 0;
    no warnings qw(redefine once);
    *Developer::Dashboard::CollectorRunner::_write_loop_state = sub {
        my ( $self, $state_name, $data ) = @_;
        if (   !$fired
            && $data
            && ( $data->{status} || '' ) eq 'running'
            && $data->{started_at} )
        {
            $fired = 1;
            open my $signal, '>', $signal_file or die "signal: $!";
            print {$signal} "in-flight\n";
            close $signal;
            for ( 1 .. 600 ) {
                last if -f $go_file;
                sleep 0.05;
            }
        }
        return $original->( $self, $state_name, $data );
    };
}

my $job = {
    name     => $name,
    command  => q{perl -e "print qq(ok)"},
    cwd      => 'home',
    interval => 1,
};
$runner->_run_loop_child(
    job           => $job,
    name          => $name,
    interval      => 1,
    daemonize     => 0,
    single_tick   => 1,
);
exit 0;
HELPER
    open my $fh, '>', $path or die "unable to write $path: $!";
    print {$fh} $source;
    close $fh;
    return 1;
}

# _run_helper(%args)
# Spawns the helper through GoRoutine and waits for it inside a
# bound, the t/1032 pattern; in loss mode it performs the unlink
# inside the tick's in-flight window.
# Input: name, mode, and (loss mode) the state file to remove.
# Output: hash reference with exit_seen and in_flight flags.
sub _run_helper {
    my (%args) = @_;
    my $signal_file = File::Spec->catfile( $home, "$args{name}.signal" );
    my $go_file     = File::Spec->catfile( $home, "$args{name}.go" );
    my $helper      = File::Spec->catfile( $home, 'tick-helper.pl' );
    _write_helper($helper) if !-f $helper;
    my $pid = spawn(
        [ $perl, "-I$lib", $helper, $args{name}, $args{mode}, $signal_file, $go_file ],
        {}
    );
    die 'the tick helper did not spawn' if !$pid;
    my $in_flight = 0;
    my $deadline  = time() + 45;
    my $released  = 0;
    while ( time() < $deadline ) {
        if ( $args{mode} eq 'loss' && !$released ) {
            if ( -f $signal_file ) {
                $in_flight = 1;
                unlink $args{state_file} or die "unable to remove $args{state_file}: $!";
                open my $go, '>', $go_file or die "go: $!";
                print {$go} "go\n";
                close $go;
                $released = 1;
            }
        }
        if ( process_exited($pid) ) {
            wait_process($pid);
            return { exit_seen => 1, in_flight => $in_flight };
        }
        sleep 0.05;
    }
    terminate_process($pid);
    wait_process($pid);
    return { exit_seen => 0, in_flight => $in_flight };
}

my $backdate_epoch = time() - 390;
my $backdate_stamp = _iso_local($backdate_epoch);

# The carry pin: a recorded started_at is preserved by a tick while
# the state file lives. Green at the master head; any fix must keep
# it green, because the recorded-value behaviour is itself pinned
# by t/1028's backdate block.
my $carry_file = _seed_state( 'carry.loop', $backdate_stamp );
my $carry_run  = _run_helper( name => 'carry.loop', mode => 'carry' );
ok( $carry_run->{exit_seen}, 'the carry tick helper completes its tick' );
my $carry_state = _read_state($carry_file);
is( $carry_state ? $carry_state->{started_at} : undef,
    $backdate_stamp,
    'the carry pin: a tick preserves the recorded started_at while the state file lives' );

# The loss pin: the same tick, with loop.json removed inside the
# window between its read and its write. The recreated state must
# hold the loop's own seeded started_at - its real age - not the
# recorded value carried across the loss.
my $loss_file  = _seed_state( 'loss.loop', $backdate_stamp );
my $spawned_at = time();
my $loss_run   = _run_helper(
    name       => 'loss.loop',
    mode       => 'loss',
    state_file => $loss_file,
);
ok( $loss_run->{in_flight}, 'the loss tick was in flight across the removal' );
ok( $loss_run->{exit_seen}, 'the loss tick helper completes its tick' );
my $loss_state = _read_state($loss_file);
ok( $loss_state, 'the tick recreates the state file after the loss' );
isnt( $loss_state ? $loss_state->{started_at} : undef,
    $backdate_stamp,
    'the loss pin: the recreated state does not carry the recorded started_at across the loss' )
    or diag 'recreated started_at: ' . ( $loss_state ? $loss_state->{started_at} : 'none' )
    . ", recorded: $backdate_stamp";
my $loss_epoch = $loss_state ? _iso_epoch( $loss_state->{started_at} ) : undef;
ok( defined $loss_epoch && $loss_epoch >= $spawned_at - 5 && $loss_epoch <= time() + 5,
    'the loss pin: the recreated started_at is the loop own seed, its real age' )
    or diag 'recreated started_at: ' . ( $loss_state ? $loss_state->{started_at} : 'none' )
    . " (epoch " . ( defined $loss_epoch ? $loss_epoch : 'unparsed' ) . "), helper spawned at epoch $spawned_at";

done_testing();

__END__

=head1 NAME

t/1034-collector-uptime-recreated-tick.t - pins for the recreated-after-loss uptime carrying a recorded started_at across the loss

=head1 PURPOSE

Pins the pair of behaviours one started_at slot serves in the collector loop: a recorded started_at is preserved by ticks while the state file lives (the carry pin), and a state file recreated after a loss holds the loop's own seeded started_at (the loss pin). The loss pin reproduces, deterministically, the build 663 failure of t/1028 test 12, where the recreated state rendered a recorded backdate instead of the loop's real age.

=head1 WHY IT EXISTS

Build 663 (testing-v1, 8 Dec 2026) failed t/1028 test 12 on the Windows x64 leg: the recreated state rendered 6m 46s, the fixture's 390 second backdate plus the block's span, while the loop's real age was about 18 seconds. The diagnosis (Faye, accepted by Ryan): a tick fixes its write's started_at at the top of its iteration from the recorded state, so a tick in flight across the removal of loop.json recreates the file with the recorded value; the loop's own seed is restored only by a tick that begins after the loss. A probabilistic rerun of t/1028 cannot pin a window that narrow, so this file holds the tick inside the window by fixture timing alone.

=head1 WHEN TO USE

Run when changing how the collector loop composes its state writes, how _write_loop_state merges, or how the collector list derives the Uptime column. The carry pin guards the recorded-value behaviour t/1028's backdate block also pins; the loss pin guards the restoration the item 66 change promised.

=head1 HOW TO USE

Run with prove -Ilib -Iblib/lib -Iblib/arch t/1034-collector-uptime-recreated-tick.t from the distribution root. The file builds its own home, seeds recorded states, and drives the product's single-tick loop body in a helper process; no Jenkins job or external service is needed. Subprocess waits are bounded throughout, so the file fails rather than hangs.

=head1 WHAT USES IT

Nothing in the product uses this file. The Jenkins run-tests-src and testing-v1 jobs run it as part of the suite, and t/15 checks its documentation heads.

=head1 EXAMPLES

A fix that makes the recreation write notice the state file vanished since the tick's read, and fall back to the loop's own seed, turns the loss pin green while the carry pin stays green. A change that makes every tick write the loop's own seed turns the loss pin green but the carry pin red, and is the wrong fix.

=head1 EXPECTED STATE

At the master head of 8 Dec 2026 (8d7d336e) the carry pin passes and the loss pin fails on the recreated started_at equalling the recorded backdate. After the fix, every test in this file passes on all legs.

=cut
