package Test2::Mutation::Mutators;
use v5.38;
use Exporter 'import';

our @EXPORT_OK = qw(mutations_of range_of changed_lines describe);

# What is written in the source => what could be written instead, and the op that does it
my %comparisons = (
    '==' => [ [ '!=', 'ne' ] ],
    '!=' => [ [ '==', 'eq' ] ],
    '<'  => [ [ '<=', 'le' ], [ '>=', 'ge' ] ],
    '<=' => [ [ '<', 'lt' ], [ '>', 'gt' ] ],
    '>'  => [ [ '>=', 'ge' ], [ '<=', 'le' ] ],
    '>=' => [ [ '>', 'gt' ], [ '<', 'lt' ] ],
    'eq' => [ [ 'ne', 'sne' ] ],
    'ne' => [ [ 'eq', 'seq' ] ],
    'lt' => [ [ 'le', 'sle' ], [ 'ge', 'sge' ] ],
    'le' => [ [ 'lt', 'slt' ], [ 'gt', 'sgt' ] ],
    'gt' => [ [ 'ge', 'sge' ], [ 'le', 'sle' ] ],
    'ge' => [ [ 'gt', 'sgt' ], [ 'lt', 'slt' ] ],
);

my %arithmetic = (
    '+'  => [ [ '-', 'subtract' ] ],
    '-'  => [ [ '+', 'add' ] ],
    '*'  => [ [ '/', 'divide' ] ],
    '/'  => [ [ '*', 'multiply' ] ],
    '%'  => [ [ '*', 'multiply' ] ],
    '**' => [ [ '*', 'multiply' ] ],
);

my %assignments = (
    (map { my $text = $_; ("$text=" => [ map { [ "$_->[0]=", $_->[1] ] } $arithmetic{$text}->@* ]) } keys %arithmetic),
    '&&=' => [ [ '||=', 'orassign' ] ],
    '||=' => [ [ '&&=', 'andassign' ] ],
    '//=' => [ [ '&&=', 'andassign' ] ],
);

# Perl compiles "!$x && $y" to an "or", so the other op depends on the op and not on the text
my %logic = ('&&' => '||', '||' => '&&', 'and' => 'or', 'or' => 'and');

my %conditions = (
    'if'     => [ 'unless', 'negate' ],
    'unless' => [ 'if', 'negate' ],
    'elsif'  => [ 'elsif not', 'negate' ],
    '?'      => [ 'not ?', 'negate' ],
    'while'  => [ 'never while', 'never' ],
    'until'  => [ 'never until', 'never' ],
    'for'    => [ 'never for', 'never' ],
);

my %plain = (%comparisons, %arithmetic, %assignments, '//' => [ [ '&&', 'and' ] ]);

# Returns the mutations of an operator of B::SourceMap: { text => '||', op => 'or' }
sub mutations_of ($operator) {
    my ($op, $text) = $operator->@{ qw(op text) };
    my @found
        = $conditions{$text} ? $conditions{$text}
        : $logic{$text} ? [ $logic{$text}, $op eq 'and' ? 'or' : 'and' ]
        : ($plain{$text} // [])->@*;
    # The ones of "use integer"
    my $prefix = $op =~ /\Ai_/ ? 'i_' : '';
    return map { { text => $_->[0], op => $prefix . $_->[1] } } @found;
}

# An "and" that becomes an "or" has to stay together on this side of these operators
my %is_kept_at = (
    '&&'  => { '&&' => 'start', '//' => 'end', '^^' => 'end' },
    'and' => { 'and' => 'start', 'xor' => 'end' },
);
# An "or" or "//" that becomes an "and" would take a part of these from its left
my %is_loose = (
    (map { $_ => { map { $_ => 1 } '||', '//', '^^' } } '||', '//'),
    'or' => { map { $_ => 1 } 'or', 'xor' },
);

# Where a mutation needs parentheses, as [line, column, end_line, end_column]: around a condition, or around operands
# that the new operator would lose, as it binds in another way than the old one. Returns an empty list when this is not
# known, and nothing when there is no need. Takes operators of B::SourceMap: this one, the one that it is an operand of,
# and its own operands.
sub range_of ($operator, $parent, @operands) {
    my $text = $operator->{text};
    return if $text eq 'if' || $text eq 'unless';
    return _places($operator->{condition}) if $conditions{$text};
    return _places($operator->{expression}) if $text eq '**';
    if (my $is_kept_at = $is_kept_at{$text}) {
        # The first one of $x && $y && $z becomes ($x || $y) && $z, and the one of $x // $y && $z becomes $x // ($y || $z)
        my $side = $parent && $is_kept_at->{ _text_of($parent) // $text } // return;
        return _range_at($side, $operator, $parent);
    }
    # The second one of $x || $y || $z becomes ($x || $y) && $z
    my $is_loose = $is_loose{$text} // return;
    my ($range) = map { _range_at('start', $_, $operator) // () } grep { $is_loose->{ _text_of($_) // $text } } @operands;
    return $range;
}

# Nothing when the place is not known, and it may be one of those that matter here
sub _text_of ($operator) { return $operator->{text} // ($operator->{op} =~ /\A(?:and|or|dor|xor)\z/ ? undef : '') }

# Where the inner operator is, if both start or end at the same place. Then it has no parentheses of its own.
sub _range_at ($side, $inner, $outer) {
    my ($part, $whole) = map { $_->{expression} } $inner, $outer;
    return [] if !$part || !$whole;
    my @keys = $side eq 'start' ? qw(line column) : qw(end_line end_column);
    return "$part->@{@keys}" eq "$whole->@{@keys}" ? _places($part) : undef;
}

sub _places ($range) { return [ $range ? $range->@{ qw(line column end_line end_column) } : () ] }

# What to write instead: the lines that change, by their number. There are none when this is not known.
sub changed_lines ($mutant, $lines) {
    my %new;
    # From the last one, as the columns are the ones of the source
    for my $change (reverse _changes_of($mutant, $lines)) {
        my ($line, $column, $length, $text) = @$change;
        substr($new{$line} //= $lines->[ $line - 1 ], $column, $length) = $text;
    }
    return \%new;
}

# The changes in their order, each as [line, column, length, text]
sub _changes_of ($mutant, $lines) {
    my ($line, $column, $text, $replacement, $range) = $mutant->@{ qw(line column text replacement range) };
    my $is_condition = $replacement =~ / /;
    return if $range ? !@$range : $is_condition;

    # Not $x--1 for $x+-1
    my $space  = substr($lines->[ $line - 1 ], $column + length $text, 1) eq substr($replacement, -1) ? ' ' : '';
    my $change = [ $line, $column, length $text, "$replacement$space" ];
    return _after_name($change, $lines) if $text =~ /\A>/ && $replacement =~ /\A</;
    return $change if !$range || $text eq '**' && _is_alone($range, $lines);

    my ($before, $after) = $is_condition ? _around_condition($mutant, $lines) : (_is_after_name($range, $lines) ? '+(' : '(', ')');
    my @around = defined $before ? ([ $range->@[ 0, 1 ], 0, $before ], [ $range->@[ 2, 3 ], 0, $after ]) : ();
    return @around if $is_condition;
    my $is_in_front = ($range->[2] <=> $line || $range->[3] <=> $column) <= 0;
    return $is_in_front ? (@around, $change) : ($around[0], $change, $around[1]);
}

# After a name perl may take "<" for the start of <$in>, so length > 3 becomes (length) <= 3
sub _after_name ($change, $lines) {
    my ($line, $column) = @$change;
    state $space = qr/(?:\s|#.*\n)*/;
    my $front    = _front_of($line, $column, $lines);
    return $change if $front !~ /(?<![\$\@%&#\w:])(?<!->)([A-Za-z_][\w:]*)$space\z/ || $front =~ /->$space\w+$space\z/;
    # These never have an argument
    return $change if $1 =~ /\A(?:time|times|wait|wantarray|[A-Z_][A-Z0-9_]*)\z/;
    # Told in words when it may be something else, such as the end of s{a}{b}g or of $x -e, or is on another line
    substr($lines->[ $line - 1 ], 0, $column) =~ /(?:\A|[\s({\[,;=])(-?[A-Za-z_][\w:]*)\s*\z/ or return;
    my ($start, $end) = ($-[1], $+[1]);
    return if substr($1, 0, 1) eq '-' && _front_of($line, $start, $lines) !~ /(?:[({\[,;=&|?:]|\b(?:return|and|or|not|if|unless|while|until))$space\z/;
    return [ $line, $start, 0, _is_after_name([ $line, $start ], $lines) ? '+(' : '(' ], [ $line, $end, 0, ')' ], $change;
}

sub _around_condition ($mutant, $lines) {
    return ('!(', ')') if $mutant->{replacement} !~ /\Anever/;
    return ('(', ') or 1') if $mutant->{text} eq 'until';
    # Perl adds "defined($_ =" to while (<$in>), but only when there is nothing else. Returns nothing when this is not sure.
    state $reads    = qr/readline|readdir|glob|each/;
    state $argument = qr/(\((?:[^()]++|(?-1))*\))|[\$\@%]*[\w:]+|"[^"]*"|'[^']*'/;
    state $read     = qr/(?:<[^<>]*>|$reads\b\s*(?:$argument)?)/;
    state $target   = qr/(?:(?:my|our|state|local)\s+)?\$[^=()]+=\s*/;
    my ($line, $column, $end_line, $end_column) = $mutant->{range}->@*;
    my @condition = $lines->@[ $line - 1 .. $end_line - 1 ];
    substr($condition[-1], $end_column) = '';
    substr($condition[0], 0, $column)   = '';
    my $condition = join '', @condition;
    # It also adds the "defined" to while ($line = <$in>), and warns when that is a part of something else
    return ('defined(', ') and 0') if $condition =~ /\A(?:$target$read|\(\s*$target$read\s*\))\z/;
    return ('(', ') and 0') if $condition !~ /\A[(\s]*(?:<|$reads\b|CORE::)/;
    return ('defined($_ = ', ') and 0') if $condition =~ /\A$read\z/;
    return;
}

# Whether a "(" would start the arguments of a function: print ($x * 2), "\n"
sub _is_after_name ($range, $lines) {
    my ($line, $column) = @$range;
    state $others = qr/(?:return|and|or|xor|if|unless|elsif|while|until|x|cmp|eq|ne|lt|gt|le|ge|isa)\b/;
    return _front_of($line, $column, $lines) =~ /(?<![\$\@%&\w:>])(?!$others)[A-Za-z_][\w:]*(?:\s|#.*\n)*\z/;
}

# Some of the source in front of a place
sub _front_of ($line, $column, $lines) {
    return join '', $lines->@[ ($line > 9 ? $line - 9 : 0) .. $line - 2 ], substr $lines->[ $line - 1 ], 0, $column;
}

# Whether nothing next to it could take a part of it
sub _is_alone ($range, $lines) {
    my ($line, $column, $end_line, $end_column) = @$range;
    return substr($lines->[ $line - 1 ], 0, $column) =~ /(?:[(\[{,;=+]|\breturn)\s*\z/ && substr($lines->[ $end_line - 1 ], $end_column) =~ /\A\s*[)\]},;+-]/;
}

# The same in words
sub describe ($mutant) {
    my ($text, $replacement) = $mutant->@{ qw(text replacement) };
    return "$text became $replacement" if $replacement !~ / /;
    return "ended the $text loop at once" if $replacement =~ /\Anever/;
    return 'negated the condition of ' . ($text eq '?' ? '?:' : $text);
}

1;

__END__

=encoding utf-8

=head1 NAME

Test2::Mutation::Mutators - What each operator can be changed to

=head1 DESCRIPTION

The table is in the documentation of L<Test2::Mutation>.

=cut
