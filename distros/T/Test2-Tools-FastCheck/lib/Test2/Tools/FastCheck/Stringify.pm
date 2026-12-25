package Test2::Tools::FastCheck::Stringify;

use v5.36;

# Ported from src/utils/stringify.ts and src/utils/hash.ts
#
# Outputs Perl code instead of JavaScript code, so that a counterexample can be
# copied and pasted. The output only contains printable ASCII characters.

use Exporter 'import';
use Hash::Util::FieldHash qw(fieldhash);
use overload ();
use Scalar::Util qw(blessed refaddr reftype);
use Test2::Tools::FastCheck::Awaitable qw(outcome_of);
use Test2::Tools::FastCheck::Util qw(INFINITY is_big_int is_boolean is_neg_zero is_number);

our @EXPORT_OK =
    qw(stringify stringify_number stringify_string hash has_to_string_method set_to_string_method);

# A value can tell how it has to be printed:
# - objects implement a method called FC_TO_STRING,
# - for references that cannot have methods, the stringifier gets recorded here.
fieldhash my %stringifier_of;

sub set_to_string_method ($ref, $stringifier) {
    $stringifier_of{$ref} = $stringifier;
    return $ref;
}

sub has_to_string_method ($v) {
    return !!0 unless ref $v;
    return !!(exists $stringifier_of{$v} || blessed($v) && $v->can('FC_TO_STRING'));
}

# The shortest representation leading back to the same double
sub shortest_number ($n) {
    my $s = "$n";
    return $s if $s == $n;

    for my $precision (16, 17) {
        $s = sprintf "%.${precision}g", $n;
        last if $s == $n;
    }

    return $s;
}

sub stringify_number ($n) {
    return '-0.0' if is_neg_zero($n);
    return '9**9**9' if $n == INFINITY;
    return '-9**9**9' if $n == -INFINITY;
    return '9**9**9/9**9**9' if $n != $n;

    return shortest_number($n);
}

my %ESCAPES = (
    "\n" => '\n',
    "\r" => '\r',
    "\t" => '\t',
    "\f" => '\f',
    "\0" => '\0',
    '"'  => '\"',
    '\\' => '\\\\',
    '$'  => '\$',
    '@'  => '\@'
);

sub stringify_string ($s) {
    # \0 followed by a digit would be read as another octal escape
    $s =~ s{([^\x20-\x7e]|["\\\$\@])(?=([0-9])?)}{
        $ESCAPES{$1} && !($1 eq "\0" && defined $2) ? $ESCAPES{$1} : sprintf '\x{%x}', ord $1
    }ge;

    return qq{"$s"};
}

sub stringify ($value) { _stringify($value, {}) }

sub _stringify ($value, $parents) {
    return 'undef' unless defined $value;

    if (!ref $value) {
        return $value ? '!!1' : '!!0' if is_boolean($value);
        return is_number($value) ? stringify_number($value) : stringify_string($value);
    }

    my $address = refaddr $value;
    return '[cyclic]' if $parents->{$address};

    my %current = (%$parents, $address => 1);

    if (my $stringifier = $stringifier_of{$value}) {
        my $string;
        local $@;
        return $string if eval {
            $string = $stringifier->();
            1;
        };
    }

    if (defined(my $class = blessed $value)) {
        if ($value->can('FC_TO_STRING')) {
            my $string;
            local $@;
            return $string if eval {
                $string = $value->FC_TO_STRING;
                1;
            };
        }

        return "Math::BigInt->new(\"" . $value->bstr . '")' if is_big_int($value);
        return 'qr' . _delimited("$value") if $class eq 'Regexp';
        return "Time::Piece::gmtime(" . $value->epoch . ')' if $value->isa('Time::Piece');
        return _stringify_awaitable($value, \%current) if $value->can('AWAIT_IS_READY');

        if (overload::Method($value, '""')) {
            my $string;
            local $@;
            return $string if eval {
                $string = "$value";
                1;
            };
        }

        return
            'bless('
            . _stringify_unblessed($value, \%current) . ', '
            . stringify_string($class) . ')';
    }

    return _stringify_unblessed($value, \%current);
}

# Their fields would lead to the whole event loop
sub _stringify_awaitable ($value, $parents) {
    my ($status, @values) = @{ outcome_of($value) // return ref($value) . '->new' };

    return
        ref($value)
        . ($status eq 'done' ? '->AWAIT_NEW_DONE(' : '->AWAIT_NEW_FAIL(')
        . join(',', map { _stringify($_, $parents) } @values) . ')';
}

sub _delimited ($s) { $s =~ m{/} ? "{$s}" : "/$s/" }

sub _stringify_unblessed ($value, $parents) {
    my $type = reftype $value;

    if ($type eq 'ARRAY') {
        return '[' . join(',', map { _stringify($_, $parents) } @$value) . ']'
            unless @$value >= 50 && grep { !exists $value->[$_] } 0 .. $#$value;

        # Do not flood the output with the holes of large sparse arrays
        my @items =
            map { exists $value->[$_] ? "\$a[$_]=" . _stringify($value->[$_], $parents) : () }
            0 .. $#$value;

        return 'do { my @a; $#a=' . $#$value . ';' . join('', map { "$_;" } @items) . '\@a }';
    }

    if ($type eq 'HASH') {
        return '{' . join(
            ',',
            map { stringify_string($_) . '=>' . _stringify($value->{$_}, $parents) }
                sort keys %$value
        ) . '}';
    }

    return 'sub { "DUMMY" }' if $type eq 'CODE';
    return '\\' . _stringify($$value, $parents) if $type eq 'SCALAR' || $type eq 'REF';

    return "$value";
}

# CRC-32 like hash of a string, in [0, 2**32[. Not the standard one: the original
# shifts signed integers. Same results as fc.hash for the same strings.
my @crc32_table;

sub _build_crc32_table () {
    @crc32_table = (0) x 256;
    my $c = 0xedb88320;

    for (my $i = 128; $i != 0; $i >>= 1) {
        for (my $j = 0; $j < 256; $j += $i << 1) {
            $crc32_table[ $i + $j ] = $c ^ $crc32_table[$j];
        }

        $c = $c & 1 ? 0xedb88320 ^ ($c >> 1) : $c >> 1;
    }
}

sub hash ($repr) {
    _build_crc32_table() unless @crc32_table;
    my $bytes = $repr;
    $bytes =~ s/[\x{d800}-\x{dfff}]/\x{fffd}/g;
    utf8::encode($bytes);

    my $crc = 0xffffffff;

    for my $c (unpack 'C*', $bytes) {
        my $shifted = $crc >> 8;
        $shifted |= 0xff000000 if $crc & 0x80000000;    # arithmetic shift
        $crc      = $crc32_table[ ($crc & 0xff) ^ $c ] ^ $shifted;
    }

    return $crc ^ 0x80000000;
}

1;
