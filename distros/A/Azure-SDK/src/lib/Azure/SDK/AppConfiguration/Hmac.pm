use v5.36;
use feature 'class';
no warnings 'experimental::class';

use Azure::SDK::Core::Policy;

class Azure::SDK::AppConfiguration::Hmac :isa(Azure::SDK::Core::Policy) {
    use Carp qw(croak);
    use Digest::SHA qw(hmac_sha256 sha256);
    use MIME::Base64 qw(decode_base64 encode_base64);
    use URI ();
    use Azure::SDK::Core::SecretString;
    use Azure::SDK::Core::Transport::Default ();

    field $credential_id     :param = undef;
    field $credential_secret :param = undef;
    field $clock             :param = undef;

    ADJUST {
        croak 'Azure::SDK::AppConfiguration::Hmac requires a credential_id'
            unless defined $credential_id && !ref $credential_id
            && length $credential_id;
        croak 'Azure::SDK::AppConfiguration::Hmac requires a credential_secret'
            unless defined $credential_secret && !ref $credential_secret
            && length $credential_secret;
        croak 'App Configuration HMAC credential id contains control characters'
            if $credential_id =~ /[\x00-\x1f\x7f]/;
        croak 'App Configuration HMAC credential secret is not valid base64'
            unless $credential_secret =~ m{\A[A-Za-z0-9+/]+={0,2}\z}
            && length($credential_secret) % 4 == 0
            && length(decode_base64($credential_secret));

        $credential_secret = Azure::SDK::Core::SecretString->new(
            value => $credential_secret,
        );
        $clock //= sub { time };
    }

    method send ($context, $request, $next) {
        my $uri = URI->new($request->url);
        croak 'App Configuration HMAC request URL must be absolute HTTP(S)'
            unless defined $uri->scheme && $uri->scheme =~ /\Ahttps?\z/
            && defined $uri->authority;

        my $body = $request->body // '';
        utf8::encode($body) if utf8::is_utf8($body);
        my $content_hash = encode_base64(sha256($body), '');
        my $timestamp = _http_date($clock->());

        my $host = Azure::SDK::Core::Transport::Default::wire_host($request->url);
        croak 'App Configuration HMAC request URL must be absolute HTTP(S)'
            unless defined $host;
        $request->set_header('Host', $host);
        $request->set_header('x-ms-date', $timestamp);
        $request->set_header('x-ms-content-sha256', $content_hash);

        my $signature = encode_base64(
            hmac_sha256(
                $self->string_to_sign($request),
                decode_base64($credential_secret->reveal),
            ),
            '',
        );
        $request->set_header(
            'Authorization',
            'HMAC-SHA256 Credential=' . $credential_id
                . '&SignedHeaders=x-ms-date;host;x-ms-content-sha256'
                . '&Signature=' . $signature,
        );
        return $next->($context, $request);
    }

    method string_to_sign ($request) {
        my $uri = URI->new($request->url);
        for my $header (qw(x-ms-date host x-ms-content-sha256)) {
            croak "App Configuration HMAC request is missing '$header'"
                unless defined $request->header($header);
        }
        return join(
            "\n",
            $request->method,
            $uri->path_query,
            join(
                ';',
                map { $request->header($_) }
                    qw(x-ms-date host x-ms-content-sha256),
            ),
        );
    }

    sub _http_date ($epoch) {
        my @weekdays = qw(Sun Mon Tue Wed Thu Fri Sat);
        my @months = qw(Jan Feb Mar Apr May Jun Jul Aug Sep Oct Nov Dec);
        my ($second, $minute, $hour, $day, $month, $year, $weekday) = gmtime($epoch);
        return sprintf(
            '%s, %02d %s %04d %02d:%02d:%02d GMT',
            $weekdays[$weekday],
            $day,
            $months[$month],
            $year + 1900,
            $hour,
            $minute,
            $second,
        );
    }
}

1;

__END__

=encoding utf8

=head1 NAME

Azure::SDK::AppConfiguration::Hmac - App Configuration HMAC-SHA256 policy

=head1 DESCRIPTION

Hashes the request body and signs the exact encoded request path and query on
every pipeline attempt using the App Configuration C<HMAC-SHA256> scheme.

=head1 CONSTRUCTOR

=head2 new

Requires C<credential_id> and a Base64 C<credential_secret>. Optional C<clock>
is a code reference returning epoch seconds and is primarily useful for
deterministic tests.

=head1 METHODS

=head2 send

Implements L<Azure::SDK::Core::Policy>. Sets C<Host>, C<x-ms-date>,
C<x-ms-content-sha256>, and C<Authorization> immediately before invoking the
next pipeline stage.
The signing C<Host> comes from
L<Azure::SDK::Core::Transport::Default/wire_host>: lowercase host, no userinfo,
default port omitted, and non-default ports kept verbatim, matching the default
transport's automatically generated wire header regardless of the installed
C<URI> release. The exact encoded path/query is not canonicalized.

=head2 string_to_sign

Returns the canonical string for a prepared request. The signing headers must
already be present.

=head1 SEE ALSO

L<Azure::SDK::AppConfiguration::ConnectionString>,
L<Azure::SDK::Core::Policy>

=cut