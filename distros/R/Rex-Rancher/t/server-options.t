#!/usr/bin/env perl
use strict;
use warnings;
use Test::More;

# -----------------------------------------------------------------------------
# Offline tests for the install_server options version, node_name and disable,
# rke2 and k3s alike.
#
# - version lands on the installer line as INSTALL_RKE2_VERSION /
#   INSTALL_K3S_VERSION; without it the line is exactly what it was before.
# - node_name becomes `node-name:` in config.yaml.
# - disable replaces the per-distribution default list in config.yaml; the
#   default (undef) is rke2-ingress-nginx + rke2-traefik(-crd) on rke2 and
#   traefik + servicelb on k3s -- the latter moved from --disable flags on the
#   k3s installer line into config.yaml, so the installer line must no longer
#   carry them.
# - the cilium keys (cni on rke2, flannel-backend/disable-kube-proxy on k3s)
#   are untouched by disable.
#
# This proves the config hash and the command strings, not a deploy.
# -----------------------------------------------------------------------------

use YAML::PP;
use Rex::Rancher::Server;
use Rex::Rancher::Distribution;

sub dist { Rex::Rancher::Distribution->new_for(@_) }

sub cfg { my ( $d, @rest ) = @_; Rex::Rancher::Server::_build_server_config( dist($d), @rest ) }
#  ($distribution, $token, $server, $tls_san, $node_labels, $cilium, $node_name, $disable)

my %DEFAULT = (
  rke2 => ['rke2-ingress-nginx', 'rke2-traefik', 'rke2-traefik-crd'],
  k3s  => ['traefik', 'servicelb'],
);

for my $dist (qw( rke2 k3s )) {
  subtest "$dist: defaults unchanged" => sub {
    my $c = cfg($dist, 'tok', undef, undef, undef, 1);
    is_deeply($c->{disable}, $DEFAULT{$dist}, 'default disable list');
    ok(!exists $c->{'node-name'}, 'no node-name without node_name');
  };

  subtest "$dist: node_name" => sub {
    my $c = cfg($dist, 'tok', undef, undef, undef, 1, 'cp-01');
    is($c->{'node-name'}, 'cp-01', 'node-name written');
  };

  subtest "$dist: disable replaces the default" => sub {
    my $c = cfg($dist, 'tok', undef, undef, undef, 1, undef, ['a', 'b']);
    is_deeply($c->{disable}, ['a', 'b'], 'arrayref taken verbatim');

    $c = cfg($dist, 'tok', undef, undef, undef, 1, undef, 'a,b');
    is_deeply($c->{disable}, ['a', 'b'], 'comma-separated string split');

    $c = cfg($dist, 'tok', undef, undef, undef, 1, undef, []);
    ok(!exists $c->{disable}, 'empty list: no disable key, nothing disabled');
  };

  subtest "$dist: default list is not shared state" => sub {
    my $c = cfg($dist, 'tok', undef, undef, undef, 1);
    push @{ $c->{disable} }, 'mutated';
    is_deeply(cfg($dist, 'tok', undef, undef, undef, 1)->{disable}, $DEFAULT{$dist},
      'mutating one config does not change the next default');
  };
}

subtest 'rke2: OCP disable list, cilium gate intact' => sub {
  my @ocp = qw( rke2-ingress-nginx rke2-traefik rke2-traefik-crd );
  my $c = cfg('rke2', 'tok', undef, undef, undef, 1, 'cp-01', \@ocp);
  is_deeply($c->{disable}, \@ocp, 'all three disabled');
  is($c->{cni}, 'none', 'cni:none still set');
  ok($c->{'disable-kube-proxy'}, 'disable-kube-proxy still set');

  my $yaml = YAML::PP->new(boolean => 'JSON::PP')->dump_string($c);
  like($yaml, qr/^node-name: cp-01$/m, 'yaml: node-name');
  like($yaml, qr/^disable:\n- rke2-ingress-nginx\n- rke2-traefik\n- rke2-traefik-crd$/m,
    'yaml: disable list');
  like($yaml, qr/^disable-kube-proxy: true$/m, 'yaml: real boolean');
};

subtest 'k3s: disable does not touch the cilium keys' => sub {
  my $c = cfg('k3s', 'tok', undef, undef, undef, 1, undef, ['traefik']);
  ok(!exists $c->{cni},                'no rke2 cni key on k3s');
  ok($c->{'disable-kube-proxy'},       'disable-kube-proxy kept');
  is($c->{'flannel-backend'}, 'none',  'flannel-backend kept');
  is_deeply($c->{disable}, ['traefik'], 'caller list used');
};

subtest 'rke2 installer command' => sub {
  my $p = dist('rke2');
  is($p->script_install_cmd(undef, undef),
    'curl -sfL https://get.rke2.io | sh -', 'unpinned: unchanged command');
  is($p->script_install_cmd(undef, 'v1.30.4+rke2r1'),
    'curl -sfL https://get.rke2.io | INSTALL_RKE2_VERSION=v1.30.4+rke2r1 sh -',
    'pinned: INSTALL_RKE2_VERSION');
};

subtest 'k3s installer command' => sub {
  my $p = dist('k3s');
  is($p->script_install_cmd(undef, undef),
    'curl -sfL https://get.k3s.io | INSTALL_K3S_SKIP_START=true sh -s - server',
    'unpinned, first server');
  is($p->script_install_cmd(undef, 'v1.30.4+k3s1'),
    'curl -sfL https://get.k3s.io | INSTALL_K3S_VERSION=v1.30.4+k3s1 INSTALL_K3S_SKIP_START=true sh -s - server',
    'pinned: INSTALL_K3S_VERSION');
  my $ha = $p->script_install_cmd('https://cp1:6443', 'v1.30.4+k3s1');
  like($ha, qr/\| K3S_URL=https:\/\/cp1:6443 INSTALL_K3S_VERSION=v1\.30\.4\+k3s1 INSTALL_K3S_SKIP_START=true sh -s - server/,
    'HA join: URL and version');
  unlike($ha, qr/--disable/, 'disable lives in config.yaml, not on the command line');
  unlike($ha, qr/kubeconfig-mode/, 'no kubeconfig mode: k3s.yaml stays 0600 (t/kubeconfig-mode.t)');
};

# cluster_init (k126): the pure part, before anything reaches the host. RKE2
# always runs embedded etcd and has no cluster-init; a joining server takes
# the datastore of the cluster it joins. A false value is accepted on both.
subtest 'cluster_init: the pure check' => sub {
  my $check = sub { my ( $d, %o ) = @_; scalar dist($d)->check_cluster_init(%o) };
  is($check->('k3s', cluster_init => 1),     1,     'k3s, true: 1');
  is($check->('k3s', cluster_init => 'yes'), 1,     'k3s, any true value: 1');
  is($check->('k3s', cluster_init => 0),     0,     'k3s, false: 0');
  is($check->('k3s', cluster_init => ''),    0,     'k3s, empty string: 0');
  is($check->('k3s'),                        undef, 'k3s, not given: undef');
  is($check->('k3s', cluster_init => 0, server => 'https://cp1:6443'), 0, 'k3s join, false: accepted');
  is($check->('rke2', cluster_init => 0),    0,     'rke2, false: accepted');
  is($check->('rke2'),                       undef, 'rke2, not given: undef');

  ok(!eval { $check->('rke2', cluster_init => 1); 1 }, 'rke2, true: dies');
  is($@, "cluster_init is a K3s option: RKE2 always runs embedded etcd and has no "
    . "cluster-init. Leave cluster_init out on rke2.\n", '  says why');
  ok(!eval { $check->('k3s', cluster_init => 1, server => 'https://cp1:6443'); 1 },
    'k3s, true with server: dies');
  is($@, "cluster_init is for the first K3s server only: a server that joins with server "
    . "takes the datastore of the cluster it joins. Leave cluster_init out with server.\n",
    '  says why');
};

subtest 'cluster_init: install_server and preflight_server refuse before the host is touched' => sub {
  my @ran;
  no warnings 'redefine';
  local *Rex::Rancher::Server::run  = sub { push @ran, $_[0]; '' };
  local *Rex::Rancher::Server::file = sub { push @ran, "file $_[0]" };
  local *Rex::Commands::Run::run    = sub { push @ran, $_[0]; '' };
  local *Rex::Commands::File::file  = sub { push @ran, "file $_[0]" };
  use warnings 'redefine';
  my @refused = (
    [ rke2 => ( cluster_init => 1 ) ],
    [ rke2 => ( cluster_init => 1, server => 'https://cp1:9345' ) ],
    [ k3s  => ( cluster_init => 1, server => 'https://cp1:6443' ) ],
  );
  for my $case (@refused) {
    my ( $d, %o ) = @{$case};
    my $name = "$d " . join(' ', map { "$_=$o{$_}" } sort keys %o);
    for my $fn (qw( install_server preflight_server )) {
      @ran = ();
      no strict 'refs';
      ok(!eval { &{"Rex::Rancher::Server::$fn"}(distribution => $d, token => 't', %o); 1 },
        "$fn, $name: dies");
      like($@, qr/^cluster_init is /, '  with the cluster_init message');
      is_deeply(\@ran, [], '  before any command ran on the host');
    }
  }
};

done_testing;
