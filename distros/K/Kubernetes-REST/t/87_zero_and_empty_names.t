#!/usr/bin/env perl
# karr k86: a namespace or a name is there when it is defined and non-empty,
# not when it is true. '0' is a valid namespace (a DNS-1123 label) and a valid
# resource name, but both were tested for truth:
#
# - namespace '0' was dropped from the path - list read every namespace, get
#   and create addressed a path the server does not serve;
# - name '0' died with "name required" (or "object must have metadata.name"),
#   so a resource named 0 could not be read, changed or deleted at all.
#
# An empty namespace is still left out, as before: in list/get/watch that is
# the caller saying "no namespace", and nothing is pruned by it. An empty name
# still croaks before any request - above all for delete, where a path without
# the name is the collection, and a DELETE there removes everything in it.
use strict;
use warnings;
use Test::More;
use FindBin;
use lib "$FindBin::Bin/lib", "$FindBin::Bin/../lib";

use Test::Kubernetes::Mock qw(mock_api);
use Kubernetes::REST;
use Kubernetes::REST::Server;
use Kubernetes::REST::AuthToken;
use Kubernetes::REST::HTTPResponse;

my $POD_CLASS = 'IO::K8s::Api::Core::V1::Pod';
my $PODS_NS0  = '/api/v1/namespaces/0/pods';
my $PODS      = '/api/v1/namespaces/default/pods';
my $DELETED   = { kind => 'Status', apiVersion => 'v1', status => 'Success' };

sub calls_of {
    my ($io, $method) = @_;
    return [ map { $_->{path} } grep { $_->{method} eq $method } @{ $io->requests } ];
}

sub pod_named {
    my ($name, $ns) = @_;
    return {
        apiVersion => 'v1', kind => 'Pod',
        metadata   => { name => $name, namespace => $ns // 'default', resourceVersion => '1' },
    };
}

# ---------------------------------------------------------------------------
# namespace '0'
# ---------------------------------------------------------------------------
subtest "build_path: namespace '0' is a namespace" => sub {
    my $api = mock_api();
    is($api->build_path($POD_CLASS, namespace => '0'),
        $PODS_NS0, 'the collection in namespace 0');
    is($api->build_path($POD_CLASS, namespace => '0', name => 'web'),
        "$PODS_NS0/web", 'one object in namespace 0');
    is($api->build_path($POD_CLASS, namespace => ''),
        '/api/v1/pods', 'an empty namespace is still left out');
    is($api->build_path($POD_CLASS),
        '/api/v1/pods', 'and so is none');
};

subtest "list: namespace '0' lists that namespace, not all of them" => sub {
    my $api = mock_api();
    my $io  = $api->io;
    $io->add_response('GET', $PODS_NS0, { apiVersion => 'v1', kind => 'PodList', items => [] });

    eval { $api->list('Pod', namespace => '0') };
    is($@, '', 'list does not die');
    is_deeply(calls_of($io, 'GET'), [ $PODS_NS0 ], 'GET /api/v1/namespaces/0/pods');
};

subtest "get: namespace '0' addresses the object in that namespace" => sub {
    my $api = mock_api();
    my $io  = $api->io;
    $io->add_response('GET', "$PODS_NS0/web", pod_named('web', '0'));

    my $pod = eval { $api->get('Pod', 'web', namespace => '0') };
    is($@, '', 'get does not die');
    is_deeply(calls_of($io, 'GET'), [ "$PODS_NS0/web" ], 'GET /api/v1/namespaces/0/pods/web');
    is($pod && $pod->metadata->namespace, '0', 'the Pod from namespace 0');
};

subtest "an object in namespace '0' is created there" => sub {
    my $api = mock_api();
    my $io  = $api->io;
    $io->add_response('POST', $PODS_NS0, pod_named('web', '0'));

    eval {
        $api->create($api->new_object(Pod => {
            metadata => { name => 'web', namespace => '0' },
            spec     => { containers => [ { name => 'c', image => 'nginx' } ] },
        }));
    };
    is($@, '', 'create does not die');
    is_deeply(calls_of($io, 'POST'), [ $PODS_NS0 ], 'POST /api/v1/namespaces/0/pods');
};

# ---------------------------------------------------------------------------
# name '0'
# ---------------------------------------------------------------------------
subtest "build_path: name '0' is a name" => sub {
    my $api = mock_api();
    is($api->build_path($POD_CLASS, namespace => 'default', name => '0'),
        "$PODS/0", 'the object named 0');
    is(eval { $api->build_path($POD_CLASS, namespace => 'default', name => '0', subresource => 'status') },
        "$PODS/0/status", 'and its status subresource') or diag $@;
};

subtest "get, delete and patch by name '0' address .../pods/0" => sub {
    my $api = mock_api();
    my $io  = $api->io;
    $io->add_response('GET',    "$PODS/0", pod_named('0'));
    $io->add_response('PATCH',  "$PODS/0", pod_named('0'));
    $io->add_response('DELETE', "$PODS/0", $DELETED);

    my $pod = eval { $api->get('Pod', '0', namespace => 'default') };
    is($@, '', 'get does not die');
    is($pod && $pod->metadata->name, '0', 'get answers with the Pod named 0');

    eval { $api->get('Pod', name => '0', namespace => 'default') };
    is($@, '', 'get with name => 0 does not die');

    eval { $api->patch('Pod', '0', namespace => 'default', patch => { metadata => { labels => { a => 'b' } } }) };
    is($@, '', 'patch does not die');

    eval { $api->delete('Pod', '0', namespace => 'default') };
    is($@, '', 'delete does not die');

    is_deeply(calls_of($io, 'GET'),    [ "$PODS/0", "$PODS/0" ], 'GET .../pods/0, twice');
    is_deeply(calls_of($io, 'PATCH'),  [ "$PODS/0" ], 'PATCH .../pods/0');
    is_deeply(calls_of($io, 'DELETE'), [ "$PODS/0" ], 'DELETE .../pods/0, not the collection');
};

subtest "an object named '0' can be updated, patched, status-written and deleted" => sub {
    my $api = mock_api();
    my $io  = $api->io;
    $io->add_response('PUT',    "$PODS/0",        pod_named('0'));
    $io->add_response('PUT',    "$PODS/0/status", pod_named('0'));
    $io->add_response('PATCH',  "$PODS/0",        pod_named('0'));
    $io->add_response('PATCH',  "$PODS/0/status", pod_named('0'));
    $io->add_response('DELETE', "$PODS/0",        $DELETED);
    my $pod = $api->new_object(Pod => pod_named('0'));

    for my $call (
        [ update        => sub { $api->update($pod) } ],
        [ update_status => sub { $api->update_status($pod) } ],
        [ patch         => sub { $api->patch($pod, patch => { metadata => { labels => { a => 'b' } } }) } ],
        [ patch_status  => sub { $api->patch_status($pod, patch => { status => { phase => 'Running' } }) } ],
        [ delete        => sub { $api->delete($pod) } ],
    ) {
        my ($label, $code) = @$call;
        eval { $code->() };
        is($@, '', "$label does not die");
    }
    is_deeply(calls_of($io, 'PUT'),    [ "$PODS/0", "$PODS/0/status" ], 'PUT .../pods/0 and .../pods/0/status');
    is_deeply(calls_of($io, 'PATCH'),  [ "$PODS/0", "$PODS/0/status" ], 'PATCH .../pods/0 and .../pods/0/status');
    is_deeply(calls_of($io, 'DELETE'), [ "$PODS/0" ], 'DELETE .../pods/0');
};

subtest "ensure: an object named '0' is read and updated by its name" => sub {
    my $api = mock_api();
    my $io  = $api->io;
    $io->add_response('GET', "$PODS/0", pod_named('0'));
    $io->add_response('PUT', "$PODS/0", pod_named('0'));

    eval { $api->ensure($api->new_object(Pod => pod_named('0'))) };
    is($@, '', 'ensure does not die');
    is_deeply([ map { "$_->{method} $_->{path}" } @{ $io->requests } ],
        [ "GET $PODS/0", "PUT $PODS/0" ], 'GET and PUT .../pods/0');
};

subtest "log by name '0' reads .../pods/0/log" => sub {
    my $api = mock_api();
    my $io  = $api->io;
    $io->add_log_lines("$PODS/0/log", [ 'hello' ]);

    my $text = eval { $api->log('Pod', '0', namespace => 'default') };
    is($@, '', 'log does not die');
    is_deeply(calls_of($io, 'GET'), [ "$PODS/0/log" ], 'GET .../pods/0/log');
};

{
    package Test::ZeroName::DuplexIO;
    use Moo;
    with 'Kubernetes::REST::Role::IO';

    has paths => (is => 'ro', default => sub { [] });

    sub call           { Kubernetes::REST::HTTPResponse->new(status => 200, content => '{}') }
    sub call_streaming { Kubernetes::REST::HTTPResponse->new(status => 200, content => '') }
    sub call_duplex {
        my ($self, $req) = @_;
        (my $path = $req->url) =~ s{\Ahttps?://[^/]+}{};
        $path =~ s{\?.*}{};
        push @{ $self->paths }, $path;
        return { ok => 1 };
    }
}

sub duplex_api {
    return Kubernetes::REST->new(
        server      => Kubernetes::REST::Server->new(endpoint => 'http://mock.local'),
        credentials => Kubernetes::REST::AuthToken->new(token => 'MockToken'),
        resource_map_from_cluster => 0,
        io          => Test::ZeroName::DuplexIO->new,
    );
}

subtest "port_forward, exec and attach by name '0'" => sub {
    my $api = duplex_api();
    eval { $api->port_forward('Pod', '0', namespace => 'default', ports => [80]) };
    is($@, '', 'port_forward does not die');
    eval { $api->exec('Pod', '0', namespace => 'default', command => ['ls']) };
    is($@, '', 'exec does not die');
    eval { $api->attach('Pod', '0', namespace => 'default') };
    is($@, '', 'attach does not die');
    is_deeply($api->io->paths,
        [ "$PODS/0/portforward", "$PODS/0/exec", "$PODS/0/attach" ],
        'each on the Pod named 0');
};

# ---------------------------------------------------------------------------
# An empty name croaks before any request - never the collection.
# ---------------------------------------------------------------------------
subtest "build_path: an empty name croaks instead of building the collection path" => sub {
    my $api = mock_api();
    eval { $api->build_path($POD_CLASS, namespace => 'default', name => '') };
    like($@, qr/\Aempty name for \Q$POD_CLASS\E - a path without it is the collection at \Q${\ __FILE__}\E line \d+\.\n\z/,
        'it croaks at the caller, naming the class');
    is($api->build_path($POD_CLASS, namespace => 'default', name => undef),
        $PODS, 'an undef name is no name: the collection, as before');
};

subtest "an empty name croaks with no request sent" => sub {
    my $empty = sub { $_[0]->new_object(Pod => pod_named('')) };
    my @cases = (
        [ 'delete positional', sub { $_[0]->delete('Pod', '', namespace => 'default') },
          qr/\Aname required for delete / ],
        [ 'delete keyed',      sub { $_[0]->delete('Pod', name => '', namespace => 'default') },
          qr/\Aname required for delete / ],
        [ 'delete object',     sub { $_[0]->delete($empty->($_[0])) },
          qr/\Aobject must have metadata\.name / ],
        [ 'get',               sub { $_[0]->get('Pod', '', namespace => 'default') },
          qr/\Aname required for get / ],
        [ 'patch',             sub { $_[0]->patch('Pod', '', namespace => 'default', patch => {}) },
          qr/\Aname required for patch / ],
        [ 'patch object',      sub { $_[0]->patch($empty->($_[0]), patch => {}) },
          qr/\Aobject must have metadata\.name / ],
        [ 'update object',     sub { $_[0]->update($empty->($_[0])) },
          qr/\Aobject must have metadata\.name / ],
        [ 'update_status',     sub { $_[0]->update_status($empty->($_[0])) },
          qr/\Aobject must have metadata\.name / ],
        [ 'ensure',            sub { $_[0]->ensure($empty->($_[0])) },
          qr/\Aobject must have metadata\.name / ],
        [ 'log',               sub { $_[0]->log('Pod', name => '', namespace => 'default') },
          qr/\Aname required for log / ],
    );
    for my $case (@cases) {
        my ($label, $code, $error) = @$case;
        my $api = mock_api();
        eval { $code->($api) };
        like($@, $error, "$label: croaks");
        is_deeply($api->io->requests, [], "$label: nothing was sent");
    }

    for my $method (qw( port_forward exec attach )) {
        my $api = duplex_api();
        eval { $api->$method('Pod', name => '', namespace => 'default',
            ($method eq 'port_forward' ? (ports => [80]) : $method eq 'exec' ? (command => ['ls']) : ())) };
        like($@, qr/\Aname required for $method /, "$method: croaks");
        is_deeply($api->io->paths, [], "$method: nothing was sent");
    }
};

done_testing;
