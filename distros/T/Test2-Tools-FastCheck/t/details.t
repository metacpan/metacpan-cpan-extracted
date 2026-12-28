use v5.36;
use utf8;
use Test2::V0;
use JSON::PP ();
use List::Util qw(uniq);
use Math::BigInt;
use Test2::Tools::FastCheck;
use Test2::Tools::FastCheck::Stream;
use Time::Piece ();

# Behaviours that random runs are unlikely to cover, or being specific to Perl

package WithEpoch {
    sub new ($class) { bless {}, $class }

    sub epoch ($self) { 5 }
}

subtest 'shrinkable without context' => sub {
    my $with_hole = [];
    $with_hole->[1] = 1;

    my %expected = (
        domain => [
            fc->domain,
            [ qw(a.com xm--a.com a-b.co.jp) ],
            [ qw(xn--a.com a.xn--b.com -a.com a-.com a A.com), 'a' x 64 . '.com', undef, [] ]
        ],
        ip_v4 =>
            [ fc->ip_v4, [ qw(0.0.0.0 255.1.2.3) ], [ qw(256.0.0.0 01.0.0.0 1.2.3 1.2.3.4.5) ] ],
        ip_v6 => [
            fc->ip_v6,
            [ qw(:: ::1 1:: 1::8:9 1:2:3:4:5:6:7:8 1:2:3:4:5:6:7:: ::1.2.3.4 1:2:3:4:5:6:1.2.3.4) ],
            [ qw(1:2:3 1::2::3 g:: 12345:: 1:2:3:4:5:6:7: 1:2:3:4:5:6:7:8:9 1.2.3.4) ]
        ],
        uuid => [
            fc->uuid(version => 4),
            ['00000000-0000-4000-8000-000000000000'],
            [ qw(00000000-0000-1000-8000-000000000000 00000000-0000-4000-7000-000000000000 0) ]
        ],
        integer => [
            fc->integer(min => -5, max => 5),
            [ -5, 0, 5 ],
            [ 6, 1.5, '3', -0.0, undef, !!1, [] ]
        ],
        boolean => [ fc->boolean, [ !!0, !!1 ], [ 0, 1, '', undef ] ],
        string  => [
            fc->string(max_length => 3),
            [ '', 'abc' ],
            [ 'abcd', 12, "\n", "\x{e9}", undef ]
        ],
        'float without integers' => [
            fc->float(no_integer => 1, no_nan => 1, max => 8388606.5, max_excluded => 1),
            [ 0.5, 8388605.5 ],
            [ 1, 8388606.5, 8388607.5 ]
        ],
        'float without integers from an excluded minimum' => [
            fc->float(no_integer => 1, no_nan => 1, min => -8388606.5, min_excluded => 1),
            [ 0.5, -8388605.5 ],
            [ 1, -8388606.5, -8388607.5 ]
        ],
        'double between strings' => [
            fc->double(min => '1', max => '2'),
            [ 1, 1.5, 2 ],
            [ 0.5, 3 ]
        ],
        'sparse_array without a hole' => [
            fc->sparse_array(fc->nat, max_length => 2, min_num_elements => 2),
            [ [ 1, 2 ] ],
            [ [], [1], [ 1, 2, 3 ], $with_hole ]
        ],
        record => [
            fc->record({ x => fc->nat, y => fc->nat }, required_keys => ['x']),
            [ { x => 1 }, { x => 1, y => 2 } ],
            [ {}, { x => 1, z => 1 }, { x => 'a' }, bless({ x => 1 }, 'A') ]
        ],
        falsy         => [ fc->falsy, [ !!0, undef, 0, '0', '' ], [ 1, 'a', '00', 0.5 ] ],
        base64_string => [
            fc->base64_string,
            [ '', 'abcd', 'abc=', 'ab==' ],
            [ 'abc', 'a===', 'ab=', 'ab*d', 'A=bc', 12 ]
        ],
        web_segment => [
            fc->web_segment,
            [ '', 'a', '%41', '%C3%A9', '%F0%9F%90%B1' ],
            [ '%4', '%zz', '%C3', '%c3%a9', 'a/b', 12 ]
        ],
        web_path      => [ fc->web_path, [ '', '/a/b', '/%C3%A9' ], [ 'a/b', '/%zz', undef ] ],
        web_authority => [
            fc->web_authority(with_port => 1),
            [ 'a.com', 'a.com:80' ],
            [ 'a.com:', ':80', 'a.com:99999' ]
        ],
        ip_v4_extended => [
            fc->ip_v4_extended,
            [ qw(127.1 0x7f.1 0177.0.0.1 0x7f000001 1.2.65535) ],
            [ qw(256.1 1.2.3.4.5 4294967296 1.2.65536 08.1 0x.1), '', 12 ]
        ],
        email_address => [
            fc->email_address,
            [ qw(a@b.com a.b@c.org) ],
            [ qw(.a@b.com a..b@c.com a@b a.com) ]
        ],
        big_int => [
            fc->big_int(-5, 5),
            [ map { Math::BigInt->new($_) } -5, 0, 5 ],
            [ (map { Math::BigInt->new($_) } -6, 6, 'NaN'), 3, '3', undef ]
        ],
        int64 => [
            Test2::Tools::FastCheck::Arbitrary::BigInt::int64(-5, 5),
            [ -5, 0, 5 ],
            [ -6, 6, 1.5, '3' ]
        ],
        date => [
            fc->date(min => 0, max => 10),
            [ map { scalar Time::Piece::gmtime($_) } 0, 10 ],
            [ scalar Time::Piece::gmtime(11), WithEpoch->new, 5, undef ]
        ],
        ulid => [
            fc->ulid,
            [ qw(01ARZ3NDEKTSV4RRFFQ69G5FAV 00000000000000000000000000) ],
            [ qw(01ARZ3NDEKTSV4RRFFQ69G5FA 01ARZ3NDEKTSV4RRFFQ69G5FAVV 01arz3ndektsv4rrffq69g5fav) ]
        ],
        lorem => [
            fc->lorem(mode => 'sentences', max_count => 2),
            [ 'Lorem ipsum.', 'Lorem. Dolor sit amet.' ],
            [ 'Lorem ipsum', 'Lorem ipsumx', 'lorem ipsum.', 'Lorem ipsum,.', 'Lorems.', 12 ]
        ],
        clone    => [ fc->clone(fc->nat, 2), [ [ 1, 1 ] ], [ [1], [ 1, 1, 1 ], [ 1, 2 ], 'a', 2 ] ],
        subarray => [
            fc->subarray([ 1, 2, 2 ], min_length => 1, max_length => 2),
            [ [1], [ 2, 2 ] ],
            [ [], [ 1, 2, 2 ], [ 1, 1 ], [3], 'a', 1 ]
        ],
    );

    for my $name (sort keys %expected) {
        my ($arb, $accepted, $rejected) = @{ $expected{$name} };
        ok $arb->can_shrink_without_context($_), "$name accepts " . fc->stringify($_)
                for @$accepted;
        ok !$arb->can_shrink_without_context($_), "$name rejects " . fc->stringify($_)
                for @$rejected;
    }
};

subtest 'values tried when shrinking' => sub {
    my sub shrunk ($arb, $value, $context = undef) {
        my $stream = $arb->shrink($value, $context);
        my @values;
        while (defined(my $next = $stream->next)) {
            push @values, $next->value
        }
        return \@values;
    }

    # The case of each letter is a bit: a native integer up to 62 of them, then a Math::BigInt
    my $lower = sub ($s) { lc $s };

    for my $length (61 .. 64) {
        my $arb    = fc->mixed_case(fc->constant('a' x $length), untoggle_all => $lower);
        my $values = shrunk($arb, 'A' x $length);
        is [ scalar(@$values), @$values[ 0, -1 ] ],
           [ $length, 'a' x $length, 'A' x ($length - 1) . 'a' ], "mixed_case: $length letters";
    }

    my ($five, $zero, $one) = map { Math::BigInt->new($_) } 5, 0, 1;

    like dies { fc->big_int->shrink(@$_) }, qr/^Invalid context value passed to big_int/,
         "big_int: $_->[1] is not between zero and $_->[0]"
            for [ $five, -$one ], [ -$five, $one ];

    ok lives { fc->big_int->shrink($zero, $_) }, "big_int: zero with $_" for $one, -$one;
};

subtest 'limits of the ranges' => sub {
    is [ fc->sample(fc->date(min => 5, max => 5), 1) ]->[0]->epoch, 5, 'date: only one';
    is [ map { "$_" } fc->sample(fc->big_int(3, 3), 2) ], [ 3, 3 ], 'big_int: only one';

    my $limit = Math::BigInt->new(2)->bpow(255);

    my sub accepts ($arb, $value) { $arb->can_shrink_without_context($value) ? 1 : 0 }

    my sub limits ($arb, $min, $max) {
        return [ map { accepts($arb, $_) } $min - 1, $min, $max, $max + 1 ];
    }

    is limits(fc->big_int, -$limit, $limit - 1), [ 0, 1, 1, 0 ], 'big_int: 256 bits by default';

    is limits(fc->big_int(min => -5), Math::BigInt->new(-5), $limit - 1), [ 0, 1, 1, 0 ],
       'big_int: from a negative number';

    is limits(fc->big_int(min => 5), Math::BigInt->new(5), $limit + 24), [ 0, 1, 1, 0 ],
       'big_int: from a positive number';

    is limits(fc->big_int(max => -5), -$limit - 25, Math::BigInt->new(-5)), [ 0, 1, 1, 0 ],
       'big_int: up to a negative number';

    my $size_of = sub ($n) { length $n };

    is [ Test2::Tools::FastCheck::Arbitrary::Integer::bias_numeric_range(@$_[ 0, 1 ], $size_of) ],
       $_->[2], "biased ranges of $_->[0] to $_->[1]"
            for [ -100, 0, [ [ -3, 0 ], [ -100, -97 ] ] ],
            [ 0, 100, [ [ 0, 3 ], [ 97, 100 ] ] ],
            [ -100, 100, [ [ -3, 3 ], [ 97, 100 ], [ -100, -97 ] ] ],
            [ 7, 7, [ [ 7, 7 ] ] ];
};

subtest 'types of the values' => sub {
    use builtin qw(created_as_number is_bool);
    no warnings 'experimental::builtin';
    ok !(grep { !created_as_number($_) } fc->sample($_, 50)), 'numbers'
            for fc->nat, fc->double, fc->max_safe_integer;
    ok !(grep { created_as_number($_) } fc->sample($_, 50)), 'strings'
            for fc->string, fc->uuid, fc->string_matching(qr/^\d+$/);
    ok !(grep { !is_bool($_) } fc->sample(fc->boolean, 50)), 'booleans';
    isa_ok $_, 'Math::BigInt' for fc->sample(fc->big_int, 3);
};

subtest date => sub {
    my ($min, $max) = map { scalar Time::Piece::gmtime($_) } 1_000, 2_000;
    my @dates = fc->sample(fc->date(min => $min, max => $max), 100);

    ok !(grep { $_ < $min || $_ > $max } @dates), 'bounds given as Time::Piece';
    my @years = map { $_->year } fc->sample(fc->date, num_runs => 1000);
    ok !(grep { $_ < 1 || $_ > 9999 } @years), 'years having at most four digits by default';

    my $details = fc->check(fc->property(fc->date, sub ($d) { $d->epoch < 86_400 }), seed => 1);
    is $details->{counterexample}[0]->ymd, '1970-01-02', 'shrinks towards the epoch';
};

subtest json => sub {
    my $json = JSON::PP->new->allow_nonref;

    fc->assert(
        fc->property(
            fc->json,
            sub ($text) {
                $json->decode($text);
                return;
            }
        ),
        num_runs => 200
    );

    pass 'json: valid documents';

    fc->assert(
        fc->property(
            fc->json_value,
            sub ($v) {
                $json->encode($v);
                return;
            }
        ),
        num_runs => 200
    );

    pass 'json_value: can be encoded';
};

subtest record => sub {
    my ($all) = fc->sample(fc->record({ x => fc->nat, y => fc->nat }), 1);
    is [ sort keys %$all ], [ qw(x y) ], 'all the keys are required by default';

    my @partial =
            fc->sample(fc->record({ x => fc->nat, y => fc->nat }, required_keys => []), 200);
    is scalar(uniq(map { join ',', sort keys %$_ } @partial)), 4, 'with optional keys';

    my @args    = (seed => 3, num_runs => 20);
    my $as_text = sub ($arb) { [ map { fc->stringify($_) } fc->sample($arb, @args) ] };

    is $as_text->(fc->record({ b => fc->nat, a => fc->string })),
       $as_text->(fc->record([ a => fc->string, b => fc->nat ])),
       'the keys of a hash are sorted';
};

subtest depth => sub {
    my $size_of;
    $size_of = sub ($v) { ref $v ? 1 + ($size_of->($v->[0]) + $size_of->($v->[1])) : 1 };

    my $tree = sub (@options) {
        fc->letrec(sub ($tie) {
            +{
                tree =>
                    fc->oneof({@options}, fc->nat, fc->tuple($tie->('tree'), $tie->('tree')))
            };
        })->{tree};
    };

    my $average = sub ($arb) {
        my $total = 0;
        $total += $size_of->($_) for fc->sample($arb, seed => 1, num_runs => 300);
        $total / 300;
    };

    ok $average->($tree->(depth_size => 'xsmall')) <
       $average->($tree->(depth_size => 'large', max_depth => 8)), 'depth_size';
    is $average->($tree->(max_depth => 0)), 1, 'max_depth';

    my $identifier = fc->create_depth_identifier;
    is fc->get_depth_context_for($identifier)->{depth}, 0, 'starts at zero';
    fc->sample($tree->(depth_identifier => $identifier), 20);
    is fc->get_depth_context_for($identifier)->{depth}, 0, 'and goes back to zero';
};

subtest 'depth of the values without context' => sub {
    my %limit  = (max_depth => 1, depth_identifier => 'shared');
    my $nested = fc->oneof(\%limit, fc->constant('b'), fc->constant('c'));
    my $arb    = fc->oneof(\%limit, fc->constant('a'), $nested);

    ok $nested->can_shrink_without_context('c'), 'at the top';
    ok $arb->can_shrink_without_context('b'), 'the first one is available when it is too deep';
    ok !$arb->can_shrink_without_context('c'), 'but not the other ones';
};

subtest 'last index of a sparse array' => sub {
    my $arb = fc->sparse_array(fc->nat, max_length => 3);
    my (@last, @after);
    $last[2]  = 1;
    $after[3] = 1;

    ok $arb->can_shrink_without_context(\@last), 'the last one';
    ok !$arb->can_shrink_without_context(\@after), 'the one after';
};

subtest 'errors while generating leave the depth untouched' => sub {
    my $identifier = fc->create_depth_identifier;

    my $broken = fc->array(
        fc->nat->map(sub ($n) { die "broken\n" }),
        depth_identifier => $identifier,
        min_length       => 9,
        max_length       => 9
    );

    is dies { fc->sample($broken, 1) }, "broken\n", 'error';
    is fc->get_depth_context_for($identifier)->{depth}, 0, 'depth';
};

subtest pre => sub {
    ok lives { fc->pre(1) }, 'accepted';
    my $failure = dies { fc->pre(0) };
    ok $failure, 'rejected';

    ok lives { fc->pre('2026-12' =~ /-/) }, 'match';
    ok lives { fc->pre('2026-12' =~ /(\d+)-(\d+)/) }, 'match with captures';
    ok lives { fc->pre(scalar('0' =~ /(\d)/)) }, 'match with a false capture, in scalar context';
    isa_ok dies { fc->pre('2026' =~ /-/) }, ref $failure;
    isa_ok dies { fc->pre('2026' =~ /(\d+)-(\d+)/) }, ref $failure;

    my $details = fc->check(
        fc->property(
            fc->nat,
            sub ($n) {
                eval {
                    fc->pre($n % 2);
                    1;
                } or die $@;

                $n < 50;
            }
        ),
        seed => 1
    );

    ok $details->{counterexample}[0] % 2
       && $details->{counterexample}[0] >= 50
       && $details->{num_skips}, 'can be propagated by the code of the user';
};

subtest chain => sub {
    my $arb = fc->integer(min => 1, max => 100)
            ->chain(sub ($n) { fc->array(fc->constant($n), min_length => $n, max_length => $n) });

    my $details = fc->check(fc->property($arb, sub ($numbers) { @$numbers < 5 }), seed => 1);
    is $details->{counterexample}, [ [ (5) x 5 ] ], 'shrinks the source';
};

subtest Stream => sub {
    my $class = 'Test2::Tools::FastCheck::Stream';
    is [ $class->nil->to_list ], [], 'nil';

    is [
        $class->of(1 .. 5)->map(sub ($n) { $n * 2 })->filter(sub ($n) {
            $n > 2;
        })->drop(1)->take(2)->to_list
    ],
       [ 6, 8 ], 'operations';

    is [ $class->of(1)->drop(3)->to_list ], [], 'drop too many';
    is [ $class->join_all($class->of(1), $class->nil, $class->of(2, 3))->to_list ], [ 1 .. 3 ],
       'join_all';

    my $called = 0;
    my $lazy   = $class->lazy(sub {
        ++$called;
        $class->of(1);
    });

    is $called, 0, 'lazy: not called';
    is [ $lazy->to_list, $called ], [ 1, 1 ], 'lazy: called once';
};

done_testing;
