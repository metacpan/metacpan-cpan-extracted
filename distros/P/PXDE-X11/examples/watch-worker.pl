use v5.36;
use Linux::Event::Loop;
use PXDE::X11::Client;
use JSON::PP;
$| = 1;
my $loop = Linux::Event::Loop->new;
my $json = JSON::PP->new->canonical->pretty->utf8;
my $client = PXDE::X11::Client->new(
    loop => $loop, display => $ARGV[0],
    on_change => sub ($client, $state) { print $json->encode($state) },
    on_exit => sub ($client, $status) { $loop->stop },
);
say STDERR "X11 worker PID: ", $client->pid;
$SIG{INT} = sub { $client->close };
$loop->run;
