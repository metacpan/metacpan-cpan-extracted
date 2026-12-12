use strict;
use warnings;

use FindBin;
use File::Spec;
use File::Temp qw(tempdir);
use Test::More;
use Config ();
plan skip_all => 'this perl is built without interpreter threads'
  if !$Config::Config{useithreads};

# The wait-composition pins. Ruled a defect (Ryan, on the R646
# finding): a main-thread blocking wait must service the services
# dispatch while it waits - Robin's fix loops try-op then one
# pump iteration. Until it lands, three shapes deadlock: a main
# wait whose producer is a triggered (timer) routine never wakes,
# because the timer is never dispatched. Each shape runs as a
# subprocess under a timeout bound (the t/1002 pattern), so on
# the current build the file FAILS in bounded time instead of
# hanging the suite; when the fix lands, the same shapes complete
# and the file goes green.

my $timeout_bin = _find_command( qw(timeout gtimeout) );
plan skip_all => 'wait-composition test requires a timeout binary (timeout or gtimeout) on PATH'
  if !$timeout_bin;

my $blib_lib  = File::Spec->catdir( $FindBin::Bin, '..', 'blib', 'lib' );
my $blib_arch = File::Spec->catdir( $FindBin::Bin, '..', 'blib', 'arch' );
my $dir       = tempdir( CLEANUP => 1 );

my $header = <<'PERL';
use strict;
use warnings;
use Developer::Dashboard::GoRoutine qw(go wait_all channel);
my $result_file = $ARGV[0];
sub complete { open my $fh, '>', $result_file or die $!; print $fh "COMPLETED\n"; close $fh; }
PERL

my %shapes = (
    control => {
        name => 'control: an engine-routine closer wakes a main-thread receive',
        body => <<'PERL',
go sub {
    my $end = Time::HiRes::time() + 0.3;
    while ( Time::HiRes::time() < $end ) { }
    channel( close => 'wc-control' );
    exit;
};
my $v = channel( receive => 'wc-control' );
complete() if !defined $v;
PERL
    },
    receive_timer_close => {
        name => 'a main-thread receive is woken by a timer routine closing the channel',
        body => <<'PERL',
my $closer = go sub { channel( close => 'wc-a' ) }, { after => 0.05 };
my $v = channel( receive => 'wc-a' );
complete() if !defined $v;
PERL
    },
    send_timer_close => {
        name => 'a main-thread send blocked on a full buffer is ended by a timer routine closing the channel',
        body => <<'PERL',
channel( slot => 'wc-b', 1 );
channel( send => 'wc-b', 'fills-it' );
my $closer = go sub { channel( close => 'wc-b' ) }, { after => 0.05 };
my $err = eval { channel( send => 'wc-b', 'blocked' ); 1 } ? '' : $@;
complete() if $err =~ /closed/i;
PERL
    },
    waitall_timer_close => {
        name => 'wait_all over a blocked sender finishes when a timer routine closes the channel',
        body => <<'PERL',
go sub { channel( send => 'wc-c', 'queued' ); exit };
my $closer = go sub { channel( close => 'wc-c' ) }, { after => 0.05 };
wait_all();
complete() if !defined channel( receive => 'wc-c' );
PERL
    },
);

for my $key (qw(control receive_timer_close send_timer_close waitall_timer_close)) {
    my $shape  = $shapes{$key};
    my $script = File::Spec->catfile( $dir, "$key.pl" );
    my $result = File::Spec->catfile( $dir, "$key.out" );
    open my $fh, '>', $script or die "write $script: $!";
    print $fh "use Time::HiRes ();\n$header$shape->{body}";
    close $fh or die "close $script: $!";
    my $exit = _run_script( $script, $result );
    is( $exit, 0, "$shape->{name} - the shape completes inside the bound" );
    my $marker = -f $result ? do { open my $rf, '<', $result or die $!; local $/; <$rf> } : '';
    like( $marker, qr/COMPLETED/, "$shape->{name} - the completion marker is written" );
}

done_testing();

sub _run_script {
    my ( $script, $result ) = @_;
    my $status = system( $timeout_bin, '20s', $^X, "-I$blib_lib", "-I$blib_arch", $script, $result );
    return $status == -1 ? -1 : ( $status >> 8 );
}

sub _find_command {
    my (@names) = @_;
    my @dirs = File::Spec->path();
    if ( $^O eq 'MSWin32' ) {
        push @names, map { "$_.exe" } @names;
        push @dirs, 'C:\Program Files\Git\usr\bin';
    }
    for my $dir (@dirs) {
        for my $name (@names) {
            my $path = File::Spec->catfile( $dir, $name );
            next if $name =~ /\.exe\z/i && !_is_gnu_timeout($path);
            return $path if -f $path && -x $path;
        }
    }
    return;
}

sub _is_gnu_timeout {
    my ($path) = @_;
    return 0 if !-f $path;
    my $out = `$path --version 2>nul`;
    return $out =~ /GNU coreutils/ ? 1 : 0;
}

__END__

=head1 NAME

t/1020-goroutine-wait-composition.t - blocking waits service the dispatch

=head1 PURPOSE

Pins the wait-composition contract: a main-thread blocking
channel wait, and wait_all, service the triggered-routine
dispatch while they wait, so a wait whose producer is a timer
routine completes instead of deadlocking.

=head1 WHY IT EXISTS

The R646 verification found three deadlock shapes on the hybrid
engine, probe-verified: the waits never dispatched the timer
that would have woken them. Ryan ruled it a defect; these pins
are the fix's contract, red until the fix lands.

=head1 WHEN TO USE

Run whenever the channel wait or wait_all implementation
changes. On the current build the three ruled shapes fail by
timeout (exit 124 inside the harness); the control shape passes.

=head1 HOW TO USE

    prove -v t/1020-goroutine-wait-composition.t

Each shape runs as a subprocess under a 20 second timeout, so a
deadlock fails the assertion instead of hanging the suite.

=head1 WHAT USES IT

Nothing calls this file directly. It guards the wait machinery
in lib/Developer/Dashboard/GoRoutine.pm.

=head1 EXAMPLES

A timer routine closes a channel a main-thread receive waits on;
with the fix, the receive returns undef and the shape completes.

=head1 EXPECTED STATE

All four shapes complete once blocking waits service the
dispatch. Before the fix, exactly the three ruled shapes fail.

=cut
