use v5.36;
use feature 'class';
no warnings 'experimental::class';

class Azure::SDK::Storage::Tables::EntityContinuation {
    use Carp qw(croak);
    use JSON::PP ();
    use MIME::Base64 qw(decode_base64 encode_base64);

    use constant MAX_TOKEN_LENGTH => 16 * 1024;

    sub encode ( $class, $partition_key, $row_key ) {
        return undef unless defined $partition_key || defined $row_key;
        _validate_part('partition key', $partition_key);
        _validate_part('row key', $row_key) if defined $row_key;
        croak 'Table entity continuation row key requires a partition key'
            if defined $row_key && !defined $partition_key;

        my $json = JSON::PP->new->utf8->canonical->encode({
            p => $partition_key,
            r => $row_key,
        });
        my $token = encode_base64($json, '');
        $token =~ tr{+/}{-_};
        $token =~ s/=+\z//;
        return $token;
    }

    sub decode ( $class, $token ) {
        croak 'Table entity continuation token is required'
            unless defined $token && !ref $token && length $token;
        croak 'Table entity continuation token is too long'
            if length($token) > MAX_TOKEN_LENGTH;
        croak 'Table entity continuation token is malformed'
            unless $token =~ /\A[A-Za-z0-9_-]+\z/;

        my $encoded = $token;
        $encoded =~ tr{-_}{+/};
        $encoded .= '=' x ((4 - length($encoded) % 4) % 4);
        my $document = eval {
            JSON::PP->new->utf8->decode(decode_base64($encoded));
        };
        croak 'Table entity continuation token is malformed'
            if $@ || ref $document ne 'HASH'
            || grep { $_ ne 'p' && $_ ne 'r' } keys $document->%*;
        _validate_part('partition key', $document->{p});
        _validate_part('row key', $document->{r}) if defined $document->{r};
        croak 'Table entity continuation row key requires a partition key'
            if defined $document->{r} && !defined $document->{p};
        return ($document->{p}, $document->{r});
    }

    sub _validate_part ( $label, $value ) {
        croak "Table entity continuation $label is required"
            unless defined $value && !ref $value;
        croak "Table entity continuation $label contains control characters"
            if $value =~ /[\x00-\x1f\x7f]/;
    }
}

1;

__END__

=encoding utf8

=head1 NAME

Azure::SDK::Storage::Tables::EntityContinuation - opaque paired continuation

=head1 DESCRIPTION

Encodes and decodes the paired partition/row continuation headers used by
entity queries as one bounded opaque pager token.

=cut