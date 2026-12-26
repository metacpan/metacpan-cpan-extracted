package Log::Gate::weigh;

use v5.40;
# log data is raw bytes of unknown encoding... under unicode_strings \s, \w,
# lc, and /i would read a high byte as a Latin-1 character, so it stays off
no feature 'unicode_strings';
use parent 'Log::Gate';
use Log::Gate::Predicate qw( compile_predicates predicates_pass );
use Log::Gate::Shape     qw( check_hash );

=head1 NAME

Log::Gate::weigh - The weigh gate, making a hit count for more or less.

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

=head1 SYNOPSIS

    rule_gates:
      - weigh: { times: 3, when: [ { field: USER, op: eq, values: [ root, admin ] } ] }
      - weigh: { by: severity_score }

=head1 DESCRIPTION

Multiplies the weight a hit of the offense is counted with, where every
other gate would veto or let by. A failure against a administrator's account
is worth more than one against anyone else's, and the rule that counts them
can say so with out a second rule to do it in.

With C<times> the weight is multiplied by that, with C<by> by the number in
a found var, which one that is not a number of more than nothing leaves as
it was. With C<when> it is only multiplied when every entry of the list
holds over the offense, in the vocabulary of a C<gate>. Several weigh gates
multiply one after another.

It vetoes nothing. What it comes to is left as the C<weight_times> of the
offense, for whatever counts them to use.

A entry is told...

    - times / by :: Exactly one. The number to multiply by, or the found
          var holding it.

    - when :: Optional. A list of entries as a C<gate> takes, every one of
          which has to hold.

=cut

my $SHAPE = {
	'optional' => { 'times' => 'positive_number', 'by' => 'string', 'when' => 'any' },
	'one_of'   => [ [ 'times', 'by' ] ],
};

=head1 METHODS

=head2 compile

Vets what the gate was told and keeps it, the C<when> compiled. Dies on a
C<when> a C<gate> would not take.

    $gate->compile( $args, $where );

=cut

sub compile {
	my ( $self, $args, $where ) = @_;

	check_hash( $args, $SHAPE, $where );

	$self->{times} = $args->{times};
	$self->{by}    = $args->{by};
	if ( defined( $args->{when} ) ) {
		$self->{when} = compile_predicates( $args->{when}, $where . ' when' );
	}

	return;
} ## end sub compile

=head2 reads_offenders

Returns 0. It weighs the offense, whoever it is of.

=cut

sub reads_offenders {
	return 0;
}

=head2 ask

Multiplies the offense's C<weight_times> by the gate's number when the
C<when> holds, or there is none. Always returns 1.

    $gate->ask($offense);

=cut

sub ask {
	my ( $self, $offense ) = @_;

	my $data = $offense->{data};
	if ( defined( $self->{when} ) && !predicates_pass( $self->{when}, $data, $offense->{message} ) ) {
		return 1;
	}

	my $times = $self->{times};
	if ( defined( $self->{by} ) ) {
		my $number = $data->{ $self->{by} };
		if ( !defined($number) || ref($number) ne '' || $number !~ /^[0-9]+(?:\.[0-9]+)?$/ || $number <= 0 ) {
			return 1;
		}
		$times = $number;
	}
	$offense->{weight_times} = ( $offense->{weight_times} // 1 ) * $times;

	return 1;
} ## end sub ask

1;
