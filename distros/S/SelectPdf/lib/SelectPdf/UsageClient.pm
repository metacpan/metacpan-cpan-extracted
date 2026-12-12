package SelectPdf::UsageClient;

use JSON;
use SelectPdf::ApiClient;
use strict;
our @ISA = qw(SelectPdf::ApiClient);

our $VERSION = '1.7.0';

=head1 NAME

SelectPdf::UsageClient - Get usage details for SelectPdf Online API.

=head1 METHODS

=head2 new( $apiKey, $baseUrl )

Construct the Usage client.

    my $client = SelectPdf::UsageClient->new($apiKey);

Parameters:

- $apiKey API Key.

- $baseUrl Optional API base URL (for example https://api.example.com). Undef uses the global base URL, the SELECTPDF_API_BASE_URL environment variable or the default (https://selectpdf.com).
=cut
sub new {
    my $type = shift;
    my $self = $type->SUPER::new;

    # API endpoint
    $self->_setApiEndpointPath("/api2/usage/");

    $self->{parameters}{"key"} = shift;

    my $baseUrl = shift;
    $self->setApiBaseUrl($baseUrl) if defined($baseUrl);

    bless $self, $type;
    return $self;
}

=head2 getUsage( $getHistory )

Get API usage information with history, if specified.

    my $client = SelectPdf::UsageClient->new($apiKey);
    $usageInfo = $client->getUsage($getHistory);
    print("Conversions remained this month: ". $usageInfo->{"available"});

Parameters:

- $getHistory Get history or not.

Returns:

- Usage information.
=cut
sub getUsage($) {
    my($self, $getHistory) = @_;

    $self->{headers}{"Accept"} = "text/json";

    if ($getHistory) {
        $self->{parameters}{"get_history"} = "True";
    }

    my $result = $self->SUPER::performPost();

    if ($result) {
        return decode_json($result);
    }
    else {
        return {};
    }
}

1;