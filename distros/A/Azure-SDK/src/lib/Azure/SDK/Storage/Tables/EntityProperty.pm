use v5.36;
use feature 'class';
no warnings 'experimental::class';

class Azure::SDK::Storage::Tables::EntityProperty {
    use Carp qw(croak);
    use bytes ();
    use JSON::PP ();
    use MIME::Base64 qw(encode_base64);
    use Scalar::Util qw(looks_like_number);

    use constant MAX_VALUE_BYTES => 64 * 1024;

    field $type  :param :reader;
    field $value :param :reader;

    ADJUST {
        croak 'Table entity property type is required'
            unless defined $type && !ref $type && length $type;
        croak "Unsupported Table entity property type '$type'"
            unless $type =~ /\AEdm\.(?:Binary|Boolean|DateTime|Double|Guid|Int32|Int64|String)\z/;

        if ($type eq 'Edm.Binary') {
            croak 'Edm.Binary value must be a byte string'
                unless defined $value && !ref $value && !utf8::is_utf8($value);
            croak 'Edm.Binary value exceeds 64 KiB'
                if bytes::length($value) > MAX_VALUE_BYTES;
        }
        elsif ($type eq 'Edm.Boolean') {
            croak 'Edm.Boolean value must be 0 or 1'
                unless defined $value && !ref $value && "$value" =~ /\A(?:0|1)\z/;
            $value = $value ? 1 : 0;
        }
        elsif ($type eq 'Edm.Int32') {
            croak 'Edm.Int32 value must be an integer from -2147483648 to 2147483647'
                unless defined $value
                && !ref $value
                && "$value" =~ /\A-?[0-9]+\z/
                && $value >= -2147483648
                && $value <= 2147483647;
            $value = 0 + $value;
        }
        elsif ($type eq 'Edm.Int64') {
            croak 'Edm.Int64 value must be an integer from -9223372036854775808 to 9223372036854775807'
                unless _valid_int64($value);
            $value = "$value";
        }
        elsif ($type eq 'Edm.Double') {
            croak 'Edm.Double value must be a finite number'
                unless defined $value
                && !ref $value
                && looks_like_number($value)
                && "$value" !~ /(?:nan|inf)/i;
            $value = 0 + $value;
        }
        elsif ($type eq 'Edm.Guid') {
            croak 'Edm.Guid value must use canonical 8-4-4-4-12 hexadecimal form'
                unless defined $value
                && !ref $value
                && $value =~ /\A[0-9A-Fa-f]{8}(?:-[0-9A-Fa-f]{4}){3}-[0-9A-Fa-f]{12}\z/;
        }
        elsif ($type eq 'Edm.DateTime') {
            croak 'Edm.DateTime value must be an ISO 8601 UTC timestamp'
                unless defined $value
                && !ref $value
                && $value =~ /\A[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}(?:\.[0-9]{1,7})?Z\z/;
        }
        else {
            croak 'Edm.String value must be a scalar'
                unless defined $value && !ref $value;
            my $bytes = "$value";
            utf8::encode($bytes) if utf8::is_utf8($bytes);
            croak 'Edm.String UTF-8 representation exceeds 64 KiB'
                if bytes::length($bytes) > MAX_VALUE_BYTES;
            $value = "$value";
        }
    }

    sub binary   ($class, $value) { return $class->new(type => 'Edm.Binary',   value => $value); }
    sub boolean  ($class, $value) { return $class->new(type => 'Edm.Boolean',  value => $value); }
    sub datetime ($class, $value) { return $class->new(type => 'Edm.DateTime', value => $value); }
    sub double   ($class, $value) { return $class->new(type => 'Edm.Double',   value => $value); }
    sub guid     ($class, $value) { return $class->new(type => 'Edm.Guid',     value => $value); }
    sub int32    ($class, $value) { return $class->new(type => 'Edm.Int32',    value => $value); }
    sub int64    ($class, $value) { return $class->new(type => 'Edm.Int64',    value => $value); }
    sub string   ($class, $value) { return $class->new(type => 'Edm.String',   value => $value); }

    method json_value () {
        return encode_base64($value, '') if $type eq 'Edm.Binary';
        return $value ? JSON::PP::true : JSON::PP::false
            if $type eq 'Edm.Boolean';
        return $value;
    }

    method odata_literal () {
        if ($type eq 'Edm.String') {
            my $escaped = $value;
            $escaped =~ s/'/''/g;
            return "'$escaped'";
        }
        return $value ? 'true' : 'false' if $type eq 'Edm.Boolean';
        return "$value" if $type eq 'Edm.Int32' || $type eq 'Edm.Double';
        return $value . 'L' if $type eq 'Edm.Int64';
        return "guid'$value'" if $type eq 'Edm.Guid';
        return "datetime'$value'" if $type eq 'Edm.DateTime';
        croak 'Edm.Binary values are not supported in Table filters';
    }

    sub _valid_int64 ($candidate) {
        return 0 unless defined $candidate && !ref $candidate;
        my $text = "$candidate";
        return 0 unless $text =~ /\A(-?)([0-9]+)\z/;
        my ($negative, $digits) = ($1, $2);
        $digits =~ s/\A0+(?=[0-9])//;
        my $limit = $negative ? '9223372036854775808' : '9223372036854775807';
        return 1 if length($digits) < length($limit);
        return 0 if length($digits) > length($limit);
        return $digits le $limit ? 1 : 0;
    }
}

1;

__END__

=encoding utf8

=head1 NAME

Azure::SDK::Storage::Tables::EntityProperty - explicit EDM property value

=head1 DESCRIPTION

Represents one typed Table entity property. Convenience constructors cover all
eight EDM types supported by Table Storage and validate their wire limits.

=cut