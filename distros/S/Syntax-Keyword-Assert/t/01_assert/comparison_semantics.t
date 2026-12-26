use Test2::V0;
use Syntax::Keyword::Assert;

{
    package Direct;
    use overload
        (map { $_ => sub { $_[0]->{truth} } } qw(== != < > <= >= eq ne lt gt le ge)),
        '0+' => sub { 1 }, fallback => 1;
}

{
    package Fallback;
    use overload
        '<=>' => sub { -1 }, 'cmp' => sub { 1 },
        '0+' => sub { 1 }, fallback => 1;
}

{
    package Truth;
    use overload 'bool' => sub { $_[0]->[0] }, fallback => 1;
}

{
    package ReturnsObject;
    use overload '<' => sub { bless [$_[0]->[0]], 'Truth' },
        '0+' => sub { 1 }, fallback => 1;
}

my @numeric = qw(== != < > <= >=);
my @string = qw(eq ne lt gt le ge);

sub compare {
    my ($pragma, $lhs, $rhs, @ops) = @_;
    for my $op (@ops) {
        my $expr = "\$lhs $op \$rhs";
        my $expected = eval "$pragma $expr ? 1 : 0";
        die $@ if $@;
        my $passed = eval "$pragma assert($expr); 1";
        die $@ if !$passed && $@ !~ /^Assertion failed /;
        is $passed || 0, $expected, "$pragma $op";
    }
}

subtest 'unordered numbers' => sub {
    compare('', 'NaN', 0, @numeric);
    compare('', 0, 'NaN', @numeric);
};

for my $class (qw(Direct Fallback)) {
    subtest $class => sub {
        my $x = bless { truth => 1 }, $class;
        compare('', $x, 1, @numeric, @string);
        compare('', 1, $x, @numeric, @string);
        compare('use integer;', $x, 1, @numeric);
        if ($class eq 'Direct') {
            $x->{truth} = 0;
            compare('', $x, 1, @numeric, @string);
        }
    };
}

subtest 'boolean overload of comparison result' => sub {
    compare('', bless([$_], 'ReturnsObject'), 1, '<') for 0, 1;
};

subtest 'lexical comparison rules' => sub {
    compare('use integer;', 1.5, 1, @numeric);
    compare('', "\x{100}", "\xff", @string);
    compare('use locale;', "a\0b", "a\0c", @string);
};

{
    package Counter;
    sub TIESCALAR { bless [$_[1]], $_[0] }
    sub FETCH { $_[0]->[0]++ }
}

subtest 'fetch and evaluate each operand once' => sub {
    my $left = tie my $x, 'Counter', 1;
    my $right = tie my $y, 'Counter', 2;
    my $expected = $x == $y;
    is [$left->[0], $right->[0]], [2, 3], 'native fetches';
    ($left->[0], $right->[0]) = (1, 2);
    my $err = dies { assert($x == $y) };
    is !$err, !!$expected, 'same outcome';
    like $err, qr/^Assertion failed \(1 == 2\)/, 'original values';
    is [$left->[0], $right->[0]], [2, 3], 'one fetch each';
    ok lives { assert($x lt $y) };
    is [$left->[0], $right->[0]], [3, 4], 'one fetch each on success';

    # Before Perl 5.36, a number compared as a string is shown quoted
    like dies { assert($x eq $y) }, qr/^Assertion failed \("?3"? eq "?4"?\)/, 'string comparison values';
    is [$left->[0], $right->[0]], [4, 5], 'one fetch each on string failure';

    my ($i, $j) = (0, 0);
    my @values = (3, 4);
    ok lives { assert($values[$i++] lt $values[++$j]) };
    is [$i, $j], [1, 1], 'one evaluation each';
};

done_testing;
