use v5.40;
use Test2::V0;
use lib 't/lib';
use PerCUDATest;
use File::Temp ();
use PerCUDA    qw(configure synchronize);

my $NAN = 9**9**9 / 9**9**9;

# The message of an error without the "at FILE line N" of the caller (empty when it is elsewhere or there was none)
sub at_caller ($error, $file) { return ($error // '') =~ /\A(.*?)$file/s ? $1 : '(no error at the caller)' }

sub scale : GPU ($u, $v, $k) { my ($i, $j) = thread_index(); $v->[$i][$j] = $u->[$i][$j] * $k }

# The contents of device arrays after set, fill, copy_from and clone, per
# engine and type: both engines must give exactly the same values.
my %result;
for my $engine (both_engines()) {
    subtest $engine => sub {
        my $pc = PerCUDA->context(engine => $engine);
        for my $type (qw(int float double)) {
            my $a = $pc->array(type => $type, dims => [ 2, 3 ]);
            ref_is $a->fill(2.7), $a, 'fill returns the array';
            my $b = $a->clone;
            ref_is $a->set([ [ 1.1, -2.9, 3 ], [ 4, 0.1, -0.5 ] ]), $a, 'set returns the array';
            my $c = $pc->array(type => $type, dims => [ 2, 3 ]);
            ref_is $c->copy_from($a), $c, 'copy_from returns the array';
            $a->fill(-1);    # the copy and the clone are independent of $a
            $result{$engine}{$type} = {
                a     => $a->get,
                clone => $b->get,
                copy  => $c->get,

                # odd sizes exercise the doubling copies of a double fill
                map { ("fill$_" => $pc->array(type => $type, dims => [$_])->fill(-0.1)->get) } 1, 3, 100003,
            };
            is $result{$engine}{$type}{fill100003}[-1], $result{$engine}{$type}{fill100003}[0],
                "$type: fill reaches the last element";
        }
        is $pc->array(type => 'double', dims => [1])->fill('1.50')->get->[0] . '', '1.5',
            'fill stores a number, not the string';
        my $nz = unpack 'd', pack 'Q', 1 << 63;
        for my $type (qw(float double)) {
            my $z = $pc->array(type => $type, dims => [3])->fill($nz)->get;
            is [ map { unpack 'Q', pack 'd', $_ } @$z ], [ (1 << 63) x 3 ], "$type fill keeps -0.0";
        }
        is $pc->array(type => 'int', dims => [2])->fill($nz)->get, [ 0, 0 ], 'int fill of -0.0 is 0';
        my $f = $pc->array(type => 'float', dims => [2])->fill($NAN);
        ok((grep { $_ != $_ } @{ $f->get }) == 2, 'fill with nan');

        my $int = $pc->array(type => 'int', dims => [ 2, 3 ]);
        is $int->get,                                         [ [ 0,  0, 0 ], [ 0, 0, 0 ] ], 'zeros before fill';
        is $int->fill(2.7)->get,                              [ [ 2,  2, 2 ], [ 2, 2, 2 ] ], 'int fill truncates';
        is $int->set([ [ 1.9, -1.9, 0 ], [ 7, 8, 9 ] ])->get, [ [ 1, -1, 0 ], [ 7, 8, 9 ] ], 'int set truncates';

        # the whole 32-bit range is fine, with the fraction cut toward zero
        my $inf = 9**9**9;
        is $int->set([ [ 2147483647.9, -2147483648.9, 0.5 ], [ 1e9, -1e9, -0.5 ] ])->get,
            [ [ 2147483647, -2147483648, 0 ], [ 1000000000, -1000000000, 0 ] ], 'int set takes the 32-bit range';
        is [ map { $int->fill($_)->get->[0][0] } 2147483647.9, -2147483648.9, -0.5, '7.9' ],
            [ 2147483647, -2147483648, 0, 7 ],
            'int fill takes the 32-bit range';
        is $pc->array([ 3.7, '4.9', undef ], type => 'int')->get, [ 3, 4, 0 ], 'array() cuts fractions, undef is 0';

        # anything else is an error with the driver's message, at the caller, and changes nothing
        my $file = qr/ at \Q${\__FILE__}/;
        my $keep = $int->get;
        for my $case (
            [  1e10,       'outside -2147483648..2147483647' ],
            [ -2147483649, 'outside -2147483648..2147483647' ],
            [ 2**64,       'outside -2147483648..2147483647' ],
            [ $inf,        'not an integer' ],
            [ -$inf,       'not an integer' ],
            [ $NAN,        'not an integer' ],
            [ 'abc',       'not a number' ],
            [ '12abc',     'not a number' ]
            )
        {
            my ($v, $why) = @$case;
            my @got = map { at_caller($_, $file) }
                (dies { $pc->array([ 1, $v ], type => 'int') }, dies { $int->set([ [ 1, $v, 3 ], [ 4, 5, 6 ] ]) },);
            is \@got,
                [
                "PerCUDA: array data: Invalid i32 element [1]: $v ($why)",
                "PerCUDA: set data: Invalid i32 element [0][1]: $v ($why)"
                ],
                "array() and set() refuse $v";
            next if $v eq 'abc' || $v eq '12abc';    # fill has its own message for text
            is [ at_caller(dies { $int->fill($v) }, $file) ], ["PerCUDA: Invalid i32 value: $v ($why)"],
                "fill() refuses $v";
            $result{$engine}{messages}{$v} = \@got;
        }
        is $int->get, $keep, 'nothing changed by the refused values';
        is [ at_caller(dies { $pc->array(type => 'int', dims => [0])->fill(1e10) }, $file) ],
            ['PerCUDA: Invalid i32 value: 10000000000 (outside -2147483648..2147483647)'],
            'also an empty array refuses';
        like dies { $pc->array([ 1, 'x' ], type => 'float') },
            qr/array data: Invalid f32 element \[1\]: x \(not a number\)/,
            'text for a float';

        # runs see contents set in place
        my $r = $pc->kernel(source => \&scale);
        my $u = $pc->array(type => 'float', dims => [ 2, 2 ])->fill(1);
        my $v = $pc->array(type => 'float', dims => [ 2, 2 ]);
        $r->run($u, $v, 3);
        is $v->get, [ [ 3, 3 ], [ 3, 3 ] ], 'run reads a filled array';
        $u->set([ [ 1, 2 ], [ 3, 4 ] ]);
        $r->run($u, $v, 2);
        is $v->get, [ [ 2, 4 ], [ 6, 8 ] ], 'run reads the new contents after set';
        $u->copy_from($v);
        $r->run($u, $v, 0.5);
        is $v->get, [ [ 1, 2 ], [ 3, 4 ] ], 'run reads the contents after copy_from';
        ref_is $u->copy_from($u), $u, 'copying an array onto itself does nothing';

        like dies { $u->set([ [ 1, 2, 3 ] ]) }, qr/set needs an array of dims \[2 2\], not \[1 3\] at \Q${\__FILE__}/,
            'set checks the dims';
        like dies { $u->set(5) },    qr/set needs a nested array or ndarray/,  'set needs an array';
        like dies { $u->fill('x') }, qr/fill needs a number/,                  'fill needs a number';
        like dies { $u->fill([]) },  qr/fill needs a number/,                  'fill needs a number, not a reference';
        like dies { $u->copy_from([]) }, qr/copy_from needs a PerCUDA::Array/, 'copy_from needs a device array';
        like dies { $u->copy_from($pc->array(type => 'int', dims => [ 2, 2 ])) },
            qr/cannot copy a int array to a float array/, 'copy_from checks the type';
        like dies { $u->copy_from($pc->array(type => 'float', dims => [4])) },
            qr/cannot copy an array of dims \[4\] to one of dims \[2 2\]/, 'copy_from checks the dims';

        # synchronize and device
        ok lives { $pc->synchronize; $r->synchronize }, 'synchronize';
        if ($engine eq 'gpu') {
            my $device = $r->device;
            like $device,
                {
                ordinal            => 0,
                name               => qr/\S/,
                compute_capability => qr/\A[0-9]+\.[0-9]+\z/,
                total_memory       => qr/\A[0-9]+\z/,
                free_memory        => qr/\A[0-9]+\z/,
                },
                'device describes the GPU';
            is $pc->device->{name}, $device->{name}, 'the context reports the same device';
        }
        else {
            is $r->device,  undef, 'no device on the perl engine';
            is $pc->device, undef, 'no device for a perl context';
        }
    };
}
is $result{gpu}, $result{perl}, 'set, fill, copy_from and clone give the same values on both engines'
    if gpu_available();

# Empty dimensions and rank 3, against a model written in plain Perl: the
# value after each operation is computed from the type's conversion alone.
my sub convert ($type, $v) {
    return $type eq 'int' ? int($v) : $type eq 'float' ? unpack('f', pack 'f', $v) : $v;
}

# a nested array of the given dimensions; a zero dimension ends the nesting,
# as `get` returns it (the rows below it do not exist)
my sub nested ($dims, $value) {
    my $build;
    $build = sub ($axis, @index) {
        return $value->(@index) if $axis == @$dims;
        return []               if $dims->[$axis] == 0 && $axis < $#$dims;
        return [ map { $build->($axis + 1, @index, $_) } 0 .. $dims->[$axis] - 1 ];
    };
    return $build->(0);
}

for my $engine (both_engines()) {
    subtest "$engine: empty dimensions" => sub {
        my $pc = PerCUDA->context(engine => $engine);
        for my $type (qw(int float double)) {
            for my $dims ([0], [ 0, 3 ], [ 3, 0 ], [ 2, 0, 2 ], [ 0, 0, 0 ]) {
                my $name  = "$type [@$dims]";
                my $empty = nested($dims, sub { 0 });
                my $a     = $pc->array(type => $type, dims => $dims);
                is $a->get,                                                      $empty, "$name: get";
                is $a->fill(2.5)->get,                                           $empty, "$name: fill changes nothing";
                is $a->clone->get,                                               $empty, "$name: clone";
                is $pc->array(type => $type, dims => $dims)->copy_from($a)->get, $empty, "$name: copy_from";
                is [ $a->sum, $a->min, $a->max, $a->argmin, $a->argmax ], [ 0, undef, undef, undef, undef ],
                    "$name: reductions of nothing";
            }
        }
    };

    subtest "$engine: rank 3 against a plain-Perl model" => sub {
        my $pc = PerCUDA->context(engine => $engine);
        for my $dims ([ 2, 3, 4 ], [ 1, 1, 5 ], [ 3, 1, 2 ], [ 4, 5, 1 ]) {
            my $cell = sub (@i) { $i[0] * 100 + $i[1] * 10 + $i[2] + 0.3 };    # all different, not exact in float
            for my $type (qw(int float double)) {
                my $name  = "$type [@$dims]";
                my $input = nested($dims, $cell);
                my $want  = nested($dims, sub (@i) { convert($type, $cell->(@i)) });
                my $a     = $pc->array($input, type => $type);
                is $a->get, $want, "$name: array keeps every element in place";
                my $b = $pc->array(type => $type, dims => $dims)->set($input);
                is $b->get, $want, "$name: set";
                my $clone = $b->clone;
                my $copy  = $pc->array(type => $type, dims => $dims)->copy_from($b);
                is $clone->get,                 $want,                                       "$name: clone";
                is $copy->get,                  $want,                                       "$name: copy_from";
                is $b->fill(-1.5)->get,         nested($dims, sub { convert($type, -1.5) }), "$name: fill";
                is [ $clone->get, $copy->get ], [ $want, $want ], "$name: the clone and the copy do not share elements";

                # a kernel writes the original in place: copies must not see it
                my $source = $pc->array($input, type => $type);
                my $kept   = $source->clone;
                my $copied = $pc->array(type => $type, dims => $dims)->copy_from($source);
                PerCUDA->new(
                    engine    => $engine,
                    precision => $type eq 'double' ? 'double' : 'single',
                    argument  => [ u => $type ],
                    source    => 'my ($i, $j, $k) = thread_index(); $u->[$i][$j][$k] = $u->[$i][$j][$k] + 1;',
                )->run($source);
                is $source->get, nested($dims, sub (@i) { convert($type, convert($type, $cell->(@i)) + 1) }),
                    "$name: a kernel writes in place";
                is [ $kept->get, $copied->get ], [ $want, $want ], "$name: copies are not changed by a kernel";

                # reductions from the model: the values grow along the row-major order
                my $flatten;
                $flatten = sub ($v) {
                    return ref $v ? map { $flatten->($_) } @$v : $v;
                };
                my @flat = $flatten->($want);
                is $a->argmax, [ map { $_ - 1 } @$dims ], "$name: argmax is the last cell";
                is $a->argmin, [ 0, 0, 0 ],               "$name: argmin is the first cell";
                is $a->max,    $flat[-1],                 "$name: max";
                is $a->min,    $flat[0],                  "$name: min";
            }
        }
    };
}

subtest 'mixed engines' => sub {
    skip_all 'no GPU' unless gpu_available();
    my $g = PerCUDA->context(engine => 'gpu')->array(type => 'float', dims => [2]);
    my $p = PerCUDA->context(engine => 'perl')->array(type => 'float', dims => [2]);
    like dies { $g->copy_from($p) }, qr/cannot copy a perl array to a gpu array/, 'copy_from checks the engine';
};

subtest 'devices' => sub {
    my @devices = PerCUDA->devices;
    is scalar(@devices) > 0, gpu_available() ? T() : F(), 'devices lists the GPUs';
    is $devices[0]{ordinal}, 0,                           'with their ordinal' if @devices;
};

subtest 'synchronize as a function' => sub {
    configure(engine => 'perl');
    ok lives { synchronize() },          'synchronize() for the package configuration';
    ok lives { PerCUDA::synchronize() }, 'PerCUDA::synchronize()';
};

subtest 'why there is no GPU' => sub {

    # A CUDA::DriverAPI older than its object API has no device method.
    my $dir = File::Temp->newdir;
    mkdir "$dir/CUDA" or die $!;
    open my $fh, '>', "$dir/CUDA/DriverAPI.pm" or die $!;
    print {$fh} qq{package CUDA::DriverAPI;\nour \$VERSION = "0.01";\nsub new { die }\n1;\n};
    close $fh;
    my $code = q{
        use PerCUDA ();
        print PerCUDA->context->engine, scalar(() = PerCUDA->devices), "\n";
        eval { PerCUDA->context(engine => 'gpu') };
        print $@;
    };
    local $ENV{PERL5OPT};    # a -M module could load CUDA::DriverAPI before the fake one
    open my $pipe, '-|', $^X, "-I$dir", '-Ilib', '-e', $code or die $!;
    my $out = do { local $/; <$pipe> };
    close $pipe;
    like $out, qr/\Aperl0\n/, 'the default engine falls back to perl, and no devices are listed';
    like $out,
        qr/no usable GPU \(device 0\): this CUDA::DriverAPI \(0\.01\) is older than its object API; update it at -e line/,
        'engine => gpu says why';

    like dies { PerCUDA->context(engine => 'gpu', device => 999) },
        qr/no usable GPU \(device 999\): .*CUDA_ERROR_INVALID_DEVICE.* at \Q${\__FILE__}/, 'an invalid device says why'
        if gpu_available();
};

done_testing;
