use Test2::V0;
use Atomic::Pipe;

# Arguments whose value exists only after get-magic runs: a regex capture,
# an lvalue substr and a tied scalar.
{
    package Tied;
    sub TIESCALAR { my ($class, $val) = @_; bless \$val, $class }
    sub FETCH     { ${$_[0]} }
}

my ($r, $w) = Atomic::Pipe->pair;

"captured" =~ /(capt\w+)/;
$w->write_message($1);
is($r->read_message, "captured", "a regex capture is sent");

my $str = "substring here";
$w->write_message(substr($str, 0, 9));
is($r->read_message, "substring", "a substr() result is sent");

tie my $tied, 'Tied', "tied value";
$w->write_message($tied);
is($r->read_message, "tied value", "a tied scalar is sent");

"burst" =~ /(\w+)/;
$w->write_burst($1);
sysread($r->rh, my $burst, 100);
is($burst, "burst", "a regex capture is sent as a burst");

like(
    dies { $w->write_burst(undef) },
    qr/write_burst requires defined data/,
    "write_burst croaks on undef"
);

# As in a Perl hash, the last of two repeated options wins.
$w->write_message("debug");
is(ref($r->read_message(debug => 0, debug => 1)), 'HASH', "the last repeated option wins");

done_testing;
