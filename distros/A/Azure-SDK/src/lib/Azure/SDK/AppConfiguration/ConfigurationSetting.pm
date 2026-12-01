use v5.36;
use feature 'class';
no warnings 'experimental::class';

class Azure::SDK::AppConfiguration::ConfigurationSetting {
    use Carp qw(croak);
    use bytes ();
    use JSON::PP ();

    field $key           :param :reader = undef;
    field $label         :param :reader = undef;
    field $value         :param :reader = undef;
    field $content_type  :param :reader = undef;
    field $etag          :param :reader = undef;
    field $last_modified :param :reader = undef;
    field $tags          :param         = {};
    field $locked        :param :reader = 0;

    ADJUST {
        _validate_key($key);
        _validate_optional_text('label', $label, allow_empty => 0);
        croak 'App Configuration value must be a scalar'
            if defined $value && ref $value;
        _validate_optional_text('content_type', $content_type);
        _validate_optional_text('etag', $etag, allow_empty => 0);
        _validate_optional_text('last_modified', $last_modified, allow_empty => 0);

        croak 'App Configuration tags must be a hash reference'
            unless ref $tags eq 'HASH';
        my %copy;
        for my $name (keys %{$tags}) {
            croak 'App Configuration tag name must be a non-empty scalar without control characters'
                unless defined $name && length $name
                && $name !~ /[\x00-\x1f\x7f]/;
            my $tag_value = $tags->{$name};
            croak "App Configuration tag '$name' value must be a scalar without control characters"
                unless defined $tag_value && !ref $tag_value
                && $tag_value !~ /[\x00-\x1f\x7f]/;
            $copy{$name} = "$tag_value";
        }
        $tags = \%copy;

        croak 'App Configuration locked must be boolean'
            unless JSON::PP::is_bool($locked)
            || (!ref($locked) && defined($locked) && "$locked" =~ /\A[01]\z/);
        $locked = $locked ? 1 : 0;
    }

    method tags () {
        return { %{$tags} };
    }

    sub validate_key ($class, $candidate) {
        return _validate_key($candidate);
    }

    sub validate_label ($class, $candidate) {
        return _validate_optional_text('label', $candidate, allow_empty => 0);
    }

    sub _validate_key ($candidate) {
        croak 'App Configuration key is required'
            unless defined $candidate && !ref $candidate && length $candidate;
        croak "App Configuration key must not be '.' or '..'"
            if $candidate eq '.' || $candidate eq '..';
        croak 'App Configuration key must not contain percent or control characters'
            if $candidate =~ /[%\x00-\x1f\x7f]/;
        croak 'App Configuration key exceeds 10 KiB'
            if bytes::length($candidate) > 10 * 1024;
        return $candidate;
    }

    sub _validate_optional_text ($name, $candidate, %options) {
        return undef unless defined $candidate;
        croak "App Configuration $name must be a scalar"
            if ref $candidate;
        croak "App Configuration $name must not be empty"
            if !$options{allow_empty} && !length $candidate;
        croak "App Configuration $name contains control characters"
            if $candidate =~ /[\x00-\x1f\x7f]/;
        return $candidate;
    }
}

1;

__END__

=encoding utf8

=head1 NAME

Azure::SDK::AppConfiguration::ConfigurationSetting - App Configuration key-value

=head1 DESCRIPTION

Represents one key and optional label with its value, content type, tags,
opaque quoted ETag, last-modified timestamp, and lock state.

=head1 CONSTRUCTOR

=head2 new

    my $setting = Azure::SDK::AppConfiguration::ConfigurationSetting->new(
            key          => 'app/message',
            label        => 'production',
            value        => 'hello',
            content_type => 'text/plain',
            tags         => { region => 'east' },
            etag         => '"opaque-etag"',
            locked       => 0,
    );

C<key> is required. It must not be C<.> or C<..>, contain percent or control
characters, or exceed 10 KiB. C<label>, C<value>, C<content_type>, C<etag>, and
C<last_modified> are optional scalars. C<tags> defaults to an empty hash and is
copied during construction. C<locked> defaults to false.

=head1 ACCESSORS

=head2 key, label, value, content_type, etag, last_modified, locked

Return the corresponding setting fields. ETags remain opaque and retain the
quoting required for conditional requests.

=head2 tags

Returns a copy of the setting's tag hash.

=head1 CLASS METHODS

=head2 validate_key

Validates and returns a key using the same rules as the constructor.

=head2 validate_label

Validates and returns an optional label using the same rules as the
constructor.

=head1 SEE ALSO

L<Azure::SDK::AppConfiguration>,
L<Azure::SDK::AppConfiguration::ConfigurationSettingPage>

=cut