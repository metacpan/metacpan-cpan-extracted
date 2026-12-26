package Log::Gate::test_subject;

use v5.40;
use parent 'Log::Gate';
use Log::Gate::Shape qw( check_value );

# names subjects that are no offenders, for the tests.
# told a array of the vars to name by

sub compile {
	my ( $self, $args, $where ) = @_;

	check_value( $args, 'strings', $where );
	$self->{names} = [ @{$args} ];

	return;
}

sub naming {
	return 'subject';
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
	$offense->{offenders} = [];

	return 1;
}

1;
