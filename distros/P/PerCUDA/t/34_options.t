use v5.40;
use Test2::V0;
use lib 't/lib';
use PerCUDATest;
use File::Temp ();
use PerCUDA    ();

# Every option is checked, with a PerCUDA: message and no warning, where it
# is given: PerCUDA->new, PerCUDA->context, configure and the :GPU attribute.

sub k ($in, $out) { my $i = thread_index(); $out->[$i] = $in->[$i] + 1 }

my @warnings;
$SIG{__WARN__} = sub { push @warnings, @_ };

# [ option, value, qr/message/ ]: each is refused with the message
my @bad = (
    [ argument => {},                         qr/'argument' must be an array reference/ ],
    [ argument => 'x',                        qr/'argument' must be an array reference/ ],
    [ argument => ['in'],                     qr/'argument' must be an array reference/ ],
    [ argument => [ undef, undef ],           qr/'argument' names must be non-empty strings, not undef/ ],
    [ argument => [ [] => 'int' ],            qr/'argument' names must be non-empty strings/ ],
    [ argument => [ n => 'int', n => 'int' ], qr/argument 'n' is given twice/ ],
    [ argument => [ in => [] ],               qr/argument 'in' has unknown type ARRAY/ ],
    [ argument => [ in => 'long' ],           qr/argument 'in' has unknown type 'long'/ ],
    [ size     => {},                         qr/size must be an argument name or an array reference of 1 to 3 sizes/ ],
    [ size     => [],                         qr/size must be an argument name or an array/ ],
    [ size     => [undef],                    qr/size must be an argument name or an array/ ],
    [ size     => [ [] ],                     qr/size must be an argument name or an array/ ],
    [ size     => [ 1, 2, 3, 4 ],             qr/size must be an argument name or an array/ ],
    [ size     => sub { 1 },                  qr/size must be an argument name or an array/ ],
    [ size     => '',                         qr/size must be an argument name or an array/ ],
    [ returns  => {},                         qr/returns must be an argument name or an array reference of names/ ],
    [ returns  => [ [] ],                     qr/returns must be an argument name/ ],
    [ returns  => [undef],                    qr/returns must be an argument name/ ],
    [ returns  => sub { 1 },                  qr/returns must be an argument name/ ],
    [ constant => 'x',                        qr/'constant' must be a hash reference/ ],
    [ constant => [],                         qr/'constant' must be a hash reference/ ],
    [ precision      => 'double ',            qr/precision must be 'single' or 'double', not 'double '/ ],
    [ precision      => [],                   qr/precision must be 'single' or 'double', not ARRAY/ ],
    [ mode           => 'slow',               qr/mode must be 'fast', 'compat' or 'exact', not 'slow'/ ],
    [ mode           => [],                   qr/mode must be/ ],
    [ engine         => 'cuda',               qr/engine must be 'gpu' or 'perl', not 'cuda'/ ],
    [ engine         => '',                   qr/engine must be 'gpu' or 'perl', not ''/ ],
    [ engine         => {},                   qr/engine must be 'gpu' or 'perl', not HASH/ ],
    [ check          => [],                   qr/check must be true or false, not ARRAY/ ],
    [ perl_processes => 0,                    qr/perl_processes must be a positive integer or 'max', not '0'/ ],
    [ perl_processes => 1.5,                  qr/perl_processes must be a positive integer/ ],
    [ perl_processes => 'Max',                qr/perl_processes must be a positive integer/ ],
    [ perl_processes => [],                   qr/perl_processes must be a positive integer/ ],
    [ cache_dir      => [],                   qr/cache_dir must be a directory name, not ARRAY/ ],
    [ cache_dir      => {},                   qr/cache_dir must be a directory name, not HASH/ ],
    [ device         => 'abc',                qr/device must be a CUDA device ordinal.*not 'abc'/ ],
    [ device         => -1,                   qr/device must be a CUDA device ordinal.*not '-1'/ ],
    [ device         => 0.5,                  qr/device must be a CUDA device ordinal.*not '0.5'/ ],
    [ device         => '',                   qr/device must be a CUDA device ordinal/ ],
    [ device         => [],                   qr/device must be a CUDA device ordinal.*not ARRAY/ ],
);

subtest 'PerCUDA->new' => sub {
    for my $case (@bad) {
        my ($option, $value, $message) = @$case;
        my $shown = ref $value ? ref $value : "'$value'";
        like dies { PerCUDA->new(source => \&k, engine => 'perl', $option => $value) }, qr/\APerCUDA: .*$message/s,
            "$option => $shown"
            if $option ne 'engine';
        like dies { PerCUDA->new(source => \&k, $option => $value) }, qr/\APerCUDA: .*$message/s,
            "$option => $shown (engine not given)"
            if $option eq 'engine';
    }
    is \@warnings, [], 'no warning';
};

like dies { PerCUDA->new(source => 'my $i = thread_index();', argument => [], _context => 1) },
    qr/_context is internal/, 'a bad _context is refused with a clear message';

subtest 'PerCUDA->context and configure' => sub {
    for my $case (@bad) {
        my ($option, $value, $message) = @$case;
        next if $option =~ /\A(?:argument|size|returns)\z/;    # per kernel: configure refuses them anyway
        my $shown  = ref $value ? ref $value : "'$value'";
        my %option = (engine => 'perl', $option => $value);
        like dies { PerCUDA->context(%option) },     qr/\APerCUDA: .*$message/s, "context: $option => $shown";
        like dies { PerCUDA::configure(%option) },   qr/\APerCUDA: .*$message/s, "configure: $option => $shown";
        like dies { PerCUDA::configure({%option}) }, qr/\APerCUDA: .*$message/s, "configure({}): $option => $shown";
    }
    is \@warnings, [], 'no warning';
};

subtest 'unknown and removed options' => sub {
    like dies { PerCUDA->new(source => \&k, perl_proceses => 2) },
        qr/\APerCUDA: unknown option 'perl_proceses' \(valid options: argument, cache_dir, check, constant, device, engine, mode, perl_processes, precision, returns, size, source\)/,
        'new lists the valid options';
    like dies { PerCUDA->new(source => \&k, perl_proceses => 2, zzz => 1) }, qr/unknown option 'perl_proceses'/,
        'the first unknown one (sorted) is named';
    like dies { PerCUDA->context(perl_proceses => 2) }, qr/unknown option 'perl_proceses' \(valid options: argument,/,
        'context';
    like dies { PerCUDA::configure(perl_proceses => 2) },   qr/unknown option 'perl_proceses'/, 'configure';
    like dies { PerCUDA::configure(source        => \&k) }, qr/configure cannot set 'source'/,  'configure and source';

    # removed options keep their own message, and come first
    like dies { PerCUDA->new(source => \&k, zzz => 1, perl_jobs => 2) }, qr/perl_jobs is now called perl_processes/,
        'a removed option before an unknown one (new)';
    like dies { PerCUDA->context(zzz => 1, retval => 'x') }, qr/retval is now called returns/, 'removed (context)';
    like dies { PerCUDA->new(source => \&k, dim => 2) },     qr/dim is not an option/,         'removed: dim';

    # undef is "not given"
    my $r = PerCUDA->new(
        source => \&k,
        engine => 'perl',
        map { $_ => undef }
            qw(size returns precision mode check
            perl_processes cache_dir device constant argument)
    );
    is $r->run([ 1, 2 ], []), [ 2, 3 ], 'undefined options are ignored';
    is \@warnings,            [],       'no warning';
};

subtest 'PERCUDA_ENGINE' => sub {
    for my $bad ('bogus', 'GPU', 'perl ', 'cuda') {
        local $ENV{PERCUDA_ENGINE} = $bad;
        like dies { PerCUDA->new(source => \&k) },
            qr/\APerCUDA: the environment variable PERCUDA_ENGINE must be 'gpu' or 'perl', not '\Q$bad\E'/,
            "new: '$bad'";
        like dies { PerCUDA->context }, qr/PERCUDA_ENGINE must be/, "context: '$bad'";
        is(PerCUDA->new(source => \&k, engine => 'perl')->engine, 'perl', "an explicit engine ignores '$bad'");
    }
    {
        local $ENV{PERCUDA_ENGINE} = 'perl';
        is(PerCUDA->new(source => \&k)->engine, 'perl', 'perl');
    }
    {
        local $ENV{PERCUDA_ENGINE} = '';
        ok(PerCUDA->new(source => \&k), 'empty: automatic');
    }
};

# a kernel file compiled with the given declaration: the error, if any
my $dir = File::Temp->newdir;
my $n   = 0;

sub compile_error ($declaration) {
    my $file = "$dir/kernel" . ++$n . '.pl';
    open my $fh, '>', $file or die $!;
    print {$fh} "package Tmp$n;\nuse v5.40;\nuse PerCUDA;\n$declaration\n1;\n";
    close $fh;
    local $@;
    my $ok = do {
        local $SIG{__WARN__} = sub { };
        do "$file";
    };
    return $ok ? undef : $@;
}

subtest ':GPU attribute, checked when it is compiled' => sub {
    is compile_error(
        'sub ok :GPU({ size => [ "n" ], perl_processes => 2 }) ($n, $out) { my $i = thread_index(); $out->[$i] = $i }'),
        undef, 'valid options compile';
    my %bad_attribute = (
        q{{ precision => 'half' }}          => qr/precision must be 'single' or 'double', not 'half'/,
        q{{ perl_processes => 0 }}          => qr/perl_processes must be a positive integer/,
        q{{ mode => 'slow' }}               => qr/mode must be/,
        q{{ engine => 'cuda' }}             => qr/engine must be/,
        q{{ device => 'abc' }}              => qr/device must be a CUDA device ordinal/,
        q{{ cache_dir => [] }}              => qr/cache_dir must be a directory name/,
        q{{ size => 'zz' }}                 => qr/size 'zz' is not an argument of sub bad/,
        q{{ size => [ 'in', 'zz' ] }}       => qr/size 'zz' is not an argument of sub bad/,
        q{{ returns => 'zz' }}              => qr/'zz' in returns is not an argument of sub bad/,
        q{{ returns => ['zz'] }}            => qr/'zz' in returns is not an argument of sub bad/,
        q{{ argument => [ zz => 'int' ] }}  => qr/argument 'zz' is not a parameter of sub bad/,
        q{{ argument => [ in => 'long' ] }} => qr/argument 'in' has unknown type 'long'/,
        q{{ argument => {} }}               => qr/'argument' must be an array reference/,
        q{{ size => {} }}                   => qr/size must be an argument name/,
        q{{ perl_proceses => 2 }}           => qr/unknown :GPU option 'perl_proceses' \(valid options: argument,/,
    );
    for my $options (sort keys %bad_attribute) {
        my $error = compile_error(
            "sub bad :GPU($options) (\$in, \$out) { my \$i = thread_index(); \$out->[\$i] = \$in->[\$i] }");
        like $error, qr/\APerCUDA: .*$bad_attribute{$options}/s, $options;
    }
    is \@warnings, [], 'no warning';
};

subtest 'device and engine selection' => sub {
    my $count = 0;
    no warnings 'redefine';
    local *PerCUDA::_cuda_device_count = sub { $count };

    # CUDA is not usable at all: automatic selection falls back to perl
    $count = 0;
    for my $device (undef, 0, 7) {
        my %device = defined $device ? (device => $device) : ();
        is(
            PerCUDA->new(source => \&k, %device)->engine,
            gpu_available() && !defined $device ? 'gpu' : 'perl',
            'no CUDA at all: device ' . ($device // 'not given')
        ) if !gpu_available() || !defined $device;
    }
    is(PerCUDA->context(device => 7)->engine, 'perl', 'context: a device without CUDA falls back') if !gpu_available();

    # CUDA works but there is no such device: an error, even in automatic mode
    $count = 1;
    like dies { PerCUDA->new(source => \&k, device => 7) }, qr/\APerCUDA: no usable GPU \(device 7\)/,
        'a missing device is an error';
    like dies { PerCUDA->context(device => 7) },   qr/no usable GPU \(device 7\)/, 'also for a context';
    like dies { PerCUDA::configure(device => 7) }, qr/no usable GPU \(device 7\)/, 'and configure';
    like dies { PerCUDA->new(source => \&k, device => 7, engine => 'gpu') }, qr/no usable GPU \(device 7\)/,
        'engine gpu';
    is(PerCUDA->new(source => \&k, device => 7, engine => 'perl')->engine, 'perl', 'engine perl ignores the device');
    $count = 0;
    like dies { PerCUDA->new(source => \&k, device => 7, engine => 'gpu') }, qr/no usable GPU \(device 7\)/,
        'engine gpu without CUDA still fails';

    SKIP: {
        skip 'no GPU', 2 unless gpu_available();
        $count = 1;
        is(PerCUDA->new(source => \&k, device => 0)->engine, 'gpu', 'device 0 is used');
        like dies { PerCUDA->new(source => \&k, device => 99) }, qr/no usable GPU \(device 99\)/, 'device 99';
    }
};

subtest 'array' => sub {
    for my $engine (both_engines()) {
        my $r = PerCUDA->context(engine => $engine);
        like dies { $r->array([1], foo => 1) }, qr/\APerCUDA: unknown array option 'foo' \(valid options: dims, type\)/,
            "$engine: unknown key";
        like dies { $r->array(dims => [2], foo => 1) }, qr/unknown array option 'foo'/, "$engine: unknown key, no data";
        like dies { $r->array([ 1, 2, 3, 4 ], dims => [ 2, 2 ]) },
            qr/array dims \[2, 2\] do not match the shape of the data \[4\]/, "$engine: dims differ from the data";
        like dies { $r->array([ [ 1, 2 ], [ 3, 4 ] ], dims => [4]) }, qr/do not match the shape of the data \[2, 2\]/,
            "$engine: dims differ (2D)";
        like dies { $r->array([ 1, 2 ], dims => 2) }, qr/array dims \[2\] do not match/, "$engine: dims not a list";
        like dies { $r->array([1], 'type') }, qr/array takes optional data, then name => value pairs/,
            "$engine: odd options after the data";
        is $r->array([ 1, 2, 3 ], dims => [3])->get, [ 1, 2, 3 ], "$engine: matching dims";
        is $r->array([ [ 1, 2 ], [ 3, 4 ] ], dims => [ 2, 2 ], type => 'int')->get, [ [ 1, 2 ], [ 3, 4 ] ],
            "$engine: matching dims, 2D";
        is $r->array(dims           => [2])->get,   [ 0, 0 ], "$engine: dims alone";
        is $r->array([ 5, 6 ], type => 'int')->get, [ 5, 6 ], "$engine: type alone";
    }
    is \@warnings, [], 'no warning';
};

done_testing;
