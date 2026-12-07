package PXDE::X11::Worker;
use v5.36;
use Linux::Event::Loop;
use PXDE::X11;
use PXDE::X11::IPC;

my %arity = (activate_window => [1,2], minimize_window => [1,1],
    close_window => [1,2], switch_workspace => [1,2], move_window => [2,2]);

# Internal executable entry point. The parent supplies an already connected
# private Unix socket as fd 0. No inherited Perl loop or XCB connection.
sub run {
    die "Invalid worker arguments\n" if @ARGV > 1;
    open my $socket, '+<&', \*STDIN or die "Cannot duplicate worker socket: $!";
    close STDIN;
    my $loop = Linux::Event::Loop->new;
    my ($desktop, $stream);
    my $failed = 0;
    my $stop = sub { $loop->stop };
    $stream = PXDE::X11::IPC->new(
        loop => $loop, fh => $socket,
        on_eof => sub ($s) { $stop->() },
        on_close => sub ($s) { $stop->() },
        on_error => sub ($s, $error) { warn "Worker IPC: $error\n"; $failed = 1; $stop->() },
        on_message => sub ($s, $bytes) {
            my $m = PXDE::X11::IPC->decode_message($bytes);
            my $id = $m->{id};
            die "Invalid IPC request\n" unless ($m->{type} // '') eq 'request'
                && defined($id) && !ref($id) && $id =~ /\A[1-9][0-9]*\z/
                && ref($m->{args}) eq 'ARRAY';
            my $method = $m->{method} // '';
            my $limits = $arity{$method};
            my $ok = eval {
                die "Unknown desktop operation or argument count\n"
                    unless $limits && @{$m->{args}} >= $limits->[0]
                    && @{$m->{args}} <= $limits->[1];
                $desktop->$method(@{$m->{args}});
                1;
            };
            my $result = $ok
                ? { type => 'result', id => $id, status => 'sent' }
                : { type => 'result', id => $id, status => 'error', error => "$@" };
            $s->send_message($result);
        },
    );
    my $ok = eval {
        $desktop = PXDE::X11->new(
            loop => $loop, display => $ARGV[0],
            on_change => sub ($monitor, $state) {
                $stream->send_message({ type => 'snapshot', state => $state });
            },
            on_error => sub ($monitor, $error) {
                # stderr is inherited; the parent also detects IPC/process loss.
                warn "Worker X11: $error";
                $failed = 1;
                $loop->stop;
            },
        );
        $loop->run;
        1;
    };
    warn "Worker: $@" unless $ok;
    $desktop->close if $desktop;
    $stream->close;
    exit($ok && !$failed ? 0 : 1);
}
1;
