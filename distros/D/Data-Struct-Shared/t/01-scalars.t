use strict;
use warnings;
use Test::More;
use Data::Struct::Shared;

my @types = qw(i8 i16 i32 i64 u8 u16 u32 u64 f32 f64);
my @values = (-100, -30000, -2_000_000_000, -9_000_000_000,
               250, 65000, 4_000_000_000, 18446744073709551610, 1.25, -5.125);
my @layout = ((map { $_ => $_ } @types), msg => 'str[16]', space => 'u8[4]');
my $s = Data::Struct::Shared->new(undef, \@layout);
is_deeply [$s->fields], [@types, qw(msg space)], 'fields preserve layout order';
is_deeply $s->layout, \@layout, 'layout round trip';
my $copy = $s->layout;
$copy->[0] = 'unrelated';
is_deeply $s->layout, \@layout, 'layout is a copy';
is_deeply $s->snapshot, { (map { $_ => 0 } @types), msg => '' }, 'zero initialization';
is $s->generation, 0, 'initial generation';
is $s->dtype('msg'), 'str', 'string base type';

my $message = "a\0b\xff" x 4;
$s->set_many((map { $types[$_] => $values[$_] } 0 .. $#types), msg => $message);
is $s->generation, 1, 'one bump for many fields';
is_deeply [$s->snapshot(@types, 'msg', 'i8')], [@values, $message, $values[0]],
    'snapshot preserves requested order and full widths';
is $s->get($types[$_]), $values[$_], "$types[$_] round trip" for 0 .. $#types;
is $s->get('msg'), $message, 'full-capacity binary string';
$s->set(msg => 'x');
is $s->get('msg'), 'x', 'shorter string replaces previous contents';
$s->set_many(msg => 'one', msg => 'two', msg => 'three');
is $s->get('msg'), 'three', 'repeated name uses last value';
$s->set(msg => '');
is $s->get('msg'), '', 'empty string';
my $max = Data::Struct::Shared->new(undef, [str => 'str[4096]']);
my $long = "large\0\xff!" x 512;
$max->set(str => $long);
is $max->get('str'), $long, 'maximum supported string capacity round trips';

my $gen = $s->generation;
my $snap = $s->snapshot;
like exception(sub { $s->set_many(i8 => 13, msg => 'x' x 17) }), qr/string exceeds 16 bytes/,
    'overlong string croaks';
like exception(sub { $s->set_many(i8 => 13, missing => 0) }), qr/unknown field/,
    'unknown field croaks';
like exception(sub { $s->set_many(i8 => 13, 'msg') }), qr/name\/value pairs/,
    'odd update croaks';
like exception(sub { $s->set_many }), qr/name\/value pairs/, 'empty update croaks';
like exception(sub { $s->set(i8 => 13, i16 => 25) }), qr/a name\/value pair/, 'set takes one pair';
is_deeply $s->snapshot, $snap, 'rejected updates leave all fields intact';
is $s->generation, $gen, 'rejected updates leave generation intact';

my $seq = $s->stats->{sequence};
is $s->add('u8', 7), 1, 'unsigned addition wraps';
is $s->add('i8', -50), 106, 'signed addition wraps';
ok $s->cas('i8', 106, -10), 'CAS succeeds on a match';
ok !$s->cas('i8', 106, 0), 'CAS fails on a mismatch';
is $s->get('i8'), -10, 'failed CAS preserves value';
ok $s->cas('u64', $values[7], 18446744073709551615), 'CAS compares full unsigned width';
is $s->add('u64', 1), 0, 'u64 rolls over';
is $s->generation, $gen + 5, 'add and successful CAS bump generation, failed CAS does not';
is $s->stats->{sequence}, $seq, 'lock-free operations leave scalar sequence alone';
like exception(sub { $s->add('f32', 1) }), qr/not an integer scalar/, 'float add croaks';
like exception(sub { $s->cas('msg', '', 'a') }), qr/not an integer scalar/, 'string CAS croaks';
like exception(sub { $s->get('space') }), qr/array field/, 'scalar get rejects array';
like exception(sub { $s->snapshot('space') }), qr/array field/, 'scalar snapshot rejects array';
like exception(sub { $s->set(space => 0) }), qr/array field/, 'scalar set rejects array';
is $s->stats->{scalars}, 11, 'scalar count';
is $s->stats->{arrays}, 1, 'array count';
is $s->stats->{fields}, 12, 'field count';
is +Data::Struct::Shared->new(undef, [a => 'u8', b => 'u64'])->stats->{mmap_size},
    64 + 2 * 9 + 1 + 5 + 8, 'mapping holds the header, descriptors, and aligned scalars';

for my $bad (
    [42, qr/array reference/], [[], qr/name\/type pairs/],
    [[a => 'u8', 'b'], qr/name\/type pairs/],
    [[a => 'i32', a => 'f64'], qr/duplicate field/],
    [[('a' x 256) => 'u16'], qr/invalid field name/],
    [["a\0b" => 'u16'], qr/invalid field name/],
    [[a => 'str[0]'], qr/invalid type/], [[a => 'str[4097]'], qr/invalid type/],
    [[a => 'str[3,2]'], qr/invalid type/], [[a => 'u128'], qr/invalid type/],
    [[a => 'i64[0]'], qr/invalid type/], [[a => 'u16[01]'], qr/invalid type/],
    [[a => 'u16[1,]'], qr/invalid type/], [[a => 'u16[1,1,1,1,1,1,1,1,1]'], qr/invalid type/],
    [[a => 'f64[9223372036854775807,2]'], qr/overflow/],
    [[a => 'u8[9223372036854775807]', b => 'u32'], qr/overflow/],
) {
    like exception(sub { Data::Struct::Shared->new(undef, $bad->[0]) }), $bad->[1],
        'invalid layout croaks';
}

{
    package Local::Explode;
    use overload '0+' => sub { die "encoding failed\n" }, fallback => 1;
}
{
    my $before = $s->snapshot;
    my $sequence = $s->stats->{sequence};
    my $value = bless {}, 'Local::Explode';
    like exception(sub { $s->set_many(i8 => -1, f32 => $value) }), qr/encoding failed/,
        'conversion exception propagates';
    is_deeply $s->snapshot, $before, 'conversion failed before mutation';
    is $s->stats->{sequence}, $sequence, 'conversion failed before locking';
    $s->set(i8 => 4);
    is $s->get('i8'), 4, 'writer can still acquire the lock';
}
{
    package Local::Destroy;
    use overload '""' => sub { $_[0]{s}->DESTROY; 'i8' }, fallback => 1;
}
{
    my $dead = Data::Struct::Shared->new(undef, [i8 => 'i8']);
    my $arg = bless { s => $dead }, 'Local::Destroy';
    like exception(sub { $dead->get($arg) }), qr/replaced or destroyed/,
        'destruction from argument magic is detected';
    like exception(sub { $dead->stats }), qr/destroyed/, 'destroyed handle croaks';
    $dead->DESTROY;
}
{
    package Local::CountFetch;
    my $fetches = 0;
    sub TIESCALAR { bless { v => $_[1] }, $_[0] }
    sub FETCH { $fetches++; $_[0]{v} }
    sub fetches { my $n = $fetches; $fetches = 0; $n }
}
{
    tie my $tied, 'Local::CountFetch', $s;
    Data::Struct::Shared::generation($tied);
    is Local::CountFetch::fetches(), 1, 'tied invocant is fetched once';
    is Data::Struct::Shared::get($tied, 'i8'), $s->get('i8'), 'tied invocant reaches its handle';
    is Local::CountFetch::fetches(), 1, 'guarded call fetches a tied invocant once';
}
my $forged = bless \(my $iv = 17), 'Data::Struct::Shared';
like exception(sub { $forged->generation }), qr/destroyed/, 'forged scalar handle croaks';

sub exception {
    my ($call) = @_;
    local $@;
    eval { $call->(); 1 };
    return $@;
}

done_testing;
