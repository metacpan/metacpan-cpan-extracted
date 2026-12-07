use v5.36;
use Time::HiRes qw(clock_gettime CLOCK_MONOTONIC);
our $STARTED;
BEGIN { $STARTED = clock_gettime(CLOCK_MONOTONIC) }
use Getopt::Long qw(GetOptions);
use Linux::Event::Loop;
use PXDE::Launcher::Window;

my $theme = 'hicolor';
my $terminal = 'xterm';
my $hide_on_launch = 0;
my $timing = 0;
my $service = 0;
GetOptions('theme=s' => \$theme, 'terminal=s' => \$terminal, 'hide-on-launch!' => \$hide_on_launch, 'timing' => \$timing, 'service!' => \$service)
    or die "Usage: perl examples/launcher.pl [--theme Tango] [--terminal xterm] [--hide-on-launch] [--timing] [--service]\n";
die "Unexpected arguments\n" if @ARGV;
die "An X11 DISPLAY is required\n" unless $ENV{DISPLAY};
local $ENV{SDL_VIDEO_DRIVER} = 'x11';
my $last_mark = $STARTED;
sub mark ($label) {
    return unless $timing;
    my $now = clock_gettime(CLOCK_MONOTONIC);
    printf STDERR "startup %-24s %8.1f ms (total %.1f ms)\n",
        $label, 1000 * ($now - $last_mark), 1000 * ($now - $STARTED);
    $last_mark = $now;
}
mark('load modules / options');
my $loop = Linux::Event::Loop->new;
my @terminal = $terminal eq 'xfce4-terminal'
    ? ($terminal, '--disable-server', '--execute') : ($terminal, '-e');
my $launcher;
if ($service) {
    require PXDE::Launcher::Remote;
    $launcher = PXDE::Launcher::Remote->new(loop=>$loop)->wait_ready;
    mark('service catalog / icons');
    say STDERR 'service icon theme ', $launcher->theme if $timing;
} else {
    require PXDE::Launcher;
    $launcher = PXDE::Launcher->new(loop=>$loop,theme=>$theme,terminal=>\@terminal);
    mark('loop and catalog');
    if ($timing) {
        printf STDERR "icon theme %s; batch lookup %s\n", $theme,
            $launcher->icons->can('lookup_many') ? 'enabled' : 'unavailable';
    }
}
my ($ui, $watch);
my $quit = 0;
local $SIG{INT} = local $SIG{TERM} = sub { $quit = 1 };
my $ok = eval {
    $ui = PXDE::Launcher::Window->new(
        launcher => $launcher, hide_on_launch => $hide_on_launch, defer_build => 1,
        on_exit => sub ($id, $process) {
            if (defined(my $signal = $process->term_signal)) {
                warn "$id ended with signal $signal\n";
            } elsif (($process->exit_code // 0) != 0) {
                warn "$id exited with status " . $process->exit_code . "\n";
            }
        },
    );
    mark('native window / document');
    $ui->watch;
    mark('start file monitors');
    $ui->show($timing ? \&mark : undef);
    $ui->draw;
    mark('first frame');
    my $fd = RmlUi::event_fd();
    # SDL owns this fd and drains it in pump_events.
    $watch = $loop->watch(fd => $fd, read => sub {}) if defined $fd;
    my $deadline = clock_gettime(CLOCK_MONOTONIC) + RmlUi::next_update_delay();
    while (!$quit && $ui->window->is_visible && !$ui->window->close_requested) {
        # Apply file changes before accepting clicks on the old list.
        $ui->draw if $ui->needs_redraw;
        my $events = RmlUi::pump_events(256);
        last if !$ui->window->is_visible || $ui->window->close_requested;
        my $now = clock_gettime(CLOCK_MONOTONIC);
        if ($events || $ui->needs_redraw || $now >= $deadline) {
            $ui->draw;
            $deadline = clock_gettime(CLOCK_MONOTONIC) + RmlUi::next_update_delay();
        }
        my $wait = $deadline - clock_gettime(CLOCK_MONOTONIC);
        $wait = 0.05 if $wait > 0.05;
        $loop->run_once($events == 256 || $wait <= 0 ? 0 : int($wait * 1000 + 0.999));
    }
    1;
};
my $error = $@;
$watch->cancel if $watch;
$ui->close if $ui;
$launcher->close if $service;
die $error unless $ok;
