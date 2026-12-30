package Devel::Pinpoint::Value;
use v5.38;
use warnings FATAL => 'all';
use Exporter 'import';
use Scalar::Util qw(blessed looks_like_number);

use Devel::Pinpoint::Function qw(operands_with_values conversions_in noted placed);
use Devel::Pinpoint::Source qw(operands_of text_of printable);

our @EXPORT_OK = qw(is_about_value unfit_operands);

# What perl says when a value is defined, but cannot be used like this. For each op there is a pattern, and a function that finds the
# operands. It gets the operator or the function as B::SourceMap has it, what is known of the interrupted op, and what was matched.

my $RIGHT_OF_DIVISION = [ qr/\AIllegal division by zero at / => \&_right_operand ];
my $RIGHT_OF_MODULUS  = [ qr/\AIllegal modulus zero at / => \&_right_operand ];
my $ROOT              = [ qr/\ACan't take (?:sqrt|log) of (\S+) at / => \&_only_operand ];
my $CHARACTER         = [ qr/\A(?:Invalid negative number \((\S+)\) in|Cannot) chr (?:(\S+) )?at / => \&_only_operand ];
my $DIGITS            = [
    qr/\A(?:Illegal \w+ digit '.*?' ignored|Integer overflow in \w+ number|\w+ number > \w+ non-portable) at /s => \&_only_text,
];
my $WIDE   = [ qr/\AWide character in (?:print|say|printf|hex|oct) at / => \&_wide_operands ];
my $FORMAT = [ qr/\A(Missing|Redundant) argument in s?printf at / => \&_format_or_unused ];

my %EXPLAINED = (
    divide   => [$RIGHT_OF_DIVISION],
    i_divide => [$RIGHT_OF_DIVISION],
    modulo   => [$RIGHT_OF_MODULUS],
    i_modulo => [$RIGHT_OF_MODULUS],
    repeat   => [ [ qr/\A(?:Negative|Non-finite) repeat count does nothing at / => \&_right_operand ] ],
    sqrt     => [$ROOT],
    log      => [$ROOT],
    chr      => [$CHARACTER],
    hex      => [ $DIGITS, $WIDE ],
    oct      => [ $DIGITS, $WIDE ],
    print    => [$WIDE],
    say      => [$WIDE],
    prtf     => [ $WIDE, $FORMAT ],
    sprintf  => [$FORMAT],
    substr   => [ [ qr/\Asubstr outside of string at / => \&_text_and_offset ] ],
);

sub is_about_value ($message, $op) {
    return scalar grep { $message =~ $_->[0] } ($EXPLAINED{$op} // [])->@*;
}

# The operands with a note, or nothing when it is not certain
sub unfit_operands ($message, $source, $interrupted) {
    for (($EXPLAINED{ $interrupted->{op} } // [])->@*) {
        my ($pattern, $find) = @$_;
        next if $message !~ $pattern;
        my @operands = $find->($source, $interrupted, grep { defined } $1, $2);
        # Of the 0 in $x / 0 the source says it all
        return grep { text_of($source->{file}, $_) ne $_->{note} } @operands;
    }
    return;
}

sub _right_operand ($operator, $interrupted, @) {
    my $values = $interrupted->{operands} or return;
    my @ranges = operands_of($operator) or return;
    return _shown_at($ranges[1], $values->[1]);
}

sub _only_operand ($function, $interrupted, $number = undef, @) {
    my ($operand, @others) = $function->{operands}->@*;
    my @values = ($interrupted->{values} // [])->@*;
    return if @others || !$operand->{is_single} || !@values;
    # The number of an object or of something tied is only known from the message
    return ref $values[-1] ? defined $number ? placed(noted($number, $operand)) : () : _shown_at($operand, $values[-1]);
}

sub _only_text ($function, $interrupted, @) {
    my $value = ($interrupted->{values} // [])->[-1] // return;
    return ref $value ? () : _only_operand($function, { values => ["$value"] });
}

sub _wide_operands ($function, $interrupted, @) {
    return if _has_wide_separator($function->{op});
    my ($pairs, $lists, $left) = operands_with_values($function, $interrupted) or return;
    # The text of an object is not known
    return if grep { blessed $_ } @$left, map { $_->[1] } @$pairs;
    $pairs = _printed($function, $pairs, $lists, $left) // return if $function->{op} eq 'prtf';
    my @wide = map { noted(_note_of_wide($_->[1]), $_->[0]) } grep { _is_wide($_->[1]) } @$pairs;
    if (my ($first) = grep { _is_wide($_) } @$left) {
        # It is in a list, and there has to be only one
        return if !$interrupted->{is_complete} || @$lists != 1;
        push @wide, noted(_note_of_wide($first), @$lists);
    }
    return placed(@wide);
}

# Between the operands of a print or a say is $, and a print has $\ behind them. To read a tied one would run its code.
sub _has_wide_separator ($op) {
    my @separators = ($op =~ /\A(?:print|say)\z/ ? \$, : (), $op eq 'print' ? \$\ : ());
    return scalar grep { defined tied $$_ || _is_wide($$_) } @separators;
}

# The operands with the text that a printf writes: the format, and those for a plain %s. A %c makes another character of its value, and
# a %.3s can leave the wide one out, so there is no answer with these.
sub _printed ($function, $pairs, $lists, $left) {
    my ($format, @others) = @$pairs;
    return if $format->[0] != $function->{operands}[0];
    my $uses = conversions_in($format->[1]) // return;
    return if grep { $_ eq '?' } @$uses;
    return [ $format, @others[ grep { ($uses->[$_] // '') eq 's' } 0 .. $#others ] ] if !@$lists;
    # Which value a conversion gets depends on the length of the list
    return @$uses < @others + @$left || (grep { $_ ne 's' } @$uses) ? undef : $pairs;
}

sub _is_wide ($value) { return defined $value && !ref $value && $value =~ /[^\x00-\xFF]/ }

sub _note_of_wide ($text) {
    my ($character) = $text =~ /([^\x00-\xFF])/;
    return sprintf 'has U+%04X', ord $character;
}

sub _text_and_offset ($function, $interrupted, @) {
    return if $interrupted->{uses_bytes};    # then the length is another one
    my ($pairs, $lists) = operands_with_values($function, $interrupted) or return;
    return if @$lists || @$pairs < 2;
    my ($text, $offset, $length) = @$pairs;
    return if grep { ref $_->[1] } @$pairs;
    my $count = length($text->[1] // '');
    my @marks = noted(defined $text->[1] ? $count == 1 ? '1 character' : "$count characters" : 'undef', $text->[0]);
    push @marks, _shown_at(@$offset);
    # From the end, it depends on the length whether anything is inside
    push @marks, _shown_at(@$length) if $length && looks_like_number($offset->[1]) && $offset->[1] < 0;
    return placed(@marks);
}

sub _format_or_unused ($function, $interrupted, $problem, @) {
    my ($pairs, $lists, $left) = operands_with_values($function, $interrupted) or return;
    my ($format, @others)      = @$pairs;
    return if $format->[0] != $function->{operands}[0] || @$lists && !$interrupted->{is_complete};
    my $uses   = conversions_in($format->[1]) // return;
    my $wanted = @$uses;
    my $given  = @others + @$left;
    return if $problem eq 'Missing' ? $wanted <= $given : $wanted >= $given;
    return placed(noted('not used', map { $_->[0] } @others[ $wanted .. $#others ])) if $problem eq 'Redundant' && !@$lists;
    return placed(noted(sprintf('needs %d value%s, gets %d', $wanted, $wanted == 1 ? '' : 's', $given), $format->[0]));
}

sub _shown_at ($operand, $value) {
    return if ref $value;
    return placed(noted(printable(_shown($value)), $operand));
}

my $MOST_CHARACTERS = 40;

# Perl writes 0.9999999999999999 as 1, which would not explain why it is 0 for a %
sub _exact ($number) { return "$number" == $number ? "$number" : sprintf '%.17g', $number }

sub _shown ($value) {
    return 'undef' if !defined $value;
    my $text      = "$value";
    my $is_number = looks_like_number($text) && $text !~ /\s/;
    # Perl takes the number of a value that has a number and another text, as $! has
    return _exact(0 + $value) if Devel::Pinpoint::_has_number($value) && !($is_number && $text == $value);
    return $text if $is_number;
    return length $text > $MOST_CHARACTERS ? '"' . substr($text, 0, $MOST_CHARACTERS) . '"...' : qq{"$text"};
}

1;
