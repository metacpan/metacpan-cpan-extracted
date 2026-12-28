use v5.36;
use utf8;
use Test2::V0;
use Math::BigInt;
use Test2::Tools::FastCheck;
use Time::Piece ();

my $INF = 9 ** 9 ** 9;

my @cases = (
    [ undef, 'undef' ],
    [ !!1, '!!1' ],
    [ !!0, '!!0' ],
    [ 0, '0' ],
    [ -12, '-12' ],
    [ 0.1, '0.1' ],
    [ 0.1 + 0.2, '0.30000000000000004' ],
    [ 5e-324, '4.94065645841247e-324' ],
    [ -0.0, '-0.0' ],
    [ $INF, '9**9**9' ],
    [ -$INF, '-9**9**9' ],
    [ $INF / $INF, '9**9**9/9**9**9' ],
    [ '', '""' ],
    [ '12', '"12"' ],
    [ 'a$b@c"d\\', '"a\$b\@c\"d\\\\"' ],
    [ "\n\t\0a", '"\n\t\0a"' ],
    [ "\x001", '"\x{0}1"' ],
    [ "é\x{1f431}", '"\x{e9}\x{1f431}"' ],
    [ [], '[]' ],
    [ [ 1, [ 'a', undef ] ], '[1,["a",undef]]' ],
    [ { b => 1, a => [] }, '{"a"=>[],"b"=>1}' ],
    [ \'x', '\"x"' ],
    [ \\1, '\\\\1' ],
    [ qr/a+/, 'qr/(?^u:a+)/' ],
    [ qr{a/b}, 'qr{(?^u:a/b)}' ],
    [ sub { 1 }, 'sub { "DUMMY" }' ],
    [
        Math::BigInt->new('123456789012345678901234567890'),
        'Math::BigInt->new("123456789012345678901234567890")'
    ],
    [ scalar Time::Piece::gmtime(12), 'Time::Piece::gmtime(12)' ],
    [ bless({ x => 1 }, 'My::Class'), 'bless({"x"=>1}, "My::Class")' ],
    [ My::Printable->new, 'printable!' ],
    [ My::Overloaded->new, 'overloaded!' ],
    [ My::Broken->new, 'bless([], "My::Broken")' ],
);

is fc->stringify($_->[0]), $_->[1], $_->[1] for @cases;

subtest cyclic => sub {
    my $array = [1];
    push @$array, $array;
    is fc->stringify($array), '[1,[cyclic]]', 'array';

    my $shared = [2];
    is fc->stringify([ $shared, $shared ]), '[[2],[2]]', 'shared values are not cycles';
    pop @$array;
};

subtest 'arrays with holes' => sub {
    my sub with_length ($length) { my @array; $array[ $length - 1 ] = 1; return \@array }

    is fc->stringify(with_length(3)), '[undef,undef,1]', 'short';
    is fc->stringify(with_length(49)), '[' . 'undef,' x 48 . '1]', 'the longest in full';
    is fc->stringify(with_length(50)), 'do { my @a; $#a=49;$a[49]=1;\@a }', 'long';
    is fc->stringify([ (1) x 50 ]), '[' . join(',', (1) x 50) . ']', 'long, but without a hole';
};

subtest 'recorded stringifier' => sub {
    my $ref = [1];
    ok !fc->has_to_string_method($ref), 'before';
    fc->set_to_string_method($ref, sub { 'custom' });
    ok fc->has_to_string_method($ref), 'after';
    is fc->stringify([$ref]), '[custom]', 'used';
};

subtest 'sparse arrays' => sub {
    my @array;
    $array[100] = 'x';
    is fc->stringify(\@array), 'do { my @a; $#a=100;$a[100]="x";\@a }', 'large';
    is eval(fc->stringify(\@array)), \@array, 'same value once evaluated';
};

# The counterexamples can be copied and pasted
my $value = fc->anything(with_big_int => 1, with_sparse_array => 1);

fc->assert(
    fc->property(
        $value,
        sub ($v) {
            my $code = fc->stringify($v);
            my $copy = eval $code;
            die "$code: $@" if $@;
            die "$code: not ASCII" if $code =~ /[^\x20-\x7e]/;
            die "$code: read as " . fc->stringify($copy) if fc->stringify($copy) ne $code;

            return;
        }
    ),
    num_runs => 300
);

pass 'readable from eval';

subtest hash => sub {
    # Computed with fc.hash
    my %hashes = (
        ''           => 2147483647,
        'a'          => 1749565884,
        'fast-check' => 639104699,
        "é\x{1f431}" => 660487476,
        "\x{d800}"   => 192033590
    );

    is fc->hash($_), $hashes{$_}, fc->stringify($_) for sort keys %hashes;

    fc->assert(
        fc->property(
            fc->string(unit => 'binary'),
            sub ($s) {
                my $h = fc->hash($s);
                0 <= $h && $h < 2 ** 32;
            }
        )
    );

    pass 'unsigned 32-bit integers';
};

done_testing;

package My::Printable {
    sub new { bless [], shift }

    sub FC_TO_STRING { 'printable!' }
}

package My::Overloaded {
    use overload '""' => sub { 'overloaded!' };

    sub new { bless [], shift }
}

package My::Broken {
    use overload '""' => sub { die 'nope' };

    sub new { bless [], shift }
}
