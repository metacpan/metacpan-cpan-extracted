use v5.36;
use feature 'class';
no warnings 'experimental::class';

use Azure::SDK::AppConfiguration::ConfigurationSetting;
use Azure::SDK::AppConfiguration::ConnectionString;
use Azure::SDK::AppConfiguration::CreateSnapshotOperation;
use Azure::SDK::AppConfiguration::Serializer;
use Azure::SDK::AppConfiguration::SyncToken;
use Azure::SDK::AppConfiguration::Uri;
use Azure::SDK::Core;
use Azure::SDK::Core::ClientOptions;
use Azure::SDK::Core::Pager;
use Azure::SDK::Core::Request;
use JSON::PP ();

class Azure::SDK::AppConfiguration {
    use Carp qw(croak);
    use bytes ();
    use Scalar::Util qw(blessed);

    use constant API_VERSION => '1.0';
    use constant SETTING_MEDIA_TYPE => 'application/vnd.microsoft.appconfig.kv+json';
    use constant SETTING_SET_MEDIA_TYPE => 'application/vnd.microsoft.appconfig.kvset+json';
    use constant LABEL_SET_MEDIA_TYPE => 'application/vnd.microsoft.appconfig.labelset+json';
    use constant SNAPSHOT_API_VERSION => '2023-10-01';
    use constant SNAPSHOT_MEDIA_TYPE => 'application/vnd.microsoft.appconfig.snapshot+json';
    use constant SNAPSHOT_SET_MEDIA_TYPE => 'application/vnd.microsoft.appconfig.snapshotset+json';

    field $connection_string :param;
    field $options           :param = undef;

    field $connection :reader = undef;
    field $uri        :reader = undef;
    field $serializer :reader = undef;
    field $sync_token         = undef;
    field $core       :reader = undef;

    ADJUST {
        $connection = blessed($connection_string)
            && $connection_string->isa('Azure::SDK::AppConfiguration::ConnectionString')
            ? $connection_string
            : Azure::SDK::AppConfiguration::ConnectionString->parse($connection_string);
        $uri = Azure::SDK::AppConfiguration::Uri->new(
            endpoint => $connection->endpoint,
        );
        $serializer = Azure::SDK::AppConfiguration::Serializer->new;

        my $base = $options // Azure::SDK::Core::ClientOptions->new;
        croak 'Azure::SDK::AppConfiguration options must be ClientOptions'
            unless blessed($base) && $base->isa('Azure::SDK::Core::ClientOptions');

        $sync_token = Azure::SDK::AppConfiguration::SyncToken->new;
        my @per_call = $base->per_call_policies->@*;
        push @per_call, $sync_token;
        my @per_try = $base->per_try_policies->@*;
        my $signer = $connection->signer;
        push @per_try, $signer if defined $signer;
        my $client_options = Azure::SDK::Core::ClientOptions->new(
            api_version         => API_VERSION,
            diagnostics_enabled => $base->diagnostics_enabled,
            user_agent          => $base->user_agent,
            max_retries         => $base->max_retries,
            base_delay          => $base->base_delay,
            default_headers     => $base->default_headers,
            transport           => $base->transport,
            logger              => $base->logger,
            max_response_bytes  => $base->max_response_bytes,
            per_call_policies   => \@per_call,
            per_try_policies    => \@per_try,
        );
        $core = Azure::SDK::Core->new(
            endpoint => $connection->endpoint,
            options  => $client_options,
        );
    }

    method set_configuration_setting ($key, $value, %options) {
        _reject_unknown_options(
            \%options,
            qw(content_type if_match if_none_match label tags),
        );
        croak 'App Configuration set value must be a scalar'
            if !defined $value || ref $value;
        my $headers = _condition_headers(\%options);
        my $setting = Azure::SDK::AppConfiguration::ConfigurationSetting->new(
            key          => $key,
            label        => $options{label},
            value        => $value,
            content_type => $options{content_type},
            tags         => $options{tags} // {},
        );
        my $body = $serializer->serialize_setting($setting);
        $headers->{Accept} = SETTING_MEDIA_TYPE;
        $headers->{'Content-Type'} = SETTING_MEDIA_TYPE;
        $headers->{'Content-Length'} = bytes::length($body);

        my $response = $self->_send(
            method  => 'PUT',
            url     => $uri->for_setting($key, $options{label}),
            headers => $headers,
            body    => $body,
        );
        return $serializer->parse_setting(
            $response->body,
            $response->header('etag'),
        );
    }

    method get_configuration_setting ($key, %options) {
        _reject_unknown_options(\%options, qw(if_exists if_none_match label));
        my %headers = (Accept => SETTING_MEDIA_TYPE);
        $headers{'If-None-Match'} = _etag('if_none_match', $options{if_none_match})
            if defined $options{if_none_match};

        my $response = eval {
            $self->_send(
                method  => 'GET',
                url     => $uri->for_setting($key, $options{label}),
                headers => \%headers,
            );
        };
        my $error = $@;
        if ($error) {
            return undef
                if blessed($error)
                && $error->isa('Azure::SDK::Core::Error')
                && (($error->status // 0) == 304
                    || ($options{if_exists} && ($error->status // 0) == 404));
            die $error;
        }
        return $serializer->parse_setting(
            $response->body,
            $response->header('etag'),
        );
    }

    method delete_configuration_setting ($key, %options) {
        _reject_unknown_options(\%options, qw(if_exists if_match label));
        my %headers = (Accept => SETTING_MEDIA_TYPE);
        $headers{'If-Match'} = _etag('if_match', $options{if_match})
            if defined $options{if_match};

        my $response = eval {
            $self->_send(
                method  => 'DELETE',
                url     => $uri->for_setting($key, $options{label}),
                headers => \%headers,
            );
        };
        my $error = $@;
        if ($error) {
            return undef
                if $options{if_exists}
                && blessed($error)
                && $error->isa('Azure::SDK::Core::Error')
                && ($error->status // 0) == 404;
            die $error;
        }
        return undef unless defined $response->body && length $response->body;
        return $serializer->parse_setting(
            $response->body,
            $response->header('etag'),
        );
    }

    method list_configuration_settings (%options) {
        _reject_unknown_options(
            \%options,
            qw(continuation_token key_filter label_filter),
        );
        croak 'App Configuration continuation_token cannot be combined with filters'
            if defined $options{continuation_token}
            && (defined $options{key_filter} || defined $options{label_filter});
        my $url = defined $options{continuation_token}
            ? $uri->for_next_link($options{continuation_token})
            : $uri->for_settings($options{key_filter}, $options{label_filter});
        my $response = $self->_send(
            method  => 'GET',
            url     => $url,
            headers => { Accept => SETTING_SET_MEDIA_TYPE },
        );
        return $serializer->parse_setting_page($response->body);
    }

    method list_configuration_settings_pager (%options) {
        _reject_unknown_options(
            \%options,
            qw(continuation_token key_filter label_filter),
        );
        my $continuation_token = delete $options{continuation_token};
        return Azure::SDK::Core::Pager->new(
            continuation_token => $continuation_token,
            fetch_page => sub ($token) {
                return defined $token
                    ? $self->list_configuration_settings(continuation_token => $token)
                    : $self->list_configuration_settings(%options);
            },
        );
    }

    method list_all_configuration_settings (%options) {
        my $pager = $self->list_configuration_settings_pager(%options);
        my @items;
        while (defined(my $item = $pager->next_item)) {
            push @items, $item;
        }
        return \@items;
    }

    method list_labels (%options) {
        _reject_unknown_options(\%options, qw(continuation_token name_filter));
        croak 'App Configuration continuation_token cannot be combined with name_filter'
            if defined $options{continuation_token}
            && defined $options{name_filter};
        my $url = defined $options{continuation_token}
            ? $uri->for_next_link($options{continuation_token}, '/labels')
            : $uri->for_labels($options{name_filter});
        my $response = $self->_send(
            method  => 'GET',
            url     => $url,
            headers => { Accept => LABEL_SET_MEDIA_TYPE },
        );
        return $serializer->parse_label_page($response->body);
    }

    method list_labels_pager (%options) {
        _reject_unknown_options(\%options, qw(continuation_token name_filter));
        my $continuation_token = delete $options{continuation_token};
        return Azure::SDK::Core::Pager->new(
            continuation_token => $continuation_token,
            fetch_page => sub ($token) {
                return defined $token
                    ? $self->list_labels(continuation_token => $token)
                    : $self->list_labels(%options);
            },
        );
    }

    method list_all_labels (%options) {
        my $pager = $self->list_labels_pager(%options);
        my @items;
        while (defined(my $item = $pager->next_item)) {
            push @items, $item;
        }
        return \@items;
    }

    method create_snapshot ($name, %options) {
        _reject_unknown_options(
            \%options,
            qw(composition_type filters retention_period tags),
        );
        my $body = $serializer->serialize_snapshot(%options);
        my $response = $self->_send(
            method  => 'PUT',
            url     => $uri->for_snapshot($name),
            headers => {
                Accept           => SNAPSHOT_MEDIA_TYPE,
                'Content-Type'   => SNAPSHOT_MEDIA_TYPE,
                'Content-Length' => bytes::length($body),
            },
            body => $body,
        );
        croak 'App Configuration snapshot create must return 201'
            unless $response->status == 201;
        my $snapshot = $serializer->parse_snapshot(
            $response->body,
            $response->header('etag'),
        );
        my $operation_url = $uri->for_snapshot_operation(
            $response->header('operation-location'),
            $name,
        );
        return Azure::SDK::AppConfiguration::CreateSnapshotOperation->new(
            snapshot       => $snapshot,
            poll_operation => sub {
                my $poll = $self->_send(
                    method  => 'GET',
                    url     => $operation_url,
                    headers => { Accept => 'application/json' },
                );
                return $serializer->parse_snapshot_operation($poll->body);
            },
            get_snapshot => sub { return $self->get_snapshot($name) },
        );
    }

    method get_snapshot ($name, %options) {
        _reject_unknown_options(\%options, qw(if_exists if_none_match));
        my %headers = (Accept => SNAPSHOT_MEDIA_TYPE);
        $headers{'If-None-Match'} = _etag('if_none_match', $options{if_none_match})
            if defined $options{if_none_match};
        my $response = eval {
            $self->_send(
                method  => 'GET',
                url     => $uri->for_snapshot($name),
                headers => \%headers,
            );
        };
        my $error = $@;
        if ($error) {
            return undef
                if blessed($error)
                && $error->isa('Azure::SDK::Core::Error')
                && (($error->status // 0) == 304
                    || ($options{if_exists} && ($error->status // 0) == 404));
            die $error;
        }
        return $serializer->parse_snapshot(
            $response->body,
            $response->header('etag'),
        );
    }

    method archive_snapshot ($name, %options) {
        return $self->_update_snapshot_status($name, 'archived', %options);
    }

    method recover_snapshot ($name, %options) {
        return $self->_update_snapshot_status($name, 'ready', %options);
    }

    method list_snapshots (%options) {
        _reject_unknown_options(\%options, qw(continuation_token name_filter status));
        croak 'App Configuration snapshot continuation_token cannot be combined with filters'
            if defined $options{continuation_token}
            && (defined $options{name_filter} || defined $options{status});
        my $url = defined $options{continuation_token}
            ? $uri->for_next_link(
                $options{continuation_token},
                '/snapshots',
                SNAPSHOT_API_VERSION,
            )
            : $uri->for_snapshots($options{name_filter}, $options{status});
        my $response = $self->_send(
            method  => 'GET',
            url     => $url,
            headers => { Accept => SNAPSHOT_SET_MEDIA_TYPE },
        );
        return $serializer->parse_snapshot_page($response->body);
    }

    method list_snapshots_pager (%options) {
        _reject_unknown_options(\%options, qw(continuation_token name_filter status));
        my $continuation_token = delete $options{continuation_token};
        return Azure::SDK::Core::Pager->new(
            continuation_token => $continuation_token,
            fetch_page => sub ($token) {
                return defined $token
                    ? $self->list_snapshots(continuation_token => $token)
                    : $self->list_snapshots(%options);
            },
        );
    }

    method list_all_snapshots (%options) {
        my $pager = $self->list_snapshots_pager(%options);
        my @items;
        while (defined(my $item = $pager->next_item)) {
            push @items, $item;
        }
        return \@items;
    }

    method list_snapshot_settings ($name, %options) {
        _reject_unknown_options(\%options, qw(continuation_token));
        my $url = defined $options{continuation_token}
            ? $uri->for_next_link(
                $options{continuation_token},
                '/kv',
                SNAPSHOT_API_VERSION,
            )
            : $uri->for_snapshot_settings($name);
        my $response = $self->_send(
            method  => 'GET',
            url     => $url,
            headers => { Accept => SETTING_SET_MEDIA_TYPE },
        );
        return $serializer->parse_setting_page($response->body);
    }

    method list_snapshot_settings_pager ($name, %options) {
        _reject_unknown_options(\%options, qw(continuation_token));
        my $continuation_token = delete $options{continuation_token};
        return Azure::SDK::Core::Pager->new(
            continuation_token => $continuation_token,
            fetch_page => sub ($token) {
                return $self->list_snapshot_settings(
                    $name,
                    (defined $token ? (continuation_token => $token) : ()),
                );
            },
        );
    }

    method list_all_snapshot_settings ($name, %options) {
        my $pager = $self->list_snapshot_settings_pager($name, %options);
        my @items;
        while (defined(my $item = $pager->next_item)) {
            push @items, $item;
        }
        return \@items;
    }

    method _update_snapshot_status ($name, $status, %options) {
        _reject_unknown_options(\%options, qw(if_match if_none_match));
        my $headers = _condition_headers(\%options);
        my $body = JSON::PP->new->canonical->utf8->encode({ status => $status });
        $headers->{Accept} = SNAPSHOT_MEDIA_TYPE;
        $headers->{'Content-Type'} = SNAPSHOT_MEDIA_TYPE;
        $headers->{'Content-Length'} = bytes::length($body);
        my $response = $self->_send(
            method  => 'PATCH',
            url     => $uri->for_snapshot($name),
            headers => $headers,
            body    => $body,
        );
        return $serializer->parse_snapshot(
            $response->body,
            $response->header('etag'),
        );
    }

    method _send (%args) {
        my $request = Azure::SDK::Core::Request->new(
            method  => $args{method},
            url     => $args{url},
            headers => $args{headers} // {},
            body    => $args{body},
        );
        return $core->send($request);
    }

    sub _condition_headers ($options) {
        croak 'App Configuration if_match and if_none_match are mutually exclusive'
            if defined $options->{if_match} && defined $options->{if_none_match};
        my %headers;
        $headers{'If-Match'} = _etag('if_match', $options->{if_match})
            if defined $options->{if_match};
        $headers{'If-None-Match'} = _etag('if_none_match', $options->{if_none_match})
            if defined $options->{if_none_match};
        return \%headers;
    }

    sub _etag ($name, $value) {
        croak "App Configuration $name must be a non-empty scalar without control characters"
            unless defined $value && !ref $value && length $value
            && $value !~ /[\x00-\x1f\x7f]/;
        return $value;
    }

    sub _reject_unknown_options ($options, @allowed) {
        my %allowed = map { $_ => 1 } @allowed;
        my @unknown = sort grep { !$allowed{$_} } keys %{$options};
        croak 'Unknown App Configuration operation option(s): ' . join(', ', @unknown)
            if @unknown;
    }
}

1;

__END__

=encoding utf8

=head1 NAME

Azure::SDK::AppConfiguration - Azure App Configuration data-plane client

=head1 SYNOPSIS

  my $client = Azure::SDK::AppConfiguration->new(
      connection_string => $ENV{CONFIGURATION_CONNECTIONSTRING},
  );
  my $setting = $client->set_configuration_setting('app:message', 'hello');

=head1 DESCRIPTION

Provides bounded configuration-setting CRUD and lazy listing through the shared
Core pipeline. Aspire's loopback emulator uses anonymous access; Azure HTTPS
requests are HMAC-signed on every retry. Synchronization tokens returned by the
service are retained and sent on later requests from the same client to provide
read-after-write consistency.

=head1 CONSTRUCTOR

=head2 new

    my $client = Azure::SDK::AppConfiguration->new(
            connection_string => $connection_string,
            options           => $client_options,
    );

C<connection_string> is required and may be connection-string text or an
L<Azure::SDK::AppConfiguration::ConnectionString>. Optional C<options> must be
an L<Azure::SDK::Core::ClientOptions>.

=head1 SETTING METHODS

=head2 set_configuration_setting

    my $setting = $client->set_configuration_setting($key, $value, %options);

Creates or replaces a setting and returns an
L<Azure::SDK::AppConfiguration::ConfigurationSetting>. Options are C<label>,
C<content_type>, C<tags>, C<if_match>, and C<if_none_match>. The two condition
options are mutually exclusive.

=head2 get_configuration_setting

    my $setting = $client->get_configuration_setting($key, %options);

Gets and returns one
L<Azure::SDK::AppConfiguration::ConfigurationSetting>. Options are C<label>,
C<if_none_match>, and C<if_exists>. Returns C<undef> for HTTP 304, and also for
HTTP 404 when C<if_exists> is true.

=head2 delete_configuration_setting

    my $setting = $client->delete_configuration_setting($key, %options);

Deletes one setting. Options are C<label>, C<if_match>, and C<if_exists>.
C<if_exists> makes HTTP 404 return C<undef>. A successful response with a body
returns the deleted L<Azure::SDK::AppConfiguration::ConfigurationSetting>; an
empty successful response returns C<undef>.

=head2 list_configuration_settings

    my $page = $client->list_configuration_settings(%options);

Returns one L<Azure::SDK::AppConfiguration::ConfigurationSettingPage>. Accepts
C<key_filter>, C<label_filter>, or an opaque C<continuation_token>. A
continuation token cannot be combined with filters.

=head2 list_configuration_settings_pager

    my $pager = $client->list_configuration_settings_pager(%options);

Returns a lazy L<Azure::SDK::Core::Pager> over configuration settings. Accepts
the same options as C<list_configuration_settings>. No request is sent until a
page or item is consumed.

=head2 list_all_configuration_settings

    my $settings = $client->list_all_configuration_settings(%options);

Consumes the settings pager and returns an array reference containing every
L<Azure::SDK::AppConfiguration::ConfigurationSetting>. Accepts the same
options as C<list_configuration_settings>.

=head1 LABEL METHODS

=head2 list_labels

    my $page = $client->list_labels(%options);

Returns one L<Azure::SDK::AppConfiguration::ConfigurationLabelPage>. Accepts a
C<name_filter> or an opaque C<continuation_token>, but not both.

=head2 list_labels_pager

    my $pager = $client->list_labels_pager(%options);

Returns a lazy L<Azure::SDK::Core::Pager> over labels. Accepts the same options
as C<list_labels>.

=head2 list_all_labels

    my $labels = $client->list_all_labels(%options);

Consumes the label pager and returns an array reference containing every
L<Azure::SDK::AppConfiguration::ConfigurationLabel>. Accepts the same options
as C<list_labels>.

=head1 SNAPSHOT METHODS

=head2 create_snapshot

    my $operation = $client->create_snapshot(
            $name,
            filters           => [{ key => 'app/*', label => 'production' }],
            composition_type  => 'key_label',
            retention_period  => 86_400,
            tags              => { release => '2026-08' },
    );

Starts snapshot creation and returns an
L<Azure::SDK::AppConfiguration::CreateSnapshotOperation>. C<filters> is
required and contains one to three
L<Azure::SDK::AppConfiguration::SnapshotFilter> objects or equivalent hash
references. C<composition_type> is C<key> by default or C<key_label>.
C<retention_period> is measured in seconds.

=head2 get_snapshot

    my $snapshot = $client->get_snapshot($name, %options);

Gets and returns one L<Azure::SDK::AppConfiguration::ConfigurationSnapshot>.
Options are C<if_none_match> and C<if_exists>. Returns C<undef> for HTTP 304,
and also for HTTP 404 when C<if_exists> is true.

=head2 archive_snapshot

    my $snapshot = $client->archive_snapshot($name, %options);

Archives a snapshot and returns its updated
L<Azure::SDK::AppConfiguration::ConfigurationSnapshot>. Accepts C<if_match> or
C<if_none_match>.

=head2 recover_snapshot

    my $snapshot = $client->recover_snapshot($name, %options);

Recovers an archived snapshot and returns its updated
L<Azure::SDK::AppConfiguration::ConfigurationSnapshot>. Accepts C<if_match> or
C<if_none_match>.

=head2 list_snapshots

    my $page = $client->list_snapshots(%options);

Returns one L<Azure::SDK::AppConfiguration::ConfigurationSnapshotPage>.
Accepts C<name_filter>, C<status>, or an opaque C<continuation_token>. C<status>
may be one status or an array reference containing one to five C<provisioning>,
C<ready>, C<archived>, or C<failed> values.

=head2 list_snapshots_pager

    my $pager = $client->list_snapshots_pager(%options);

Returns a lazy L<Azure::SDK::Core::Pager> over snapshots. Accepts the same
options as C<list_snapshots>.

=head2 list_all_snapshots

    my $snapshots = $client->list_all_snapshots(%options);

Consumes the snapshot pager and returns an array reference containing every
L<Azure::SDK::AppConfiguration::ConfigurationSnapshot>. Accepts the same
options as C<list_snapshots>.

=head2 list_snapshot_settings

    my $page = $client->list_snapshot_settings($name, %options);

Returns one L<Azure::SDK::AppConfiguration::ConfigurationSettingPage>
containing key-values captured by the named snapshot. Accepts an opaque
C<continuation_token>.

=head2 list_snapshot_settings_pager

    my $pager = $client->list_snapshot_settings_pager($name, %options);

Returns a lazy L<Azure::SDK::Core::Pager> over settings captured by the named
snapshot. Accepts an opaque C<continuation_token>.

=head2 list_all_snapshot_settings

    my $settings = $client->list_all_snapshot_settings($name, %options);

Consumes the snapshot-setting pager and returns all captured settings in an
array reference. Accepts an opaque C<continuation_token>.

=head1 ACCESSORS

=head2 connection

Returns the parsed L<Azure::SDK::AppConfiguration::ConnectionString>.

=head2 uri

Returns the client's L<Azure::SDK::AppConfiguration::Uri> builder.

=head2 serializer

Returns the client's L<Azure::SDK::AppConfiguration::Serializer>.

=head2 core

Returns the configured L<Azure::SDK::Core> client.

=head1 FILTERING SETTINGS WITHOUT LABELS

Pass the NUL sentinel C<"\0"> as C<label_filter> to select settings that have
no label. The client encodes the sentinel as the App Configuration REST filter
C<label=%00>.

    my $page = $client->list_configuration_settings(
            label_filter => "\0",
    );

=head1 ERRORS

Invalid arguments throw plain Perl exceptions. Non-success service responses
throw L<Azure::SDK::Core::Error>.

=head1 SEE ALSO

L<Azure::SDK::Core::ClientOptions>,
L<Azure::SDK::AppConfiguration::ConfigurationSetting>,
L<Azure::SDK::AppConfiguration::ConfigurationSnapshot>

=cut