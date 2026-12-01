use v5.36;
use feature 'class';
no warnings 'experimental::class';

use Azure::SDK::AppConfiguration::Hmac;
use Azure::SDK::Core::SecretString;

class Azure::SDK::AppConfiguration::ConnectionString {
    use Carp qw(croak);
    use bytes ();
    use MIME::Base64 qw(decode_base64);
    use URI ();

    use constant MAX_LENGTH => 8 * 1024;

    field $endpoint          :param :reader = undef;
    field $credential_id     :param         = undef;
    field $credential_secret :param         = undef;

    field $is_emulator :reader = 0;
    field $signer             = undef;

    ADJUST {
        croak 'Azure::SDK::AppConfiguration::ConnectionString requires an endpoint'
            unless defined $endpoint && !ref $endpoint && length $endpoint;
        croak 'Azure::SDK::AppConfiguration::ConnectionString requires a credential_id'
            unless defined $credential_id && !ref $credential_id && length $credential_id;
        croak 'Azure::SDK::AppConfiguration::ConnectionString requires a credential_secret'
            unless defined $credential_secret && !ref $credential_secret
            && length $credential_secret;
        croak 'App Configuration credential id contains control characters'
            if $credential_id =~ /[\x00-\x1f\x7f]/;
        croak 'App Configuration credential id exceeds 1024 bytes'
            if bytes::length($credential_id) > 1024;
        croak 'App Configuration credential secret is not valid base64'
            unless _looks_like_base64($credential_secret);

        my $uri = URI->new($endpoint);
        croak 'App Configuration endpoint must be an absolute http or https URI'
            unless defined $uri->scheme && $uri->scheme =~ /\Ahttps?\z/
            && defined $uri->host && length $uri->host;
        croak 'App Configuration endpoint must not include userinfo'
            if defined $uri->userinfo;
        croak 'App Configuration endpoint must not include a query string'
            if defined $uri->query;
        croak 'App Configuration endpoint must not include a fragment'
            if defined $uri->fragment;

        my $path = $uri->path // '';
        croak 'App Configuration endpoint must not include a path'
            unless $path eq '' || $path eq '/';

        my $host = lc $uri->host;
        my $loopback = $host eq 'localhost' || $host eq '127.0.0.1' || $host eq '::1';
        croak 'Plain HTTP App Configuration endpoints must be loopback'
            if $uri->scheme eq 'http' && !$loopback;

        $is_emulator = $uri->scheme eq 'http' && $loopback ? 1 : 0;
        $endpoint = $uri->scheme . '://' . $uri->authority;
        $credential_secret = Azure::SDK::Core::SecretString->new(
            value => $credential_secret,
        );
    }

    sub parse ($class, $text) {
        croak 'Azure::SDK::AppConfiguration::ConnectionString->parse requires a connection string'
            unless defined $text && !ref $text && length $text;
        croak 'Connection string exceeds ' . MAX_LENGTH . ' bytes'
            if bytes::length($text) > MAX_LENGTH;
        croak 'Connection string contains control characters'
            if $text =~ /[\x00-\x1f\x7f]/;

        my %fields;
        for my $segment (split /;/, $text, -1) {
            next unless $segment =~ /\S/;
            my ($name, $value) = $segment =~ /\A\s*([^=]+?)\s*=(.*)\z/s;
            croak 'Connection string segment is not a name=value pair'
                unless defined $name && length $name;

            my $key = lc $name;
            croak "Connection string repeats the '$name' field"
                if exists $fields{$key};
            $fields{$key} = $value;
        }

        for my $required (qw(endpoint id secret)) {
            croak "Connection string is missing the required '$required' field"
                unless defined $fields{$required} && length $fields{$required};
        }

        return $class->new(
            endpoint          => $fields{endpoint},
            credential_id     => $fields{id},
            credential_secret => $fields{secret},
        );
    }

    method signer () {
        return undef if $is_emulator;
        $signer //= Azure::SDK::AppConfiguration::Hmac->new(
            credential_id     => $credential_id,
            credential_secret => $credential_secret->reveal,
        );
        return $signer;
    }

    method to_string () {
        return "Endpoint=$endpoint;Id=[REDACTED];Secret=[REDACTED]";
    }

    sub _looks_like_base64 ($value) {
        return 0 unless $value =~ m{\A[A-Za-z0-9+/]+={0,2}\z};
        return 0 if length($value) % 4;
        return length decode_base64($value) ? 1 : 0;
    }
}

1;

__END__

=encoding utf8

=head1 NAME

Azure::SDK::AppConfiguration::ConnectionString - parse App Configuration connection strings

=head1 DESCRIPTION

Parses C<Endpoint>, C<Id>, and C<Secret>, rejects ambiguous or unsafe endpoints,
and redacts credential material. Plain HTTP is accepted only for Aspire's
loopback emulator; Azure HTTPS connections expose a memoized HMAC policy.

=head1 CONSTRUCTOR

=head2 new

Constructs an instance from named C<endpoint>, C<credential_id>, and
C<credential_secret> parameters. The secret must be valid Base64. Prefer
C<parse> for normal connection-string input.

=head1 CLASS METHODS

=head2 parse

    my $connection = Azure::SDK::AppConfiguration::ConnectionString->parse(
            $ENV{CONFIGURATION_CONNECTIONSTRING},
    );

Parses semicolon-separated C<Endpoint>, C<Id>, and C<Secret> fields. Field
names are case-insensitive. Missing, duplicate, malformed, or oversized input
throws. Remote endpoints require HTTPS; HTTP is accepted only for loopback
emulators.

=head1 METHODS

=head2 endpoint

Returns the normalized endpoint without a trailing slash.

=head2 is_emulator

Returns true for a loopback HTTP endpoint.

=head2 signer

Returns a memoized L<Azure::SDK::AppConfiguration::Hmac> policy for Azure HTTPS
connections, or C<undef> for an anonymous loopback emulator.

=head2 to_string

Returns a redacted representation. Credential ID and secret values are never
included.

=head1 SEE ALSO

L<Azure::SDK::AppConfiguration>, L<Azure::SDK::Core::SecretString>

=cut