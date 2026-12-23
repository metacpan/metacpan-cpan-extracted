use Test2::V0;
use Atomic::Pipe;

skip_all "uses select() on pipes" if $^O eq 'MSWin32';

# A non-blocking reader whose handle was closed must report the error, not
# treat the pipe as empty forever.
my ($r, $w) = Atomic::Pipe->pair(read_blocking => 0);
is($r->read_message, undef, "an empty pipe has nothing to read");

close($r->rh);
# Perl warns about reading a closed handle, but only the croak matters here.
local $SIG{__WARN__} = sub { };
like(dies { $r->read_message }, qr/Could not read from the pipe/, "a closed read handle is reported");

done_testing;
