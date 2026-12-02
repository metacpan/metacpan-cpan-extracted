package Google::Cloud::Billing::V1;

use strict;
use warnings;
use Moo;
use Google::gRPC::Client;
use Google::Cloud::REST::Client;
use Google::Auth;
use Carp qw(croak);

use Protobuf;
use Google::Api::Common;
use Google::Cloud::Billing::V1::CloudCatalog;
use Google::Cloud::Billing::V1::CloudBilling;

our $VERSION = '0.061';

has credentials => ( is => 'ro', required => 0 );
has transport   => ( is => 'rw' );

sub BUILD {
    my ($self) = @_;

    my $auth = $self->credentials;
    if (!defined $auth) {
        $auth = Google::Auth->default();
    } elsif (!eval { $auth->can('get_token') }) {
        croak 'Invalid credentials object: must implement get_token()';
    }
    my $token = $auth->get_token();

    my $target = 'cloudbilling.googleapis.com:443';
    my $t = $self->transport || 'grpc';

    if (ref($t) && eval { $t->can('call') }) {
        # Already a transport object
    } elsif (lc($t) eq 'rest') {
        my $client = Google::Cloud::REST::Client->new(
            target     => $target,
            auth_token => $token,
        );
        $self->transport($client);
    } else {
        my $client = Google::gRPC::Client->new(
            target     => $target,
            auth_token => $token,
        );
        $self->transport($client);
    }
}

sub get_billing_account {
    my ($self, %params) = @_;

    my $request_class = 'Google::Cloud::Billing::V1::CloudBilling::GetBillingAccountRequest';
    my $request = eval { $request_class->new(\%params) };
    my $new_err = $@;
    if (!$request) {
        $request = eval { $request_class->new(%params) };
        $new_err ||= $@;
    }
    if (!$request) {
        croak 'Failed to construct ' . $request_class . ': ' . ($new_err || 'unknown error');
    }

    my $response_class = 'Google::Cloud::Billing::V1::CloudBilling::BillingAccount';
    if (eval { $self->transport->isa('Google::Cloud::REST::Client') }) {
        return $self->transport->call({
            http_method    => 'POST',
            path           => '/google.cloud.billing.v1.CloudBilling/GetBillingAccount',
            request        => $request,
            response_class => $response_class,
        });
    }

    my $response = $self->transport->call({
        service        => 'google.cloud.billing.v1.CloudBilling',
        method         => 'GetBillingAccount',
        request        => $request,
        response_class => $response_class,
    });

    return $response;
}

sub list_billing_accounts {
    my ($self, %params) = @_;

    my $request_class = 'Google::Cloud::Billing::V1::CloudBilling::ListBillingAccountsRequest';
    my $request = eval { $request_class->new(\%params) };
    my $new_err = $@;
    if (!$request) {
        $request = eval { $request_class->new(%params) };
        $new_err ||= $@;
    }
    if (!$request) {
        croak 'Failed to construct ' . $request_class . ': ' . ($new_err || 'unknown error');
    }

    my $response_class = 'Google::Cloud::Billing::V1::CloudBilling::ListBillingAccountsResponse';
    if (eval { $self->transport->isa('Google::Cloud::REST::Client') }) {
        return $self->transport->call({
            http_method    => 'POST',
            path           => '/google.cloud.billing.v1.CloudBilling/ListBillingAccounts',
            request        => $request,
            response_class => $response_class,
        });
    }

    my $response = $self->transport->call({
        service        => 'google.cloud.billing.v1.CloudBilling',
        method         => 'ListBillingAccounts',
        request        => $request,
        response_class => $response_class,
    });

    return $response;
}

sub update_billing_account {
    my ($self, %params) = @_;

    my $request_class = 'Google::Cloud::Billing::V1::CloudBilling::UpdateBillingAccountRequest';
    my $request = eval { $request_class->new(\%params) };
    my $new_err = $@;
    if (!$request) {
        $request = eval { $request_class->new(%params) };
        $new_err ||= $@;
    }
    if (!$request) {
        croak 'Failed to construct ' . $request_class . ': ' . ($new_err || 'unknown error');
    }

    my $response_class = 'Google::Cloud::Billing::V1::CloudBilling::BillingAccount';
    if (eval { $self->transport->isa('Google::Cloud::REST::Client') }) {
        return $self->transport->call({
            http_method    => 'POST',
            path           => '/google.cloud.billing.v1.CloudBilling/UpdateBillingAccount',
            request        => $request,
            response_class => $response_class,
        });
    }

    my $response = $self->transport->call({
        service        => 'google.cloud.billing.v1.CloudBilling',
        method         => 'UpdateBillingAccount',
        request        => $request,
        response_class => $response_class,
    });

    return $response;
}

sub create_billing_account {
    my ($self, %params) = @_;

    my $request_class = 'Google::Cloud::Billing::V1::CloudBilling::CreateBillingAccountRequest';
    my $request = eval { $request_class->new(\%params) };
    my $new_err = $@;
    if (!$request) {
        $request = eval { $request_class->new(%params) };
        $new_err ||= $@;
    }
    if (!$request) {
        croak 'Failed to construct ' . $request_class . ': ' . ($new_err || 'unknown error');
    }

    my $response_class = 'Google::Cloud::Billing::V1::CloudBilling::BillingAccount';
    if (eval { $self->transport->isa('Google::Cloud::REST::Client') }) {
        return $self->transport->call({
            http_method    => 'POST',
            path           => '/google.cloud.billing.v1.CloudBilling/CreateBillingAccount',
            request        => $request,
            response_class => $response_class,
        });
    }

    my $response = $self->transport->call({
        service        => 'google.cloud.billing.v1.CloudBilling',
        method         => 'CreateBillingAccount',
        request        => $request,
        response_class => $response_class,
    });

    return $response;
}

sub list_project_billing_info {
    my ($self, %params) = @_;

    my $request_class = 'Google::Cloud::Billing::V1::CloudBilling::ListProjectBillingInfoRequest';
    my $request = eval { $request_class->new(\%params) };
    my $new_err = $@;
    if (!$request) {
        $request = eval { $request_class->new(%params) };
        $new_err ||= $@;
    }
    if (!$request) {
        croak 'Failed to construct ' . $request_class . ': ' . ($new_err || 'unknown error');
    }

    my $response_class = 'Google::Cloud::Billing::V1::CloudBilling::ListProjectBillingInfoResponse';
    if (eval { $self->transport->isa('Google::Cloud::REST::Client') }) {
        return $self->transport->call({
            http_method    => 'POST',
            path           => '/google.cloud.billing.v1.CloudBilling/ListProjectBillingInfo',
            request        => $request,
            response_class => $response_class,
        });
    }

    my $response = $self->transport->call({
        service        => 'google.cloud.billing.v1.CloudBilling',
        method         => 'ListProjectBillingInfo',
        request        => $request,
        response_class => $response_class,
    });

    return $response;
}

sub get_project_billing_info {
    my ($self, %params) = @_;

    my $request_class = 'Google::Cloud::Billing::V1::CloudBilling::GetProjectBillingInfoRequest';
    my $request = eval { $request_class->new(\%params) };
    my $new_err = $@;
    if (!$request) {
        $request = eval { $request_class->new(%params) };
        $new_err ||= $@;
    }
    if (!$request) {
        croak 'Failed to construct ' . $request_class . ': ' . ($new_err || 'unknown error');
    }

    my $response_class = 'Google::Cloud::Billing::V1::CloudBilling::ProjectBillingInfo';
    if (eval { $self->transport->isa('Google::Cloud::REST::Client') }) {
        return $self->transport->call({
            http_method    => 'POST',
            path           => '/google.cloud.billing.v1.CloudBilling/GetProjectBillingInfo',
            request        => $request,
            response_class => $response_class,
        });
    }

    my $response = $self->transport->call({
        service        => 'google.cloud.billing.v1.CloudBilling',
        method         => 'GetProjectBillingInfo',
        request        => $request,
        response_class => $response_class,
    });

    return $response;
}

sub update_project_billing_info {
    my ($self, %params) = @_;

    my $request_class = 'Google::Cloud::Billing::V1::CloudBilling::UpdateProjectBillingInfoRequest';
    my $request = eval { $request_class->new(\%params) };
    my $new_err = $@;
    if (!$request) {
        $request = eval { $request_class->new(%params) };
        $new_err ||= $@;
    }
    if (!$request) {
        croak 'Failed to construct ' . $request_class . ': ' . ($new_err || 'unknown error');
    }

    my $response_class = 'Google::Cloud::Billing::V1::CloudBilling::ProjectBillingInfo';
    if (eval { $self->transport->isa('Google::Cloud::REST::Client') }) {
        return $self->transport->call({
            http_method    => 'POST',
            path           => '/google.cloud.billing.v1.CloudBilling/UpdateProjectBillingInfo',
            request        => $request,
            response_class => $response_class,
        });
    }

    my $response = $self->transport->call({
        service        => 'google.cloud.billing.v1.CloudBilling',
        method         => 'UpdateProjectBillingInfo',
        request        => $request,
        response_class => $response_class,
    });

    return $response;
}

sub get_iam_policy {
    my ($self, %params) = @_;

    my $request_class = 'Google::Iam::V1::IamPolicy::GetIamPolicyRequest';
    my $request = eval { $request_class->new(\%params) };
    my $new_err = $@;
    if (!$request) {
        $request = eval { $request_class->new(%params) };
        $new_err ||= $@;
    }
    if (!$request) {
        croak 'Failed to construct ' . $request_class . ': ' . ($new_err || 'unknown error');
    }

    my $response_class = 'Google::Iam::V1::Policy::Policy';
    if (eval { $self->transport->isa('Google::Cloud::REST::Client') }) {
        return $self->transport->call({
            http_method    => 'POST',
            path           => '/google.cloud.billing.v1.CloudBilling/GetIamPolicy',
            request        => $request,
            response_class => $response_class,
        });
    }

    my $response = $self->transport->call({
        service        => 'google.cloud.billing.v1.CloudBilling',
        method         => 'GetIamPolicy',
        request        => $request,
        response_class => $response_class,
    });

    return $response;
}

sub set_iam_policy {
    my ($self, %params) = @_;

    my $request_class = 'Google::Iam::V1::IamPolicy::SetIamPolicyRequest';
    my $request = eval { $request_class->new(\%params) };
    my $new_err = $@;
    if (!$request) {
        $request = eval { $request_class->new(%params) };
        $new_err ||= $@;
    }
    if (!$request) {
        croak 'Failed to construct ' . $request_class . ': ' . ($new_err || 'unknown error');
    }

    my $response_class = 'Google::Iam::V1::Policy::Policy';
    if (eval { $self->transport->isa('Google::Cloud::REST::Client') }) {
        return $self->transport->call({
            http_method    => 'POST',
            path           => '/google.cloud.billing.v1.CloudBilling/SetIamPolicy',
            request        => $request,
            response_class => $response_class,
        });
    }

    my $response = $self->transport->call({
        service        => 'google.cloud.billing.v1.CloudBilling',
        method         => 'SetIamPolicy',
        request        => $request,
        response_class => $response_class,
    });

    return $response;
}

sub test_iam_permissions {
    my ($self, %params) = @_;

    my $request_class = 'Google::Iam::V1::IamPolicy::TestIamPermissionsRequest';
    my $request = eval { $request_class->new(\%params) };
    my $new_err = $@;
    if (!$request) {
        $request = eval { $request_class->new(%params) };
        $new_err ||= $@;
    }
    if (!$request) {
        croak 'Failed to construct ' . $request_class . ': ' . ($new_err || 'unknown error');
    }

    my $response_class = 'Google::Iam::V1::IamPolicy::TestIamPermissionsResponse';
    if (eval { $self->transport->isa('Google::Cloud::REST::Client') }) {
        return $self->transport->call({
            http_method    => 'POST',
            path           => '/google.cloud.billing.v1.CloudBilling/TestIamPermissions',
            request        => $request,
            response_class => $response_class,
        });
    }

    my $response = $self->transport->call({
        service        => 'google.cloud.billing.v1.CloudBilling',
        method         => 'TestIamPermissions',
        request        => $request,
        response_class => $response_class,
    });

    return $response;
}

sub move_billing_account {
    my ($self, %params) = @_;

    my $request_class = 'Google::Cloud::Billing::V1::CloudBilling::MoveBillingAccountRequest';
    my $request = eval { $request_class->new(\%params) };
    my $new_err = $@;
    if (!$request) {
        $request = eval { $request_class->new(%params) };
        $new_err ||= $@;
    }
    if (!$request) {
        croak 'Failed to construct ' . $request_class . ': ' . ($new_err || 'unknown error');
    }

    my $response_class = 'Google::Cloud::Billing::V1::CloudBilling::BillingAccount';
    if (eval { $self->transport->isa('Google::Cloud::REST::Client') }) {
        return $self->transport->call({
            http_method    => 'POST',
            path           => '/google.cloud.billing.v1.CloudBilling/MoveBillingAccount',
            request        => $request,
            response_class => $response_class,
        });
    }

    my $response = $self->transport->call({
        service        => 'google.cloud.billing.v1.CloudBilling',
        method         => 'MoveBillingAccount',
        request        => $request,
        response_class => $response_class,
    });

    return $response;
}

sub list_services {
    my ($self, %params) = @_;

    my $request_class = 'Google::Cloud::Billing::V1::CloudCatalog::ListServicesRequest';
    my $request = eval { $request_class->new(\%params) };
    my $new_err = $@;
    if (!$request) {
        $request = eval { $request_class->new(%params) };
        $new_err ||= $@;
    }
    if (!$request) {
        croak 'Failed to construct ' . $request_class . ': ' . ($new_err || 'unknown error');
    }

    my $response_class = 'Google::Cloud::Billing::V1::CloudCatalog::ListServicesResponse';
    if (eval { $self->transport->isa('Google::Cloud::REST::Client') }) {
        return $self->transport->call({
            http_method    => 'POST',
            path           => '/google.cloud.billing.v1.CloudCatalog/ListServices',
            request        => $request,
            response_class => $response_class,
        });
    }

    my $response = $self->transport->call({
        service        => 'google.cloud.billing.v1.CloudCatalog',
        method         => 'ListServices',
        request        => $request,
        response_class => $response_class,
    });

    return $response;
}

sub list_skus {
    my ($self, %params) = @_;

    my $request_class = 'Google::Cloud::Billing::V1::CloudCatalog::ListSkusRequest';
    my $request = eval { $request_class->new(\%params) };
    my $new_err = $@;
    if (!$request) {
        $request = eval { $request_class->new(%params) };
        $new_err ||= $@;
    }
    if (!$request) {
        croak 'Failed to construct ' . $request_class . ': ' . ($new_err || 'unknown error');
    }

    my $response_class = 'Google::Cloud::Billing::V1::CloudCatalog::ListSkusResponse';
    if (eval { $self->transport->isa('Google::Cloud::REST::Client') }) {
        return $self->transport->call({
            http_method    => 'POST',
            path           => '/google.cloud.billing.v1.CloudCatalog/ListSkus',
            request        => $request,
            response_class => $response_class,
        });
    }

    my $response = $self->transport->call({
        service        => 'google.cloud.billing.v1.CloudCatalog',
        method         => 'ListSkus',
        request        => $request,
        response_class => $response_class,
    });

    return $response;
}
1; # End of Google::Cloud::Billing::V1

__END__

=head1 NAME

Google::Cloud::Billing::V1 - Client library for Google Cloud Services

=head1 SYNOPSIS

    use Google::Cloud::Billing::V1;
    use Google::Auth;

    my $auth = Google::Auth->default();

    # 1. High-performance gRPC Transport (Default)
    my $grpc_client = Google::Cloud::Billing::V1->new(
        credentials => $auth,
        transport   => 'grpc', # Optional: 'grpc' is default
    );

    # 2. HTTP/REST Transport
    my $rest_client = Google::Cloud::Billing::V1->new(
        credentials => $auth,
        transport   => 'rest',
    );

    # Execute service methods
    my $res = $grpc_client->some_method( %params );

=head1 DESCRIPTION

C<Google::Cloud::Billing::V1> is an auto-generated client library for Google Cloud Services.

It provides a unified client interface supporting both high-performance HTTP/2 gRPC and HTTP/REST transports, with automatic Google Cloud Application Default Credentials (ADC) resolution and typed Protocol Buffers message handling.

=head1 SOURCE

Generated from the following Protocol Buffers schemas:

=over 4

=item * C<googleapis/google/cloud/billing/v1/cloud_billing.proto>

=item * C<googleapis/google/cloud/billing/v1/cloud_catalog.proto>



=back

=head1 CONSTRUCTOR

=head2 new

    my $client = Google::Cloud::Billing::V1->new(
        credentials => $auth,   # Optional: Google::Auth object (defaults to ADC)
        transport   => 'grpc', # Optional: 'grpc' (default) or 'rest'
    );

=head1 ATTRIBUTES

=head2 credentials

Returns or accepts the L<Google::Auth> credentials object.

=head2 transport

Returns or accepts the active transport object (L<Google::gRPC::Client> or L<Google::Cloud::REST::Client>).

=head1 METHODS

=head2 METHODS

The following RPC methods are available in this client:

=over 4

=item * B<get_billing_account>

    my $response = $client->get_billing_account(
        name                     => $name,
    );

Calls the RPC method C<GetBillingAccount> on C<google.cloud.billing.v1.CloudBilling>.

Request: L<Google::Cloud::Billing::V1::CloudBilling::GetBillingAccountRequest>

Returns: L<Google::Cloud::Billing::V1::CloudBilling::BillingAccount>

Parameters:

=over 4

=item * C<name> - C<string>

=back

=item * B<list_billing_accounts>

    my $response = $client->list_billing_accounts(
        page_size                => $page_size,
        page_token               => $page_token,
        filter                   => $filter,
        parent                   => $parent,
    );

Calls the RPC method C<ListBillingAccounts> on C<google.cloud.billing.v1.CloudBilling>.

Request: L<Google::Cloud::Billing::V1::CloudBilling::ListBillingAccountsRequest>

Returns: L<Google::Cloud::Billing::V1::CloudBilling::ListBillingAccountsResponse>

Parameters:

=over 4

=item * C<page_size> - C<int32>

=item * C<page_token> - C<string>

=item * C<filter> - C<string>

=item * C<parent> - C<string>

=back

=item * B<update_billing_account>

    my $response = $client->update_billing_account(
        name                     => $name,
        account                  => $account,
        update_mask              => $update_mask,
    );

Calls the RPC method C<UpdateBillingAccount> on C<google.cloud.billing.v1.CloudBilling>.

Request: L<Google::Cloud::Billing::V1::CloudBilling::UpdateBillingAccountRequest>

Returns: L<Google::Cloud::Billing::V1::CloudBilling::BillingAccount>

Parameters:

=over 4

=item * C<name> - C<string>

=item * C<account> - L<Google::Cloud::Billing::V1::CloudBilling::BillingAccount>

=item * C<update_mask> - L<Google::Protobuf::FieldMask::FieldMask>

=back

=item * B<create_billing_account>

    my $response = $client->create_billing_account(
        billing_account          => $billing_account,
        parent                   => $parent,
    );

Calls the RPC method C<CreateBillingAccount> on C<google.cloud.billing.v1.CloudBilling>.

Request: L<Google::Cloud::Billing::V1::CloudBilling::CreateBillingAccountRequest>

Returns: L<Google::Cloud::Billing::V1::CloudBilling::BillingAccount>

Parameters:

=over 4

=item * C<billing_account> - L<Google::Cloud::Billing::V1::CloudBilling::BillingAccount>

=item * C<parent> - C<string>

=back

=item * B<list_project_billing_info>

    my $response = $client->list_project_billing_info(
        name                     => $name,
        page_size                => $page_size,
        page_token               => $page_token,
    );

Calls the RPC method C<ListProjectBillingInfo> on C<google.cloud.billing.v1.CloudBilling>.

Request: L<Google::Cloud::Billing::V1::CloudBilling::ListProjectBillingInfoRequest>

Returns: L<Google::Cloud::Billing::V1::CloudBilling::ListProjectBillingInfoResponse>

Parameters:

=over 4

=item * C<name> - C<string>

=item * C<page_size> - C<int32>

=item * C<page_token> - C<string>

=back

=item * B<get_project_billing_info>

    my $response = $client->get_project_billing_info(
        name                     => $name,
    );

Calls the RPC method C<GetProjectBillingInfo> on C<google.cloud.billing.v1.CloudBilling>.

Request: L<Google::Cloud::Billing::V1::CloudBilling::GetProjectBillingInfoRequest>

Returns: L<Google::Cloud::Billing::V1::CloudBilling::ProjectBillingInfo>

Parameters:

=over 4

=item * C<name> - C<string>

=back

=item * B<update_project_billing_info>

    my $response = $client->update_project_billing_info(
        name                     => $name,
        project_billing_info     => $project_billing_info,
    );

Calls the RPC method C<UpdateProjectBillingInfo> on C<google.cloud.billing.v1.CloudBilling>.

Request: L<Google::Cloud::Billing::V1::CloudBilling::UpdateProjectBillingInfoRequest>

Returns: L<Google::Cloud::Billing::V1::CloudBilling::ProjectBillingInfo>

Parameters:

=over 4

=item * C<name> - C<string>

=item * C<project_billing_info> - L<Google::Cloud::Billing::V1::CloudBilling::ProjectBillingInfo>

=back

=item * B<get_iam_policy>

    my $response = $client->get_iam_policy();

Calls the RPC method C<GetIamPolicy> on C<google.cloud.billing.v1.CloudBilling>.

Request: L<Google::Iam::V1::IamPolicy::GetIamPolicyRequest>

Returns: L<Google::Iam::V1::Policy::Policy>

=item * B<set_iam_policy>

    my $response = $client->set_iam_policy();

Calls the RPC method C<SetIamPolicy> on C<google.cloud.billing.v1.CloudBilling>.

Request: L<Google::Iam::V1::IamPolicy::SetIamPolicyRequest>

Returns: L<Google::Iam::V1::Policy::Policy>

=item * B<test_iam_permissions>

    my $response = $client->test_iam_permissions();

Calls the RPC method C<TestIamPermissions> on C<google.cloud.billing.v1.CloudBilling>.

Request: L<Google::Iam::V1::IamPolicy::TestIamPermissionsRequest>

Returns: L<Google::Iam::V1::IamPolicy::TestIamPermissionsResponse>

=item * B<move_billing_account>

    my $response = $client->move_billing_account(
        name                     => $name,
        destination_parent       => $destination_parent,
    );

Calls the RPC method C<MoveBillingAccount> on C<google.cloud.billing.v1.CloudBilling>.

Request: L<Google::Cloud::Billing::V1::CloudBilling::MoveBillingAccountRequest>

Returns: L<Google::Cloud::Billing::V1::CloudBilling::BillingAccount>

Parameters:

=over 4

=item * C<name> - C<string>

=item * C<destination_parent> - C<string>

=back

=item * B<list_services>

    my $response = $client->list_services(
        page_size                => $page_size,
        page_token               => $page_token,
    );

Calls the RPC method C<ListServices> on C<google.cloud.billing.v1.CloudCatalog>.

Request: L<Google::Cloud::Billing::V1::CloudCatalog::ListServicesRequest>

Returns: L<Google::Cloud::Billing::V1::CloudCatalog::ListServicesResponse>

Parameters:

=over 4

=item * C<page_size> - C<int32>

=item * C<page_token> - C<string>

=back

=item * B<list_skus>

    my $response = $client->list_skus(
        parent                   => $parent,
        start_time               => $start_time,
        end_time                 => $end_time,
        currency_code            => $currency_code,
        page_size                => $page_size,
        page_token               => $page_token,
    );

Calls the RPC method C<ListSkus> on C<google.cloud.billing.v1.CloudCatalog>.

Request: L<Google::Cloud::Billing::V1::CloudCatalog::ListSkusRequest>

Returns: L<Google::Cloud::Billing::V1::CloudCatalog::ListSkusResponse>

Parameters:

=over 4

=item * C<parent> - C<string>

=item * C<start_time> - L<Google::Protobuf::Timestamp::Timestamp>

=item * C<end_time> - L<Google::Protobuf::Timestamp::Timestamp>

=item * C<currency_code> - C<string>

=item * C<page_size> - C<int32>

=item * C<page_token> - C<string>

=back

=back



=head1 LICENSE AND COPYRIGHT

Copyright (C) 2026 Google LLC

This program is released under the Apache 2.0 license.

=cut
