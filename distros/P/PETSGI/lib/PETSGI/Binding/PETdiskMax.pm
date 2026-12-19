package PETSGI::Binding::PETdiskMax;

use strict;
use warnings;

use Dispatch::Fu qw(dispatch on);
use MIME::Base64 qw(decode_base64);
use PETSGI::Request;
use Util::H2O::More qw(baptise);

sub new {
    my ($class, %args) = @_;
    my %self = (
        page_size => defined $args{page_size} ? 0 + $args{page_size} : 512,
    );
    return baptise \%self, $class, qw(page_size);
}

sub request_from_cgi {
    my ($self, $cgi) = @_;

    my %query;
    my $names = $cgi->query_param_names;
    for my $name (@$names) {
        $query{$name} = $cgi->query_param($name);
    }

    my $method = $cgi->method;
    my $body = $method eq 'PUT' ? $cgi->body : '';

    return $self->normalize(
        method    => $method,
        query     => \%query,
        body      => $body,
        client_id => $cgi->remote_addr || '',
        headers   => {
            host       => $ENV{HTTP_HOST} || '',
            user_agent => $ENV{HTTP_USER_AGENT} || '',
        },
        environment => { %ENV },
    );
}

sub normalize {
    my ($self, %args) = @_;

    my $method = uc($args{method} || 'GET');
    my $query = $args{query} || {};
    my $body = defined $args{body} ? $args{body} : '';

    $body = decode_base64($body)
        if $method eq 'PUT' && $query->{b64};

    my ($operation, $resource, $path, $page, $start, $end, $fresh);
    $path = defined $query->{path} ? $query->{path} : '/';

    if (defined $query->{op}) {
        my %operation_for = (
            directory => 'DIRECTORY',
            stat      => 'STAT',
            read      => 'READ',
            create    => 'CREATE',
            append    => 'APPEND',
            update    => 'UPDATE',
        );
        $operation = $operation_for{lc $query->{op}} || 'BAD_REQUEST';
        if (($operation =~ /\A(?:CREATE|APPEND|UPDATE)\z/ && $method ne 'PUT') ||
            ($operation =~ /\A(?:DIRECTORY|STAT|READ)\z/ && $method !~ /\A(?:GET|HEAD)\z/)) {
            $operation = 'METHOD_NOT_ALLOWED';
        }
        $resource = defined $query->{file} ? $query->{file} : $query->{f};
        $fresh = $operation eq 'STAT' ? 1 : 0;
        $start = _unsigned($query->{s}, 0);
        $end = _unsigned($query->{e}, undef);
    }
    elsif ($method eq 'GET') {
        if (defined $query->{d} && $query->{d} eq '1') {
            $operation = 'DIRECTORY';
            $page = _unsigned($query->{p}, 0);
        }
        elsif (defined $query->{file} && defined $query->{l} && $query->{l} eq '1') {
            $operation = 'STAT';
            $resource = $query->{file};
            $fresh = 1;
        }
        elsif (defined $query->{file}) {
            $operation = 'READ';
            $resource = $query->{file};
            $start = _unsigned($query->{s}, 0);
            $end = _unsigned($query->{e}, undef);
            $fresh = 0;
        }
        else {
            $operation = 'BAD_REQUEST';
        }
    }
    elsif ($method eq 'PUT') {
        $resource = $query->{f};
        if (!defined $resource || !length $resource) {
            $operation = 'BAD_REQUEST';
        }
        elsif (defined $query->{u} && $query->{u} eq '1') {
            $operation = 'UPDATE';
            $start = _unsigned($query->{s}, 0);
            $end = _unsigned($query->{e}, undef);
        }
        elsif (defined $query->{n} && $query->{n} eq '1') {
            $operation = 'CREATE';
        }
        else {
            $operation = 'APPEND';
        }
    }
    else {
        $operation = 'METHOD_NOT_ALLOWED';
    }

    return PETSGI::Request->new(
        method      => $method,
        operation   => $operation,
        resource    => $resource,
        path        => $path,
        page        => defined $page ? $page : 0,
        start       => defined $start ? $start : 0,
        end         => $end,
        body        => $body,
        query       => $query,
        headers     => $args{headers} || {},
        client_id   => $args{client_id} || '',
        binding     => 'petdisk-max',
        target      => 'pet40',
        fresh       => $fresh ? 1 : 0,
        environment => $args{environment} || {},
    );
}

sub _unsigned {
    my ($value, $default) = @_;
    return $default unless defined $value && $value =~ /\A\d+\z/;
    return 0 + $value;
}

sub encode_response {
    my ($self, $response, $request) = @_;

    my $body = dispatch {
        my $res = shift;
        return $res->kind;
    } $response,
      on directory => sub {
          my $dir=shift;
          # The original non-paged directory request returns the whole list.
          if (($request->query->{d}//'') eq '1' && !exists $request->query->{p}) {
              return join('',map {uc($_->name)."\n"} @{$dir->entries})."\n";
          }
          return $self->_directory_page($dir, $request->page);
      },
      on stat      => sub { return (shift->size || 0) . "\r\n" },
      on bytes     => sub { return shift->body },
      on empty     => sub { return '' };

    return {
        status       => $response->status,
        content_type => $response->content_type,
        headers      => { %{ $response->headers } },
        body         => $response->status == 200 ? $body : '',
    };
}

sub _directory_page {
    my ($self, $response, $wanted_page) = @_;

    my @pages = ('');
    for my $entry (@{ $response->entries }) {
        my $line = uc($entry->name) . "\n";
        if (length($pages[-1]) + length($line) >= $self->page_size) {
            $pages[-1] .= "\n";
            push @pages, '';
        }
        $pages[-1] .= $line;
    }
    $pages[-1] .= "\n";

    return "\n" if $wanted_page > $#pages;
    return $pages[$wanted_page];
}

1;
