use strict;
use warnings;
use Test::More;
use Data::Buffer::Shared::Str;

my $buf = Data::Buffer::Shared::Str->new_anon(3, 4);
my $before = ["a\0bc", '', 'tail'];
ok($buf->set_slice(0, @$before), 'slice accepts values up to the element size');

eval { $buf->set(0, 'abcde') };
like($@, qr/string length 5 exceeds element size 4/, 'set reports overlong input');
is_deeply([$buf->slice(0, 3)], $before, 'failed set leaves the slot unchanged');

eval { $buf->set_slice(0, 'new', 'longer', 'last') };
like($@, qr/string length 6 exceeds element size 4/, 'set_slice reports overlong input');
is_deeply([$buf->slice(0, 3)], $before, 'failed set_slice leaves every slot unchanged');

eval { $buf->fill('toolong') };
like($@, qr/string length 7 exceeds element size 4/, 'fill reports overlong input');
is_deeply([$buf->slice(0, 3)], $before, 'failed fill leaves every slot unchanged');

eval { buf_str_set $buf, 1, 'longest' };
like($@, qr/string length 7 exceeds element size 4/, 'keyword setters use the same check');
is($buf->get(1), '', 'failed keyword setter leaves the slot unchanged');

$buf->fill('full');
is_deeply([$buf->slice(0, 3)], [('full') x 3], 'fill still accepts an exact-width value');
ok(!$buf->set(3, 'overlong'), 'out-of-bounds set returns false before checking length');
ok(!$buf->set_slice(2, 'fits', 'overlong'), 'out-of-bounds set_slice returns false before checking length');

my $one = Data::Buffer::Shared::Str->new_anon(1, 4);
my $view = $one->as_scalar;
$one->set(0, 'abcd');
$one->set(0, $$view);
is($one->get(0), 'abcd', 'set from the as_scalar view of the same slot keeps the value');
$one->fill($$view);
is($one->get(0), 'abcd', 'fill from the as_scalar view keeps the value');

done_testing;
