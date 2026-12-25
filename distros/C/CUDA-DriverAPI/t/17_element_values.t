use v5.40;
use Test2::V0;

use Math::BigFloat;
use Math::BigInt;
use CUDA::DriverAPI;
use CUDA::DriverAPI::Kernel;
use CUDA::DriverAPI::Memory;

# The value rule of write_array, fill and kernel arguments: integer types take
# only integral values in their range, 64-bit types to the last digit. Every
# value of a table is checked three ways: through write_array's XS conversion,
# through the single-value check fill and kernel arguments use, and against an
# independent reference computed with arbitrary precision arithmetic. Nothing
# here needs a device: arrays are written into a Perl string used as host
# memory (`_write_array(..., host => 1)`).
#
# The seed of the generated cases is fixed; set CUDA_DRIVERAPI_TEST_SEED to
# try another one.

my $SEED = $ENV{CUDA_DRIVERAPI_TEST_SEED} // 20261223;
srand $SEED;
diag "seed $SEED" if $ENV{CUDA_DRIVERAPI_TEST_SEED};

my %FORMAT = (
    i8  => 'c',
    u8  => 'C',
    i16 => 's',
    u16 => 'S',
    i32 => 'l',
    u32 => 'L',
    i64 => 'q',
    u64 => 'Q',
    f32 => 'f',
    f64 => 'd',
);

# The integer types with the bounds as exact decimal strings.
my %BOUNDS = (
    i8  => [ '-128',                 '127' ],
    u8  => [ '0',                    '255' ],
    i16 => [ '-32768',               '32767' ],
    u16 => [ '0',                    '65535' ],
    i32 => [ '-2147483648',          '2147483647' ],
    u32 => [ '0',                    '4294967295' ],
    i64 => [ '-9223372036854775808', '9223372036854775807' ],
    u64 => [ '0',                    '18446744073709551615' ],
);
my @INT_TYPES = qw(i8 u8 i16 u16 i32 u32 i64 u64);

# Writes @$array as $type into a scratch string and returns the stored bytes,
# or the error message (as a plain string).
sub write_bytes ($array, $type, $truncate = undef, $rank = 1, $size = 256) {
    my $scratch = "\0" x $size;
    my $ptr     = unpack 'J', pack 'P', $scratch;
    my @extra   = defined $truncate ? ($truncate) : ();
    my $ok      = eval { CUDA::DriverAPI::_write_array(undef, $ptr, $size, $array, $type, $rank, 0, 1, @extra); 1 };
    return (undef,    $@) unless $ok;
    return ($scratch, undef);
}

# The reference: what storing the exact decimal $exact as $type must do,
# computed with arbitrary precision arithmetic, not with Perl numbers. Returns
# (problem) or (undef, stored value as a decimal string).
sub reference ($type, $exact, $truncate) {
    return 'not a number' unless defined $exact;
    return 'not an integer' if $exact =~ /\A[-+]?(?:inf|nan)/i;
    my $x   = Math::BigFloat->new($exact);
    my $int = $x->copy->bint;
    return 'not an integer' if $x != $int && !$truncate;
    my $n = Math::BigInt->new($int->bstr);
    my ($min, $max) = map { Math::BigInt->new($_) } @{ $BOUNDS{$type} };
    return 'negative'           if $min == 0 && $n < 0;
    return "outside $min..$max" if $n < $min || $n > $max;
    return (undef, $n->bstr);
}

# The value table. [ label, value, exact decimal string or undef for "not a number" ].
my @TABLE;
{
    my $add = sub ($value, $exact, $label = undef) {
        push @TABLE, [ $label // (defined $value ? "'$value'" : 'undef'), $value, $exact ];
    };
    my @numbers = (
        -9223372036854775808, -2147483649, -2147483648, -32769,
        -32768,               -129,        -128,        -2,
        -1,                    0,           1,           2,
         126,                  127,         128,         254,
         255,                  256,         32766,       32767,
         32768,                65535,       65536,      2147483646,
         2147483647,           2147483648,  4294967295, 4294967296,
         9007199254740992,    9223372036854775807,
    );
    $add->($_,                   "$_",                   "number $_") for @numbers;
    $add->(18446744073709551615, '18446744073709551615', 'UV max');
    $add->($_,                   "$_") for qw(
        0 -0 +0 007 -1 +7 -129 255 256 4294967295 4294967296 9007199254740993
        9223372036854775807 9223372036854775808 -9223372036854775808 -9223372036854775809
        18446744073709551615 18446744073709551616 99999999999999999999
    );
    $add->(' 7 ',        '7');
    $add->('+7',         '7');
    $add->(' -7',        '-7');
    $add->("7\n",        '7');
    $add->('1e3',        '1000');
    $add->('1E3',        '1000');
    $add->('1e30',       '1000000000000000019884624838656');
    $add->( 1e3,         '1000',                  'number 1e3');
    $add->( 1e19,        '10000000000000000000',  'number 1e19');
    $add->(-1e19,        '-10000000000000000000', 'number -1e19');
    $add->( 1e20,        '100000000000000000000', 'number 1e20');
    $add->(2**53,        '9007199254740992',      'number 2**53');
    $add->(2**63,        '9223372036854775808',   'number 2**63');
    $add->(-(2**63),     '-9223372036854775808',  'number -2**63');
    $add->(2**64,        '18446744073709551616',  'number 2**64');
    $add->(-(2**64),     '-18446744073709551616', 'number -2**64');
    $add->(2**64 - 2048, '18446744073709549568',  'number 2**64-2048');

    # Fractions: refused, or truncated toward zero.
    $add->($_,    "$_") for qw(0.5 -0.5 3.7 -3.7 255.9 256.1 -128.9 -129.1 127.5 .5 5. -0.0 1.5e0 2.5e-1);
    $add->(3.7,   '3.7',   'number 3.7');
    $add->(-3.7,  '-3.7',  'number -3.7');
    $add->(255.5, '255.5', 'number 255.5');
    $add->(-0.5,  '-0.5',  'number -0.5');

    # Not finite, not numbers.
    my $inf = 9**9**9;
    my $nan = $inf - $inf;
    $add->($_,    $_) for qw(nan NaN inf -inf +inf Infinity -Infinity);
    $add->($inf,  'inf',  'number inf');
    $add->(-$inf, '-inf', 'number -inf');
    $add->($nan,  'nan',  'number nan');
    $add->($_,    undef) for ('abc', '12abc', '', ' ', '0x10', '1_000', '--1', '1e', 'e3', '1 2', "7\n7", 'seven');
}

# What the Perl checks and the XS array conversion must agree on.
subtest 'one value table: _element_problem, _write_array and a reference agree' => sub {
    for my $type (@INT_TYPES) {
        for my $truncate (0, 1) {
            my $bad = 0;
            for my $row (@TABLE) {
                my ($label, $value, $exact) = @$row;
                my ($want_problem, $want_stored) = reference($type, $exact, $truncate);

                my $problem = CUDA::DriverAPI::Memory::_element_problem($type, $value, $truncate);
                my ($bytes, $error) = write_bytes([$value], $type, $truncate);

                my $got_problem;
                $got_problem = $error =~ /\((not a number|not an integer|negative|outside [^)]*)\) at / ? $1 : $error
                    if defined $error;
                my $stored = defined $bytes ? unpack($FORMAT{$type}, $bytes) : undef;
                $stored = "$stored" if defined $stored;
                my $shown = "$value";

                my @bad;
                push @bad, "_element_problem said " . ($problem // 'ok')
                    unless ($problem // '') eq ($want_problem // '');
                push @bad, "_write_array said " . ($got_problem // 'ok')
                    unless ($got_problem // '') eq ($want_problem // '');
                push @bad, "_write_array stored " . ($stored // 'nothing') . ", want " . ($want_stored // 'nothing')
                    if !$want_problem && ($stored // '') ne $want_stored;
                push @bad, "_write_array message was '" . ($error // 'none') . "'"
                    if defined $want_problem
                    && (!defined $error
                    || $error !~ /\AInvalid \Q$type\E element \[0\]: \Q$shown\E \(\Q$want_problem\E\) at /);
                next unless @bad;
                $bad++;
                fail "$type $label truncate=$truncate: want "
                    . ($want_problem // "stores $want_stored") . '; '
                    . join('; ', @bad)
                    if $bad <= 15;
            }
            ok !$bad, "$type, truncate=$truncate: all " . @TABLE . " values agree" if !$bad;
        }
    }
};

subtest 'undef is 0 in arrays and a problem for a single value' => sub {
    for my $type (@INT_TYPES, 'f32', 'f64') {
        my ($bytes, $error) = write_bytes([ undef, 5 ], $type);
        is $error,                                                  undef,          "$type: no error";
        is [ unpack "$FORMAT{$type}2", $bytes ],                    [ 0, 5 ],       "$type: undef stores 0";
        is CUDA::DriverAPI::Memory::_element_problem($type, undef), 'not a number', "$type: _element_problem";
    }
};

subtest 'references are refused for every type' => sub {
    for my $type (@INT_TYPES, 'f32', 'f64') {
        my (undef, $error) = write_bytes([ 1, [1] ], $type);
        like $error, qr/\AElement \[1\] is a reference, not a number/, "$type: array element";
        is CUDA::DriverAPI::Memory::_element_problem($type, \1), 'not a number', "$type: _element_problem";
    }
};

subtest 'generated values against the reference (fixed seed)' => sub {
    my $bad = 0;
    for my $type (@INT_TYPES) {
        my ($min, $max) = map { Math::BigInt->new($_) } @{ $BOUNDS{$type} };
        for my $case (1 .. 150) {

            # A value near a bound, a random integer, or a fraction.
            my $pick = int rand 5;
            my $n =
                  $pick == 4 ? Math::BigInt->new(int(rand 1e6) - 5e5)
                : $pick == 0 ? $min + (int(rand 5) - 2)
                : $pick == 1 ? $max + (int(rand 5) - 2)
                :   Math::BigInt->new(int(rand 2**31)) * (int(rand 2**33)) - Math::BigInt->new(int rand 2**40);
            my $exact    = $n->bstr;
            my $truncate = int rand 2;
            if ($pick == 4) {
                $exact = "$exact." . (1 + int rand 9);
                $exact = '-' . $exact if $exact =~ /\A-?0\./ && rand() < 0.5;
            }
            my ($want_problem, $want_stored) = reference($type, $exact, $truncate);
            my ($bytes, $error)              = write_bytes([$exact], $type, $truncate);
            my $problem = CUDA::DriverAPI::Memory::_element_problem($type, $exact, $truncate);
            my $stored  = defined $bytes ? '' . unpack($FORMAT{$type}, $bytes) : undef;
            my $got =
                defined $error
                ? ($error =~ /\((not a number|not an integer|negative|outside [^)]*)\) at / ? $1 : $error)
                : "ok $stored";
            my $want = $want_problem // "ok $want_stored";
            my $elem = $problem      // "ok $stored";
            next if $got eq $want && ($problem // 'ok') eq ($want_problem // 'ok');
            $bad++;
            fail "seed $SEED: $type '$exact' truncate=$truncate: want $want, array $got, element $elem" if $bad <= 10;
        }
    }
    ok !$bad, 'generated cases agree';
};

subtest 'floats take every number and refuse text, like fill and kernel arguments' => sub {
    for my $type (qw(f32 f64)) {
        for my $row (@TABLE) {
            my ($label, $value, $exact) = @$row;
            my $want = defined $exact ? undef : 'not a number';
            is CUDA::DriverAPI::Memory::_element_problem($type, $value), $want, "$type $label: the single value check";
            my (undef, $error) = write_bytes([$value], $type);
            my $got = defined $error && $error =~ /\((not a number)\) at / ? $1 : $error;
            is $got, $want, "$type $label: write_array";
            my $packed = eval { CUDA::DriverAPI::Memory::_pack_element($type, $value) };
            is defined $packed ? 'packed' : 'refused', defined $want ? 'refused' : 'packed', "$type $label: fill";
        }
    }
};

subtest 'integer types refuse text instead of warning' => sub {
    my @warnings;
    local $SIG{__WARN__} = sub { push @warnings, @_ };
    for my $type (@INT_TYPES) {
        my (undef, $error) = write_bytes([ 'abc', 2 ], $type);
        like $error, qr/\AInvalid \Q$type\E element \[0\]: abc \(not a number\) at /, "$type refuses text";
    }
    is \@warnings, [], 'without a warning';
};

subtest 'a croak leaves the target untouched' => sub {
    for my $type (@INT_TYPES) {
        for my $truncate (0, 1) {
            my $scratch = "\x55" x 64;
            my $ptr     = unpack 'J', pack 'P', $scratch;
            my $rows    = [ [ 1, 2 ], [ 3, 4 ], [ 5, 'x' ] ];
            ok !eval { CUDA::DriverAPI::_write_array(undef, $ptr, 64, $rows, $type, 2, 0, 1, $truncate); 1 },
                "$type truncate=$truncate: croaks at row 2";
            like $@, qr/\AInvalid \Q$type\E element \[2\]\[1\]: x /, "$type: names the index";
            is $scratch, "\x55" x 64, "$type: the target is unchanged";
        }
    }
};

subtest 'truncate cuts toward zero and only for write_array' => sub {
    my ($bytes, $error) = write_bytes([ 3.7, -3.7, '3.7', '-3.7', 0.9, -0.9, 255.9 ], 'i16', 1);
    is $error,                  undef,                       'no error';
    is [ unpack 's7', $bytes ], [ 3, -3, 3, -3, 0, 0, 255 ], 'toward zero, not floor';
    ($bytes, $error) = write_bytes([ 255.9, 256.1 ], 'u8', 1);
    like $error, qr/\AInvalid u8 element \[1\]: 256\.1 \(outside 0\.\.255\) at /, 'the truncated value must fit';
    ($bytes, $error) = write_bytes([ -0.5, 0.5 ], 'u8', 1);
    is $error, undef, 'a fraction between -1 and 0 is 0 for an unsigned type';
    ($bytes, $error) = write_bytes([-1.5], 'u8', 1);
    like $error, qr/\(negative\)/, 'but -1.5 is -1';

    for my $bad ('nan', 'inf', '-inf', 'abc') {
        (undef, $error) = write_bytes([$bad], 'i32', 1);
        like $error, qr/\AInvalid i32 element \[0\]: \Q$bad\E \((?:not an integer|not a number)\) at /,
            "$bad is still refused";
    }

    # Floats are unchanged by it, and the single-value check follows it.
    my ($f) = write_bytes([ 3.7, -3.7 ], 'f64', 1);
    is [ unpack 'd2', $f ],                                      [ 3.7, -3.7 ],    'f64 keeps fractions';
    is CUDA::DriverAPI::Memory::_element_problem('i32', 3.7),    'not an integer', 'a single value: refused';
    is CUDA::DriverAPI::Memory::_element_problem('i32', 3.7, 1), undef,            'with truncate: taken';
};

subtest 'the same rule for fill and kernel arguments' => sub {
    for my $type (@INT_TYPES) {
        my ($min, $max) = map { Math::BigInt->new($_) } @{ $BOUNDS{$type} };
        for my $n ($min - 1, $min, $max, $max + 1) {
            my $exact          = $n->bstr;
            my ($want_problem) = reference($type, $exact, 0);
            my $problem        = CUDA::DriverAPI::Memory::_element_problem($type, $exact);
            is $problem, $want_problem, "$type $exact: the check";
            my $packed = eval { CUDA::DriverAPI::Memory::_pack_element($type, $exact) };
            is defined $packed ? 'packed' : 'refused', defined $want_problem ? 'refused' : 'packed',
                "$type $exact: fill";
            my $arg = eval { CUDA::DriverAPI::Kernel::_pack_value(undef, 'k', 0, $type, $exact) };
            is defined $arg ? 'packed' : 'refused', defined $want_problem ? 'refused' : 'packed',
                "$type $exact: kernel argument";
            is $packed, $arg, "$type $exact: the same bytes" if defined $packed;
        }
    }
    like dies { CUDA::DriverAPI::Memory::_pack_element(i64 => '9223372036854775808') },
        qr/\(outside -9223372036854775808\.\.9223372036854775807\)/, 'i64 max+1';
    like dies { CUDA::DriverAPI::Memory::_pack_element(u64 => '18446744073709551616') },
        qr/\(outside 0\.\.18446744073709551615\)/, 'u64 max+1';
    like dies { CUDA::DriverAPI::Kernel::_pack_value(undef, 'k', 2, i64 => 1e19) },
        qr/\(outside -9223372036854775808\.\.9223372036854775807\)/, 'i64 beyond';
    like dies { CUDA::DriverAPI::Kernel::_pack_value(undef, 'k', 2, ptr => '18446744073709551616') },
        qr/\AArgument 2 of k must be a buffer or a device pointer at /, 'ptr beyond 64 bits';
};

done_testing;
