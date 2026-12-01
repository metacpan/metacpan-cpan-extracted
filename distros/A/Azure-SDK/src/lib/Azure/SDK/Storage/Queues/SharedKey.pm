use v5.36;
use feature 'class';
no warnings 'experimental::class';

use Azure::SDK::Core::Policy;

class Azure::SDK::Storage::Queues::SharedKey :isa(Azure::SDK::Core::Policy) {
    use Carp qw(croak);
    use POSIX qw(strftime);
    use URI ();

    field $credential  :param :reader;
    field $api_version :param :reader = '2025-11-05';
    field $clock       :param = undef;

    ADJUST {
        croak 'Azure::SDK::Storage::Queues::SharedKey requires a SharedKey credential'
            unless defined $credential
            && $credential->isa('Azure::SDK::Core::Credential::SharedKey');
        croak 'Azure::SDK::Storage::Queues::SharedKey api_version is required'
            unless defined $api_version && length $api_version;
        $clock //= sub { time };
    }

    method send ($context, $request, $next) {
        $request->set_header('x-ms-date', _http_date($clock->()));
        $request->set_header('x-ms-version', $api_version);
        $request->set_header(
            'Authorization',
            $credential->authorization_header($self->string_to_sign($request)),
        );
        return $next->($context, $request);
    }

    method string_to_sign ($request) {
        my $headers = $request->headers;
        my $body = $request->body;
        my $content_length = defined $body && length $body ? length $body : '';

        my @canonical_headers;
        for my $name (sort grep { /^x-ms-/ } keys %{$headers}) {
            my $value = $headers->{$name} // '';
            $value =~ s/\r?\n\s*/ /g;
            $value =~ s/\A\s+|\s+\z//g;
            push @canonical_headers, "$name:$value";
        }

        my $uri = URI->new($request->url);
        my $resource = '/' . $credential->account_name . ($uri->path || '/');
        my %query = $uri->query_form;
        for my $name (sort keys %query) {
            $resource .= "\n" . lc($name) . ":$query{$name}";
        }

        return join("\n",
            $request->method,
            $request->header('Content-Encoding')    // '',
            $request->header('Content-Language')    // '',
            $content_length,
            $request->header('Content-MD5')         // '',
            $request->header('Content-Type')        // '',
            '',
            $request->header('If-Modified-Since')   // '',
            $request->header('If-Match')            // '',
            $request->header('If-None-Match')       // '',
            $request->header('If-Unmodified-Since') // '',
            $request->header('Range')               // '',
        ) . "\n"
            . (@canonical_headers ? join("\n", @canonical_headers) . "\n" : '')
            . $resource;
    }

    sub _http_date ($epoch) {
        return strftime('%a, %d %b %Y %H:%M:%S GMT', gmtime($epoch));
    }
}

1;

__END__

=encoding utf8

=head1 NAME

Azure::SDK::Storage::Queues::SharedKey - Queue Storage Shared Key signing policy

=head1 DESCRIPTION

Signs the final Queue Storage request on every pipeline try using the Azure
Storage Shared Key canonical string and API version C<2025-11-05>.
An omitted service-root path is canonicalized as C</>, matching the HTTP
request path rather than signing an empty path.

=cut