use Test2::V0;
use Atomic::Pipe;
use Config;
use Scalar::Util qw/tainted/;

# In taint mode, perl marks all data that comes from outside the program. What a
# reader returns must have that mark too. Only the command line can turn taint
# mode on, so this file runs itself again.
skip_all "This perl has no taint mode" if exists $Config{taint_support} && !$Config{taint_support};
unless (@ARGV) {
    system($^X, '-T', (map { "-I$_" } grep { !ref } @INC), __FILE__, 'tainted');
    exit($? ? 1 : 0);
}

my ($r, $w) = Atomic::Pipe->pair;
$w->write_message('a message');
ok(tainted($r->read_message), "read_message() returns tainted data");

($r, $w) = Atomic::Pipe->pair(mixed_data_mode => 1);
syswrite($w->wh, "a line\n") or die "Could not write: $!";
$w->write_burst('a burst');
$w->write_message('a message');
for my $type (qw/line burst message/) {
    my ($got, $data) = $r->get_line_burst_or_data;
    is($got, $type, "Read a $type");
    ok(tainted($data), "The $type is tainted");
}

done_testing;
