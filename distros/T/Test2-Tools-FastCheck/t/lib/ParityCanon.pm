package ParityCanon;

use v5.36;

# One-to-one with author/parity/canon.mjs: the same value leads to the same string in both languages

use Exporter 'import';
use Scalar::Util qw(refaddr);
use Test2::Tools::FastCheck::Stringify qw(hash);
use Test2::Tools::FastCheck::Util
    qw(MAX_SAFE_INTEGER is_big_int is_boolean is_integer is_nan is_neg_zero is_number);

our @EXPORT = qw(canon shorten);

sub _escape ($text) { $text =~ s/([^\x20-\x7e]|["\\])/sprintf '\\{%x}', ord $1/ger }

sub canon ($value, @parents) {
    return 'u' unless defined $value;
    return $value ? 'T' : 'F' if is_boolean($value);
    return 'i' . $value->bstr if is_big_int($value);

    if (is_number($value)) {
        return 'nNaN' if is_nan($value);
        return sprintf '%d', $value
            if is_integer($value) && abs($value) <= MAX_SAFE_INTEGER && !is_neg_zero($value);
        return 'n' . unpack 'H*', pack 'd>', $value;
    }

    return '"' . _escape($value) . '"' unless ref $value;

    for my $distance (1 .. @parents) {
        return "^$distance" if refaddr($parents[-$distance]) == refaddr($value);
    }

    push @parents, $value;

    return
        '['
        . join(',', map { exists $value->[$_] ? canon($value->[$_], @parents) : '_' } 0 .. $#$value)
        . ']'
        if ref $value eq 'ARRAY';

    return 'd' . $value->epoch if ref $value eq 'Time::Piece';    # only in Perl
    die "Unsupported value: $value" unless ref $value eq 'HASH';

    return '{' . join(
        ',',
        map { '"' . _escape($_) . '":' . canon($value->{$_}, @parents) } sort keys %$value
    ) . '}';
}

# Fixtures must stay small
sub shorten ($text) {
    return $text if length $text <= 60;
    return substr($text, 0, 24) . '~' . length($text) . '~' . hash($text);
}

1;
