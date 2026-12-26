package Log::Gate::test_long;

use v5.40;
use parent 'Log::Gate';
use Log::Gate::Shape qw( check_hash );

# the drop in gate of the POD of Log::Gate, for the tests. holds when the value
# of a var is longer than it is told

sub compile {
	my ( $self, $args, $where ) = @_;

	check_hash( $args, { 'required' => { 'var' => 'string', 'over' => 'positive_int' } }, $where );
	$self->{var}  = $args->{var};
	$self->{over} = $args->{over};

	return;
}

sub holds {
	my ( $self, $data ) = @_;

	my $value = $data->{ $self->{var} };
	return ( defined($value) && length($value) > $self->{over} ) ? 1 : 0;
}

1;
