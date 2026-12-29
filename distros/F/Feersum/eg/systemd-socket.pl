#!/usr/bin/env perl
# Systemd socket activation example.
#
# Feersum inherits a listen socket from systemd (fd 3) via the
# LISTEN_FDS protocol, avoiding the need to bind to privileged ports.
#
# systemd unit:
#   [Socket]
#   ListenStream=80
#
#   [Service]
#   ExecStart=/usr/bin/perl /path/to/systemd-socket.pl
#   Type=notify
#
use strict;
use warnings;
use Feersum;
use EV;
use IO::Handle;
use Socket qw(SOCK_DGRAM);

my $listen_fds = $ENV{LISTEN_FDS} || 0;
die "Expected LISTEN_FDS=1 from systemd, got $listen_fds\n"
    unless $listen_fds == 1;

# systemd passes the first socket as fd 3
open my $sock, '+<&=', 3 or die "Cannot open fd 3: $!\n";

my $feer = Feersum->new();
$feer->use_socket($sock);
$feer->set_keepalive(1);

$feer->request_handler(sub {
    my $r = shift;
    $r->send_response(200, ['Content-Type' => 'text/plain'],
                      \"Hello from systemd-activated Feersum!\n");
});

# Notify systemd we're ready (sd_notify READY=1)
if (my $notify = $ENV{NOTIFY_SOCKET}) {
    require IO::Socket::UNIX;
    $notify =~ s/^@/\0/;    # abstract socket
    my $s = IO::Socket::UNIX->new(Type => SOCK_DGRAM, Peer => $notify);
    $s->send("READY=1") if $s;
}

EV::run;
