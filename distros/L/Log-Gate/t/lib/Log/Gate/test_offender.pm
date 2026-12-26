package Log::Gate::test_offender;

use v5.40;
use parent 'Log::Gate';
use Log::Gate::Shape qw( check_value );

# names the offenders of a offense for the tests, the types of this dist naming none.
# told a array of the vars to name by

sub compile {
	my ( $self, $args, $where ) = @_;

	check_value( $args, 'strings', $where );
	$self->{names} = [ @{$args} ];

	return;
}

sub naming {
	return 'offender';
}

sub offender_vars {
	my ($self) = @_;

	return @{ $self->{names} };
}

sub reads_offenders {
	return 0;
}

sub ask {
	my ( $self, $offense ) = @_;

	my $data = $offense->{data};
	$offense->{subjects} = [
		map  { { 'var' => $_, 'value' => $data->{$_} } }
		grep { defined( $data->{$_} ) && $data->{$_} ne '' } @{ $self->{names} }
	];

	return 1;
}

1;
