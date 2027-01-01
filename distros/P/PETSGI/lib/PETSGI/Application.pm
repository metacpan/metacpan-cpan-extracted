package PETSGI::Application;

use strict;
use warnings;

use Dispatch::Fu qw(dispatch on);
use PETSGI::Context;
use PETSGI::Directory::Entry;
use PETSGI::Resource;
use PETSGI::Response;
use PETSGI::Target::PET40;
use Util::H2O::More qw(baptise);

sub new {
    my ($class, %args) = @_;

    my %self = (
        resources        => {},
        model            => $args{model},
        fallback         => $args{fallback},
        materializer     => $args{materializer},
        target           => $args{target} || PETSGI::Target::PET40->new,
        session_store    => $args{session_store},
        session_resolver => $args{session_resolver},
    );

    return baptise \%self, $class, qw(
        resources fallback materializer target session_store session_resolver model
    );
}

sub resource {
    my ($self, %args) = @_;
    my $resource = PETSGI::Resource->new(%args);
    $self->resources->{$resource->name} = $resource;
    return $resource;
}

sub view {
    my ($self, %args) = @_;
    my $render = delete $args{render};
    die "view render callback required\n" unless ref($render) eq 'CODE';

    $args{type} ||= 'PRG';
    $args{role} ||= 'VIEW';
    $args{read} = sub {
        my ($request, $application, $resource) = @_;
        my $context = $application->_context($request, $resource);
        return $context->compile_view($render->($context));
    };

    return $self->resource(%args);
}

sub action {
    my ($self, %args) = @_;
    my $write = delete $args{write};
    die "action write callback required\n" unless ref($write) eq 'CODE';

    $args{type} ||= 'SEQ';
    $args{role} ||= 'ACTION';
    $args{read} ||= sub { return '' };
    $args{write} = sub {
        my ($request, $application, $resource) = @_;
        my $context = $application->_context($request, $resource);
        return $write->($context, $request->body, $request->operation);
    };

    return $self->resource(%args);
}

sub call {
    my ($self, $request) = @_;

    return dispatch {
        my $req = shift;
        return $req->operation;
    } $request,
      on DIRECTORY          => sub { return $self->_directory(shift) },
      on STAT               => sub { return $self->_stat(shift) },
      on READ               => sub { return $self->_read(shift) },
      on RESOLVE            => sub { return $self->_resolve(shift) },
      on CREATE             => sub { return $self->_write(shift) },
      on APPEND             => sub { return $self->_write(shift) },
      on UPDATE             => sub { return $self->_write(shift) },
      on PAYLOAD_TOO_LARGE  => sub { return PETSGI::Response->error(413) },
      on BAD_REQUEST        => sub { return PETSGI::Response->error(400) },
      on METHOD_NOT_ALLOWED => sub { return PETSGI::Response->error(405) };
}

sub handle {
    my ($self, @args) = @_;
    return $self->call(@args);
}

sub _canonical {
    my ($self, $name) = @_;
    return '' unless defined $name;
    $name =~ s{\A/+}{};
    $name =~ s{/+\z}{};
    return uc $name;
}

sub _lookup {
    my ($self, $request) = @_;
    my $name = defined $request->resource && length $request->resource
        ? $request->resource
        : $request->path;
    return $self->resources->{ $self->_canonical($name) };
}

sub _context {
    my ($self, $request, $resource) = @_;
    my $token;
    if (ref($self->session_resolver) eq 'CODE') {
        $token = $self->session_resolver->($request, $self, $resource);
    }

    return PETSGI::Context->new(
        request       => $request,
        application   => $self,
        resource      => $resource,
        target        => $self->target,
        session_store => $self->session_store,
        session_token => $token,
    );
}

sub _directory {
    my ($self, $request) = @_;
    my @entries;

    my $path = defined $request->path ? $request->path : '/';
    if ($path eq '/' || $path eq '') {
        for my $resource (sort { $a->name cmp $b->name } values %{ $self->resources }) {
            next unless $resource->listed;
            push @entries, PETSGI::Directory::Entry->new(
                name => $resource->name,
                path => $resource->name,
                type => $resource->type,
                size => 0,
            );
        }
    }

    my $fallback_response;
    if ($self->fallback) {
        $fallback_response = $self->fallback->call($request);
        if ($fallback_response->status == 200 && $fallback_response->kind eq 'directory') {
            push @entries, @{ $fallback_response->entries };
        }
    }

    if (!@entries && $fallback_response && $fallback_response->status != 200) {
        return $fallback_response;
    }

    my %seen;
    @entries = grep { !$seen{uc($_->name)}++ }
        sort { uc($a->name) cmp uc($b->name) } @entries;

    return PETSGI::Response->directory(\@entries,
        metadata => { path => $path, title => 'PETSGI' },
    );
}

sub _resource_bytes {
    my ($self, $resource, $request) = @_;
    my $provider = $resource->read;
    return unless ref($provider) eq 'CODE';

    my $create = sub {
        my $bytes = $provider->($request, $self, $resource);
        return defined $bytes ? $bytes : '';
    };

    return $create->() unless $self->materializer;

    my $key = join "\0",
        ($request->binding || '-'),
        ($request->client_id || '-'),
        ($request->target || '-'),
        ($request->environment->{SCRIPT_NAME} || '-'),
        $resource->name;

    return $self->materializer->get_or_create(
        key     => $key,
        refresh => $request->binding eq 'meatloaf' && !exists($request->query->{op}) ?
            ($request->method eq 'GET' && !length($request->headers->{range}//'')) : $request->fresh,
        create  => $create,
    );
}

sub _stat {
    my ($self, $request) = @_;
    my $resource = $self->_lookup($request);
    if (!$resource) {
        return $self->fallback
            ? $self->fallback->call($request)
            : PETSGI::Response->error(404);
    }

    my $bytes = $self->_resource_bytes($resource, $request);
    return PETSGI::Response->error(405) unless defined $bytes;
    return PETSGI::Response->stat(length $bytes, filename => $resource->name);
}

sub _read {
    my ($self, $request) = @_;
    my $resource = $self->_lookup($request);
    if (!$resource) {
        return $self->fallback
            ? $self->fallback->call($request)
            : PETSGI::Response->error(404);
    }

    my $bytes = $self->_resource_bytes($resource, $request);
    return PETSGI::Response->error(405) unless defined $bytes;

    my $start = $request->start || 0;
    if (defined $request->end && $request->end > 0) {
        my $length = $request->end - $start;
        return PETSGI::Response->error(400) if $length < 0;
        $bytes = substr($bytes, $start, $length);
    }
    elsif ($start) {
        $bytes = substr($bytes, $start);
    }

    return PETSGI::Response->bytes($bytes,
        filename => $resource->name,
    );
}

sub _resolve {
    my ($self, $request) = @_;
    my $resource = $self->_lookup($request);
    if ($resource) {
        return $self->_read($request->clone_with(
            operation => 'READ',
            resource  => $resource->name,
        ));
    }

    return PETSGI::Response->error(404) unless $self->fallback;

    my $response = $self->fallback->call($request);
    if ($response->status == 200 && $response->kind eq 'directory') {
        return $self->_directory($request->clone_with(
            operation => 'DIRECTORY',
            path      => $request->path,
        ));
    }
    return $response;
}

sub _write {
    my ($self, $request) = @_;
    my $resource = $self->_lookup($request);
    if (!$resource) {
        return $self->fallback
            ? $self->fallback->call($request)
            : PETSGI::Response->error(404);
    }

    my $writer = $resource->write;
    return PETSGI::Response->error(405) unless ref($writer) eq 'CODE';
    $writer->($request, $self, $resource);
    return PETSGI::Response->empty;
}

1;
