package Perl::Critic::Policy::BuiltinFunctions::ProhibitIndirectBooleanGrep 0.002;

# ABSTRACT: Use any or first, not a sub that returns a grep, for truth or the first match.

use strict;
use warnings FATAL => 'all';
use 5.014;
use re '/aa';
use Readonly;
use Perl::Critic::Distribution      ();
use Perl::Critic::Distribution::PPI qw{ packages_in package_at };
use Perl::Critic::Utils             qw{ :severities };

use parent qw{Perl::Critic::Policy};


Readonly::Scalar my $DESC_TRUTH => q{A sub that returns a grep, tested for truth};
Readonly::Scalar my $EXPL_TRUTH => q{Use List::Util::any, which stops at the first match};
Readonly::Scalar my $DESC_FIRST => q{A sub that returns a grep, for its first element};
Readonly::Scalar my $EXPL_FIRST => q{Use List::Util::first, which stops at the first match};

Readonly::Hash my %CONDITIONAL => map { $_ => 1 } qw{ if elsif unless while until };
Readonly::Hash my %NEGATION    => map { $_ => 1 } qw{ ! not };
Readonly::Hash my %LOGICAL     => map { $_ => 1 } qw{ && || and or };

# Change it when what the collector returns changes shape.
Readonly::Scalar my $DATA_FORMAT => 1;

# The part of a name after its last ::, which is all of a bare name.
my $bare_name = sub {
    my ($name) = @_;
    my $at     = rindex $name, '::';
    return $at < 0 ? $name : substr $name, $at + 2;
};


sub supported_parameters { return () }


sub default_severity { return $SEVERITY_LOW }


sub default_themes { return qw{ performance } }


sub applies_to { return 'PPI::Document' }


sub initialize_if_enabled {
    my ( $self, $config ) = @_;

    Perl::Critic::Distribution->register(
        name    => __PACKAGE__,
        version => join( q{/}, $DATA_FORMAT, Perl::Critic::Distribution->stamp(__FILE__) // q{} ),
        collect => sub {
            my ($ppi) = @_;
            my @names;
            foreach my $sub ( grep_subs_in( $ppi, packages_in($ppi) ) ) {
                push @names, $sub->[1] if !$sub->[0]->type;
            }
            return { grep_subs => \@names };
        },
    );
    return $self->SUPER::initialize_if_enabled($config);
}


sub violates {
    my ( $self, undef, $doc ) = @_;

    # The subs of this file by the name that a call here uses, and those of
    # the rest of the distribution by their full name.
    my $packages = packages_in($doc);
    my %local;
    foreach my $sub ( grep_subs_in( $doc, $packages ) ) {
        $local{ $sub->[0]->name } = 1;
    }
    my %remote;
    my $filename = $doc->filename;
    if ( my $dist = defined $filename && Perl::Critic::Distribution->for_file($filename) ) {
        %remote = map {
            map { ( $_ => 1 ) }
              @{ $_->{grep_subs} }
        } values %{ $dist->collected(__PACKAGE__) };
    }
    return if !%local && !%remote;

    # The last part of each full name, so that a word that cannot be one is
    # passed over before its package is looked for.
    my %bare;
    foreach my $full_name ( keys %remote ) {
        $bare{ $bare_name->($full_name) } = 1;
    }

    my @violations;
    foreach my $word ( @{ $doc->find('PPI::Token::Word') || [] } ) {
        my $name = $word->content;
        next if !$local{$name} && !$bare{ $bare_name->($name) };
        my $full = index( $name, '::' ) >= 0 ? $name : package_at( $word, $packages ) . "::$name";
        next if !$local{$name} && !$remote{$full};
        next if !is_call($word);

        my $use = use_of($word) or next;
        push @violations, $use eq 'first'
          ? $self->violation( $DESC_FIRST, $EXPL_FIRST, $word )
          : $self->violation( $DESC_TRUTH, $EXPL_TRUTH, $word );
    }
    return @violations;
}


sub grep_subs_in {
    my ( $ppi, $packages ) = @_;

    my @found;
    foreach my $sub ( @{ $ppi->find('PPI::Statement::Sub') || [] } ) {
        my $block = $sub->block or next;
        next if $block->find_any( sub { $_[1]->isa('PPI::Token::Word') && $_[1]->content eq 'wantarray' } );
        next if !returns_grep($block);

        my $name = $sub->name;
        push @found, [ $sub, index( $name, '::' ) >= 0 ? $name : package_at( $sub, $packages ) . "::$name" ];
    }
    return @found;
}


sub returns_grep {
    my ($block) = @_;

    my $starts_grep = sub {
        my ( $statement, $skip ) = @_;
        my @parts = $statement->schildren;
        shift @parts if $skip;
        return @parts && $parts[0]->isa('PPI::Token::Word') && $parts[0]->content eq 'grep';
    };

    my $returns = $block->find( sub { $_[1]->isa('PPI::Statement::Break') && ( $_[1]->schild(0) // q{} ) eq 'return' } ) || [];
    foreach my $return (@$returns) {
        next if !$starts_grep->( $return, 1 );

        # One inside an inner sub returns from that sub.
        my $inner = 0;
        for ( my $up = $return->parent; $up && $up != $block; $up = $up->parent ) {
            $inner ||= $up->isa('PPI::Statement::Sub') || ( $up->isa('PPI::Structure::Block') && ( $up->sprevious_sibling // q{} ) eq 'sub' );
        }
        return 1 if !$inner;
    }

    my $last = ( grep { $_->isa('PPI::Statement') } $block->schildren )[-1];
    return $last && ref $last eq 'PPI::Statement' && $starts_grep->( $last, 0 );
}


sub is_call {
    my ($word) = @_;

    my $parent = $word->parent;
    return 0 if $parent->isa('PPI::Statement::Sub');
    my $before = $word->sprevious_sibling;
    return 0 if $before && $before->isa('PPI::Token::Operator') && $before->content eq '->';
    my $after = $word->snext_sibling;
    return 0 if $after          && $after->isa('PPI::Token::Operator')               && $after->content eq '=>';
    return 0 if $parent->parent && $parent->parent->isa('PPI::Structure::Subscript') && $parent->schildren == 1;
    return 1;
}


sub tested_by_modifier {
    my ( $parts, $at, $before ) = @_;

    my $modifier;
    foreach my $index ( 1 .. $at - 1 ) {
        next if !$parts->[$index]->isa('PPI::Token::Word') || !$CONDITIONAL{ $parts->[$index]->content };
        $modifier = $index;
        last;
    }
    return 0 if !defined $modifier;
    return 1 if $before == $parts->[$modifier];
    return 0 if !$LOGICAL{ $before->content };
    foreach my $part ( @{$parts}[ $modifier + 1 .. $at - 1 ] ) {
        return 0 if $part->isa('PPI::Token::Operator') && !$LOGICAL{ $part->content } && !$NEGATION{ $part->content };
    }
    return 1;
}


sub use_of {
    my ($word) = @_;

    # The call as an operand: the word, and its argument list when it has one.
    my $end = $word->snext_sibling;
    $end = $word if !( $end && $end->isa('PPI::Structure::List') );

    my $before    = $word->sprevious_sibling;
    my $statement = $word->parent;

    # The semicolon that ends the statement is not a thing after the call.
    my $after = $end->snext_sibling;
    undef $after if $after && $after->isa('PPI::Token::Structure') && $after->content eq ';';

    return 'truth' if $before && $NEGATION{ $before->content };
    return 'truth' if $after && $after->content eq '?' && ( !$before || $before->content eq '=' || $before->content eq 'return' );

    # In a condition, alone or among logical operators and their operands.
    my $holder = $statement->parent;
    if ( $holder && $holder->isa('PPI::Structure::Condition') ) {
        my $only_logic = 1;
        foreach my $part ( $statement->schildren ) {
            next            if $part == $word             || $part == $end;
            next            if $LOGICAL{ $part->content } || $NEGATION{ $part->content };
            $only_logic = 0 if $part->isa('PPI::Token::Operator');
        }
        return 'truth' if $only_logic;
    }

    # After a postfix modifier, by place among the parts of the statement,
    # because a statement can wrap.
    my @parts = $statement->schildren;
    my ($at) = grep { $parts[$_] == $word } 0 .. $#parts;
    return 'truth' if tested_by_modifier( \@parts, $at, $before );

    # The left of a logical operator that starts the statement, as in a check
    # followed by or die.
    return 'truth' if !$before && $after && $LOGICAL{ $after->content } && $statement->schild(0) == $word;

    # A list of one scalar on the left of the assignment, declared or not.
    if ( $before && $before->content eq '=' && !$after ) {
        my $target = $before->sprevious_sibling;
        if ( $target && $target->isa('PPI::Structure::List') ) {
            my @symbols = @{ $target->find('PPI::Token::Symbol') || [] };
            return 'first' if @symbols == 1 && $symbols[0]->raw_type eq '$';
        }
    }
    return;
}

1;

__END__

=pod

=encoding UTF-8

=head1 NAME

Perl::Critic::Policy::BuiltinFunctions::ProhibitIndirectBooleanGrep - Use any or first, not a sub that returns a grep, for truth or the first match.

=head1 VERSION

version 0.002

=head1 DESCRIPTION

C<BuiltinFunctions::ProhibitBooleanGrep> reports a C<grep> whose result is
only tested for truth, because C<any> from L<List::Util> stops at the first
match and the C<grep> reads the whole list.  It cannot see the same C<grep>
one call away:

    my sub waiting { return grep { !$out{$_} } @found }
    ...
    while ( waiting() ) { ... }    # reported

This policy reports such a call.  The result of the sub is a C<grep>: the
value of a C<return>, or its last statement.  The call is reported where the
caller uses only whether the result is empty, and where it uses only the first
element, which C<first> finds without reading the rest:

    my ($next) = waiting();        # reported

The report is at the call and not at the sub, because the same sub can be
right for a caller that wants the list.  The fix is usually a second sub, or
C<any> or C<first> at the call.

=head2 Where the sub can be

In the same file, by its name.  In another file of the same distribution,
which L<Perl::Critic::Distribution> reads: a package sub, called by its full
name, as C<Some::hits()>, or by its bare name from the same package.  A policy
that reads the distribution through the same library shares its parse.

=head2 Truth

A call is tested for truth when it is, or is an operand of C<!>, C<not>,
C<&&>, C<||>, C<and> or C<or> inside, the condition of C<if>, C<elsif>,
C<unless>, C<while> or C<until>, of a postfix modifier, or of a ternary.  So is
a call under C<!> or C<not> anywhere, and the left operand of C<and>, C<or>,
C<&&> or C<||> that starts a statement, such as C<check() or die>.

=head2 What it leaves alone

A call in list context, a count, a comparison, or a call through
C<scalar()>.  A sub that asks C<wantarray>, because it chooses its own result
for scalar context.  A C<grep> that reaches the return through a variable, and
one inside an inner anonymous sub.  A method call, because the method that
runs can be another sub of the same name.  A bare call of a sub from another
file in another package, because what it imports is not known.  A C<map>, for
which there is no C<any> to use instead.

=head1 CONFIGURATION

This Policy is not configurable except for the standard options.

=head2 METHODS

=head3 supported_parameters

None but the standard options.

Returns an empty list of HashRefs.

    my @parameters = $policy->supported_parameters;

=head3 default_severity

Low: the C<grep> reads more of the list than it must, but its answer is right.

Returns Int, the C<$SEVERITY_LOW> of L<Perl::Critic::Utils>.

    my $severity = $policy->default_severity;

=head3 default_themes

C<performance>.

Returns a list of strings, the names of the themes.

    my @themes = $policy->default_themes;

=head3 applies_to

The whole document, because a call can come before the sub that it calls.

Returns Str, the class C<PPI::Document>.

    my $class = $policy->applies_to;

=head3 initialize_if_enabled

Registers what this policy needs from each file of a distribution with
L<Perl::Critic::Distribution>: the package subs whose value is a C<grep>.  A
lexical sub is left out, because no other file can call it.

Returns 1, from C<initialize_if_enabled> of L<Perl::Critic::Policy>, so that
the policy runs.

    my $enabled = $policy->initialize_if_enabled($config);

=head3 violates

One violation for each call of a sub whose value is a C<grep>, where the caller
uses only its truth or its first element.

Returns a list of Perl::Critic::Violation objects, one for each such call in
the document.

    my @violations = $policy->violates( $doc, $doc );

=head2 FUNCTIONS

The steps of C<violates>, for its tests.

=head3 grep_subs_in

    my @found = grep_subs_in( $ppi, packages_in($ppi) );

Each sub of a document whose value is a C<grep>, as a pair of its statement
and its full name.  A sub that asks C<wantarray> is not one.

Returns a list of ArrayRefs, each of the PPI::Statement::Sub object and the
full name of the sub as a string.

=head3 returns_grep

Whether the value of a block is a C<grep>: the value of a C<return> anywhere in
it, or its last statement.  Not a C<return> inside an inner sub, which returns
from that sub.

Returns a true value when it is, and a false one otherwise.

    my $returns = returns_grep( $sub->block );

=head3 is_call

Whether a word is a call of a sub by that name, and not a method, a hash key,
the left of a fat comma, or the name in a sub statement.

Returns 1 when the word is a call, and 0 otherwise.

    my $call = is_call($word);

=head3 tested_by_modifier

Whether the call, at index C<$at> of the parts of its statement, is the
condition of a postfix modifier, or on the left of logical operators that make
up the condition.  C<$before> is the part just before the call.

Returns 1 when it is, and 0 otherwise.

    my $tested = tested_by_modifier( \@parts, $at, $before );

=head3 use_of

How the caller uses the result of a call: C<truth>, C<first>, or nothing.
L</Truth> says when a call is tested for truth.

Returns Str, C<truth> or C<first>, or an empty list when the caller uses the
whole result.

    my $use = use_of($word);

=head1 BUGS

Please report any bugs or feature requests on the bugtracker website
L<https://github.com/Troglodyne-Internet-Widgets/perl-critic-policy-prohibitindirectbooleangrep/issues>

When submitting a bug or request, please include a test-file or a
patch to an existing test-file that illustrates the bug or desired
feature.

=head1 AUTHORS

Current Maintainers:

=over 4

=item *

George S. Baugh <george@troglodyne.net>

=back

=head1 CONTRIBUTORS

=for stopwords troglodyne-bot troglodyne-robot

=over 4

=item *

troglodyne-bot <troglodyne-bot@users.noreply.github.com>

=item *

troglodyne-robot <trogbot@troglodyne.net>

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
