package Perl::Critic::Policy::InputOutput::RequireBriefIOOpen 0.001;

# ABSTRACT: Close a handle from IO::File->new and the other IO::* openers soon after it opens.

use strict;
use warnings FATAL => 'all';
use 5.014;
use re '/aa';
use Readonly;
use List::Util          qw{any};
use Perl::Critic::Utils qw{ :severities is_function_call parse_arg_list };

use parent qw{Perl::Critic::Policy::InputOutput::RequireCheckedIOOpen};


Readonly::Scalar my $DESC => q{The handle from %s is open too long};
Readonly::Scalar my $EXPL => q{Close it, or end the scope of its lexical, within %d lines};

Readonly::Hash my %LEXICAL  => map { $_ => 1 } qw{ my };
Readonly::Hash my %RELEASES => map { $_ => 1 } qw{ close undef };
Readonly::Hash my %STORES   => map { $_ => 1 } qw{ push unshift splice };


sub supported_parameters {
    my ($class) = @_;
    return (
        $class->SUPER::supported_parameters,
        {
            name            => 'lines',
            description     => 'The most lines from the opener to the line that lets the handle go.',
            default_string  => '9',
            behavior        => 'integer',
            integer_minimum => 1,
        },
    );
}


sub default_severity { return $SEVERITY_HIGH }


sub default_themes { return qw{ maintenance } }


sub violates {
    my ( $self, $word ) = @_;

    my ( $first, undef, $name ) = $self->opener_at($word) or return;
    my $handle = handle_of($first) // return;

    my $end_line = $word->line_number + $self->{_lines};
    my $scope    = scope_of( $handle, $word );
    return if $scope && $scope->last_token->line_number <= $end_line;
    return if let_go_within( $handle, $scope // $word->top, $word, $end_line );

    return $self->violation( sprintf( $DESC, $name ), sprintf( $EXPL, $self->{_lines} ), $word );
}


sub handle_of {
    my ($first) = @_;

    if ( $first->isa('PPI::Token::Symbol') ) {
        return if $first->raw_type ne q{$};
        my $arrow  = $first->snext_sibling;
        my $method = $arrow && $arrow->snext_sibling;
        return if !$method || !$method->isa('PPI::Token::Word');
        return $first->symbol;
    }

    my $assign = $first->sprevious_sibling;
    return if !$assign || !$assign->isa('PPI::Token::Operator') || $assign->content ne q{=};
    my $target = $assign->sprevious_sibling;
    return if !$target || !$target->isa('PPI::Token::Symbol') || $target->raw_type ne q{$};
    return $target->symbol;
}


sub scope_of {
    my ( $variable, $elem ) = @_;

    my $declaration;
    foreach my $statement ( Perl::Critic::Policy::InputOutput::RequireCheckedIOOpen::statements_before($elem) ) {
        next if !$statement->isa('PPI::Statement::Variable') || !any { $_ eq $variable } $statement->variables;
        $declaration = $statement;
        last;
    }
    return if !$declaration || !$LEXICAL{ $declaration->type };

    for ( my $holder = $declaration->parent; $holder; $holder = $holder->parent ) {
        return $holder         if $holder->isa('PPI::Structure::Block');
        return $holder->parent if $holder->isa('PPI::Structure::Condition') || $holder->isa('PPI::Structure::For');
        return                 if $holder->isa('PPI::Document');
    }
    return;
}


sub let_go_within {
    my ( $variable, $scope, $opener, $end_line ) = @_;

    my $after = $opener->statement->last_token->location;
    my $found = $scope->find_first(
        sub {
            my ( undef, $elem ) = @_;
            return if $elem->isa('PPI::Statement::Sub');
            my $at = $elem->location or return 0;
            return   if $at->[0] > $end_line;
            return 0 if $at->[0] < $after->[0] || ( $at->[0] == $after->[0] && $at->[1] <= $after->[1] );
            return lets_go( $variable, $elem ) ? 1 : 0;
        }
    );
    return $found ? 1 : 0;
}


sub lets_go {
    my ( $variable, $elem ) = @_;

    my $in_closure = 0;
    for ( my $up = $elem->parent; $up; $up = $up->parent ) {
        $in_closure ||= $up->isa('PPI::Structure::Block') && ( $up->sprevious_sibling // q{} ) eq 'sub';
    }

    if ( $elem->isa('PPI::Token::Word') ) {
        return 0 if $in_closure;
        return 1 if $elem->content eq 'return' && $elem->parent->isa('PPI::Statement::Break');
        return 0 if !$RELEASES{ $elem->content };

        my $before = $elem->sprevious_sibling;
        if ( $before && $before->isa('PPI::Token::Operator') && $before->content eq '->' ) {
            my $invocant = $before->sprevious_sibling;
            return $elem->content eq 'close' && $invocant && $invocant->isa('PPI::Token::Symbol') && $invocant->symbol eq $variable ? 1 : 0;
        }
        return 0 if !is_function_call($elem);
        my ($arg) = parse_arg_list($elem);
        return $arg && @$arg == 1 && $arg->[0]->isa('PPI::Token::Symbol') && $arg->[0]->symbol eq $variable ? 1 : 0;
    }

    return 0 if !$elem->isa('PPI::Token::Symbol') || $elem->symbol ne $variable;
    return 1 if $in_closure;

    my $before = $elem->sprevious_sibling;
    my $after  = $elem->snext_sibling;
    my $is     = sub { my ( $token, $text ) = @_; return $token && $token->isa('PPI::Token') && $token->content eq $text };

    # Assigned undef, or copied into another variable.
    return 1 if $is->( $after, q{=} ) && $is->( $after->snext_sibling, 'undef' );
    return 1 if $is->( $before, q{=} ) && ( !$after || $is->( $after, q{;} ) );

    for ( my $up = $elem->parent; $up; $up = $up->parent ) {
        return 1 if $up->isa('PPI::Structure::Constructor');
        last     if $up->isa('PPI::Statement') && !$up->isa('PPI::Statement::Expression');
    }
    my $lead = $elem->statement && $elem->statement->schild(0);
    return $lead && $lead->isa('PPI::Token::Word') && $STORES{ $lead->content } ? 1 : 0;
}

1;

__END__

=pod

=encoding UTF-8

=head1 NAME

Perl::Critic::Policy::InputOutput::RequireBriefIOOpen - Close a handle from IO::File->new and the other IO::* openers soon after it opens.

=head1 VERSION

version 0.001

=head1 SYNOPSIS

    my $path;

    sub slurp {
        my $fh = IO::File->new( $_[0], 'r' ) or die "$_[0]: $!";
        local $/;
        return <$fh>;                      # the scope ends: not reported
    }

    my $log = IO::File->new( $path, 'a' ) or die "$path: $!";
    ...                                    # many lines, and no close: reported

=head1 DESCRIPTION

C<InputOutput::RequireBriefOpen> reports a handle from C<open> that is not
closed within a few lines of the C<open>.  This policy does the same for a
handle from an IO::* constructor or opener, such as C<< IO::File->new(...) >>
or C<< $fh->open(...) >>.  Which calls those are, and how to configure them,
is the business of L<Perl::Critic::Policy::InputOutput::RequireCheckedIOOpen>,
which this policy is a subclass of.

=head2 Which handles

The handle is a scalar that the call opens.  A constructor must be assigned to
it, as C<< my $fh = IO::File->new(...) >> or C<< $fh = IO::File->new(...) >>.
An opener must be called on it, as C<< $fh->open(...) >>.  A handle that is
stored straight into a hash or an array, or returned at once, belongs to the
code that keeps it, and is left alone.

=head2 Let go in time

Within C<lines> lines of the call, one of these must happen:

=over

=item * The scope of the handle ends.  A lexical, declared with C<my>, is
destroyed at the end of the block that declares it, and IO::Handle closes it
then.  A C<my> in the condition of an C<if> or a loop lives to the end of that
whole statement.  The scope of a lexical of the file, of a C<state> variable,
and of a package variable never ends in time.

=item * It is closed, with C<< $fh->close >>, C<close $fh>, C<undef $fh> or
C<$fh = undef>.

=item * Something takes it over: a C<return>, as in
C<InputOutput::RequireBriefOpen>, or a copy of it into another variable, an
array, a hash or a closure.

=back

A close or a return inside a sub that is defined there does not count, because
it does not run there.  Neither does anything in the statement of the call
itself, such as the C<return> of C<< IO::File->new(...) or return >>, which
runs only when the call fails.

=head1 CONFIGURATION

    [InputOutput::RequireBriefIOOpen]
    lines   = 9
    classes = IO::File IO::Dir

C<lines> is the most lines from the call to the line that lets the handle go,
nine by default, as in C<InputOutput::RequireBriefOpen>.  C<classes>,
C<constructors> and C<methods> are those of
L<Perl::Critic::Policy::InputOutput::RequireCheckedIOOpen>.  Give both
policies the same.

=head2 METHODS

=head3 supported_parameters

C<lines>, and those of
L<Perl::Critic::Policy::InputOutput::RequireCheckedIOOpen>.

Returns a list of four HashRefs, the description of each parameter that
Perl::Critic reads.

    my @parameters = $policy->supported_parameters;

=head3 default_severity

High: a handle that stays open holds its file, its lock or its socket.

Returns Int, the C<$SEVERITY_HIGH> of L<Perl::Critic::Utils>.

    my $severity = $policy->default_severity;

=head3 default_themes

C<maintenance>.

Returns a list of strings, the names of the themes.

    my @themes = $policy->default_themes;

=head3 violates

One violation for each handle that is not let go within C<lines> lines of
the call that opens it, as L</Let go in time> says.

Returns a list of Perl::Critic::Violation objects: one when the word is the
method of such a call, and none otherwise.

    my @violations = $policy->violates($word);

=head2 FUNCTIONS

The steps of C<violates>, for its tests.

=head3 handle_of

    my $variable = handle_of($first);

The scalar that a call opens, from the first element of the call, which
L<Perl::Critic::Policy::InputOutput::RequireCheckedIOOpen/opener_at> returns:
C<$fh> for C<< my $fh = IO::File->new(...) >> and for C<< $fh->open(...) >>.

Returns Str, the name of the variable with its sigil, or undef for a handle
that this policy does not follow.

=head3 scope_of

    my $scope = scope_of( $variable, $elem );

The node whose end destroys a lexical, as seen from an element: the block that
declares it with C<my>, or the C<if> or loop statement whose condition does.
The declaration is the nearest of the statements that
L<Perl::Critic::Policy::InputOutput::RequireCheckedIOOpen/statements_before>
returns.

Returns a PPI::Node object, or undef when the scope never ends in time: the
variable is a lexical of the file, a C<state> or package variable, or declared
nowhere that can be seen.

=head3 let_go_within

    my $let_go = let_go_within( $variable, $scope, $opener, $end_line );

Whether anything in a scope, after the statement of the opener and by the
line C<$end_line>, closes the handle, returns or takes it over, as
L</Let go in time> says.

Returns 1 when something does, and 0 otherwise.

=head3 lets_go

Whether one element lets a handle go.  L</let_go_within> asks it of each
element in range.

Returns 1 when the element lets the handle go, and 0 otherwise.

    my $let_go = lets_go( '$fh', $elem );

=head1 BUGS

Please report any bugs or feature requests on the bugtracker website
L<https://github.com/Troglodyne-Internet-Widgets/perl-critic-policy-requirebriefioopen/issues>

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
