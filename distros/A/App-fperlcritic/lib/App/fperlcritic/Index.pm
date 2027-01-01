package App::fperlcritic::Index 0.006;

# ABSTRACT: A flat index of a PPI document, and the find that reads it

use 5.014;

use strict;
use warnings FATAL => 'all';

no autovivification;

use re '/aa';

use Class::Method::Modifiers ();
use Hash::Util::FieldHash    ();
use PPI                      ();    ## no critic (ProhibitUnusedImports) -- install wraps the subs of PPI::Node, which must be loaded first
use Scalar::Util             ();


Hash::Util::FieldHash::fieldhash( my %INDEX );

my @MUTATORS = qw{ add_element remove_child __insert_before_child __insert_after_child __replace_child };

my $installed;

# Make find and find_first of PPI::Node read the index of the document, and
# make each change to a tree throw away the index of its document.  A second
# call does nothing.
# @returns Bool  true
# @example App::fperlcritic::Index->install;
sub install {
    my ($class) = @_;
    return 1 if $installed++;

    foreach my $mutator (@MUTATORS) {
        Class::Method::Modifiers::install_modifier( 'PPI::Node', 'before', $mutator, sub { $class->forget(@_) } );
    }

    foreach my $method (qw{ find find_first }) {
        Class::Method::Modifiers::install_modifier(
            'PPI::Node', 'around', $method,
            sub {
                my ( $orig, $node, @query ) = @_;
                my $want  = @query == 1 ? $class->_wanted( $query[0] ) : undef;
                my $index = $want       ? $class->of($node)            : undef;
                return $orig->( $node, @query ) if !$index || !$index->_covers($node);
                return $index->$method( $node, $want );
            }
        );
    }
    return 1;
}

# Whether install was called in this process.
# @returns Bool  true when find and find_first read the index
# @example App::fperlcritic::Index->of($ppi) if App::fperlcritic::Index->installed;
sub installed {
    return !!$installed;
}

# Throw away the index of the document of each element given.
# @param   @elements  PPI::Element  each element whose document changed
# @returns Bool  true
# @example App::fperlcritic::Index->forget($document);
sub forget {
    my ( $class, @elements ) = @_;
    foreach my $element (@elements) {
        next if !Scalar::Util::blessed($element) || !$element->isa('PPI::Element');
        delete $INDEX{ $element->top };
    }
    return 1;
}

# The index of the document of a node, built if it has none.
# @param   node  PPI::Node  any node of the document
# @returns InstanceOf["App::fperlcritic::Index"]|Undef  the index, or undef when the node is in no document
# @example my $index = App::fperlcritic::Index->of($statement);
sub of {
    my ( $class, $node ) = @_;
    my $top = $node->top;
    return if !$top->isa('PPI::Document');
    return $INDEX{$top} //= $class->_build($top);
}

# The query that find takes, as a class name or a code reference: undef for
# a query that PPI must answer, such as one with a bad class.
sub _wanted {
    my ( $class, $query ) = @_;
    return $query if ref $query eq 'CODE';
    return        if !defined $query || ref $query;
    my $name = substr( $query, 0, 5 ) eq 'PPI::' ? $query : "PPI::$query";
    return if !$name->isa('PPI::Element');
    return $name;
}

sub _build {
    my ( $class, $document ) = @_;
    my ( @elements, %position, @end, %by_class );

    # Each entry is a node, and the place of the next of its children.
    my @stack = ( [ $document, 0, [ $class->_children_of($document) ] ] );
    while (@stack) {
        my $frame = $stack[-1];
        my ( undef, $next, $children ) = @$frame;
        if ( $next >= @$children ) {
            pop @stack;
            $end[ $frame->[3] ] = scalar @elements if defined $frame->[3];
            next;
        }
        $frame->[1]++;
        my $child = $children->[$next];
        my $at    = scalar @elements;
        push @elements, $child;
        $position{ Scalar::Util::refaddr($child) } = $at;
        push @{ $by_class{ ref $child } }, $at;
        if ( $child->isa('PPI::Node') ) {
            push @stack, [ $child, 0, [ $class->_children_of($child) ], $at ];
        }
        else {
            $end[$at] = $at + 1;
        }
    }

    return bless { elements => \@elements, position => \%position, end => \@end, by_class => \%by_class, of_class => {} }, $class;
}

# The children of a node in the order of find: the braces of a structure
# come before and after its children.
sub _children_of {
    my ( $class, $node ) = @_;
    return @{ $node->{children} } if !$node->isa('PPI::Structure');
    return ( ( $node->{start} // () ), @{ $node->{children} }, ( $node->{finish} // () ) );
}

# Whether the index holds a node, as it does unless the tree changed behind
# the back of PPI.
sub _covers {
    my ( $self, $node ) = @_;
    return $node->isa('PPI::Document') || defined $self->{position}{ Scalar::Util::refaddr($node) };
}

# The positions of the descendants that find visits from a node: all of its
# subtree but itself and, for a structure, its own braces.
sub _range {
    my ( $self, $node ) = @_;
    my ( $first, $last );
    if ( $node->isa('PPI::Document') ) {
        ( $first, $last ) = ( 0, scalar @{ $self->{elements} } );
    }
    else {
        my $at = $self->{position}{ Scalar::Util::refaddr($node) };
        ( $first, $last ) = ( $at + 1, $self->{end}[$at] );
    }
    if ( $node->isa('PPI::Structure') ) {
        $first++ if $node->{start};
        $last--  if $node->{finish};
    }
    return ( $first, $last );
}

# The positions of the elements of a class and its subclasses, in order.
sub _of_class {
    my ( $self, $name ) = @_;
    return $self->{of_class}{$name} //= [
        sort { $a <=> $b }
        map  { @{ $self->{by_class}{$_} } }
        grep { $_->isa($name) } keys %{ $self->{by_class} }
    ];
}

# The first place in a sorted list whose value is not below a bound.
sub _lower_bound {
    my ( $class, $list, $bound ) = @_;
    my ( $low, $high ) = ( 0, scalar @$list );
    while ( $low < $high ) {
        my $middle = ( $low + $high ) >> 1;
        if   ( $list->[$middle] < $bound ) { $low  = $middle + 1 }
        else                               { $high = $middle }
    }
    return $low;
}

# What PPI::Node::find gives for a query, read from the index.
# @param   node  PPI::Node  the node to search below
# @param   want  Str|CodeRef  a class name with its PPI:: prefix, or the code that judges each element
# @returns Str|ArrayRef  the elements found, or '' when none is found, or undef when the code dies
# @example my $words = App::fperlcritic::Index->of($node)->find( $node, 'PPI::Token::Word' );
sub find {
    my ( $self, $node, $want ) = @_;
    my ( $first, $last ) = $self->_range($node);
    my $elements = $self->{elements};
    my @found;

    if ( !ref $want ) {
        my $list = $self->_of_class($want);
        for ( my $i = $self->_lower_bound( $list, $first ); $i < @$list && $list->[$i] < $last; $i++ ) {
            push @found, $elements->[ $list->[$i] ];
        }
        return @found ? \@found : q{};
    }

    my $end = $self->{end};
    my $at  = $first;
    eval {
        while ( $at < $last ) {
            my $verdict = $want->( $node, $elements->[$at] );
            push @found, $elements->[$at] if $verdict;
            $at = defined $verdict ? $at + 1 : $end->[$at];
        }
        1;
    } or return;
    return @found ? \@found : q{};
}

# What PPI::Node::find_first gives for a query, read from the index.
# @param   node  PPI::Node  the node to search below
# @param   want  Str|CodeRef  a class name with its PPI:: prefix, or the code that judges each element
# @returns Str|PPI::Element  the first element found, or '' when none is found, or undef when the code dies
# @example my $word = App::fperlcritic::Index->of($node)->find_first( $node, 'PPI::Token::Word' );
sub find_first {
    my ( $self, $node, $want ) = @_;
    my ( $first, $last ) = $self->_range($node);
    my $elements = $self->{elements};

    if ( !ref $want ) {
        my $list = $self->_of_class($want);
        my $i    = $self->_lower_bound( $list, $first );
        return $i < @$list && $list->[$i] < $last ? $elements->[ $list->[$i] ] : q{};
    }

    my $end = $self->{end};
    my $at  = $first;
    my $found;
    eval {
        while ( $at < $last ) {
            my $verdict = $want->( $node, $elements->[$at] );
            if ($verdict) { $found = $elements->[$at]; last }
            $at = defined $verdict ? $at + 1 : $end->[$at];
        }
        1;
    } or return;
    return $found // q{};
}

1;

__END__

=pod

=encoding UTF-8

=head1 NAME

App::fperlcritic::Index - A flat index of a PPI document, and the find that reads it

=head1 VERSION

version 0.006

=head1 SYNOPSIS

    use App::fperlcritic::Index;
    use PPI;
    App::fperlcritic::Index->install;

    my $document = PPI::Document->new('lib/Foo.pm');

    # Every find and find_first on a node of a PPI::Document now reads the
    # index of that document, and gives what PPI gives.
    my $subs = $document->find('PPI::Statement::Sub');

=head1 DESCRIPTION

C<find> and C<find_first> of L<PPI::Node> walk the tree with a queue, and
they ask C<isa> twice of each element that they visit.  A query that names a
class also compiles a string C<eval> on each call.  A check with many
policies walks a large document hundreds of times in this way.

This module keeps, for each L<PPI::Document>, one list of its elements in the
order in which C<find> visits them.  Beside each element it keeps the end of
its subtree, and for each class the positions of its elements.  A query that
names a class then costs a binary search.  A query with a code reference
calls that code on the same elements, in the same order, and skips the same
subtrees when the code returns undef.

The index of a document is built at its first query.  A change to its tree
through the methods of PPI throws it away, and the next query builds it
again.  Those methods all go through five subs of L<PPI::Node>, which this
module wraps.  Code that writes to the C<children> of a node directly must
call C<forget> for its document.  L<PPI::Lexer> does so while it builds a
tree, which is before any query.

An index holds its elements by strong references, as the document does, and
it goes when the document goes.

=head1 METHODS

=head2 find(node, want)

What PPI::Node::find gives for a query, read from the index.

=over 4

=item node

InstanceOf["PPI::Node"] - the node to search below

=item want

Str|CodeRef - a class name with its PPI:: prefix, or the code that judges each element

=back

Returns Str or ArrayRef, the elements found, or '' when none is found, or undef when the code dies.

    my $words = App::fperlcritic::Index->of($node)->find( $node, 'PPI::Token::Word' );

=head2 find_first(node, want)

What PPI::Node::find_first gives for a query, read from the index.

=over 4

=item node

InstanceOf["PPI::Node"] - the node to search below

=item want

Str|CodeRef - a class name with its PPI:: prefix, or the code that judges each element

=back

Returns Str, Str|PPI::Element  the first element found, or '' when none is found, or undef when the code dies.

    my $word = App::fperlcritic::Index->of($node)->find_first( $node, 'PPI::Token::Word' );

=head2 forget(elements)

Throw away the index of the document of each element given.

=over 4

=item @elements

InstanceOf["PPI::Element"] - each element whose document changed

=back

Returns Bool, true.

    App::fperlcritic::Index->forget($document);

=head2 install

Make find and find_first of PPI::Node read the index of the document, and make each change to a tree throw away the index of its document.  A second call does nothing.

Returns Bool, true.

    App::fperlcritic::Index->install;

=head2 installed

Whether install was called in this process.

Returns Bool, true when find and find_first read the index.

    App::fperlcritic::Index->of($ppi) if App::fperlcritic::Index->installed;

=head2 of(node)

The index of the document of a node, built if it has none.

=over 4

=item node

InstanceOf["PPI::Node"] - any node of the document

=back

Returns a App::fperlcritic::Index object or Undef, the index, or undef when the node is in no document.

    my $index = App::fperlcritic::Index->of($statement);

=head1 SEE ALSO

Please see those modules/websites for more information related to this module.

=over 4

=item *

L<App::fperlcritic|App::fperlcritic>

=back

=head1 BUGS

Please report any bugs or feature requests on the bugtracker website
L<https://github.com/Troglodyne-Internet-Widgets/app-fperlcritic/issues>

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
