package Test2::Tools::FastCheck::Size;

use v5.36;

# Ported from src/arbitrary/_internals/helpers/MaxLengthFromMinLength.ts and
# src/arbitrary/_internals/helpers/DepthContext.ts

use Exporter 'import';
use Test2::Tools::FastCheck::Global qw(read_configure_global);
use Test2::Tools::FastCheck::Util qw(INFINITY fail is_number min);

our @EXPORT_OK = qw(
    MAX_LENGTH_UPPER_BOUND
    max_generated_length_from_size depth_bias_from_size relative_size_to_size resolve_size
    get_depth_context_for create_depth_identifier
);

use constant MAX_LENGTH_UPPER_BOUND => 0x7fffffff;
use constant DEFAULT_SIZE           => 'small';

my @ORDERED_SIZE = qw(xsmall small medium large xlarge);
my %SIZE_INDEX   = map { $ORDERED_SIZE[$_] => $_ } 0 .. $#ORDERED_SIZE;

my %RELATIVE_SIZE = (
    '-4' => -4,
    '-3' => -3,
    '-2' => -2,
    '-1' => -1,
    '='  => 0,
    '+1' => 1,
    '+2' => 2,
    '+3' => 3,
    '+4' => 4
);

my %DEPTH_BIAS = (xsmall => 1, small => 0.5, medium => 0.25, large => 0.125, xlarge => 0.0625);

sub _max_length_from_min_length ($min_length, $size) {
    return int(1.1 * $min_length) + 1 if $size eq 'xsmall';
    return 2 * $min_length + 10 if $size eq 'small';
    return 11 * $min_length + 100 if $size eq 'medium';
    return 101 * $min_length + 1000 if $size eq 'large';
    return 1001 * $min_length + 10000 if $size eq 'xlarge';

    fail("Unable to compute lengths based on received size: $size");
}

sub relative_size_to_size ($size, $default_size) {
    my $offset = $RELATIVE_SIZE{$size};
    return $size unless defined $offset;
    fail("Unable to offset size based on the unknown defaulted one: $default_size")
        unless exists $SIZE_INDEX{$default_size};

    my $index = $SIZE_INDEX{$default_size} + $offset;
    $index = 0 if $index < 0;
    $index = $#ORDERED_SIZE if $index > $#ORDERED_SIZE;

    return $ORDERED_SIZE[$index];
}

sub _default_size () { read_configure_global()->{base_size} // DEFAULT_SIZE }

sub _defined_size ($size, $specified_max) {
    return $size if defined $size;
    return 'max'
        if $specified_max && read_configure_global()->{default_size_to_max_when_max_specified};
    return _default_size();
}

sub max_generated_length_from_size ($size, $min_length, $max_length, $specified_max_length) {
    my $defined_size = _defined_size($size, $specified_max_length);
    return $max_length if $defined_size eq 'max';
    my $final_size = relative_size_to_size($defined_size, _default_size());
    return min(_max_length_from_min_length($min_length, $final_size), $max_length);
}

sub depth_bias_from_size ($depth_size_or_size, $specified_max_depth) {
    if (is_number($depth_size_or_size) && !exists $RELATIVE_SIZE{$depth_size_or_size}) {
        return INFINITY if $depth_size_or_size == 0;
        return 1 / $depth_size_or_size;
    }

    my $defined_size = _defined_size($depth_size_or_size, $specified_max_depth);
    return 0 if $defined_size eq 'max';

    my $final_size = relative_size_to_size($defined_size, _default_size());
    return $DEPTH_BIAS{$final_size}
        // fail("Unable to compute depth bias based on received size: $final_size");
}

sub resolve_size ($size) {
    return _default_size() unless defined $size;
    return relative_size_to_size($size, _default_size());
}

# Depth contexts are shared between all the arbitraries using the same identifier
my %depth_context_cache;

sub get_depth_context_for ($context_meta) {
    return { depth => 0 } unless defined $context_meta;
    return $context_meta if ref $context_meta;
    return $depth_context_cache{$context_meta} //= { depth => 0 };
}

sub create_depth_identifier () { return { depth => 0 } }

1;
