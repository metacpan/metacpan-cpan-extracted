package PETSGI::Binding::Meatloaf;

use strict;
use warnings;

use Dispatch::Fu qw(dispatch on);
use PETSGI::Request;
use PETSGI::HTTPRange qw(byte_range);
use Util::H2O::More qw(baptise);

sub new {
    my ($class, %args) = @_;
    my %self = (
        entrypoint             => $args{entrypoint},
        directory_prefix       => $args{directory_prefix},
        max_body               => $args{max_body},
        target                 => $args{target} || 'c64',
        header                 => substr($args{header} || 'PETSGI ARCHIVE', 0, 16),
        base_path              => defined $args{base_path} ? $args{base_path} : '',
        directory_load_address => defined $args{directory_load_address}
            ? 0 + $args{directory_load_address}
            : 0x0401,
        include_server_info    => exists $args{include_server_info}
            ? ($args{include_server_info} ? 1 : 0)
            : 1,
    );
    return baptise \%self, $class,
        qw(target header base_path directory_load_address include_server_info entrypoint directory_prefix max_body);
}

sub request_from_cgi {
    my ($self, $cgi) = @_;

    my %query;
    my $names = $cgi->query_param_names;
    my $duplicate = 0;
    for my $name (@$names) {
        my $values = $cgi->query_param_array($name);
        $duplicate = 1 if @$values != 1;
        $query{$name} = $values->[0];
    }

    my $uri = $ENV{REQUEST_URI} || '/';
    $uri =~ s/\?.*\z//;
    my $path = length($ENV{PATH_INFO} || '') ? $ENV{PATH_INFO} : $uri;

    my $body = '';
    my $bad_body = 0;
    my $too_large = 0;
    if ($cgi->method =~ /\A(?:POST|PUT)\z/) {
        my $length = $cgi->content_length;
        $length = 0 unless defined $length && length $length;
        if ($length !~ /\A[0-9]+\z/) {
            $bad_body = 1;
        } elsif (defined $self->max_body && $length > $self->max_body) {
            $too_large = 1;
            # mod_cgid can close the connection before sending the 413
            # if the CGI leaves a small request body unread. Drain only
            # a fixed, small amount on this rejection path; never pass
            # these bytes to the application or read an unbounded body.
            if ($length <= 4096) {
                $cgi->set_request_body_limit(4096);
                $cgi->body;
            }
        } else {
            $body = $cgi->body;
            $bad_body = length($body) != $length;
        }
    }

    return $self->normalize(
        method    => $cgi->method,
        duplicate_query => $duplicate,
        bad_body => $bad_body,
        too_large => $too_large,
        query     => \%query,
        body      => $body,
        path      => $path,
        client_id => $cgi->remote_addr || '',
        headers   => {
            host           => $ENV{HTTP_HOST} || $ENV{SERVER_NAME} || '',
            user_agent     => $ENV{HTTP_USER_AGENT} || '',
            content_type   => $ENV{CONTENT_TYPE} || '',
            content_length => $ENV{CONTENT_LENGTH} || '',
            accept         => $ENV{HTTP_ACCEPT} || '',
            range          => $ENV{HTTP_RANGE} || '',
            if_range       => $ENV{HTTP_IF_RANGE} || '',
        },
        environment => { %ENV },
    );
}

sub normalize {
    my ($self, %args) = @_;

    my $method = uc($args{method} || 'GET');
    my $query = $args{query} || {};
    my $path = _decode_path(defined $args{path} ? $args{path} : '/');

    if (length $self->base_path && index($path, $self->base_path) == 0) {
        $path = substr($path, length $self->base_path);
    }
    $path =~ s{\A/+}{};
    $path =~ s{/+\z}{} unless $path eq '';

    # The opt-in executable root and an explicit directory namespace
    # disambiguate a direct program LOAD from mounting a virtual disk.
    my $disk = 0;
    my $prefix = $self->directory_prefix;
    if (defined $prefix && $path =~ s{\A\Q$prefix\E(?:/|\z)}{}i) {
        $disk = 1;
    }
    my ($operation, $resource, $start, $end, $fresh);

    if ($method !~ /\A(?:GET|HEAD|POST|PUT)\z/) {
        $operation = 'METHOD_NOT_ALLOWED';
    }
    elsif ($args{too_large} || (defined $self->max_body && length($args{body} // '') > $self->max_body)) {
        $operation = 'PAYLOAD_TOO_LARGE';
    }
    elsif ($args{duplicate_query} || $args{bad_body}) {
        $operation = 'BAD_REQUEST';
    }
    elsif (defined $query->{op}) {
        my %operation_for = (
            directory => 'DIRECTORY',
            stat      => 'STAT',
            read      => 'READ',
            resolve   => 'RESOLVE',
            create    => 'CREATE',
            append    => 'APPEND',
            update    => 'UPDATE',
        );
        $operation = $operation_for{lc $query->{op}} || 'BAD_REQUEST';
        $resource = defined $query->{file} ? $query->{file} : $query->{f};
        $path = $query->{path} if defined $query->{path};
        $start = _unsigned($query->{s}, 0);
        $end = _unsigned($query->{e}, undef);
        $fresh = $operation =~ /\A(?:READ|RESOLVE|STAT)\z/ ? 1 : 0;
    }
    elsif ($method eq 'GET' || $method eq 'HEAD') {
        $operation = $disk && !length($path) ? 'DIRECTORY' : 'RESOLVE';
        $resource = !length($path) && !$disk && defined $self->entrypoint
            ? $self->entrypoint : $path;
        $fresh = 1;
    }
    elsif ($method eq 'PUT' || $method eq 'POST') {
        $resource = defined $query->{file} ? $query->{file} : $path;
        $operation = $query->{append} ? 'APPEND' : 'CREATE';
    }
    else {
        $operation = 'METHOD_NOT_ALLOWED';
    }

    # Explicit query operations must not override the HTTP method's
    # read/write semantics. In particular, HEAD preflights must never mutate.
    if ($operation =~ /\A(?:CREATE|APPEND|UPDATE)\z/ &&
        $method !~ /\A(?:POST|PUT)\z/) {
        $operation = 'METHOD_NOT_ALLOWED';
    }
    elsif ($operation =~ /\A(?:DIRECTORY|STAT|READ|RESOLVE)\z/ &&
           $method !~ /\A(?:GET|HEAD)\z/) {
        $operation = 'METHOD_NOT_ALLOWED';
    }

    return PETSGI::Request->new(
        method      => $method,
        operation   => $operation,
        resource    => $resource,
        path        => length($path) ? $path : '/',
        page        => _unsigned($query->{p}, 0),
        start       => defined $start ? $start : 0,
        end         => $end,
        body        => defined $args{body} ? $args{body} : '',
        query       => $query,
        headers     => $args{headers} || {},
        client_id   => $args{client_id} || '',
        binding     => 'meatloaf',
        target      => $self->target,
        fresh       => $fresh ? 1 : 0,
        environment => $args{environment} || {},
    );
}

sub _unsigned {
    my ($value, $default) = @_;
    return $default unless defined $value && $value =~ /\A\d+\z/;
    return 0 + $value;
}

sub _decode_path {
    my ($path) = @_;
    $path =~ s/%([0-9A-Fa-f]{2})/chr hex $1/ge;
    return $path;
}

sub encode_response {
    my ($self, $response, $request) = @_;

    my $body = dispatch {
        my $res = shift;
        return $res->kind;
    } $response,
      on directory => sub { return $self->_directory_prg(shift, $request) },
      on stat      => sub { return '' },
      on bytes     => sub { return shift->body },
      on empty     => sub { return '' };

    my %headers = %{ $response->headers };
    if ($response->kind eq 'directory') {
        $headers{'Content-Disposition'} = 'attachment; filename="index.prg"';
        $headers{'Meatloaf-Debug'} = $request->path;
    }
    elsif (defined $response->filename && length $response->filename) {
        $headers{'Content-Disposition'} = 'attachment; filename="' . $response->filename . '"';
    }
    if ($response->kind eq 'stat') {
        $headers{'X-PETSGI-Size'} = defined $response->size ? $response->size : 0;
    }

    if ($request->method eq 'HEAD' && $response->status == 200) {
        my $size = $response->kind eq 'stat' ? $response->size : length($body);
        $headers{'Content-Length'} = $size;
        $headers{'X-PETSGI-Size'} = $size if $response->kind ne 'directory';
    }
    my $status=$response->status;
    if ($status==200 && $response->kind ne 'stat' && $response->kind ne 'empty'
        && $request->method =~ /\A(?:GET|HEAD)\z/
        && !exists($request->query->{op})) {
        ($status,$body)=byte_range($request->method,$request->headers->{range},
            $request->headers->{if_range},$body,\%headers);
    }
    return {
        status       => $status,
        content_type => $response->content_type,
        headers      => \%headers,
        body         => $status == 200 || $status == 206 ? $body : '',
    };
}

sub _directory_prg {
    my ($self, $response, $request) = @_;

    my $title = $response->metadata->{title} || $self->header;
    $title = substr($title, 0, 16);

    my $body = pack('v', $self->directory_load_address);
    $body .= _directory_line(0, chr(0x12) . qq{"$title" 08 2A});

    if ($self->include_server_info) {
        my $host = $request->headers->{host} || '';
        $body .= _directory_line(0, sprintf '"%-19s" NFO', '[URL]');
        $body .= _directory_line(0, sprintf '"%-19s" NFO', substr($host, 0, 19));
        if (defined $request->path && $request->path ne '/' && length $request->path) {
            $body .= _directory_line(0, sprintf '"%-19s" NFO', '[PATH]');
            $body .= _directory_line(0, sprintf '"%-19s" NFO', substr($request->path, 0, 19));
        }
        $body .= _directory_line(0, '"-------------------" NFO');
    }

    for my $entry (@{ $response->entries }) {
        my $blocks = $entry->blocks(256);
        my $spacing = $blocks > 99 ? 1 : $blocks > 9 ? 2 : 3;
        my $quoted = '"' . $entry->name . '"';
        my $line = sprintf '%s%-18s %s', ' ' x $spacing, $quoted, $entry->type;
        $body .= _directory_line($blocks, $line);
    }

    $body .= _directory_line(65535, 'BLOCKS FREE');
    return $body . "\0\0";
}

sub _directory_line {
    my ($blocks, $text) = @_;
    return pack('v', 0x0101) . pack('v', $blocks) . uc($text) . "\0";
}

1;
