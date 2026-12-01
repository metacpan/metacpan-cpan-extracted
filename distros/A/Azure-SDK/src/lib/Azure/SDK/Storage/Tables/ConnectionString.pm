use v5.36;
use feature 'class';
no warnings 'experimental::class';

class Azure::SDK::Storage::Tables::ConnectionString {
    use Carp qw(croak);
    use bytes ();
    use MIME::Base64 qw(decode_base64);
    use Azure::SDK::Core::Credential::Sas;
    use Azure::SDK::Core::Credential::SharedKey;
    use Azure::SDK::Core::SecretString;
    use Azure::SDK::Storage::Tables::Uri;

    use constant MAX_LENGTH => 8 * 1024;
    use constant DEFAULT_ENDPOINT_SUFFIX => 'core.windows.net';
    use constant MAX_ENDPOINT_SUFFIX_LENGTH => 253;

    my $DNS_LABEL = qr/[A-Za-z0-9](?:[A-Za-z0-9\-]*[A-Za-z0-9])?/;

    field $table_endpoint :param :reader = undef;
    field $account_name   :param :reader = undef;
    field $account_key    :param         = undef;
    field $shared_access_signature :param = undef;

    field $endpoint_path :reader = undef;
    field $credential            = undef;

    ADJUST {
        croak 'AccountKey cannot be combined with SharedAccessSignature'
            if defined $account_key && defined $shared_access_signature;
        croak 'Azure::SDK::Storage::Tables::ConnectionString requires an account_key or SharedAccessSignature'
            unless defined $account_key || defined $shared_access_signature;
        croak 'Azure::SDK::Storage::Tables::ConnectionString requires an account_name for Shared Key'
            if defined $account_key && !(defined $account_name && length $account_name);
        croak 'Azure::SDK::Storage::Tables::ConnectionString requires a table_endpoint'
            unless defined $table_endpoint && length $table_endpoint;
        croak 'AccountName must be 3-24 alphanumeric characters'
            if defined $account_name && $account_name !~ /\A[A-Za-z0-9]{3,24}\z/;
        croak 'AccountKey is not valid base64'
            if defined $account_key && !_looks_like_base64($account_key);

        ( $table_endpoint, $endpoint_path )
            = Azure::SDK::Storage::Tables::Uri->normalize_endpoint($table_endpoint);
        $account_key = Azure::SDK::Core::SecretString->new(value => $account_key)
            if defined $account_key;
        if (defined $shared_access_signature) {
            $credential = Azure::SDK::Core::Credential::Sas->new(
                token => $shared_access_signature,
            );
            $shared_access_signature = Azure::SDK::Core::SecretString->new(
                value => $shared_access_signature,
            );
        }
    }

    sub parse ( $class, $text ) {
        croak 'Azure::SDK::Storage::Tables::ConnectionString->parse requires a connection string'
            unless defined $text && length $text;
        croak 'Connection string exceeds ' . MAX_LENGTH . ' bytes'
            if bytes::length($text) > MAX_LENGTH;
        croak 'Connection string contains control characters'
            if $text =~ /[\x00-\x08\x0a-\x1f\x7f]/;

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

        croak 'UseDevelopmentStorage is not supported; supply AccountName and '
            . 'AccountKey explicitly, plus TableEndpoint when targeting an emulator'
            if exists $fields{usedevelopmentstorage};

        if (!defined $fields{sharedaccesssignature}) {
            for my $required (qw(accountname accountkey)) {
                croak "Connection string is missing the required '$required' field"
                    unless defined $fields{$required} && length $fields{$required};
            }
        }
        elsif (!defined $fields{tableendpoint} && !defined $fields{accountname}) {
            croak 'SAS connection string requires TableEndpoint or AccountName';
        }

        my $endpoint = $fields{tableendpoint};
        $endpoint = _derive_endpoint(
            $fields{defaultendpointsprotocol},
            $fields{accountname},
            $fields{endpointsuffix},
        ) unless defined $endpoint && length $endpoint;

        return $class->new(
            account_name   => $fields{accountname},
            account_key    => $fields{accountkey},
            table_endpoint => $endpoint,
            shared_access_signature => $fields{sharedaccesssignature},
        );
    }

    method credential () {
        return $credential if defined $credential;
        $credential //= Azure::SDK::Core::Credential::SharedKey->new(
            account_name => $account_name,
            account_key  => $account_key->reveal,
        );
        return $credential;
    }

    method to_string () {
        return "TableEndpoint=$table_endpoint;SharedAccessSignature=[REDACTED]"
            if defined $shared_access_signature;
        return "AccountName=$account_name;TableEndpoint=$table_endpoint;AccountKey=[REDACTED]";
    }

    sub _looks_like_base64 ($value) {
        return 0 unless $value =~ m{\A[A-Za-z0-9+/]+={0,2}\z};
        return 0 if length($value) % 4;
        return length decode_base64($value) ? 1 : 0;
    }

    sub _derive_endpoint ( $protocol, $account, $suffix ) {
        $protocol = defined $protocol && length $protocol ? lc $protocol : 'https';
        croak 'DefaultEndpointsProtocol must be http or https'
            unless $protocol eq 'http' || $protocol eq 'https';

        if (defined $suffix) {
            croak 'EndpointSuffix must be a bare DNS suffix'
                unless length($suffix) <= MAX_ENDPOINT_SUFFIX_LENGTH
                && $suffix =~ /\A$DNS_LABEL(?:\.$DNS_LABEL)*\z/;
        }
        else {
            $suffix = DEFAULT_ENDPOINT_SUFFIX;
        }

        return "$protocol://$account.table.$suffix";
    }
}

1;

__END__

=encoding utf8

=head1 NAME

Azure::SDK::Storage::Tables::ConnectionString - parse Table Storage connection strings

=head1 DESCRIPTION

Parses explicit C<TableEndpoint> connection strings used by emulators and
derives standard C<< {account}.table.{suffix} >> endpoints for Azure. Accepts
either C<AccountName> with C<AccountKey>, or C<SharedAccessSignature> with
C<TableEndpoint> or C<AccountName>. Keys and SAS cannot be combined. Secrets
are protected and redacted from C<to_string>.

=cut