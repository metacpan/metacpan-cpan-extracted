package Web::VWF::Display::meta_data;

use strict;
use warnings;
use autodie qw(:all);

=head1 VERSION

Version 0.53

=cut

our $VERSION = '0.53';

# Display the meta-data page - the internal status of the server and VWF system

use parent q{Web::VWF::Display};

sub html
{
	my $self = shift;
	my %args = (ref($_[0]) eq 'HASH') ? %{$_[0]} : @_;

	my $vwf_log = $args{'vwf_log'};
	my $domain_name = $self->{_info}->domain_name();

	my $datapoints;
	foreach my $type('web', 'mobile', 'search', 'robot') {
		my @entries = $vwf_log->type({ domain_name => $domain_name, type => $type });
		$datapoints .= '{y: ' . scalar(@entries) . ", label: \"$type\"},\n";
		if($self->{_logger}) {
			$self->{_logger}->debug("$type = " . scalar(@entries));
		}
	}

	return $self->SUPER::html({ datapoints => $datapoints });
}

1;
