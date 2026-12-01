use v5.36;
use feature 'class';
no warnings 'experimental::class';

use Azure::SDK::Core;
use Azure::SDK::Core::ClientOptions;
use Azure::SDK::Core::Pager;
use Azure::SDK::Core::Request;
use Azure::SDK::Core::Credential::Sas;
use Azure::SDK::Storage::Queues::ConnectionString;
use Azure::SDK::Storage::Queues::Message;
use Azure::SDK::Storage::Queues::QueueProperties;
use Azure::SDK::Storage::Queues::Serializer;
use Azure::SDK::Storage::Queues::SharedKey;
use Azure::SDK::Storage::Queues::Uri;

class Azure::SDK::Storage::Queues {
    use Carp qw(croak);
    use Scalar::Util qw(blessed);
    use URI ();

    use constant API_VERSION => '2025-11-05';

    field $connection_string :param = undef;
    field $endpoint          :param = undef;
    field $credential        :param = undef;
    field $options           :param = undef;

    field $connection :reader = undef;
    field $uri        :reader = undef;
    field $serializer :reader = undef;
    field $core       :reader = undef;

    ADJUST {
        croak 'Queue connection_string cannot be combined with endpoint or credential'
            if defined $connection_string && (defined $endpoint || defined $credential);

        my $auth_credential;
        my @signers;
        if (defined $connection_string) {
            $connection = blessed($connection_string)
                && $connection_string->isa('Azure::SDK::Storage::Queues::ConnectionString')
                ? $connection_string
                : Azure::SDK::Storage::Queues::ConnectionString->parse($connection_string);
            $uri = Azure::SDK::Storage::Queues::Uri->from_connection_string($connection);
            $auth_credential = $connection->credential;
            push @signers, Azure::SDK::Storage::Queues::SharedKey->new(
                credential  => $auth_credential,
                api_version => API_VERSION,
            ) if $auth_credential->isa('Azure::SDK::Core::Credential::SharedKey');
        }
        else {
            croak 'Queue endpoint is required for SAS authentication'
                unless defined $endpoint && length $endpoint;
            my $sas_url = URI->new($endpoint);
            my $sas_token = $sas_url->query;
            croak 'Queue SAS URL cannot be combined with a credential'
                if defined $sas_token && defined $credential;
            if (defined $sas_token) {
                $sas_url->query(undef);
                $auth_credential = Azure::SDK::Core::Credential::Sas->new(token => $sas_token);
                $endpoint = $sas_url->as_string;
            }
            else {
                croak 'Queue endpoint requires a SAS credential'
                    unless blessed($credential)
                        && $credential->isa('Azure::SDK::Core::Credential::Sas');
                $auth_credential = $credential;
            }
            $uri = Azure::SDK::Storage::Queues::Uri->new(endpoint => $endpoint);
        }
        $auth_credential = $auth_credential->bound_to($uri->endpoint)
            if $auth_credential->isa('Azure::SDK::Core::Credential::Sas');
        $serializer = Azure::SDK::Storage::Queues::Serializer->new;

        my $base = $options // Azure::SDK::Core::ClientOptions->new;
        croak 'Azure::SDK::Storage::Queues options must be ClientOptions'
            unless blessed($base) && $base->isa('Azure::SDK::Core::ClientOptions');

        my $client_options = Azure::SDK::Core::ClientOptions->new(
            api_version         => API_VERSION,
            diagnostics_enabled => $base->diagnostics_enabled,
            user_agent          => $base->user_agent,
            max_retries         => $base->max_retries,
            base_delay          => $base->base_delay,
            default_headers     => {
                'x-ms-version' => API_VERSION,
                $base->default_headers->%*,
            },
            transport           => $base->transport,
            credential          => $auth_credential,
            logger              => $base->logger,
            max_response_bytes  => $base->max_response_bytes,
            per_call_policies   => $base->per_call_policies,
            per_try_policies    => [ $base->per_try_policies->@*, @signers ],
        );

        $core = Azure::SDK::Core->new(
            endpoint => $uri->endpoint,
            options  => $client_options,
        );
    }

    method create_queue ($queue, %options) {
        _reject_unknown_options(\%options, qw(if_not_exists metadata));
        my $headers = _metadata_headers($options{metadata});

        my $response = eval {
            $self->_send(
                method  => 'PUT',
                target  => $uri->for_queue($queue),
                headers => $headers,
            );
        };
        my $error = $@;
        if ($error) {
            return undef
                if $options{if_not_exists}
                && blessed($error)
                && $error->isa('Azure::SDK::Core::Error')
                && ($error->code // '') eq 'QueueAlreadyExists';
            die $error;
        }

        return $response;
    }

    method delete_queue ($queue, %options) {
        _reject_unknown_options(\%options, 'if_exists');
        return $self->_send(
            method       => 'DELETE',
            target       => $uri->for_queue($queue),
            ignored_code => $options{if_exists} ? 'QueueNotFound' : undef,
        );
    }

    method get_queue_properties ($queue) {
        my $response = $self->_send(
            method => 'GET',
            target => $uri->for_queue($queue, { comp => 'metadata' }),
        );

        my $headers = $response->headers;
        my %metadata = map {
            substr($_, length 'x-ms-meta-') => $headers->{$_}
        } grep { index($_, 'x-ms-meta-') == 0 } keys %{$headers};

        return Azure::SDK::Storage::Queues::QueueProperties->new(
            approximate_message_count => $response->header('x-ms-approximate-messages-count'),
            metadata                  => \%metadata,
        );
    }

    method set_queue_metadata ($queue, $metadata) {
        return $self->_send(
            method  => 'PUT',
            target  => $uri->for_queue($queue, { comp => 'metadata' }),
            headers => _metadata_headers($metadata),
        );
    }

    method list_queues (%options) {
        _reject_unknown_options(
            \%options,
            qw(include_metadata marker max_results prefix),
        );

        my %query = (comp => 'list');
        $query{marker} = $options{marker} if defined $options{marker};
        $query{prefix} = $options{prefix} if defined $options{prefix};
        $query{include} = 'metadata' if $options{include_metadata};
        if (defined $options{max_results}) {
            _integer_between(
                'list_queues max_results',
                $options{max_results},
                1,
                5000,
            );
            $query{maxresults} = $options{max_results};
        }

        my $response = $self->_send(
            method => 'GET',
            target => $uri->for_service(\%query),
        );
        return $serializer->parse_queue_list($response->body);
    }

    method list_queues_pager (%options) {
        _reject_unknown_options(
            \%options,
            qw(include_metadata marker max_results prefix),
        );

        my $continuation_token = delete $options{marker};
        return Azure::SDK::Core::Pager->new(
            continuation_token => $continuation_token,
            fetch_page => sub ($token) {
                my %page_options = %options;
                $page_options{marker} = $token if defined $token;
                return $self->list_queues(%page_options);
            },
        );
    }

    method list_all_queues (%options) {
        my $pager = $self->list_queues_pager(%options);
        my @items;
        while (defined(my $item = $pager->next_item)) {
            push @items, $item;
        }
        return \@items;
    }

    method send_message ($queue, $message_text, %options) {
        _reject_unknown_options(\%options, qw(message_ttl visibility_timeout));

        my %query;
        if (defined $options{visibility_timeout}) {
            _integer_between(
                'send_message visibility_timeout',
                $options{visibility_timeout},
                0,
                604800,
            );
            $query{visibilitytimeout} = $options{visibility_timeout};
        }
        if (defined $options{message_ttl}) {
            croak 'send_message message_ttl must be -1 or a positive integer'
                unless $options{message_ttl} eq '-1'
                || ($options{message_ttl} =~ /\A[0-9]+\z/ && $options{message_ttl} > 0);
            $query{messagettl} = $options{message_ttl};
        }
        if (defined $options{visibility_timeout}
            && defined $options{message_ttl}
            && $options{message_ttl} != -1
            && $options{visibility_timeout} >= $options{message_ttl}) {
            croak 'send_message visibility_timeout must be less than message_ttl';
        }

        my $body = $serializer->serialize_message($message_text);
        my $response = $self->_send(
            method  => 'POST',
            target  => $uri->for_messages($queue, \%query),
            headers => {
                'Content-Length' => length($body),
                'Content-Type'   => 'application/xml; charset=utf-8',
            },
            body => $body,
        );
        my $messages = $serializer->parse_messages($response->body);
        croak 'Queue send response did not contain a message receipt'
            unless @{$messages};
        return $messages->[0];
    }

    method receive_messages ($queue, %options) {
        _reject_unknown_options(\%options, qw(max_messages visibility_timeout));

        my %query;
        if (defined $options{max_messages}) {
            _integer_between(
                'receive_messages max_messages',
                $options{max_messages},
                1,
                32,
            );
            $query{numofmessages} = $options{max_messages};
        }
        if (defined $options{visibility_timeout}) {
            _integer_between(
                'receive_messages visibility_timeout',
                $options{visibility_timeout},
                1,
                604800,
            );
            $query{visibilitytimeout} = $options{visibility_timeout};
        }

        my $response = $self->_send(
            method => 'GET',
            target => $uri->for_messages($queue, \%query),
        );
        return $serializer->parse_messages($response->body);
    }

    method peek_messages ($queue, %options) {
        _reject_unknown_options(\%options, 'max_messages');

        my %query = (peekonly => 'true');
        if (defined $options{max_messages}) {
            _integer_between(
                'peek_messages max_messages',
                $options{max_messages},
                1,
                32,
            );
            $query{numofmessages} = $options{max_messages};
        }

        my $response = $self->_send(
            method => 'GET',
            target => $uri->for_messages($queue, \%query),
        );
        return $serializer->parse_messages($response->body);
    }

    method update_message ($queue, $message_id, $pop_receipt, %options) {
        _reject_unknown_options(\%options, qw(message_text visibility_timeout));
        croak 'update_message requires a pop_receipt'
            unless defined $pop_receipt && !ref $pop_receipt && length $pop_receipt;
        croak 'update_message requires visibility_timeout'
            unless defined $options{visibility_timeout};
        _integer_between(
            'update_message visibility_timeout',
            $options{visibility_timeout},
            0,
            604800,
        );

        my ($body, %headers);
        if (exists $options{message_text}) {
            $body = $serializer->serialize_message($options{message_text});
            %headers = (
                'Content-Length' => length($body),
                'Content-Type'   => 'application/xml; charset=utf-8',
            );
        }

        my $response = $self->_send(
            method => 'PUT',
            target => $uri->for_message(
                $queue,
                $message_id,
                {
                    popreceipt       => $pop_receipt,
                    visibilitytimeout => $options{visibility_timeout},
                },
            ),
            headers => \%headers,
            body    => $body,
        );

        return Azure::SDK::Storage::Queues::Message->new(
            message_id        => $message_id,
            message_text      => $options{message_text},
            pop_receipt       => $response->header('x-ms-popreceipt'),
            time_next_visible => $response->header('x-ms-time-next-visible'),
        );
    }

    method delete_message ($queue, $message_id, $pop_receipt) {
        croak 'delete_message requires a pop_receipt'
            unless defined $pop_receipt && !ref $pop_receipt && length $pop_receipt;
        return $self->_send(
            method => 'DELETE',
            target => $uri->for_message(
                $queue,
                $message_id,
                { popreceipt => $pop_receipt },
            ),
        );
    }

    method clear_messages ($queue) {
        return $self->_send(
            method => 'DELETE',
            target => $uri->for_messages($queue),
        );
    }

    method _send (%args) {
        my $request = Azure::SDK::Core::Request->new(
            method  => $args{method},
            url     => $args{target}{url},
            headers => $args{headers} // {},
            body    => $args{body},
        );

        my $response = eval { $core->send($request) };
        my $error = $@;
        if ($error) {
            return undef
                if defined $args{ignored_code}
                && blessed($error)
                && $error->isa('Azure::SDK::Core::Error')
                && ($error->code // '') eq $args{ignored_code};
            die $error;
        }
        return $response;
    }

    sub _metadata_headers ($metadata) {
        return {} unless defined $metadata;
        croak 'Queue metadata must be a hash reference'
            unless ref $metadata eq 'HASH';

        my %headers;
        for my $name (keys %{$metadata}) {
            croak 'Queue metadata name must be an ASCII identifier'
                unless $name =~ /\A[A-Za-z_][A-Za-z0-9_]*\z/;
            my $normalized_name = lc $name;
            croak "Queue metadata repeats '$normalized_name'"
                if exists $headers{"x-ms-meta-$normalized_name"};
            my $value = $metadata->{$name};
            croak "Queue metadata value for '$name' must be a scalar"
                if !defined $value || ref $value;
            croak "Queue metadata value for '$name' must not contain control characters"
                if $value =~ /[\x00-\x1f\x7f]/;
            $headers{"x-ms-meta-$normalized_name"} = "$value";
        }
        return \%headers;
    }

    sub _integer_between ( $label, $value, $minimum, $maximum ) {
        croak "$label must be between $minimum and $maximum"
            unless defined $value
            && !ref $value
            && $value =~ /\A[0-9]+\z/
            && $value >= $minimum
            && $value <= $maximum;
        return 0 + $value;
    }

    sub _reject_unknown_options ( $options, @allowed ) {
        my %allowed = map { $_ => 1 } @allowed;
        my @unknown = sort grep { !$allowed{$_} } keys %{$options};
        croak 'Unknown Queue operation option(s): ' . join(', ', @unknown)
            if @unknown;
    }
}

1;

__END__

=encoding utf8

=head1 NAME

Azure::SDK::Storage::Queues - Azure Queue Storage client

=head1 SYNOPSIS

  my $client = Azure::SDK::Storage::Queues->new(
      connection_string => $ENV{QUEUES_CONNECTIONSTRING},
  );

  $client->create_queue('jobs', if_not_exists => 1);
  my $sent = $client->send_message('jobs', 'work item');
  my $messages = $client->receive_messages('jobs', visibility_timeout => 30);

=head1 DESCRIPTION

Provides Queue lifecycle, property and metadata access, lazy listing, and
message send/peek/receive/update/delete/clear operations through
L<Azure::SDK::Core>. Shared Key signing or precomputed SAS application runs
on every pipeline try. Message
delivery is at least once; callers must tolerate a message becoming visible
again and must delete with the latest pop receipt.

=head1 CONSTRUCTOR

Accepts C<connection_string> containing C<AccountKey> or
C<SharedAccessSignature>, or C<endpoint> with a
L<Azure::SDK::Core::Credential::Sas>. A SAS-bearing service C<endpoint> is also
accepted. Do not combine these inputs. Optional C<options> must be an
L<Azure::SDK::Core::ClientOptions>.

=head1 PAGING

C<list_queues> returns one L<Azure::SDK::Storage::Queues::QueuePage>.
C<list_queues_pager> returns a lazy L<Azure::SDK::Core::Pager>. C<max_results>
controls each service request, not the total traversal size.

=head1 CONDITIONAL DELETION

C<delete_queue($queue, if_exists =E<gt> 1)> returns C<undef> when the service
reports C<QueueNotFound>. A successful deletion still returns a response with
status C<204>; the option does not discard successful responses. Azure queue
deletion is asynchronous, so acceptance does not mean the name is immediately
available for reuse.

=head1 SEE ALSO

L<Azure::SDK::Storage::Queues::Message>,
L<Azure::SDK::Storage::Queues::QueueProperties>,
L<Azure::SDK::Storage::Queues::ConnectionString>, L<Azure::SDK::Core>

=cut