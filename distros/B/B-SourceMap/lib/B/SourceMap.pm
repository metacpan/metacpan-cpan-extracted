package B::SourceMap;
use v5.38;

our $VERSION = "v0.0.8";

use XSLoader;
XSLoader::load(__PACKAGE__, $VERSION);

sub record ($class, $paths, $code) {
    $class->start(ref $paths eq 'ARRAY' ? @$paths : $paths);
    my $loaded = eval { $code->(); 1 };
    my $error  = $@;
    my $found  = $class->stop;
    die $error unless $loaded;
    return $found;
}

sub start ($class, @paths) {
    _start([ map { "$_" } @paths ]);
    return;
}

# Of the last recording: what is not looked at yet, with the lines of the files as they were then
my (@recorded, @recorded_functions, %recorded_lines);
my ($dereferences, $functions);

sub stop ($class) {
    my ($found, $recorded, $called) = _stop();
    my %lines;
    $lines{ $_->{file} } //= _read_lines($_->{file}) for @$recorded, @$called;
    undef $dereferences;
    undef $functions;
    @recorded           = @$recorded;
    @recorded_functions = @$called;
    %recorded_lines     = %lines;

    for my $operator (@$found) {
        if (my $place = delete $operator->{string}) {
            my $string = _start_of_string($place, $lines{ $operator->{file} } //= _read_lines($operator->{file}));
            $operator->{string} = $string if $string;
        }
        next if $operator->{unknown} || !defined $operator->{line};
        my $lines = $lines{ $operator->{file} } //= _read_lines($operator->{file});
        if (_is_there($operator, $lines)) {
            _trim($operator, $lines);
            next;
        }
        # A "#line" may claim a place that is not the real one.
        delete $operator->@{ qw(line column text condition expression) };
        $operator->{unknown} = 'other text';
    }
    return $found;
}

# To find the places takes time, and not every caller needs them
sub dereferences ($class) {
    return $dereferences //= do {
        my @found;
        for my $dereference (splice @recorded) {
            $dereference->{operand} = _dereferenced((delete $dereference->@{ qw(operand end) }), $recorded_lines{ $dereference->{file} }) or next;
            push @found, $dereference;
        }
        \@found;
    };
}

sub functions ($class) {
    return $functions //= do {
        my @found;
        for my $function (splice @recorded_functions) {
            my $lines   = $recorded_lines{ $function->{file} };
            my $singles = delete $function->{singles};
            # A "#line" may claim a place that is not the real one
            next if !_is_there($function, $lines);
            my @ranges;
            for my $index (0 .. $#$singles) {
                my $places  = $function->{operands}[$index];
                my $is_sure = pop @$places;
                my $range   = @$places && _trimmed($places, $is_sure, $lines) || {};
                $range->{is_single} = 1 if $singles->[$index];
                push @ranges, $range;
            }
            # Without any, it is about $_
            next if !grep { $_->{line} } @ranges;
            $function->{operands} = \@ranges;
            push @found, $function;
        }
        \@found;
    };
}

my ($BEFORE_SIGN, $IN_BLOCK, $AS_NAME) = (1 .. 3);

sub _dereferenced ($places, $end, $lines) {
    # A "#line" may claim a place that is not the real one
    my $sign = $lines->[ $places->[8] - 1 ] // return;
    return if length $sign < $places->[9];
    $sign = substr $sign, $places->[9];
    if ($end == $AS_NAME) {
        my ($line, $column) = @$places;
        return if $sign !~ /\A(\$+(?:::)?[\w\x80-\xff]+(?:(?:(?:::)+|')[\w\x80-\xff]+)*(?:::)*)/a;
        return { line => $line, column => $column, end_line => $line, end_column => $column + length $1 };
    }
    return if $sign !~ ($end == $IN_BLOCK ? qr/\A\}/ : qr/\A(?:->|[\[{(])/);
    return _trimmed($places, $end == $IN_BLOCK, $lines);
}

sub _read_lines ($path) {
    open my $in, '<:raw', $path or return [];
    local $/ = "\n";
    return [ <$in> ];
}

# The ranges of an operator, or none of those that are not sure
sub _trim ($operator, $lines) {
    for my $name (grep { $operator->{$_} } qw(condition expression)) {
        # A keyword and its parentheses are always known
        my $is_sure = $name eq 'condition' && $operator->{text} ne '?';
        my $range   = _trimmed((delete $operator->{$name}), $is_sure, $lines);
        $operator->{$name} = $range if $range;
    }
    return;
}

# One that surely ends here: not the "q" of q#...#
my $SIMPLE_TOKEN = qr/[)\]}]|[\$\@%&]\w+(?:::\w+)*|(?!(?:q[qrwx]?|[msy]|tr)\b)\w+(?:::\w+)*|[0-9_]+\.[0-9_]+|'[^'\\]*'|"[^"\\]*"/;

# The place of a condition or an expression, which is all there is between two others, without the space and the comments
# around it. Returns nothing when this is not sure.
sub _trimmed ($places, $is_sure, $lines) {
    my %at;
    @at{ qw(line column first_line first_column gap_line gap_column last_line last_column end_line end_column is_after_name) } = @$places;

    my ($line, $column) = _start_of(\%at, $lines) or return;
    if (!$is_sure) {
        # The lexer does not tell of CORE::die. When it is in front of the first token, it could be a part of
        # the condition. When it is not, the token before it could be none.
        my $is_first = $at{first_line}
            ? $line == $at{first_line} && $column == $at{first_column}
            : substr($lines->[ $line - 1 ], $column) =~ /\A["`<]/;
        return if !$is_first;
    }
    my ($end_line, $end_column) = _end_of(\%at, $lines) or return;
    return if $line == $end_line && $column >= $end_column;

    my @inside = $lines->@[ $line - 1 .. $end_line - 1 ];
    substr($inside[-1], $end_column) = '';
    return if !$is_sure && substr(join('', @inside), $column) =~ /\bCORE::/;
    return { line => $line, column => $column, end_line => $end_line, end_column => $end_column };
}

# The first place that is no space, comment or POD
sub _start_of ($at, $lines) {
    my ($line, $column) = $at->{line} ? $at->@{ qw(line column) } : (1, 0);
    if ($at->{is_after_name}) {
        # Or after the "=" of a default in a signature
        substr($lines->[ $line - 1 ] // '', $column) =~ /\A((?:::)?\w+(?:::\w+)*|(?:\/\/|\|\|)?=)/ or return;
        $column += length $1;
    }
    my $in_pod;
    for (; $line <= $at->{end_line}; $line++, $column = 0) {
        my $rest = $lines->[ $line - 1 ] // return;
        $in_pod = 1 if !$column && $rest =~ /\A=[a-zA-Z]/;
        # Not substr: the line is too short when perl has lost count, after a line break in the quotes of "$x{'...'}"
        pos($rest) = $column;
        return ($line, $column + length $1) if !$in_pod && $rest =~ /\G(\s*)[^\s#]/;
        $in_pod = 0 if $in_pod && $rest =~ /\A=cut\b/;
    }
    return;
}

# The place of the quote, or of the << of a here-document. The lexer may be in front of the space before it, or already
# behind the qq or the <<.
sub _start_of_string ($place, $lines) {
    my ($line, $column, $is_here_document) = @$place;
    return if $line > @$lines;
    my $first  = $line;
    my $before = substr $lines->[ $line - 1 ], 0, $column;
    $before = $lines->[ --$first - 1 ] . $before while $first > 1 && $before !~ /\S/;
    return { line => $first, column => $-[0] } if $before =~ ($is_here_document ? qr/<<~?\s*\z/ : qr/(?<![\$\@%&*:])\bqq\s*\z/);

    ($line, $column) = _start_of({ line => $line, column => $column, end_line => scalar @$lines }, $lines) or return;
    return if substr($lines->[ $line - 1 ], $column) !~ ($is_here_document ? qr/\A<</ : qr/\A(?:"|qq\b)/);
    return { line => $line, column => $column };
}

# The place after the last character
sub _end_of ($at, $lines) {
    my ($last_line, $last_column, $end_line, $end_column) = $at->@{ qw(last_line last_column end_line end_column) };
    # Perl adds a ";" at the end of a file
    my $before = $lines->[ $end_line - 1 ] // return;
    return if substr($before, $end_column) !~ /\A[^\s#]/;
    $before = substr $before, 0, $end_column;
    return ($end_line, _length_of($before)) if $before =~ /\S/;

    my @between = $lines->@[ $last_line - 1 .. $end_line - 2 ];
    substr($between[0], 0, $last_column) = ' ' x $last_column if @between;
    if (grep { /#|\A=[a-zA-Z]/ } @between) {
        # A comment, or a part of the last token?
        return if grep { /\bCORE::/ } @between;
        return if $at->{gap_line} != $last_line || substr($lines->[ $last_line - 1 ], $at->{gap_column}, $last_column - $at->{gap_column}) =~ /\S/;
        return $between[0] =~ /\A(\s*$SIMPLE_TOKEN)\s*(?:#.*)?$/ ? ($last_line, length $1) : ();
    }
    while (@between) {
        $end_line--;
        $before = pop @between;
        return ($end_line, _length_of($before)) if $before =~ /\S/;
    }
    return;
}

sub _length_of ($text) { return length($text =~ s/\s+\z//r) }

sub _is_there ($operator, $lines) {
    my $line = $lines->[ $operator->{line} - 1 ] // return 0;
    return 0 if length $line < $operator->{column};
    return substr($line, $operator->{column}, length $operator->{text}) eq $operator->{text};
}

1;

__END__

=encoding utf-8

=head1 NAME

B::SourceMap - Find where in the source each operator of the optree came from

=head1 SYNOPSIS

With this F<Price.pm>:

    package Price;
    use v5.38;

    sub shipping ($total, $is_member) {
        return 0 if $is_member && $total >= 5000;
        return 500;
    }

this program:

    use v5.38;
    use B::SourceMap;

    my $operators = B::SourceMap->record('Price.pm', sub { require Price });

    for my $operator (@$operators) {
        say "line $operator->{line}, column $operator->{column}: $operator->{text}";
    }

prints:

    line 5, column 13: if
    line 5, column 27: &&
    line 5, column 37: >=

=head1 DESCRIPTION

Perl compiles the source into a tree of ops, the optree. An op does not know where it came
from: only the file and the line of its statement are kept. This module adds the missing part, the
exact place in the source, for operators such as C<&&>, C<==>, C<+>, C<? :> and C<if>.

=head2 Why not B?

L<B> tells everything about the ops, and this module does not replace it. But for B, the C<if> and
the C<&&> above are the same thing: an C<and>, on line 5. The two together, from F<eg/with-b.pl>:

    and      B: line 5   B::SourceMap: line 5, column 13: if
      and    B: line 5   B::SourceMap: line 5, column 27: &&
        ge   B: line 5   B::SourceMap: line 5, column 37: >=

=over 4

=item * To look at the ops of a sub, use L<B::Concise>.

=item * To get code from the ops, use L<B::Deparse>. It writes new code that does the same: here
C<&&> becomes C<and>, and comments are gone.

=item * When the line is enough, use L<B>.

=item * To point at an operator of the source, or to change that one and nothing else, use this module.

=back

=head2 What it is good for

A tool can change one operator and leave the rest of the source alone. This is what mutation testing
needs, to see whether the tests notice, as L<Test2::Mutation> does. From F<eg/mutants.pl>:

    return 0 unless $is_member && $total >= 5000;
    return 0 if $is_member || $total >= 5000;
    return 0 if $is_member && $total > 5000;

Others could tell which part of a condition the tests never made true, which operator gave a warning,
or draw the value of each operand below a failed assertion.

=head2 What it finds

The operators are the infix ones for arithmetic, strings, comparisons, bits and logic, with their
assignments such as C<+=> and C<||=>; C<? :>; and the keywords C<if>, C<unless>, C<elsif>, C<while>,
C<until> and C<for (;;)>. A plain C<=> is not one of them, nor are C<..>, C<=~> and C<,>.

It does not parse Perl. It listens while perl itself does, so new syntax does not break it.
F<docs/design.md> explains how.

B<This is an experiment.> The interface will change.

=head2 record

    my $operators = B::SourceMap->record($path, $code);
    my $operators = B::SourceMap->record(\@paths, $code);

Runs the code, and returns a reference to an array of the operators compiled meanwhile from these
files. A path is a whole one, or only its end: F<Price.pm> is also F</home/me/lib/Price.pm>. The files
must not be loaded yet. Each operator is a hash:

=over 4

=item op, address

The name of the op, and its address, as C<${ $op }> of a L<B::OP>. The address is valid as long
as the sub exists. Perl frees the code outside of any sub as soon as it has run.

=item file, line, column, text

The place. The line starts at 1, and the column, in bytes, at 0. The text is what is written
there, which is not always what the op does: perl compiles C<return if !$x> into an C<or>.

=item condition

    { line => 5, column => 16, end_line => 5, end_column => 44 }

Where the condition of a C<? :> or of a keyword is, without the parentheses of C<if (...)>. The end is
the place after its last character. This is missing in the few cases when it is not sure, such as a
comment at its end.

=item expression

The same for all of the operator with its operands, for the infix ones and C<? :>. What is in front of the
operator in there is the left operand, or the condition. Of a here-document, only the C<<< <<END >>> is in the range.

=item parent

The index of the nearest operator around this one, if there is one.

=item unknown

Set when the place is not known, to the reason. There is no line, column or text then.
C<in a quote> is an operator that is not in the source, such as the concatenation in C<"a $b">,
or that is inside a string or a pattern.

=item string

    { line => 5, column => 16 }

For the concatenation that makes a string such as C<"$x and $y">: where the string starts, or the
C<<< <<END >>> of a here-document.

=item multiconcat

    [ 4363052136, 4363052200 ]

For a C<concat>. The optimizer of perl makes a single op, a C<multiconcat>, of all of C<$x . '-' . $y> or
C<"$x and $y">, after this module has seen the ops. It has one of these addresses of the outermost C<concat>.

=back

=head2 dereferences

    my $operators    = B::SourceMap->record($path, $code);
    my $dereferences = B::SourceMap->dereferences;

Returns a reference to an array of what is dereferenced, or has a method called on it, in the last recording: C<$user> and
C<< $user->{plan} >> in C<< $user->{plan}->name >>. Each one is a hash. Those whose place is not known are left out, such as
what is in a quote, and the C<${$x}> of C<@${$x}>.

=over 4

=item op, address, file

As for an operator. The op is a C<rv2hv>, C<rv2av>, C<rv2sv>, C<rv2cv>, or one of the C<method> ones.

=item operand

    { line => 5, column => 16, end_line => 5, end_column => 28 }

Where it is, without the braces of C<@{ ... }>.

=item innermost, level

For a C<rv2hv> and a C<rv2av>. The optimizer of perl makes a single op, a C<multideref>, of all of C<< $x->{a}[0]{b} >>, after
this module has seen the ops. Its first child is the innermost op, which has this address. The level is the number of
dereferences inside of this one: 0 for C<$x>, and 2 for C<< $x->{a}[0] >>. When the first child is a C<rv2hv> or a C<rv2av> itself,
as in C<< f()->{a}[0] >>, the C<multideref> starts with that one.

=back

=head2 functions

    my $operators = B::SourceMap->record($path, $code);
    my $functions = B::SourceMap->functions;

Returns a reference to an array of the functions of Perl that were called in the last recording, with their operands:
C<"Hello "> and C<< $user->{name} >> in C<< say "Hello ", $user->{name} >>. These are the ones that give a warning when an operand is not
defined: C<print>, C<printf>, C<say>, C<sprintf>, C<join>, C<pack>, C<die>, C<warn>, C<substr>, C<index>, C<rindex>, C<lc>, C<uc>,
C<lcfirst>, C<ucfirst>, C<fc>, C<quotemeta>, C<chr>, C<ord>, C<hex>, C<oct>, C<int>, C<abs>, C<sqrt>, C<sin>, C<cos>, C<exp>, C<log>,
and the signs C<-> and C<~> in front of an operand. So is what a pattern is matched against: C<$name> in C<$name =~ /a/>, with
C<match>, C<subst>, C<trans> or C<transr> as the op, and C<=~> or C<!~> as the text.

Each one is a hash. Those whose operands are not known one by one are left out, and those about C<$_> that do not name it.

=over 4

=item op, address, file, line, column, text

As for an operator. The text is the name of the function.

=item operands

    [ { line => 5, column => 8, end_line => 5, end_column => 16, is_single => 1 }, ... ]

Where each one is. The handle of C<print $handle ...> is none of them. With C<is_single>, it always is one value when the function
is called, and not a list such as C<@names>. There is no line or column when the place is not known.

=item multiconcat

For a C<sprintf>, as for a C<concat>: the optimizer makes a C<multiconcat> of C<sprintf '%s-%s', $x, $y>.

=back

=head2 start, stop

    B::SourceMap->start(@paths);
    ...
    my $operators = B::SourceMap->stop;

The two halves of C<record>, for when the code that loads the files is not yours to call, as in the
C<require__before> hook of L<perlvar/%{^HOOK}>.

A module can also record the program that uses it, from the next statement on:

    sub import { B::SourceMap->start($0) }
    INIT { $operators = B::SourceMap->stop }

=head1 LIMITATIONS

=over 4

=item * Compiling runs C<BEGIN> blocks and C<use>, as C<perl -c> does. Do not use it on code you do not trust.

=item * What perl folds away at compile time, such as C<60 * 5>, leaves no op.

=item * Code inside a string C<eval> is skipped.

=item * Prefix operators, such as C<!> and C<++>, are not reported yet.

=item * Operators that a module adds, as with L<XS::Parse::Infix>, are not reported. The ones of Perl next to them are.

=item * In C<< $x < $y < $z >>, the place of the second operator is unknown.

=item * In C<< field $x :param //= 1 >> of a C<class>, the place of C<//=> is unknown.

=item * With threads, only what the current one compiles is recorded.

=back

=head1 LICENSE

Copyright (C) kobaken.

This library is free software; you can redistribute it and/or modify
it under the same terms as Perl itself.

=head1 AUTHOR

kobaken E<lt>kentafly88@gmail.comE<gt>

=cut
