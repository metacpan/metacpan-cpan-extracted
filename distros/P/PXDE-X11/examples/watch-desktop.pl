use v5.36;
use Linux::Event::Loop;
use PXDE::X11;
use JSON::PP;
$| = 1;
my $loop = Linux::Event::Loop->new;
my $json = JSON::PP->new->canonical->pretty->utf8;
my $desktop = PXDE::X11->new(
    loop => $loop, display => $ARGV[0],
    on_change => sub ($desktop, $state) { print $json->encode($state) },
    on_error => sub ($desktop, $error) { warn $error; $loop->stop },
);
$SIG{INT} = sub { $loop->stop };
$loop->run;
$desktop->close;
