package Log::Gate::daemons;

use v5.40;
# log data is raw bytes of unknown encoding... under unicode_strings \s, \w,
# lc, and /i would read a high byte as a Latin-1 character, so it stays off
no feature 'unicode_strings';
use parent 'Log::Gate';
use Ref::Util            qw( is_plain_arrayref );
use Log::Gate::Predicate qw( compile_matchers matchers_hit );

=head1 NAME

Log::Gate::daemons - The daemons gate, turning away a syslog line from a daemon other than the ones named.

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

=head1 SYNOPSIS

    rule_gates:
      - daemons: [ sshd, '//^sshd-session//' ]

=head1 DESCRIPTION

Turns the line away outright unless the daemon that logged it is one of the
ones named, nothing below it then being asked. Put first it is the cheapest
way to be rid of a line, and L</accepts> lets a program with many rules offer
a line to only the ones that name its daemon.

It is told a non-empty array, each entry a string the daemon has to equal or
a C<//regexp//> it has to match. A line with out a daemon is turned away.

Only a syslog rule can have one, the daemon being part of the syslog
envelope.

=head1 METHODS

=head2 compile

Vets and compiles the list.

    $gate->compile( $args, $where, $rule );

=cut

sub compile {
	my ( $self, $args, $where, $rule ) = @_;

	$self->of_types( $rule, $where, 'syslog' );
	if ( !is_plain_arrayref($args) || !@{$args} ) {
		die( $where . ' is not a array or is empty' );
	}
	$self->{matchers} = compile_matchers( $args, $where );

	return;
} ## end sub compile

=head2 phase

Returns C<line>.

=cut

sub phase {
	return 'line';
}

=head2 early

Returns 1, the parsed line being all it reads and turning a line away all it
does.

=cut

sub early {
	return 1;
}

=head2 ask

Returns 1 when the line's daemon is one of the ones named, else 0.

    if ( !$gate->ask($passage) ) { ... }

=cut

sub ask {
	my ( $self, $passage ) = @_;

	return matchers_hit( $self->{matchers}, $passage->{parsed}{daemon} );
}

=head2 accepts

Returns 1 when the passed daemon is one of the ones named, else 0. The same
judgment as L</ask>, of a daemon and no line, for indexing many
rules by the daemons they take.

    if ( $gate->accepts('sshd') ) { ... }

=cut

sub accepts {
	my ( $self, $daemon ) = @_;

	return matchers_hit( $self->{matchers}, $daemon );
}

1;
