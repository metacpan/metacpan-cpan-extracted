use v5.36;
use feature 'class';
no warnings 'experimental::class';

use Azure::SDK::Core::Policy;

class Azure::SDK::Storage::Tables::SharedKey :isa(Azure::SDK::Core::Policy) {
    use Carp qw(croak);
    use POSIX qw(strftime);
    use URI ();
    use URI::Escape qw(uri_unescape);

    field $credential  :param :reader;
    field $api_version :param :reader = '2025-11-05';
    field $clock       :param = undef;

    ADJUST {
        croak 'Azure::SDK::Storage::Tables::SharedKey requires a SharedKey credential'
            unless defined $credential
            && $credential->isa('Azure::SDK::Core::Credential::SharedKey');
        croak 'Azure::SDK::Storage::Tables::SharedKey api_version is required'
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
        my $date = $request->header('x-ms-date')
            // $request->header('Date')
            // '';
        my $uri = URI->new($request->url);
        my $resource = '/' . $credential->account_name . ($uri->path // '');

        my @comp;
        for my $part (split /[&;]/, $uri->query // '') {
            my ($raw_name, $raw_value) = split /=/, $part, 2;
            next unless defined $raw_name;
            push @comp, defined $raw_value ? $raw_value : ''
                if lc(uri_unescape($raw_name)) eq 'comp';
        }
        croak 'Table request query contains repeated comp parameters'
            if @comp > 1;
        $resource .= '?comp=' . $comp[0] if @comp;

        return join("\n",
            $request->method,
            $request->header('Content-MD5')  // '',
            $request->header('Content-Type') // '',
            $date,
            $resource,
        );
    }

    sub _http_date ($epoch) {
        return strftime('%a, %d %b %Y %H:%M:%S GMT', gmtime($epoch));
    }
}

1;

__END__

=encoding utf8

=head1 NAME

Azure::SDK::Storage::Tables::SharedKey - Table Storage Shared Key signing policy

=head1 DESCRIPTION

Signs every pipeline try with the Table service Shared Key formula. Unlike
Blob and Queue signing, the Table formula signs the request date directly,
omits canonicalized C<x-ms-*> headers, and excludes query options other than
C<comp> from the canonicalized resource.

=cut