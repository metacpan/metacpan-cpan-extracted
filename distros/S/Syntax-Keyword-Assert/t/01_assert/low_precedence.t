use Test2::V0;
use Syntax::Keyword::Assert;

use lib 't/lib';
use TestUtil;

my ($yes, $no) = (1, 0);

ok lives { assert($yes and $yes) };
ok lives { assert($no or $yes) };
ok lives { assert($yes xor $no) };

like dies { assert(0 and 0) }, expected_assert('0');
like dies { assert($no or $no) }, expected_assert('0');
like dies { assert($yes xor $yes) }, expected_assert('false');

my $calls = 0;
my $message = sub { $calls++; return join ':', @_ };
ok lives { assert($yes and $yes, $message->()) };
ok lives { assert($no or $yes, $message->()) };
ok lives { assert($yes xor $no, $message->()) };
is $calls, 0, 'successful assertions skip the message';

like dies { assert($yes and $no, 'and failed') }, qr/^and failed/;
like dies { assert($no or $no, $yes ? 'or failed' : 'wrong') }, qr/^or failed/;
like dies { assert($yes xor $yes, $message->('xor', 'failed')) }, qr/^xor:failed/;
is $calls, 1, 'failure evaluates the message once';

like dies { assert(($yes and ($no or $no)), 'nested') }, qr/^nested/;
like dies { assert(($no or $yes) == $no, 'comparison') }, qr/^comparison/;
like dies { assert((++$calls, $no) or $no, 'inner comma') }, qr/^inner comma/;
like dies { assert(index("a,b", ",") and [1, 0]->[1] or {a => 1, b => 0}->{b}, 'commas') },
    qr/^commas/;

ok lives { assert($yes or die 'unreachable') };
ok lives { assert($yes or $no and $no) };
like dies { assert($yes or $no xor $yes) }, expected_assert('false');

done_testing;
