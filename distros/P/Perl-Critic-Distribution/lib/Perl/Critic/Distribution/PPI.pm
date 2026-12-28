package Perl::Critic::Distribution::PPI 0.010;

# ABSTRACT: Questions about a PPI document that more than one policy asks.

use 5.014;

use strict;
use warnings FATAL => 'all';

use re '/aa';

use List::Util qw{ first };

use parent qw{Exporter};

our @EXPORT_OK = qw{ packages_in package_at passes_value_on };


sub packages_in {
    my ($ppi) = @_;
    return $ppi->find('PPI::Statement::Package') || [];
}


sub package_at {
    my ( $elem, $packages ) = @_;

    my $package = 'main';
    foreach my $statement (@$packages) {
        my $block = first { $_->isa('PPI::Structure::Block') } $statement->schildren;
        if ($block) {
            for ( my $up = $elem->parent; $up; $up = $up->parent ) {
                return $statement->namespace if $up == $block;
            }
            next;
        }
        my ( $line,    $col )    = @{ $statement->location }[ 0, 1 ];
        my ( $at_line, $at_col ) = @{ $elem->location }[ 0, 1 ];
        $package = $statement->namespace if $line < $at_line || ( $line == $at_line && $col < $at_col );
    }
    return $package;
}


sub passes_value_on {
    my ($statement) = @_;

    my $holder = $statement->parent;
    return 0 if $statement->snext_sibling || !$holder || !$holder->isa('PPI::Structure::Block');
    return 0 if !$holder->parent || $holder->parent->isa('PPI::Statement::Compound');
    return $holder;
}

1;

__END__

=pod

=encoding UTF-8

=head1 NAME

Perl::Critic::Distribution::PPI - Questions about a PPI document that more than one policy asks.

=head1 VERSION

version 0.010

=head1 SYNOPSIS

    use Perl::Critic::Distribution::PPI qw{ packages_in package_at passes_value_on };

    my ( $doc, $sub, $word );    # a PPI::Document, a sub statement and a word of it
    my $packages = packages_in($doc);
    my $full     = package_at( $sub, $packages ) . q{::} . $sub->name;

    my $block = passes_value_on( $word->statement );

=head1 DESCRIPTION

A policy that reads a whole distribution through L<Perl::Critic::Distribution>
keys each sub by its full name, so it must know the package that an element is
in.  A policy that follows a value must know whether a statement hands its
value to the block that holds it.  These functions answer those questions, so
that each policy does not carry a copy of them.

Nothing is exported unless it is named.

=head1 FUNCTIONS

=head2 packages_in

    my $packages = packages_in($doc);

The C<package> statements of a document, in order, for L</package_at>.  A
document is searched once, and not once for each element.

Returns an ArrayRef of PPI::Statement::Package, which is empty when the
document has none.

=head2 package_at

    my $package = package_at( $elem, packages_in($doc) );

The package that an element is in: that of the block of a C<package NAME { }>
around it, or else that of the last C<package NAME;> before it, or C<main>.

Returns a Str, the name of the package.

=head2 passes_value_on

    my $block = passes_value_on($statement);

Whether the value of a statement is the value of the block that holds it: it
is the last statement of a block that is not that of an C<if>, a loop or the
like, nor the file.  So the last statement of a sub, a C<do>, an C<eval> or a
C<map> passes its value on.

Returns a PPI::Structure::Block object or Int: the block that takes the value,
or 0 when the statement passes its value nowhere.  A caller can see from the
block whether it is a C<do> or an C<eval> whose own value then needs following.

=head1 SEE ALSO

Please see those modules/websites for more information related to this module.

=over 4

=item *

L<Perl::Critic::Distribution|Perl::Critic::Distribution>

=back

=head1 BUGS

Please report any bugs or feature requests on the bugtracker website
L<https://github.com/Troglodyne-Internet-Widgets/perl-critic-distribution/issues>

When submitting a bug or request, please include a test-file or a
patch to an existing test-file that illustrates the bug or desired
feature.

=head1 AUTHORS

Current Maintainers:

=over 4

=item *

George S. Baugh <george@troglodyne.net>

=back

=head1 COPYRIGHT AND LICENSE

Copyright (c) 2026 Troglodyne LLC


Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:
The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.
THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.

=cut
