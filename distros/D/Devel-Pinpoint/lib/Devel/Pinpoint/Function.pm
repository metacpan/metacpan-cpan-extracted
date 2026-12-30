package Devel::Pinpoint::Function;
use v5.38;
use warnings FATAL => 'all';
use Exporter 'import';
use Scalar::Util 'blessed';

our @EXPORT_OK = qw(undefined_operands not_numeric_operands operands_with_values conversions_in noted placed);

# Which operands of a function such as say or join a warning is about. The function is one of B::SourceMap->functions. The
# operands come with a note. When another one could be meant, there is no answer.
#
# Most operands are a single value. A list such as @names or name_of($user) can be any number of them, so what is in front of it is
# only known by its number from the first value, and what is behind it from the last one.

sub undefined_operands ($function, $interrupted) {
    return if $interrupted->{has_undefined_replacement};
    my @operands = $function->{operands}->@*;
    return placed(noted('undef', @operands)) if _is_only_one(@operands);
    # sprintf('%s and %s', $x, $y): these are counted without the format
    return placed(noted('undef', @operands[ map { $_ + 1 } $interrupted->{undefined}->@* ])) if $interrupted->{undefined};

    my ($pairs, $lists, $left) = operands_with_values($function, $interrupted) or return;
    my @unknown   = map { $_->[0] } grep { _is_unknown($_->[1]) } @$pairs;
    my @undefined = noted('undef', map { $_->[0] } grep { !defined $_->[1] } @$pairs);
    if (grep { !defined } @$left) {
        # It is in a list, and there has to be only one
        return if !$interrupted->{is_complete} || @$lists != 1;
        push @undefined, noted(@$left == 1 ? 'undef' : 'contains undef', @$lists);
    }
    # The message is about one of them, so an unknown one is only clear when there is no other
    my $unknown_count = @unknown + grep { _is_unknown($_) } @$left;
    return placed(@undefined) if !$unknown_count && (@undefined == 1 || _uses_all($function, $pairs, $left));
    return @undefined + $unknown_count == 1 ? placed(noted('undef', @unknown)) : ();
}

# The function tells whether perl would complain about a value like this
sub not_numeric_operands ($function, $interrupted, $shown, $is_wrong) {
    my @operands = $function->{operands}->@*;
    return placed(noted($shown, @operands)) if _is_only_one(@operands);
    my ($pairs, $lists, $left) = operands_with_values($function, $interrupted) or return;
    # An object may be a number in its own way, and to ask it would run its code
    my $is_like_it = sub ($value) { defined $value && (blessed $value || !ref $value && !Devel::Pinpoint::_has_number($value) && $is_wrong->("$value")) };
    # The first one is a text, and so are those for %s, which can look the same
    my @wrong = grep { $is_like_it->($_->[1]) } @$pairs;
    return if @wrong != 1 || ref $wrong[0][1] || $wrong[0][0] == $operands[0] || grep { $is_like_it->($_) } @$left;
    return placed(noted($shown, $wrong[0][0]));
}

sub _is_only_one (@operands) { return @operands == 1 && $operands[0]{is_single} }

# The value of something tied, for example
sub _is_unknown ($value) { return ref $value eq 'Devel::Pinpoint::Unknown' }

# Perl does not warn about what it has no use for, as in sprintf('%2$s', $x, $y)
sub _uses_all ($function, $pairs, $left) {
    return 0 if $function->{op} eq 'pack';
    return 1 if $function->{op} !~ /printf|prtf/;
    my ($format, @others) = @$pairs;
    return 0 if $format->[0] != $function->{operands}[0];
    my $uses = conversions_in($format->[1]) // return 0;
    return @$uses >= @others + @$left;
}

# What a format uses its values for, one after the other: 's' for a plain %s, 'number' for one such as %5.2f, '*' for a width, and
# '?' for the others. All of the format has to be known: %2$s, %n or a mistake is not.
sub conversions_in ($format) {
    return if !defined $format || ref $format;
    my @uses;
    while ($format =~ /\G[^%]*+%(?:%|([-+ 0#]*(\*?v)?(?:[0-9]+|\*)?(\.(?:[0-9]+|\*)?)?)(?|(?:hh?|ll?|[qLVztj])?([csdiuoxXbBDUO])|(?:ll?|[qLV])?([aAeEfFgG])))/gc) {
        my ($how, $vector, $precision, $letter) = ($1, $2, $3, $4);
        next if !defined $letter;    # %%
        push @uses, ('*') x ($how =~ tr/*//), _use_of($letter, $vector, $precision) // return;
    }
    return $format =~ /\G[^%]*\z/ ? \@uses : undef;
}

sub _use_of ($letter, $vector, $precision) {
    return $letter =~ /[diuoxXbBDUO]/ ? '?' : undef if $vector;
    return $precision || $letter eq 'c' ? '?' : 's' if $letter =~ /[cs]/;
    return 'number';
}

# The operands with a note
sub noted ($note, @operands) {
    return map { +{ %$_, note => $note } } @operands;
}

# In the order of the source, and none of them when there is one without a place
sub placed (@operands) {
    return if grep { !$_->{line} } @operands;
    return sort { $a->{line} <=> $b->{line} || $a->{column} <=> $b->{column} } @operands;
}

# Each operand that is a certain value, as a pair with this value. Then the other operands, and the values that are left for them.
sub operands_with_values ($function, $interrupted) {
    my @operands = $function->{operands}->@*;
    my @values   = ($interrupted->{values} // return)->@*;
    # Perl takes the last one off the stack before it looks at the others
    return if $function->{op} =~ /index\z/ && @operands > 2;
    @operands = @operands[ 0, 2 ] if $interrupted->{op} eq 'substr_left';
    return if (grep { $_->{is_single} } @operands) > @values;
    my (@first, @last);
    unshift @last, [ pop @operands, pop @values ] while @operands && $operands[-1]{is_single};
    if ($interrupted->{is_complete}) {
        push @first, [ shift @operands, shift @values ] while @operands && $operands[0]{is_single};
    }
    return if @operands && $interrupted->{is_truncated};
    # What is in front of all the operands does not matter
    @values = () if !@operands;
    return ([ @first, @last ], \@operands, \@values);
}

1;
