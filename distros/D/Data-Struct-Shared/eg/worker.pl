use strict;
use warnings;
use POSIX ();
use Data::Struct::Shared;

my $s = Data::Struct::Shared->new(undef, [
    gain => 'f64', offset => 'f64', ready => 'u8', samples => 'f32[4]',
]);
my $gen = $s->generation;
my $pid = fork();
die "fork: $!" unless defined $pid;
if (!$pid) {
    POSIX::_exit(1) unless defined $s->wait_for_change($gen, 5);
    my ($gain, $offset) = $s->snapshot(qw(gain offset));
    $s->set_bytes('samples', pack('f*', map { $_ * $gain + $offset } 0 .. 3));
    $s->set(ready => 1);
    POSIX::_exit(0);
}

$s->set_many(gain => 0.5, offset => 1.0);
while (1) {
    $gen = $s->generation;
    last if $s->get('ready');
    die "worker timed out" unless defined $s->wait_for_change($gen, 5);
}
print join(' ', unpack('f*', $s->get_bytes('samples'))), "\n";
waitpid($pid, 0);
die "worker failed" if $?;
