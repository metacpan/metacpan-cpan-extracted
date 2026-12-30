package Devel::Pinpoint::Concatenation;
use v5.38;
use warnings FATAL => 'all';
use Exporter 'import';
use Devel::Pinpoint::Source qw(lines_of text_of operands_of);

our @EXPORT_OK = qw(arguments_of);

# Perl makes a single op of "$x and $y", or of $x . '-' . $y. It knows its arguments by their number, and the text
# between them. This finds the arguments in the source. The text has to be the same there: when anything is not
# understood, there is no answer.

# The ranges of the arguments. The constants are the text before, between and after them, undef where there is none.
sub arguments_of ($operator, $constants) {
    my @parts    = _parts_of($operator);
    my @expected = _expected($constants);
    return if @parts != @expected;
    my @arguments;
    for my $index (0 .. $#parts) {
        my ($part, $constant) = ($parts[$index], $expected[$index]);
        return if defined $constant && defined $part->{text} && $part->{text} ne $constant;
        # The second one of two constants is an argument
        push @arguments, $part if !defined $constant;
    }
    return @arguments;
}

# The constants in bytes, as the source is, and undef for each argument
sub _expected ($constants) {
    my @expected;
    for my $index (0 .. $#$constants) {
        push @expected, undef if $index;
        my $constant = $constants->[$index] // next;
        utf8::encode($constant) if utf8::is_utf8($constant);
        push @expected, $constant;
    }
    return @expected;
}

# A part is a range, with a text when it is a constant
sub _parts_of ($operator) {
    return _parts_of_string($operator->{file}, $operator->{string}) if $operator->{string};
    my ($left, $right) = operands_of($operator) or return;
    return _parts_of_operand($operator, $right) if $operator->{text} eq '.=';
    return (_parts_of_operand($operator, $left), _part($operator->{file}, $right));
}

# An operand, or its parts when it is a concatenation too
sub _parts_of_operand ($operator, $range) {
    for my $inner (grep { $_->{op} eq 'concat' } ($operator->{inside} // [])->@*) {
        if (my $string = $inner->{string}) {
            # In $x .= "<$y>", but not in $x . "<$y>"
            next if $operator->{text} ne '.=' || $string->{line} != $range->{line} || $string->{column} != $range->{column};
            return _parts_of($inner);
        }
        return _parts_of($inner) if $inner->{expression} && _is_in_parentheses($operator->{file}, $inner->{expression}, $range);
    }
    return _part($operator->{file}, $range);
}

# Whether the inner range is the outer one, but for parentheses
sub _is_in_parentheses ($file, $inner, $outer) {
    return 0 if _is_before($inner->@{ qw(line column) }, $outer->@{ qw(line column) });
    return 0 if _is_before($outer->@{ qw(end_line end_column) }, $inner->@{ qw(end_line end_column) });
    my $before = text_of($file, { %$outer, end_line => $inner->{line}, end_column => $inner->{column} });
    my $after  = text_of($file, { %$outer, line => $inner->{end_line}, column => $inner->{end_column} });
    return $before =~ /\A[(\s]*\z/ && $after =~ /\A[)\s]*\z/;
}

sub _is_before ($line, $column, $other_line, $other_column) {
    return $line < $other_line || $line == $other_line && $column < $other_column;
}

sub _part ($file, $range) {
    my $text = text_of($file, $range);
    return { %$range, text => $1 } if $text =~ /\A'([^'\\]*)'\z/ || $text =~ /\A([1-9][0-9]*|0)\z/;
    return { %$range, text => _unescaped($1) } if $text =~ /\A"((?:[^"\\\$\@]|\\.)*)"\z/s;
    return $range;
}

# ---- Strings ----

my $BRACES   = qr/(?<braces>\{(?:[^{}\\]|\\.|(?&braces))*\})/s;
my $BRACKETS = qr/(?<brackets>\[(?:[^\[\]\\]|\\.|(?&brackets))*\])/s;
my $NAME     = qr/(?:::)?[A-Za-z_]\w*(?:::\w+)*/;
my $VARIABLE = qr/
    (?: [\$\@] (?: $BRACES | \$*$NAME | \d+ ) | \$[&`'+!\@\/\\,;.\$<>] )
    (?: (?:->)? (?: $BRACES | $BRACKETS ) )*
    (?: -> (?: \@\* | \$\* | \$\#\* | \@$BRACES | \@$BRACKETS ) )?
/sx;

# The parts of the string that starts at this place
sub _parts_of_string ($file, $place) {
    my $lines  = lines_of($file);
    my $source = join '', substr($lines->[ $place->{line} - 1 ], $place->{column}), $lines->@[ $place->{line} .. $#$lines ];
    my ($from, $to, $indent) = _inside_of($source) or return;

    my (@parts, $constant);
    my $finish = sub {
        push @parts, { text => _unescaped($constant) } if defined $constant;
        undef $constant;
    };
    my $is_line_start = 1;
    pos($source) = $from;
    while (pos($source) < $to) {
        $source =~ /\G\Q$indent\E/gc if $is_line_start;
        last if pos($source) >= $to;
        if ($source =~ /\G$VARIABLE/gc) {
            my ($start, $end) = ($-[0], $+[0]);
            $finish->();
            push @parts, _range_in($source, $place, $start, $end);
            $is_line_start = 0;
        } else {
            $source =~ /\G(\\.|.)/gcs;
            $constant     .= $1;
            $is_line_start = $1 eq "\n";
        }
    }
    $finish->();
    return @parts;
}

# Where the text of the string at the start of the source is, and the space that is not a part of each line
sub _inside_of ($source) {
    return _inside_of_here_document($source) if $source =~ /\A<</;
    $source =~ /\A(?:"|qq(?:\s*([^\w\s#])|(#)))/ or return;
    my $open   = $1 // $2 // '"';
    my $from   = $+[0];
    my $close  = $open =~ tr/({[</)}]>/r;
    my $inside = $open eq $close ? qr/(?:[^\\\Q$open\E]|\\.)*/s : qr/(?<inside>(?:[^\\\Q$open$close\E]|\\.|\Q$open\E(?&inside)\Q$close\E)*)/s;
    pos($source) = $from;
    $source =~ /\G$inside(?=\Q$close\E)/g or return;
    return ($from, $+[0], '');
}

sub _inside_of_here_document ($source) {
    $source =~ /\A<<(~?)(?:\s*"([^"\n]*)"|(\w+))/ or return;
    my ($can_be_indented, $name) = ($1, $2 // $3);
    my $space = $can_be_indented ? qr/[ \t]*/ : qr//;
    $source =~ /\n(.*?)^($space)\Q$name\E$/ms or return;
    return ($-[1], $+[1], $2);
}

sub _range_in ($source, $place, $from, $to) {
    my %range;
    for ([ '', $from ], [ 'end_', $to ]) {
        my ($prefix, $offset) = @$_;
        my $before = substr $source, 0, $offset;
        my $breaks = $before =~ tr/\n//;
        $range{"${prefix}line"}   = $place->{line} + $breaks;
        $range{"${prefix}column"} = $breaks ? length $before =~ s/.*\n//sr : $place->{column} + $offset;
    }
    return \%range;
}

# \Q and the like are not a part of the text
my %ESCAPED = (n => "\n", t => "\t", r => "\r", 0 => "\0", a => "\a", e => "\e", f => "\f", b => "\b", map { $_ => '' } qw(Q U L E F u l));

sub _unescaped ($text) {
    return $text =~ s/\\(?:x\{\s*([0-9A-Fa-f]+)\s*\}|x([0-9A-Fa-f]{1,2})|N\{U\+([0-9A-Fa-f]+)\}|(.))/_character($1 \/\/ $2 \/\/ $3, $4)/gser;
}

sub _character ($code, $letter) {
    return $ESCAPED{$letter} // $letter if !defined $code;
    my $character = chr hex $code;
    utf8::encode($character) if ord $character > 255;
    return $character;
}

1;
