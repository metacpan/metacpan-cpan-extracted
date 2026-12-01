use v5.36;
use feature 'class';
no warnings 'experimental::class';

use Azure::SDK::Core::Credential;

class Azure::SDK::Core::Credential::Sas
    :isa(Azure::SDK::Core::Credential) {
    use Carp qw(croak);
    use bytes ();
    use URI ();
    use URI::Escape qw(uri_unescape);
    use Azure::SDK::Core::SecretString;

    use constant MAX_TOKEN_BYTES => 8 * 1024;

    field $token :param = undef;
    field $endpoint :param = undef;
    field %sas_keys;

    ADJUST {
        croak 'Azure::SDK::Core::Credential::Sas requires a token'
            unless defined $token && length $token;

        $token =~ s/\A\?//;
        croak 'SAS token exceeds the maximum size'
            if bytes::length($token) > MAX_TOKEN_BYTES;
        croak 'SAS token contains invalid characters or percent-escapes'
            if $token =~ /[\x00-\x20\x7f#?]/ || $token =~ /%(?![0-9A-Fa-f]{2})/;

        for my $pair (split /&/, $token, -1) {
            croak 'SAS token contains an invalid query parameter'
                unless length $pair && $pair =~ /=/;
            my ($name, $value) = split /=/, $pair, 2;
            my $key = lc uri_unescape($name);
            croak 'SAS token contains an invalid query parameter'
                unless $key =~ /\A[a-z][a-z0-9]*\z/ && defined $value;
            croak 'SAS token contains a repeated query parameter'
                if $sas_keys{$key}++;
            croak 'SAS token requires a signature'
                if $key eq 'sig' && !length $value;
        }
        croak 'SAS token requires a signature' unless $sas_keys{sig};
        $token = Azure::SDK::Core::SecretString->new(value => $token);

        if (defined $endpoint) {
            my $uri = URI->new($endpoint);
            croak 'SAS endpoint must be an absolute URL without credentials, query, or fragment'
                unless defined $uri->scheme && $uri->scheme =~ /\Ahttps?\z/
                    && defined $uri->host && length $uri->host
                    && !defined $uri->userinfo && !defined $uri->query
                    && !defined $uri->fragment;
            croak 'SAS endpoint must use HTTPS outside loopback'
                if $uri->scheme eq 'http'
                    && $uri->host !~ /\A(?:localhost|127\.0\.0\.1|\[?::1\]?)\z/i;
            $endpoint = $uri;
        }
    }

    method applies_to_request () {
        return 1;
    }

    method bound_to ($service_endpoint) {
        return $self->new(token => $token->reveal, endpoint => $service_endpoint);
    }

    method apply ($request) {
        my $uri = URI->new($request->url);
        my $sas = $token->reveal;

        croak 'SAS target must be an absolute http or https URL with a host'
            unless defined $uri->scheme && $uri->scheme =~ /\Ahttps?\z/
                && defined $uri->host && length $uri->host;
        croak 'SAS target must not include userinfo or a fragment'
            if defined $uri->userinfo || defined $uri->fragment;
        croak 'SAS target must use HTTPS outside loopback'
            if $uri->scheme eq 'http'
                && $uri->host !~ /\A(?:localhost|127\.0\.0\.1|\[?::1\]?)\z/i;
        if (defined $endpoint) {
            my $prefix = $endpoint->path // '';
            $prefix =~ s{/+\z}{};
            my $path = $uri->path // '';
            croak 'SAS target does not belong to the credential endpoint'
                unless lc($uri->scheme) eq lc($endpoint->scheme)
                    && lc($uri->host) eq lc($endpoint->host)
                    && $uri->port == $endpoint->port
                    && ($path eq $prefix || index($path, "$prefix/") == 0);
        }

        my $query = $uri->query // '';
        croak 'SAS target contains an invalid query'
            if $query =~ /%(?![0-9A-Fa-f]{2})/;

        my %token_pairs = map {
            my ($name) = split /=/, $_, 2;
            lc(uri_unescape($name)) => $_
        } split /&/, $sas;
        my %seen;
        my @kept;
        for my $pair (split /&/, $query, -1) {
            croak 'SAS target contains an invalid query parameter'
                unless length $pair && $pair =~ /=/;
            my ($name) = split /=/, $pair, 2;
            my $key = lc uri_unescape($name);
            croak 'SAS target contains a repeated query parameter'
                if $seen{$key}++;
            if (exists $token_pairs{$key}) {
                croak 'SAS target conflicts with the credential'
                    unless $pair eq $token_pairs{$key};
                next;
            }
            push @kept, $pair;
        }

        $uri->query(join '&', @kept, $sas);
        $request->set_url($uri->as_string);
        return $request;
    }
}

1;

__END__

=encoding utf8

=head1 NAME

Azure::SDK::Core::Credential::Sas - shared access signature credential

=head1 SYNOPSIS

  my $credential = Azure::SDK::Core::Credential::Sas->new(
      token => 'sv=2025-01-05&sig=...',
  );

=head1 DESCRIPTION

C<Azure::SDK::Core::Credential::Sas> authenticates a request by appending a
shared access signature token to the request URL's query string. A leading C<?>
on the supplied token is ignored.

The method is idempotent: calling C<apply> multiple times on the same request
(as happens when the retry policy retries a request) retains exactly one copy
of each SAS parameter. A conflicting query value, duplicate key, malformed
token, or fragment is rejected. Only HTTPS and loopback HTTP targets are
accepted. Service clients bind credentials to their normalized endpoints.

=head1 CONSTRUCTOR

=head2 new

Named parameters:

=over 4

=item C<token>

Required. The SAS query string, with or without a leading C<?>.

=item C<endpoint>

Optional service endpoint to confine the credential to an origin and endpoint
path. Storage clients bind this automatically.

=back

=head1 METHODS

=head2 apply

Appends the SAS token to the request URL.

=head2 bound_to

Returns a new credential bound to a service endpoint. The source credential
remains unchanged.

=head1 SEE ALSO

L<Azure::SDK::Core::Credential>

=cut
