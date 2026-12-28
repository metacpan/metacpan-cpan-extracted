package Perl::Critic::Policy::Variables::ProhibitSliceDeleteUnderNoAutovivification 0.002;

# ABSTRACT: Delete one key at a time where no autovivification covers delete.

use strict;
use warnings FATAL => 'all';

use 5.014;

use re '/aa';

use Readonly;

use Perl::Critic::Autovivification qw{ pragmas_in is_covered };
use Perl::Critic::Utils            qw{ :severities is_function_call };
use parent                         qw{Perl::Critic::Policy};


Readonly::Scalar my $DESC => q{Slice delete under "no autovivification"};
Readonly::Scalar my $EXPL => q{autovivification 0.18 misreads the stack of a slice delete: an empty key list breaks the expression around it, } . q{and an undefined last key skips the delete.  Write "delete $h{$_} for LIST" instead};

Readonly::Hash my %SLICE_SIGIL => map { $_ => 1 } qw{ @ % };
Readonly::Hash my %COMMA       => map { $_ => 1 } ( q{,}, '=>' );


sub supported_parameters {
    return (
        {
            name           => 'equivalent_modules',
            description    => q{Modules whose use counts as "no autovivification"},
            default_string => q{},
            behavior       => 'string list',
        },
    );
}


sub default_severity { return $SEVERITY_HIGH }


sub default_themes { return qw{ bugs } }


sub applies_to { return 'PPI::Document' }


sub violates {
    my ( $self, $elem, $doc ) = @_;

    my $words   = $doc->find( sub { $_[1]->isa('PPI::Token::Word') && $_[1]->content eq 'delete' } ) or return;
    my @pragmas = pragmas_in( $doc, $self->{_equivalent_modules} )                                   or return;

    my @violations;
    foreach my $word (@$words) {
        next if !is_function_call($word);
        my $keys = _slice_keys($word) or next;
        next if _is_literal_list($keys);
        next if !is_covered( $word, 'delete', \@pragmas );
        push @violations, $self->violation( $DESC, $EXPL, $word );
    }
    return @violations;
}

# The subscript of the slice that the delete at $word deletes, or nothing when
# it deletes an element.
sub _slice_keys {
    my ($word) = @_;

    my $first = $word->snext_sibling or return;
    $first = $first->snext_sibling if $first->isa('PPI::Token::Word') && $first->content eq 'local';
    if ( $first && $first->isa('PPI::Structure::List') ) {
        my ($inside) = $first->schildren;
        $first = $inside && $inside->schild(0);
    }
    return if !$first;

    my @pieces = _term_from($first);
    return if @pieces < 2;

    # PPI reads the braces of %h{...} as a block, not a subscript.
    my $keys = $pieces[-1];
    return       if !( $keys->isa('PPI::Structure::Subscript') || $keys->isa('PPI::Structure::Block') );
    return $keys if _is_slice_sigil( $pieces[-2] );
    return $keys if @pieces == 3 && _is_slice_sigil( $pieces[0] );
    return;
}

# $first and the pieces of one variable, cast or subscript chain after it.
sub _term_from {
    my ($first) = @_;

    my @pieces;
    for ( my $piece = $first; $piece; $piece = $piece->snext_sibling ) {
        last if !_is_term_piece($piece);
        push @pieces, $piece;
    }
    return @pieces;
}

sub _is_term_piece {
    my ($piece) = @_;

    return 1 if $piece->isa('PPI::Token::Cast')          || $piece->isa('PPI::Token::Symbol');
    return 1 if $piece->isa('PPI::Structure::Subscript') || $piece->isa('PPI::Structure::Block');
    return $piece->isa('PPI::Token::Operator') && $piece->content eq '->';
}

# Whether $piece is the @ or % that makes a slice: a cast, or the sigil of a
# variable as written, which for $h[0] PPI's symbol_type would give as @.
sub _is_slice_sigil {
    my ($piece) = @_;

    return $SLICE_SIGIL{ $piece->content } if $piece->isa('PPI::Token::Cast');
    return $piece->isa('PPI::Token::Symbol') && $SLICE_SIGIL{ $piece->raw_type };
}

# Whether the subscript $keys holds at least one key, and only literals.
sub _is_literal_list {
    my ($keys) = @_;

    # A lone bareword in braces is a string, where a word with anything after
    # it, even an empty list, is a call.
    my @statements = $keys->schildren;
    my @inside     = @statements == 1 ? $statements[0]->schildren : ();
    return 1 if @inside == 1 && $inside[0]->isa('PPI::Token::Word') && $keys->start->content eq '{';

    my @tokens = _significant_tokens($keys);

    my $count = 0;
    foreach my $token (@tokens) {
        if ( $token->isa('PPI::Token::QuoteLike::Words') ) {
            my @words = $token->literal;
            $count += @words;
        }
        elsif ( $token->isa('PPI::Token::Quote') || $token->isa('PPI::Token::Number') ) {
            $count++;
        }
        elsif ( !( $token->isa('PPI::Token::Operator') && $COMMA{ $token->content } ) ) {
            return;
        }
    }
    return $count > 0;
}

# The significant tokens inside $structure, through any statements and lists.
sub _significant_tokens {
    my ($structure) = @_;

    my @todo = $structure->schildren;
    my @tokens;
    while ( my $next = shift @todo ) {
        if ( $next->isa('PPI::Token') ) {
            push @tokens, $next;
            next;
        }
        unshift @todo, $next->schildren;
    }
    return @tokens;
}

1;

__END__

=pod

=encoding UTF-8

=head1 NAME

Perl::Critic::Policy::Variables::ProhibitSliceDeleteUnderNoAutovivification - Delete one key at a time where no autovivification covers delete.

=head1 VERSION

version 0.002

=head1 Perl::Critic::Policy::Variables::ProhibitSliceDeleteUnderNoAutovivification

=head2 DESCRIPTION

The C<autovivification> pragma, through version 0.18, replaces each C<delete>
in its scope with a check that reads the wrong item of the stack for a slice.
So a slice delete goes wrong in two ways when the C<delete> category is on:

    no autovivification;

    sub forget { my @gone; delete @seen{@gone}; return }
    $cache{$key} //= do { forget(); build() };
    # Modification of a read-only value attempted

    delete @h{ 'b', undef };
    # deletes nothing, not even $h{b}

When the list of keys is empty, the check takes an item of the expression
around the call for the container.  If that item is undefined, as the target
of a C<//=> or a C<||=> is, the check puts the read-only undef in its place.
The assignment then dies.  When the last key is undefined, the check skips the
whole delete, and says nothing.

RT #184400 for the pragma has a patch, but no release of the pragma fixes it.
Delete one key at a time, which the pragma handles correctly:

    delete $seen{$_} for @gone;                                    # OK!
    my @values = map { delete $h{$_} } @keys;                      # OK!

=head2 PROHIBITED

Each of these, with a key list that is not only literals, where a
C<no autovivification> that turns on C<delete> is in scope:

    delete @h{@keys}          # a hash slice
    delete @a[@indexes]       # an array slice
    delete %h{@keys}          # a key/value slice
    delete @$r{@keys}         # a slice through a reference
    delete @{ $x->{y} }{@keys}
    delete $r->@{@keys}       # a postfix slice, and ->%{...} and ->@[...]
    delete local @h{@keys}

A key list of literals is never empty, and its last key is never undefined.
So the policy does not report a key list made only of quoted strings, C<qw()>
lists with words in them, numbers, and a lone bareword in braces:

    delete @h{qw(name size)};                                      # OK!
    delete @a[ 0, 1 ];                                             # OK!

=head2 SCOPE AND CATEGORIES

The policy reads the scope and the categories of the pragma as
L<Perl::Critic::Policy::Variables::RequireNoAutovivification> does.  Only the
C<delete> category installs the check, so C<no autovivification 'fetch'> alone
does not make a slice delete unsafe.

=head1 CONFIGURATION

C<equivalent_modules> names modules that turn the default categories on in
the scope of the code that uses them, the way some bundles of pragmas do.  A
C<use> of one of them counts as C<no autovivification;>.

    [Variables::ProhibitSliceDeleteUnderNoAutovivification]
    equivalent_modules = My::Kit

=head2 METHODS

=head3 supported_parameters

C<equivalent_modules>, as L</CONFIGURATION> describes it.

Returns a list of HashRef, one for each parameter.

    my @parameters = $policy->supported_parameters();

=head3 default_severity

High: the delete dies far from its cause, or deletes nothing and says
nothing.

Returns Int, the severity.

    my $severity = $policy->default_severity();

=head3 default_themes

C<bugs>.

Returns a list of Str, the themes.

    my @themes = $policy->default_themes();

=head3 applies_to

The document, because whether a delete is unsafe depends on the pragmas
around it.

Returns a list of Str, the classes of PPI element that L</violates> gets.

    my @classes = $policy->applies_to();

=head3 violates

One violation for each slice delete with keys that are not only literals,
under a pragma that turns on C<delete>, at the word C<delete>.

Returns a list of Perl::Critic::Violation objects, which is empty when no
such delete is in the document.

    my @violations = $policy->violates( $doc, $doc );

=head1 SEE ALSO

Please see those modules/websites for more information related to this module.

=over 4

=item *

L<Perl::Critic::Policy::Variables::RequireNoAutovivification|Perl::Critic::Policy::Variables::RequireNoAutovivification>

=back

=head1 BUGS

Please report any bugs or feature requests on the bugtracker website
L<https://github.com/Troglodyne-Internet-Widgets/perl-critic-policy-requirenoautovivification/issues>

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
