use v5.36;
use Linux::Event::Loop;
use PXDE::X11;
use JSON::PP;
my $usage = "Usage: $0 list | activate XID | minimize XID | close XID | switch INDEX | move XID INDEX\n";
my $cmd = shift @ARGV // die $usage;
my %arity = (list => 0, activate => 1, minimize => 1, close => 1, switch => 1, move => 2);
die $usage unless exists $arity{$cmd} && @ARGV == $arity{$cmd};
my $loop = Linux::Event::Loop->new;
my $desktop = PXDE::X11->new(loop => $loop,
    on_change => sub ($self, $state) { $loop->stop });
$loop->run_for(5);
my $state = $desktop->snapshot // die "Timed out waiting for desktop state\n";
if ($cmd eq 'list') {
    print JSON::PP->new->pretty->canonical->utf8->encode($state);
} else {
    my %method = (activate => 'activate_window', minimize => 'minimize_window',
        close => 'close_window', switch => 'switch_workspace', move => 'move_window');
    my $method = $method{$cmd};
    $desktop->$method(@ARGV);
    say "Request sent; the window manager decides whether to perform it.";
}
$desktop->close;
