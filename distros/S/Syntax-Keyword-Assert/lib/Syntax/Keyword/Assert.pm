package Syntax::Keyword::Assert;

use v5.24;
use warnings;

use Carp ();

our $VERSION = "v0.201.0";

require XSLoader;
XSLoader::load( __PACKAGE__, $VERSION );

sub import {
   my $pkg = shift;
   my $caller = caller;

   $pkg->import_into( $caller, @_ );
}

sub unimport {
   my $pkg = shift;
   my $caller = caller;

   $pkg->unimport_into( $caller, @_ );
}

sub import_into   { shift->apply( sub { $^H{ $_[0] }++ },      @_ ) }
sub unimport_into { shift->apply( sub { delete $^H{ $_[0] } }, @_ ) }

sub apply {
   my $pkg = shift;
   my ( $cb, $caller, @syms ) = @_;

   @syms or @syms = qw( assert );

   my %syms = map { $_ => 1 } @syms;
   $cb->( "Syntax::Keyword::Assert/assert" ) if delete $syms{assert};

   Carp::croak "Unrecognised import symbols @{[ keys %syms ]}" if keys %syms;
}

1;
__END__

=encoding utf-8

=head1 NAME

Syntax::Keyword::Assert - assert keyword for Perl with zero runtime cost

=head1 SYNOPSIS

    use Syntax::Keyword::Assert;

    my $obj = bless {}, "Foo";
    assert($obj isa "Bar");
    # => Assertion failed (Foo=HASH(0x11e022818) isa "Bar")

    assert($x > 0, "x must be positive");
    # => x must be positive

=head1 DESCRIPTION

Syntax::Keyword::Assert provides a syntax extension for Perl that introduces a C<assert> keyword.

By default assertions are enabled, but can be disabled by setting C<$ENV{PERL_ASSERT_ENABLED}> to false before this module is loaded:

    BEGIN { $ENV{PERL_ASSERT_ENABLED} = 0 }  # Disable assertions

When assertions are disabled, the C<assert> are completely ignored at compile phase, resulting in zero runtime cost. This makes Syntax::Keyword::Assert ideal for use in production environments, as it does not introduce any performance penalties when assertions are not needed.

=head1 KEYWORDS

=head2 assert

    assert(EXPR)
    assert(EXPR, MESSAGE)

EXPR can be any scalar expression, including one that uses C<and>, C<or> or C<xor>.

As in any call, an operator that takes a list, such as C<not> or C<grep>, takes the comma after it too, so the message is read as part of its arguments. Put such an expression in parentheses: C<< assert((grep { $_ } @items), "no item") >>.

If EXPR is truthy in scalar context, then happens nothing. Otherwise, it dies with a user-friendly error message.

Here are some examples:

    my ($fruit, $count, $x) = ("apple", 123, 1);
    assert($fruit eq "banana");  # => Assertion failed ("apple" eq "banana")
    assert($count != 123);       # => Assertion failed (123 != 123)
    assert($x > 10);             # => Assertion failed (1 > 10)

Perl folds a comparison of two literals before C<assert> sees it, so the message of C<< assert(1 > 10) >> shows the folded result, such as C<false>, instead of the operands.

You can provide a custom error message as the second argument:

    assert($x > 0, "x must be positive");
    # => x must be positive

The message expression is lazily evaluated. It is only evaluated when the assertion fails.
This is equivalent to:

    $cond || do { die $msg }

This means you can use expensive computations or side effects in the message without worrying about performance when the assertion passes:

    assert($x > 0, expensive_debug_info());
    # expensive_debug_info() is NOT called if $x > 0

=head1 METHODS

=head2 Importing

    use Syntax::Keyword::Assert;

Importing the module enables the C<assert> keyword in the current lexical scope (see L</Unimporting> below).

C<assert> is enabled per lexical scope via C<import_into>, so you can build a "toolkit" module that re-exports it to your users, the same way L<Object::Pad> or L<Syntax::Keyword::Try> do:

    package MyToolkit;

    use Syntax::Keyword::Assert ();

    sub import {
        my $class  = shift;
        my $caller = caller;

        Syntax::Keyword::Assert->import_into( $caller );
        # ... enable other keywords/pragmas here too
    }

Now C<use MyToolkit;> gives the caller the C<assert> keyword as well, without them having to C<use Syntax::Keyword::Assert> directly.

=head2 Unimporting

The C<assert> keyword is lexically scoped. You can disable it for the rest of the enclosing scope with:

    use Syntax::Keyword::Assert;

    assert(1);  # ok

    no Syntax::Keyword::Assert;

    assert(1);  # => Undefined subroutine &main::assert called ...

Once unimported, C<assert> is no longer recognised as a keyword; it is parsed as an ordinary function call instead, which dies at runtime unless a subroutine of that name exists.

=head1 SEE ALSO

=over 4

=item L<PerlX::Assert>

This module also uses keyword plugin, but it depends on L<Keyword::Simple>. And this module's error message does not include the failed expression.

=item L<Devel::Assert>

This module provides a similar functionality, but it does not use a keyword plugin.

=back

=head1 LICENSE

Copyright (C) kobaken.

This library is free software; you can redistribute it and/or modify
it under the same terms as Perl itself.

=head1 AUTHOR

kobaken E<lt>kentafly88@gmail.comE<gt>

=cut

