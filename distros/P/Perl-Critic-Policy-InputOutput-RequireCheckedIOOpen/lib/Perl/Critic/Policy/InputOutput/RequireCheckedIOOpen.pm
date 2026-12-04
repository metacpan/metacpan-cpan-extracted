package Perl::Critic::Policy::InputOutput::RequireCheckedIOOpen 0.001;

# ABSTRACT: Check what IO::File->new and the other IO::* openers return.

use strict;
use warnings FATAL => 'all';
use 5.014;
use re '/aa';
use Readonly;
use List::Util                      qw{ any };
use Perl::Critic::Utils             qw{ :severities };
use Perl::Critic::Distribution::PPI qw{ passes_value_on };

use parent qw{Perl::Critic::Policy};


Readonly::Scalar my $DESC => q{The result of %s is not checked};
Readonly::Scalar my $EXPL => q{Write or die "...: $!" after it, or test the handle in the next statement, as RequireCheckedOpen asks of open};

Readonly::Array my @DEFAULT_CLASSES      => qw{ IO::File IO::Dir IO::Handle IO::Pipe IO::Socket IO::Socket::INET IO::Socket::UNIX IO::Socket::IP };
Readonly::Array my @DEFAULT_CONSTRUCTORS => qw{ new new_tmpfile new_from_fd };
Readonly::Array my @DEFAULT_METHODS      => qw{ open fdopen };

Readonly::Hash my %CHECKS     => map { $_ => 1 } qw{ or || // and && xor ? };
Readonly::Hash my %MODIFIER   => map { $_ => 1 } qw{ if unless while until };
Readonly::Hash my %DECLARATOR => map { $_ => 1 } qw{ my our state local };
Readonly::Hash my %STORES     => map { $_ => 1 } qw{ push unshift splice };
Readonly::Hash my %SEPARATOR  => map { $_ => 1 } ( q{,}, q{=>} );
Readonly::Hash my %HANDS_ON   => map { $_ => 1 } qw{ do eval };


sub supported_parameters {
    return (
        {
            name           => 'classes',
            description    => 'The classes whose constructors open a handle.',
            default_string => join( q{ }, @DEFAULT_CLASSES ),
            behavior       => 'string list',
        },
        {
            name           => 'constructors',
            description    => 'The class methods that open a handle.  new counts only with arguments.',
            default_string => join( q{ }, @DEFAULT_CONSTRUCTORS ),
            behavior       => 'string list',
        },
        {
            name           => 'methods',
            description    => 'The object methods that open a handle.',
            default_string => join( q{ }, @DEFAULT_METHODS ),
            behavior       => 'string list',
        },
    );
}


sub default_severity { return $SEVERITY_HIGHEST }


sub default_themes { return qw{ bugs maintenance } }


sub applies_to { return 'PPI::Token::Word' }


sub violates {
    my ( $self, $word ) = @_;

    my ( $first, $last, $name ) = $self->opener_at($word) or return;
    return if is_checked( $first, $last );
    return $self->violation( sprintf( $DESC, $name ), $EXPL, $word );
}


sub opener_at {
    my ( $self, $word ) = @_;
    no autovivification;

    my $arrow = $word->sprevious_sibling or return;
    return if !$arrow->isa('PPI::Token::Operator') || $arrow->content ne '->';
    my $invocant = $arrow->sprevious_sibling or return;

    my $method = $word->content;
    my $args   = $word->snext_sibling;
    undef $args if $args && !$args->isa('PPI::Structure::List');

    if ( $invocant->isa('PPI::Token::Word') ) {
        my $class = $invocant->content;
        return if !$self->{_classes}{$class};
        return if !$self->{_constructors}{$method} && !$self->{_methods}{$method};
        return if $method eq 'new'                 && !( $args && $args->schildren );
        return ( $invocant, $args // $word, "$class->$method" );
    }
    return if !$self->{_methods}{$method};
    return if !$invocant->isa('PPI::Token::Symbol') || $invocant->raw_type ne q{$};
    return if !$self->is_constructed( $invocant->symbol, $word );
    return ( $invocant, $args // $word, "->$method" );
}


sub is_constructed {
    my ( $self, $variable, $elem ) = @_;
    no autovivification;

    foreach my $statement ( statements_before($elem) ) {
        my $value = assignment_to( $statement, $variable ) or next;
        my ( $class, $arrow, $constructor ) = @$value;
        return 0 if !$class || !$class->isa('PPI::Token::Word') || !$self->{_classes}{ $class->content };
        return 0 if !$arrow || $arrow->content ne '->';
        return $constructor && $constructor->isa('PPI::Token::Word') && $self->{_constructors}{ $constructor->content } ? 1 : 0;
    }
    return 0;
}


sub is_checked {
    my ( $first, $last ) = @_;

    my $assigned;
    while (1) {
        my $after = $last->snext_sibling;
        if ( $after && $after->isa('PPI::Token::Operator') && !$SEPARATOR{ $after->content } ) {
            return $CHECKS{ $after->content } ? 1 : 0;
        }

        my $before = $first->sprevious_sibling;
        if ( !defined $assigned && $before && $before->isa('PPI::Token::Operator') && $before->content eq '=' ) {
            my @lhs;
            for ( my $at = $before->sprevious_sibling; $at; $at = $at->sprevious_sibling ) {
                unshift @lhs, $at if !( $at->isa('PPI::Token::Word') && $DECLARATOR{ $at->content } );
            }
            $assigned = canonical(@lhs);
            $first    = $first->parent->schild(0);
        }

        my $statement = $first->parent;
        my $holder    = $statement->parent;
        return 1 if $holder->isa('PPI::Structure::Condition') || $holder->isa('PPI::Structure::Subscript');
        return 0 if $holder->isa('PPI::Structure::Constructor');

        if ( $holder->isa('PPI::Structure::List') ) {
            my $callee = $holder->sprevious_sibling;
            return $STORES{ $callee->content } ? 0 : 1 if $callee && $callee->isa('PPI::Token::Word');

            # Parentheses that only group: read on from them.
            my @parts = $statement->schildren;
            return 0 if $parts[0] != $first || $parts[-1] != $last;
            ( $first, $last ) = ( $holder, $holder );
            next;
        }

        return 1 if !$holder->isa('PPI::Structure::Block') && !$holder->isa('PPI::Document');

        # A statement of its own.  Is the call the condition of a postfix
        # modifier?  A modifier after it is read by the statement after.
        for ( my $at = $first->sprevious_sibling; $at; $at = $at->sprevious_sibling ) {
            return 1 if $at->isa('PPI::Token::Word') && $MODIFIER{ $at->content };
        }
        return 1                                                      if $statement->isa('PPI::Statement::Break') && $statement->schild(0)->content eq 'return';
        return tests_variable( $statement->snext_sibling, $assigned ) if defined $assigned;

        my $lead = $statement->schild(0);
        if ( $lead != $first ) {
            return 0 if !$lead->isa('PPI::Token::Word') || $DECLARATOR{ $lead->content };
            return $STORES{ $lead->content } ? 0 : 1;
        }

        my $block   = passes_value_on($statement) or return 0;
        my $keyword = $block->sprevious_sibling;
        return 1 if !$keyword || !$keyword->isa('PPI::Token::Word') || !$HANDS_ON{ $keyword->content };
        ( $first, $last ) = ( $keyword, $block );
    }
    return 0;
}


sub statements_before {
    my ($elem) = @_;

    my @found;
    for ( my $node = $elem; $node; $node = $node->parent ) {
        push @found, $node if $node != $elem && $node->isa('PPI::Statement');
        for ( my $at = $node->sprevious_sibling; $at; $at = $at->sprevious_sibling ) {
            if ( $at->isa('PPI::Statement') ) {
                push @found, $at;
            }
            elsif ( $at->isa('PPI::Structure::Condition') ) {
                push @found, reverse grep { $_->isa('PPI::Statement') } $at->schildren;
            }
        }
    }
    return @found;
}


sub assignment_to {
    my ( $statement, $variable ) = @_;

    my @parts = $statement->schildren;
    shift @parts if @parts && $parts[0]->isa('PPI::Token::Word') && $DECLARATOR{ $parts[0]->content };
    if ( @parts >= 2 && $parts[0]->isa('PPI::Token::Symbol') && $parts[0]->symbol eq $variable && $parts[1]->isa('PPI::Token::Operator') && $parts[1]->content eq q{=} ) {
        return [ @parts[ 2 .. $#parts ] ];
    }
    return [] if $statement->isa('PPI::Statement::Variable') && any { $_ eq $variable } $statement->variables;
    return;
}


sub tests_variable {
    my ( $statement, $variable ) = @_;

    return 0 if !$statement;

    my @parts = $statement->schildren;
    my @tested;
    if ( $statement->isa('PPI::Statement::Compound') ) {
        @tested = grep { $_->isa('PPI::Structure::Condition') } @parts[ 0, 1 ];
    }
    else {
        foreach my $at ( 0 .. $#parts ) {
            my $part = $parts[$at];
            if ( $part->isa('PPI::Token::Word') && ( $part->content eq 'if' || $part->content eq 'unless' ) ) {
                @tested = @parts[ $at + 1 .. $#parts ];
                last;
            }
            if ( $part->isa('PPI::Token::Operator') && $CHECKS{ $part->content } ) {
                @tested = @parts[ 0 .. $at - 1 ];
                last;
            }
        }
    }
    return 0 if !@tested;

    # The variable as a whole word: not $fh in $fhs, nor in $fh->opened or
    # $fh{key}, which are other things.
    my $code = canonical(@tested);
    return $code =~ m{ (?:\A|[ ]) \Q$variable\E (?! [ ] (?: -> | [\[\{] ) | [^ ] ) }sx ? 1 : 0;
}


sub canonical {
    my (@elements) = @_;

    my @words;
    foreach my $element (@elements) {
        foreach my $token ( $element->isa('PPI::Node') ? $element->tokens : $element ) {
            push @words, $token->content if $token->significant;
        }
    }
    return join q{ }, @words;
}

1;

__END__

=pod

=encoding UTF-8

=head1 NAME

Perl::Critic::Policy::InputOutput::RequireCheckedIOOpen - Check what IO::File->new and the other IO::* openers return.

=head1 VERSION

version 0.001

=head1 SYNOPSIS

    my ( $path, $dir );

    my $log = IO::File->new( $path, 'r' );                 # reported
    my $in  = IO::File->new( $path, 'r' ) or die "$path: $!";

    my $dh = IO::Dir->new($dir);
    die "$dir: $!" unless $dh;                             # checked

=head1 DESCRIPTION

C<InputOutput::RequireCheckedOpen> reports an C<open> whose result nobody
checks.  The core IO::* modules open a file, a directory or a socket in a
constructor or in a method, and return undef when that fails, with the reason in
C<$!>.  This policy reports such a call whose result nobody checks.  An
unchecked handle fails later, at its first read or write, far from the cause,
and without the reason.

=head2 Which calls

A constructor of an IO::* class: C<new> with arguments, C<new_tmpfile> and
C<new_from_fd>, called on the class by name, as C<< IO::File->new(...) >>.
C<new> with no arguments makes a handle that is not open yet, and cannot fail.

A method that opens a handle that already exists: C<open> and C<fdopen>,
called on one of those classes by name, or on a scalar that this scope set
from one of their constructors, as in

    my $fh = IO::File->new;
    $fh->open( $path, 'r' );

The variable is set by the last statement before the call, in its block or a
block around it, that declares it or assigns to it.  A method of these names on
anything else, such as C<< $self->{fh}->open(...) >>, an argument of the sub,
or C<< $browser->open($url) >>, is left alone, because its class is not known
here.

L</CONFIGURATION> changes all three lists.

=head2 Checked

The result is checked when it is tested where it is made: followed by C<or>,
C<||>, C<//>, C<and>, C<&&>, C<xor> or C<?>, or in the condition of an C<if>,
an C<unless>, a loop or a postfix modifier.  That holds through parentheses
and through an assignment, so C<< ( my $fh = IO::File->new(...) ) or die >> is
checked.

It is also checked when it is assigned, and the next statement tests the
variable that it was assigned to: in the condition of an C<if> or C<unless>, in
a postfix C<if> or C<unless>, or before one of the operators above, as in
C<$fh or die> and C<defined $fh or die>.  Only the next statement counts.

=head2 Passed on

Some results go to code that this policy does not read, which checks them or
does not.  It leaves them alone: a result that is returned, an argument of a
sub or a method, or the last statement of a sub or a C<map> block.  The last
statement of a C<do> or an C<eval> block passes its value to the block, and the
block is then read as the call was, so C<< do { IO::File->new(...) } or die >>
is checked.  L<Perl::Critic::Distribution::PPI/passes_value_on> decides which
statement passes its value on, for this policy and for
L<Perl::Critic::Policy::ErrorHandling::RequireCheckedIndirectResults>.

=head2 Not checked

A result that is dropped, or assigned and not tested in the next statement, or
stored in an array or a hash, by C<push>, C<unshift> or C<splice> or in a
constructor such as C<< { fh => IO::File->new(...) } >>, or used by another
operator, as in C<< IO::File->new(...)->getline >>.

=head1 CONFIGURATION

    [InputOutput::RequireCheckedIOOpen]
    classes      = IO::File IO::Dir My::Handle
    constructors = new new_tmpfile
    methods      = open fdopen reopen

Each replaces the default list, which L</Which calls> gives.  The default of
C<classes> is IO::File, IO::Dir, IO::Handle, IO::Pipe, IO::Socket,
IO::Socket::INET, IO::Socket::UNIX and IO::Socket::IP.

=head2 METHODS

=head3 supported_parameters

C<classes>, C<constructors> and C<methods>.  See L</CONFIGURATION>.

Returns a list of three HashRefs, the description of each parameter that
Perl::Critic reads.

    my @parameters = $policy->supported_parameters;

=head3 default_severity

Highest: a handle that did not open fails later, far from the cause.

Returns Int, the C<$SEVERITY_HIGHEST> of L<Perl::Critic::Utils>.

    my $severity = $policy->default_severity;

=head3 default_themes

C<bugs> and C<maintenance>.

Returns a list of strings, the names of the themes.

    my @themes = $policy->default_themes;

=head3 applies_to

The name of the method, which is where a call of a constructor or of an opener
can be told from any other call.

Returns Str, the class of PPI element.

    my $class = $policy->applies_to;

=head3 violates

One violation for each call that opens a handle and whose result nobody
checks, as L</Which calls> and L</Checked> say.

Returns a list of Perl::Critic::Violation objects: one when the word is the
method of such a call, and none otherwise.

    my @violations = $policy->violates($word);

=head3 opener_at

    my ( $first, $last, $name ) = $policy->opener_at($word);

Whether a word is the method of a call that opens a handle, as
L</Which calls> says.

Returns a list of two PPI::Element objects and a string: the first and the
last element of the call, which are siblings in one statement, and the name of
the call for the report, such as C<< IO::File->new >> or C<< ->open >>.
Returns nothing when the word is not the method of such a call.

=head3 is_constructed

    my $known = $policy->is_constructed( '$fh', $elem );

Whether a scalar is set from a constructor of one of the classes, as seen
from an element: the last statement before it that declares the variable or
assigns to it, as L</statements_before> finds them, assigns the result of
C<< CLASS->CONSTRUCTOR >>.

Returns 1 when it does, and 0 otherwise.

=head2 FUNCTIONS

The steps of C<violates>, for its tests.

=head3 is_checked

    my $checked = is_checked( $first, $last );

Whether the value of the elements from C<$first> to C<$last>, siblings in one
statement, is checked or passed on, as L</Checked> and L</Passed on> say.  It
reads outward from the call, through parentheses, an assignment, and the C<do>
or C<eval> block that the call is the last statement of.

Returns 1 when the value is checked or passed on, and 0 otherwise.

=head3 statements_before

    my @statements = statements_before($elem);

The statements that run before an element in its scope, nearest first: the
statements that hold it, the statements before each of them in its block, and
the statements of a condition before a block, as in C<if ( my $fh = ... ) { }>.
The statements inside an earlier statement, such as the body of a sub, are not
among them.

Returns a list of PPI::Statement objects, nearest first, which is empty when
no statement runs before the element.

=head3 assignment_to

    my $value = assignment_to( $statement, '$fh' );

What a statement assigns to a scalar.

Returns ArrayRef, the significant elements after the C<=> of C<my $fh = ...>
or C<$fh = ...>.  The array is empty for a declaration with no such C<=>, as
C<my ( $fh ) = @_>.  Returns undef when the statement neither declares the
variable nor assigns to it.

=head3 tests_variable

    my $tests = tests_variable( $statement, canonical(@lhs) );

Whether a statement tests a variable, as L</Checked> says: in the condition of
an C<if> or C<unless>, after a postfix C<if> or C<unless>, or before an
operator that checks.

Returns 1 when it does, and 0 otherwise, also when there is no statement.

=head3 canonical

    my $code = canonical(@elements);

The significant tokens of some elements, joined by one space, so that two
spellings of one variable, such as C<< $self->{fh} >> and
C<< $self->{ fh } >>, compare equal.

Returns Str, the tokens joined by one space, which is empty when there are no
significant tokens.

=head1 BUGS

Please report any bugs or feature requests on the bugtracker website
L<https://github.com/Troglodyne-Internet-Widgets/perl-critic-policy-requirecheckedioopen/issues>

When submitting a bug or request, please include a test-file or a
patch to an existing test-file that illustrates the bug or desired
feature.

=head1 AUTHORS

Current Maintainers:

=over 4

=item *

George S. Baugh <george@troglodyne.net>

=back

=head1 CONTRIBUTOR

=for stopwords troglodyne-robot

troglodyne-robot <trogbot@troglodyne.net>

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
