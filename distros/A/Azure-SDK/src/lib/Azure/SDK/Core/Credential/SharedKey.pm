use v5.36;
use feature 'class';
no warnings 'experimental::class';

use Azure::SDK::Core::Credential;

class Azure::SDK::Core::Credential::SharedKey
    :isa(Azure::SDK::Core::Credential) {
    use Carp qw(croak);
    use Digest::SHA qw(hmac_sha256);
    use MIME::Base64 qw(decode_base64 encode_base64);
    use Azure::SDK::Core::SecretString;

    field $account_name :param :reader = undef;
    field $account_key  :param         = undef;

    ADJUST {
        croak 'Azure::SDK::Core::Credential::SharedKey requires an account_name'
            unless defined $account_name && length $account_name;
        croak 'Azure::SDK::Core::Credential::SharedKey requires an account_key'
            unless defined $account_key && length $account_key;

        $account_key = Azure::SDK::Core::SecretString->new(value => $account_key);
    }

    method sign ($string_to_sign) {
        my $key = decode_base64($account_key->reveal);
        my $signature = encode_base64( hmac_sha256($string_to_sign, $key), '' );
        return $signature;
    }

    method authorization_header ($string_to_sign) {
        return "SharedKey $account_name:" . $self->sign($string_to_sign);
    }

    method apply ($request) {
        croak 'Azure::SDK::Core::Credential::SharedKey cannot canonicalize a '
            . 'request on its own; the service client builds the string to sign '
            . 'and calls authorization_header()';
    }
}

1;

__END__

=encoding utf8

=head1 NAME

Azure::SDK::Core::Credential::SharedKey - account shared-key credential

=head1 SYNOPSIS

  my $credential = Azure::SDK::Core::Credential::SharedKey->new(
      account_name => 'devstoreaccount1',
      account_key  => $base64_key,
  );

  my $header = $credential->authorization_header($string_to_sign);

=head1 DESCRIPTION

C<Azure::SDK::Core::Credential::SharedKey> holds an account name and a
base64-encoded account key and provides the generic HMAC-SHA256 signing used by
Azure shared-key authentication.

Building the canonicalized string to sign is service-specific (Blob, Queue, and
Table each canonicalize headers and resources differently), so it belongs to the
service client rather than the core. For that reason C<apply> throws: a service
client constructs the string to sign and calls C<authorization_header> or
C<sign>. The full Blob canonicalization lands with the Blob client in Phase 3.

=head1 CONSTRUCTOR

=head2 new

Named parameters:

=over 4

=item C<account_name>

Required. The storage account name.

=item C<account_key>

Required. The base64-encoded account key.

=back

=head1 METHODS

=head2 sign

  my $signature = $credential->sign($string_to_sign);

Returns the base64-encoded HMAC-SHA256 signature of C<$string_to_sign> using the
decoded account key.

=head2 authorization_header

  my $header = $credential->authorization_header($string_to_sign);

Returns a complete C<SharedKey account:signature> authorization header value.

=head2 apply

Throws. Shared-key authentication requires service-specific canonicalization;
use C<authorization_header> from the service client instead.

=head1 SEE ALSO

L<Azure::SDK::Core::Credential>

=cut
