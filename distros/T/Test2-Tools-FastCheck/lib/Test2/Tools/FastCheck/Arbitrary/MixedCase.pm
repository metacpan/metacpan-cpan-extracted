package Test2::Tools::FastCheck::Arbitrary::MixedCase;

use v5.36;

# Ported from src/arbitrary/_internals/MixedCaseArbitrary.ts, src/arbitrary/mixedCase.ts and
# src/arbitrary/_internals/helpers/ToggleFlags.ts
#
# The characters to be toggled are described by the bits of an integer. The lowest
# bit corresponds to the last character that can be toggled.

use parent 'Test2::Tools::FastCheck::Arbitrary';
use Exporter ();
use Math::BigInt;
use Test2::Tools::FastCheck::Arbitrary::BigInt qw(big_int int64);
use Test2::Tools::FastCheck::Stream;
use Test2::Tools::FastCheck::Util qw(is_string min parse_options);
use Test2::Tools::FastCheck::Value;

our @EXPORT_OK = qw(mixed_case);

BEGIN {
    *import = \&Exporter::import
}

use constant {
    Value  => 'Test2::Tools::FastCheck::Value',
    Stream => 'Test2::Tools::FastCheck::Stream'
};

sub _default_toggle_case ($char) {
    my $upper = uc $char;
    return $upper ne $char ? $upper : lc $char;
}

sub mixed_case ($string_arb, @args) {
    my $c = parse_options('fc->mixed_case', [ qw(toggle_case untoggle_all) ], \@args);

    return bless {
        string_arb   => $string_arb,
        toggle_case  => $c->{toggle_case} // \&_default_toggle_case,
        untoggle_all => $c->{untoggle_all},
    }, __PACKAGE__;
}

# Lists of bits are easier to handle than big integers. Lowest bit first.
sub _to_bits ($flags, $size) {
    return map { ($flags >> $_) & 1 } 0 .. $size - 1 unless ref $flags;
    my @bits = split //, scalar reverse substr $flags->as_bin, 2;
    return map { $bits[$_] // 0 } 0 .. $size - 1;
}

sub _from_bits (@bits) {
    no warnings 'portable';
    my $binary = '0b' . join('', reverse @bits) . (@bits ? '' : '0');
    return @bits <= 62 ? oct $binary : Math::BigInt->new($binary);
}

sub _flags_arb ($size) {
    $size <= 62 ? int64(0, (1 << $size) - 1) : big_int(0, Math::BigInt->new(2)->bpow($size) - 1);
}

sub _toggle_positions ($self, $chars) {
    return grep { $self->{toggle_case}->($chars->[$_]) ne $chars->[$_] } reverse 0 .. $#$chars;
}

sub _apply ($self, $string, $flags) {
    my @chars     = split //, $string;
    my @positions = $self->_toggle_positions(\@chars);
    my @bits      = _to_bits($flags, scalar @positions);

    for my $index (0 .. $#positions) {
        $_ = $self->{toggle_case}->($_) for $bits[$index] ? $chars[ $positions[$index] ] : ();
    }

    return join '', @chars;
}

sub _build_value ($self, $raw_string, $raw_string_context, $flags, $num_flags, $flags_context) {
    return Value->new(
        $self->_apply($raw_string, $flags),
        {
            raw_string         => $raw_string,
            raw_string_context => $raw_string_context,
            flags              => $flags,
            num_flags          => $num_flags,
            flags_context      => $flags_context,
        }
    );
}

sub generate ($self, $mrng, $bias_factor) {
    my $raw       = $self->{string_arb}->generate($mrng, $bias_factor);
    my $num_flags = $self->_toggle_positions([ split //, $raw->value ]);
    my $flags     = _flags_arb($num_flags)->generate($mrng, undef);

    return $self->_build_value(
        $raw->value,
        $raw->context,
        $flags->value,
        $num_flags,
        $flags->context
    );
}

sub can_shrink_without_context ($self, $value) {
    return !!0 unless is_string($value);
    $value = $self->{untoggle_all}->($value) if $self->{untoggle_all};
    return $self->{string_arb}->can_shrink_without_context($value);
}

sub _context_for ($self, $value) {
    my $raw_string = $self->{untoggle_all} ? $self->{untoggle_all}->($value) : $value;
    my @raw_chars  = split //, $raw_string;
    my @chars      = split //, $value;
    my @positions  = $self->_toggle_positions(\@raw_chars);
    my @bits       = map { $raw_chars[$_] ne ($chars[$_] // '') ? 1 : 0 } @positions;

    return { raw_string => $raw_string, flags => _from_bits(@bits), num_flags => scalar @bits };
}

# Preserves the lowest bits, and as many toggled characters as possible
sub _next_flags ($flags, $num_flags, $next_size) {
    my @bits        = _to_bits($flags, $num_flags);
    my $num_missing = grep { $_ } @bits[ $next_size .. $#bits ];
    my @next        = map { $bits[$_] // 0 } 0 .. $next_size - 1;

    for my $bit (@next) {
        last if $num_missing == 0;
        next if $bit;
        $bit = 1;
        --$num_missing;
    }

    return _from_bits(@next);
}

sub shrink ($self, $value, $context) {
    $context //= $self->_context_for($value);
    my ($raw_string, $raw_string_context, $flags, $num_flags) =
        @$context{ qw(raw_string raw_string_context flags num_flags) };

    my $by_string = $self->{string_arb}->shrink($raw_string, $raw_string_context)->map(sub ($raw) {
        my $next_size = $self->_toggle_positions([ split //, $raw->value ]);

        return $self->_build_value(
            $raw->value,
            $raw->context,
            _next_flags($flags, $num_flags, $next_size),
            $next_size,
            undef
        );
    });

    my $by_flags = Stream->lazy(sub {
        _flags_arb($num_flags)->shrink($flags, $context->{flags_context})->map(sub ($v) {
            return $self->_build_value(
                $raw_string,
                $raw_string_context,
                $v->value,
                $num_flags,
                $v->context
            );
        });
    });

    return Stream->join_all($by_string, $by_flags);
}

1;
