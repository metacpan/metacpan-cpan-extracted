package Log::Gate::test_words;

use v5.40;
use parent 'Log::Gate';
use Log::Gate::Shape qw( check_value );

# a drop in gate that makes the offense, for the tests. told the names of the
# words of a message, it makes a offense of one with as many

sub compile {
	my ( $self, $args, $where, $rule ) = @_;

	$self->of_types( $rule, $where, 'syslog', 'raw' );
	check_value( $args, 'names', $where );
	$self->{names} = [ @{$args} ];

	return;
}

sub phase { return 'line'; }

sub makes { return 1; }

sub ask {
	my ( $self, $passage ) = @_;

	my @words = split( / /, $passage->{message} );
	if ( @words != @{ $self->{names} } ) {
		$passage->{refused} = 1;
		return 1;
	}
	my %data;
	@data{ @{ $self->{names} } } = @words;
	$passage->{own} = { 'data' => \%data, 'regexp' => undef };
	unshift( @{ $passage->{results} //= [] }, $passage->{own} );

	return 1;
} ## end sub ask

1;
