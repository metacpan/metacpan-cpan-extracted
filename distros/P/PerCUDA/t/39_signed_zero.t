use v5.40;
use Test2::V0;
use lib 't/lib';
use PerCUDATest;
use PerCUDA;
use PerCUDA::Reduce;

# Perl keeps integral values as integers and loses the sign of -0.0; the GPU
# keeps it. The sign shows in 1 / x, so each kernel stores 1 / (an operation
# on a zero) and the test compares the signs of the infinities.

my $Z      = -0.0;
my $INF    = 9**9**9;
my @VALUES = ($Z, 0.0);

# the sign bit, which is set for -0.0 (but -0.0 < 0 is false)
my sub sign_of (@v) {
    return join ' ', map { unpack('Q', pack 'd', $_) >> 63 ? '-' : '+' } @v;
}

my @CASES = (
    [ 'x * 1.0',   '$v * 1.0',  [ '-', '+' ] ],
    [ 'x * -1.0',  '$v * -1.0', [ '+', '-' ] ],
    [ 'x * x',     '$v * $v',   [ '+', '+' ] ],
    [ 'x - 0.0',   '$v - 0.0',  [ '-', '+' ] ],
    [ '0.0 - x',   '0.0 - $v',  [ '+', '+' ] ],
    [ 'x + x',     '$v + $v',   [ '-', '+' ] ],
    [ 'x + 0.0',   '$v + 0.0',  [ '+', '+' ] ],
    [ '-x',        '-$v',       [ '+', '-' ] ],
    [ '0.0 * -x',  '0.0 * -$v', [ '+', '-' ] ],
    [ 'x / 2.0',   '$v / 2.0',  [ '-', '+' ] ],
    [ '0.0 / -x1', '$v / -2.0', [ '+', '-' ] ],
    [ 'x ** 3.0',  '$v ** 3.0', [ '-', '+' ] ],
    [ 'x ** 2.0',  '$v ** 2.0', [ '+', '+' ] ],
    [ 'x ** 3',    '$v ** 3',   [ '-', '+' ] ],
    [ 'x ** 2',    '$v ** 2',   [ '+', '+' ] ],
    [ 'x ** -3',   '$v ** -3',  [ '-', '+' ] ],    # 1 / -inf

    [ 'x += x',      '($v += $v) * 1.0',                [ '-', '+' ] ],
    [ 'side effect', '($v = $v * 1.0) * 1.0 - 0.0',     [ '-', '+' ] ],
    [ 'nested',      '(($v * 1.0) + ($v * 1.0)) - 0.0', [ '-', '+' ] ],
);

for my $precision (qw(single double)) {
    my $type = $precision eq 'single' ? 'float' : 'double';
    for my $mode (qw(compat exact)) {
        for my $engine (both_engines()) {
            subtest "$engine, $precision, $mode" => sub {
                for my $case (@CASES) {
                    my ($name, $expr, $want) = @$case;
                    my $r = PerCUDA->new(
                        engine    => $engine,
                        precision => $precision,
                        mode      => $mode,
                        argument  => [ in => $type, out => $type ],
                        size      => 'in',
                        returns   => ['out'],
                        source    => "my (\$i) = thread_index(); my \$v = \$in->[\$i]; \$out->[\$i] = 1.0 / ($expr);",
                    );
                    my $got = $r->run([@VALUES], [ 0, 0 ]);
                    is sign_of(@$got), join(' ', @$want), "1 / ($name) for -0.0, 0.0";
                }
            };
        }
    }
}

subtest 'the sign of a zero that comes from underflow' => sub {
    my $r = PerCUDA->new(
        engine    => 'perl',
        precision => 'single',
        argument  => [ in => 'float', out => 'float' ],
        size      => 'in',
        returns   => ['out'],
        source    => 'my ($i) = thread_index(); my $v = $in->[$i]; $out->[$i] = 1.0 / ($v ** 255);',
    );
    is sign_of(@{ $r->run([ -0.5, 0.5 ], [ 0, 0 ]) }), '- +', 'powi underflow keeps the sign of the base';
};

# The reduction tree fills the threads that have no element with +0.0 (the
# GPU does too), so -0.0 survives only when every thread of both passes has
# elements: 300000 values give 1024 blocks and so 1024 partial sums.
subtest 'reductions keep a negative zero sum' => sub {
    for my $type (qw(f d)) {
        my ($sum) = PerCUDA::Reduce::replay([ ($Z) x 300_000 ], 'sum', $type, 1);
        is sign_of($sum), '-', "$type: the sum of -0.0 values is -0.0";
        ($sum) = PerCUDA::Reduce::replay([ ($Z) x 5 ], 'sum', $type, 1);
        is sign_of($sum), '+', "$type: few values meet the +0.0 of empty threads";
    }
    for my $engine (both_engines()) {
        for my $type (qw(float double)) {
            my $r = PerCUDA->new(
                engine   => $engine,
                argument => [ a => $type ],
                source   => 'my ($i) = thread_index();',
                size     => 'a'
            );
            my $a = $r->array([ ($Z) x 300_000 ], type => $type);
            is sign_of($a->sum), '-', "$engine, $type: sum of -0.0";
        }
    }
};

done_testing;
