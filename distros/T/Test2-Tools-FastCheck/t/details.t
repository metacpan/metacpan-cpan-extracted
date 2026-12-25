use v5.36;
use utf8;
use Test2::V0;
use JSON::PP ();
use List::Util qw(uniq);
use Test2::Tools::FastCheck;
use Test2::Tools::FastCheck::Stream;
use Time::Piece ();

# Behaviours that random runs are unlikely to cover, or being specific to Perl

subtest 'shrinkable without context' => sub {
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
            [ qw(:: ::1 1:2:3:4:5:6:7:8 ::1.2.3.4) ],
            [ qw(1:2:3 1::2::3 g::), '1:2:3:4:5:6:7:8:9' ]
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
        string  => [ fc->string(max_length => 3), [ '', 'abc' ], [ 'abcd', 12, "\n", undef ] ],
        record  => [
            fc->record({ x => fc->nat, y => fc->nat }, required_keys => ['x']),
            [ { x => 1 }, { x => 1, y => 2 } ],
            [ {}, { x => 1, z => 1 }, { x => 'a' }, bless({ x => 1 }, 'A') ]
        ],
        falsy => [ fc->falsy, [ !!0, undef, 0, '0', '' ], [ 1, 'a', '00', 0.5 ] ],
    );

    for my $name (sort keys %expected) {
        my ($arb, $accepted, $rejected) = @{ $expected{$name} };
        ok $arb->can_shrink_without_context($_), "$name accepts " . fc->stringify($_)
                for @$accepted;
        ok !$arb->can_shrink_without_context($_), "$name rejects " . fc->stringify($_)
                for @$rejected;
    }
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
