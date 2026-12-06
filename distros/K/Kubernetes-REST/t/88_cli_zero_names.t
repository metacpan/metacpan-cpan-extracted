#!/usr/bin/env perl
# k88: '0' is a valid namespace, resource name and kubeconfig context name,
# and the library takes it since k86. The CLI layer still tested them for
# truth and lost a 0 on the way:
#
# - kube_watch -n 0 watched every namespace (the option was not passed on);
# - kube_client get Pod 0 listed instead of fetching the Pod named 0, and
#   kube_client delete Pod 0 printed its usage instead of deleting it;
# - --context 0 fell back to the current-context;
# - the name output and kube_watch's text output dropped a namespace 0 from
#   "namespace/name".
#
# A namespace or name is there when it is defined and non-empty, as in the
# library. Unset options keep their behaviour (regression guards at the end).
use strict;
use warnings;
use Test::More;
use FindBin;
use lib "$FindBin::Bin/lib", "$FindBin::Bin/../lib";
use File::Temp qw(tempdir);
use Path::Tiny qw(path);

use Test::Kubernetes::Mock qw(mock_api);
use Kubernetes::REST::CLI;
use Kubernetes::REST::CLI::Cmd::Get;
use Kubernetes::REST::CLI::Cmd::Delete;
use Kubernetes::REST::CLI::Watch;
use Kubernetes::REST::WatchEvent;
use IO::K8s;

my $POD0 = '/api/v1/namespaces/0/pods/0';

sub pod {
    my ($name, $ns) = @_;
    return {
        apiVersion => 'v1', kind => 'Pod',
        metadata   => { name => $name, namespace => $ns, resourceVersion => '1' },
    };
}

# Run $code with STDOUT going into a string; return it.
sub stdout_of {
    my ($code) = @_;
    my $output = '';
    open my $saved, '>&', \*STDOUT or die "dup STDOUT: $!";
    {
        local *STDOUT;
        open STDOUT, ">", \$output or die "STDOUT to scalar: $!";
        eval { $code->(); 1 } or diag "died: $@";
        close STDOUT;
    }
    open STDOUT, '>&', $saved or die "restore STDOUT: $!";
    return $output;
}

sub paths_of {
    my ($api, $method) = @_;
    return [ map { $_->{path} } grep { $_->{method} eq $method } @{ $api->io->requests } ];
}

subtest 'kube_client get Pod 0 -n 0 fetches the Pod named 0' => sub {
    my $api = mock_api();
    $api->io->add_response(GET => $POD0, pod('0', '0'));
    my $root = Kubernetes::REST::CLI->new(namespace => '0', output => 'name', api => $api);
    my $out = stdout_of(sub {
        is(Kubernetes::REST::CLI::Cmd::Get->new->execute([ 'Pod', '0' ], [$root]), 0, 'exit 0');
    });
    is_deeply paths_of($api, 'GET'), [$POD0], 'one GET of that Pod, not a list';
    is $out, "0/0\n", 'printed as namespace 0, name 0';
};

subtest 'kube_client delete Pod 0 -n 0 deletes it' => sub {
    my $api = mock_api();
    $api->io->add_response(DELETE => $POD0, { kind => 'Status', apiVersion => 'v1', status => 'Success' });
    my $root = Kubernetes::REST::CLI->new(namespace => '0', output => 'json', api => $api);
    my $rc;
    my $err = '';
    {
        local *STDERR;
        open STDERR, '>', \$err or die;
        stdout_of(sub { $rc = Kubernetes::REST::CLI::Cmd::Delete->new->execute([ 'Pod', '0' ], [$root]) });
    }
    is $rc, 0, 'exit 0';
    unlike $err, qr/Usage/, 'no usage message';
    is_deeply paths_of($api, 'DELETE'), [$POD0], 'one DELETE of that Pod';
};

subtest '--output name keeps a namespace 0' => sub {
    my $root = Kubernetes::REST::CLI->new(output => 'name', api => mock_api());
    my $obj = IO::K8s->new->struct_to_object('IO::K8s::Api::Core::V1::Pod', pod('web', '0'));
    is stdout_of(sub { $root->format_output($obj) }), "0/web\n", 'single object';
};

subtest 'kube_watch -n 0 watches namespace 0' => sub {
    my @calls;
    no warnings 'redefine';
    local *Kubernetes::REST::watch = sub {
        my ($self, $kind, %args) = @_;
        push @calls, \%args;
        die "stop\n";
    };
    my $w = Kubernetes::REST::CLI::Watch->new(namespace => '0', api => mock_api());
    eval { $w->run('Pod') };
    is scalar(@calls), 1, 'one watch';
    is $calls[0]{namespace}, '0', 'namespace 0 passed on';

    @calls = ();
    $w = Kubernetes::REST::CLI::Watch->new(api => mock_api());
    eval { $w->run('Pod') };
    ok !exists $calls[0]{namespace}, 'no -n: no namespace, as before';
    $w = Kubernetes::REST::CLI::Watch->new(namespace => '', api => mock_api());
    eval { $w->run('Pod') };
    ok !exists $calls[1]{namespace}, '-n "": no namespace, as before';
};

subtest 'kube_watch text output keeps a namespace 0' => sub {
    my $w = Kubernetes::REST::CLI::Watch->new(api => mock_api(), output => 'text');
    my $obj = IO::K8s->new->struct_to_object('IO::K8s::Api::Core::V1::Pod', pod('web', '0'));
    my $out = stdout_of(sub {
        $w->_handle_event(Kubernetes::REST::WatchEvent->new(type => 'ADDED', object => $obj, raw => pod('web', '0')));
    });
    like $out, qr{\s0/web\s}, 'printed as 0/web';
};

subtest '--context 0 selects the context named 0' => sub {
    my $dir = tempdir(CLEANUP => 1);
    my $kc = path($dir, 'config');
    $kc->spew_raw(<<'YAML');
apiVersion: v1
kind: Config
current-context: other
clusters:
- name: zero
  cluster: { server: 'https://zero.test:6443' }
- name: other
  cluster: { server: 'https://other.test:6443' }
contexts:
- name: '0'
  context: { cluster: zero, user: u }
- name: other
  context: { cluster: other, user: u }
users:
- name: u
  user: { token: t }
YAML
    my $w = Kubernetes::REST::CLI::Watch->new(kubeconfig => "$kc", context => '0');
    is $w->api->server->endpoint, 'https://zero.test:6443', 'the context named 0';
    $w = Kubernetes::REST::CLI::Watch->new(kubeconfig => "$kc");
    is $w->api->server->endpoint, 'https://other.test:6443', 'without --context: current-context';
};

subtest 'regression guards: no name lists, no namespace prints the bare name' => sub {
    my $api = mock_api();
    $api->io->add_response(GET => '/api/v1/namespaces/default/pods', { apiVersion => 'v1', kind => 'PodList', metadata => {}, items => [] });
    my $root = Kubernetes::REST::CLI->new(output => 'name', api => $api);
    stdout_of(sub { Kubernetes::REST::CLI::Cmd::Get->new->execute([ 'Pod' ], [$root]) });
    is_deeply paths_of($api, 'GET'), ['/api/v1/namespaces/default/pods'], 'get Pod without a name lists';

    my $obj = IO::K8s->new->struct_to_object('IO::K8s::Api::Core::V1::Node', {
        apiVersion => 'v1', kind => 'Node', metadata => { name => 'n1' },
    });
    is stdout_of(sub { $root->format_output($obj) }), "n1\n", 'cluster-scoped: bare name';
};

done_testing;
