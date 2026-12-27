package B::SourceMap;
use v5.38;

our $VERSION = "v0.0.1";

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
    _start([map { "$_" } @paths]);
    return;
}

sub stop ($class) {
    my $found = _stop();

    my %lines;
    for my $operator (@$found) {
        next if $operator->{unknown} || !defined $operator->{line};
        my $lines = $lines{ $operator->{file} } //= _read_lines($operator->{file});
        next if _is_there($operator, $lines);
        # A "#line" may claim a place that is not the real one.
        delete $operator->@{qw(line column text)};
        $operator->{unknown} = 'other text';
    }
    return $found;
}

sub _read_lines ($path) {
    open my $in, '<:raw', $path or return [];
    local $/ = "\n";
    return [<$in>];
}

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

    1  package Price;
    2  use v5.38;
    3
    4  sub discounted ($price, $member, $coupon) {
    5      # Members, and big orders with a coupon
    6      if ($member || $coupon && $price >= 5000) { return $price * 0.9 }
    7      return $price;
    8  }

this program:

    use B::SourceMap;

    my $operators = B::SourceMap->record('Price.pm', sub { require Price });

    for my $operator (grep { !$_->{unknown} } @$operators) {
        printf "%d:%-3d %-3s %s\n", $operator->@{qw(line column text op)};
    }

prints where each operator is, and the op that perl made of it:

    6:4   if  and
    6:16  ||  or
    6:27  &&  and
    6:37  >=  ge
    6:62  *   multiply

=head1 DESCRIPTION

Perl compiles the source into a tree of ops, the optree. An op does not know where it came
from: only the file and the line of its statement are kept. This module adds the missing part, the
exact place in the source, for operators such as C<&&>, C<==>, C<+>, C<? :> and C<if>.

=head2 Why not B?

L<B> tells everything about the ops, and this module does not replace it. But for B, the C<if> and
the C<&&> above are the same thing: an C<and>, on line 6. The two together, from F<eg/with-b.pl>:

    and                B: line 6   B::SourceMap: if at 6:4
      or               B: line 6   B::SourceMap: || at 6:16
        and            B: line 6   B::SourceMap: && at 6:27
          ge           B: line 6   B::SourceMap: >= at 6:37
      multiply         B: line 6   B::SourceMap: * at 6:62

=over 4

=item * To look at the ops of a sub, use L<B::Concise>.

=item * To get code from the ops, use L<B::Deparse>. It writes new code that does the same: here
C<||> becomes C<or>, and the comment is gone.

=item * When the line is enough, use L<B>.

=item * To point at an operator of the source, or to change that one and nothing else, use this module.

=back

=head2 What it is good for

A tool can change one operator and leave the rest of the source alone. This is what mutation testing
needs, to see whether the tests notice. From F<eg/mutants.pl>:

    6:16    if ($member && $coupon && $price >= 5000) { return $price * 0.9 }
    6:27    if ($member || $coupon || $price >= 5000) { return $price * 0.9 }
    6:37    if ($member || $coupon && $price > 5000) { return $price * 0.9 }
    6:62    if ($member || $coupon && $price >= 5000) { return $price / 0.9 }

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

=item parent

The index of the nearest operator around this one, if there is one.

=item unknown

Set when the place is not known, to the reason. There is no line, column or text then.
C<in a quote> is an operator that is not in the source, such as the concatenation in C<"a $b">,
or that is inside a string or a pattern.

=back

=head2 start, stop

    B::SourceMap->start(@paths);
    ...
    my $operators = B::SourceMap->stop;

The two halves of C<record>, for when the code that loads the files is not yours to call, as in the
C<require__before> hook of L<perlvar/%{^HOOK}>.

=head1 LIMITATIONS

=over 4

=item * Compiling runs C<BEGIN> blocks and C<use>, as C<perl -c> does. Do not use it on code you do not trust.

=item * What perl folds away at compile time, such as C<60 * 5>, leaves no op.

=item * Code inside a string C<eval> is skipped.

=item * Prefix operators, such as C<!> and C<++>, are not reported yet.

=item * In C<< $x < $y < $z >>, the place of the second operator is unknown.

=item * With threads, only what the current one compiles is recorded.

=back

=head1 LICENSE

Copyright (C) kobaken.

This library is free software; you can redistribute it and/or modify
it under the same terms as Perl itself.

=head1 AUTHOR

kobaken E<lt>kentafly88@gmail.comE<gt>

=cut
