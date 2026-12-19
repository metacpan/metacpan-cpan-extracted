package PETSGI::Binding::Meatloaf;

use strict;
use warnings;

use Dispatch::Fu qw(dispatch on);
use PETSGI::Request;
use Util::H2O::More qw(baptise);

sub new {
    my ($class, %args) = @_;
    my %self = (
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
        qw(target header base_path directory_load_address include_server_info);
}

sub request_from_cgi {
    my ($self, $cgi) = @_;

    my %query;
    my $names = $cgi->query_param_names;
    for my $name (@$names) {
        $query{$name} = $cgi->query_param($name);
    }

    my $uri = $ENV{REQUEST_URI} || '/';
    $uri =~ s/\?.*\z//;
    my $path = length($ENV{PATH_INFO} || '') ? $ENV{PATH_INFO} : $uri;

    return $self->normalize(
        method    => $cgi->method,
        query     => \%query,
        body      => ($cgi->method eq 'PUT' || $cgi->method eq 'POST') ? $cgi->body : '',
        path      => $path,
        client_id => $cgi->remote_addr || '',
        headers   => {
            host       => $ENV{HTTP_HOST} || $ENV{SERVER_NAME} || '',
            user_agent => $ENV{HTTP_USER_AGENT} || '',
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

    my ($operation, $resource, $start, $end, $fresh);

    if (defined $query->{op}) {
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
    elsif ($method eq 'GET') {
        $operation = 'RESOLVE';
        $resource = $path;
        $fresh = 1;
    }
    elsif ($method eq 'HEAD') {
        $operation = 'RESOLVE';
        $resource = $path;
        $fresh = 1;
    }
    elsif ($method eq 'PUT' || $method eq 'POST') {
        $resource = defined $query->{file} ? $query->{file} : $path;
        $operation = $query->{append} ? 'APPEND' : 'CREATE';
    }
    else {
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
    return {
        status       => $response->status,
        content_type => $response->content_type,
        headers      => \%headers,
        body         => $response->status == 200 ? $body : '',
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
