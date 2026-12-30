#!/usr/bin/env perl
use strict;
use warnings;
use Test::More;

# -----------------------------------------------------------------------------
# k128 (kubernetes-ocp k484): the server-side steps of an etcd restore in
# Rex::Rancher::Server.
#
# - install_server(start => 0): everything install_server does up to and
#   including the bare-template removal, but the service is neither enabled
#   nor started and the kubeconfig is not waited for. On K3s the install
#   script enables its unit itself unless INSTALL_K3S_SKIP_ENABLE=true
#   (get.k3s.io: service_enable_and_start), so that goes on its line; RKE2's
#   script never enables (get.rke2.io: no systemctl enable). A running
#   service is refused before anything is written. rancher_deploy_server
#   needs a running server and refuses start => 0 before the host is touched.
# - start_server: enable, start --no-block, the bounded wait, the kubeconfig
#   wait -- the tail install_server runs, with `start`.
# - stop_server: the distribution's killall script (k3s-killall.sh /
#   rke2-killall.sh): rke2-server.service has KillMode=process and its
#   ExecStopPost kills only containerd and kubelet, so a plain systemctl stop
#   leaves the etcd and kube-apiserver static pods running under their shims;
#   RKE2's own roll-back procedure runs rke2-killall.sh before the
#   cluster-reset. Then the service has to be inactive.
#
# run, file and the logger are faked. This proves the commands and their
# order, not that a real RKE2/K3s comes up or goes down; only a live run does.
# -----------------------------------------------------------------------------

use Rex::Rancher;
use Rex::Rancher::Server;
use Rex::Rancher::Distribution;

my $D = 'Rex::Rancher::Distribution';

my @perl_warnings;
$SIG{__WARN__} = sub { push @perl_warnings, @_ };

my %SERVICE = ( rke2 => 'rke2-server', k3s => 'k3s' );
my %KILLALL = ( rke2 => 'rke2-killall.sh', k3s => 'k3s-killall.sh' );
my %VERSION = ( rke2 => 'v1.37.3+rke2r1', k3s => 'v1.37.3+k3s1' );

# %host:
#   state         what `systemctl is-active SERVICE` prints (default inactive);
#                 `systemctl start|restart` makes it active
#   start_to      the state a start leads to instead (e.g. failed)
#   after_killall the state after the killall script ran (default inactive)
#   killall       the killall script is on PATH (default 1)
#   killall_exit  its exit status
#   installed     the version `rke2|k3s --version` reports
my ( @log, @msg, %host );

{
  no warnings 'redefine';
  my $run = sub {
    my ( $cmd ) = @_;
    push @log, $cmd;
    $? = 0;
    my $state = $host{state} // 'inactive';
    if ( $cmd =~ /^systemctl is-active --quiet \S+\z/ ) { $? = ( $state eq 'active' ? 0 : 3 ) << 8; return '' }
    if ( $cmd =~ /^systemctl is-active \S+(?: 2>\/dev\/null)?\z/ ) {
      $? = ( $state eq 'active' ? 0 : 3 ) << 8;
      return "$state\n";
    }
    if ( $cmd =~ /^systemctl (?:start|restart) / ) { $host{state} = $host{start_to} // 'active'; return '' }
    return 'MainPID=' . ( $state eq 'active' ? 42 : 0 ) . "\n" if $cmd =~ /^systemctl show -p MainPID /;
    return "exe version $host{installed} (abc)\n" if $cmd =~ m{^/proc/42/exe --version} && $host{installed};
    if ( $cmd =~ /^(rke2|k3s) --version/ ) {
      return $host{installed} ? "$1 version $host{installed} (abc)\n" : '';
    }
    if ( $cmd =~ m{^curl -fsSL -o /dev/null } ) { $? = 6 << 8; return '' }
    if ( $cmd =~ m{^command -v (\S+-killall\.sh)} ) {
      return "/usr/local/bin/$1\n" if $host{killall} // 1;
      $? = 1 << 8;
      return '';
    }
    if ( $cmd =~ m{^'/usr/local/bin/(\S+-killall\.sh)' 2>&1\z} ) {
      $host{state} = $host{after_killall} // 'inactive';
      $? = ( $host{killall_exit} // 0 ) << 8;
      return "+ systemctl stop $SERVICE{rke2}\n+ ip6tables-restore\n";
    }
    if ( $cmd =~ /^journalctl / ) { return "Dec 15 k3s[42]: level=fatal msg=\"boom\"\n" }
    return "/usr/local/bin/rke2\n" if $cmd =~ /^command -v rke2/;
    return "yes\n" if $cmd =~ /^test -f /;
    if ( $cmd =~ /^test -[ed] / || $cmd =~ /^cat / ) { $? = 1 << 8; return '' }
    return '';
  };
  *Rex::Commands::Run::run   = $run;
  *Rex::Rancher::Server::run = $run;
  my $file = sub { my ( $p ) = @_; push @log, "file $p" };
  *Rex::Commands::File::file  = $file;
  *Rex::Rancher::Server::file = $file;
  *Rex::Commands::File::get_tmp_file_name = sub { '/tmp/.rex.tmp' };
  *Rex::Logger::info = sub { push @msg, [ $_[0], $_[1] // 'info' ] };
}

sub reset_host { %host = @_; ( @log, @msg ) = () }
sub logged     { my ( $level ) = @_; map { $_->[0] } grep { $_->[1] eq $level } @msg }
sub ran        { my ( $re ) = @_; scalar grep { $_ =~ $re } @log }
sub at         { my ( $re ) = @_; ( grep { $log[$_] =~ $re } 0 .. $#log )[0] }

subtest 'exports' => sub {
  ok( defined &main::start_server, 'start_server exported' );
  ok( defined &main::stop_server,  'stop_server exported' );
  is( $D->new_for($_)->killall_script, $KILLALL{$_}, "$_ killall_script" ) for qw( rke2 k3s );
};

# ---- install_server(start => 0) ---------------------------------------------

for my $dist (qw( rke2 k3s )) {
  my $svc = $SERVICE{$dist};

  subtest "$dist: install_server(start => 0)" => sub {
    reset_host( installed => $VERSION{$dist} );
    is( eval { install_server( distribution => $dist, token => 't', version => $VERSION{$dist}, start => 0 ) }, 1,
      'returns 1' ) or diag $@;
    ok( ran(qr{^file /etc/rancher/\Q$dist\E/config\.yaml\z}), '  config.yaml written' );
    my @installer = grep { /get\.(?:rke2|k3s)\.io/ } @log;
    is( scalar @installer, 1, '  the installer ran' );
    if ( $dist eq 'k3s' ) {
      like( $installer[0], qr/INSTALL_K3S_SKIP_ENABLE=true/, '  K3s: INSTALL_K3S_SKIP_ENABLE=true' );
      like( $installer[0], qr/INSTALL_K3S_SKIP_START=true/, '  K3s: INSTALL_K3S_SKIP_START=true as always' );
    }
    else {
      is( $installer[0], "curl -sfL https://get.rke2.io | INSTALL_RKE2_VERSION=$VERSION{rke2} sh -",
        '  RKE2: the same line (its script never enables)' );
    }
    ok( ran(qr/^\Q$dist\E --version/), '  the installed version is verified' );
    ok( ran(qr{^cat /var/lib/rancher/\Q$dist\E/agent/etc/containerd/config\.toml\.tmpl}),
      '  the bare template check ran' );
    ok( !ran(qr/^systemctl (?:enable|start|restart)/), '  the service is neither enabled nor started' );
    ok( !ran(qr/^systemctl is-active \Q$svc\E\z/), '  no wait for the service' );
    ok( !ran(qr/^test -f /), '  no wait for the kubeconfig' );
    # The version skew check before the install reads MainPID too; the start
    # decision (start_verb) would read it after the installer.
    my $inst = at(qr/get\.(?:rke2|k3s)\.io/);
    ok( !grep( { /^systemctl show -p MainPID / } @log[ $inst .. $#log ] ), '  no start decision after the install' );
    like( join( "\n", logged('info') ), qr/start_server/, '  a log line pointing at start_server' );
  };

  subtest "$dist: install_server, start => 1 (the default)" => sub {
    for my $start ( [], [ start => 1 ] ) {
      reset_host();
      is( eval { install_server( distribution => $dist, token => 't', @$start ) }, 1, 'returns 1' ) or diag $@;
      ok( !grep( { /INSTALL_K3S_SKIP_ENABLE/ } @log ), '  no INSTALL_K3S_SKIP_ENABLE' );
      my @tail = grep { /^systemctl (?:enable|start|restart|is-active \Q$svc\E\z)|^test -f / } @log;
      is_deeply( \@tail, [ "systemctl enable $svc",
          'systemctl ' . ( $dist eq 'k3s' ? 'restart' : 'start' ) . " --no-block $svc",
          "systemctl is-active $svc", "test -f /etc/rancher/$dist/$dist.yaml && echo yes" ],
        '  enable, start --no-block, the wait, the kubeconfig wait' );
    }
  };

  subtest "$dist: install_server(start => 0) refuses a running server" => sub {
    for my $state (qw( active activating )) {
      reset_host( state => $state, installed => $VERSION{$dist} );
      ok( !eval { install_server( distribution => $dist, token => 't', start => 0 ); 1 }, "$state: dies" );
      like( $@, qr/\Q$svc\E.*\Q$state\E.*stop_server/s, '  naming the state and stop_server' );
      ok( !ran(qr/^file |get\.(?:rke2|k3s)\.io|^install -m /), '  nothing written or installed' );
    }
  };
}

subtest 'artifact install lines with skip_enable' => sub {
  my $spec = { dir => '/tmp/x', asset => 'k3s', script => '/tmp/x/install.sh' };
  my ( undef, $k3s ) = $D->new_for('k3s')->artifact_install_cmds( $spec, undef, $VERSION{k3s}, skip_enable => 1 );
  like( $k3s, qr/INSTALL_K3S_SKIP_ENABLE=true/, 'k3s: INSTALL_K3S_SKIP_ENABLE=true' );
  my ( undef, $k3s_plain ) = $D->new_for('k3s')->artifact_install_cmds( $spec, undef, $VERSION{k3s} );
  unlike( $k3s_plain, qr/SKIP_ENABLE/, 'k3s: not without skip_enable' );
  my $rspec = { dir => '/tmp/r', asset => 'rke2.linux-amd64.tar.gz', script => '/tmp/r/install.sh' };
  is_deeply( [ $D->new_for('rke2')->artifact_install_cmds( $rspec, undef, $VERSION{rke2}, skip_enable => 1 ) ],
    [ $D->new_for('rke2')->artifact_install_cmds( $rspec, undef, $VERSION{rke2} ) ],
    'rke2: the same lines (its script never enables)' );
  like( $D->new_for('k3s')->script_install_cmd( undef, undef, skip_enable => 1 ), qr/INSTALL_K3S_SKIP_ENABLE=true/,
    'k3s script line: INSTALL_K3S_SKIP_ENABLE=true' );
};

subtest 'rancher_deploy_server refuses start => 0' => sub {
  reset_host();
  ok( !eval { rancher_deploy_server( distribution => 'k3s', start => 0, tls_san => ['cp'] ); 1 }, 'dies' );
  like( $@, qr/start => 0.*install_server/s, '  pointing at install_server' );
  is_deeply( \@log, [], '  before the host is touched' );
};

# ---- start_server -------------------------------------------------------------

for my $dist (qw( rke2 k3s )) {
  my $svc = $SERVICE{$dist};

  subtest "$dist: start_server" => sub {
    reset_host();
    is( eval { start_server( distribution => $dist ) }, 1, 'returns 1' ) or diag $@;
    is_deeply( [ grep { /^systemctl / } @log ],
      [ "systemctl enable $svc", "systemctl start --no-block $svc", "systemctl is-active $svc" ],
      '  enable, start --no-block, the bounded wait' );
    ok( at(qr/^test -f \/etc\/rancher\/\Q$dist\E\/\Q$dist\E\.yaml/) > at(qr/^systemctl is-active/),
      '  then the kubeconfig wait' );
    ok( !ran(qr/get\.(?:rke2|k3s)\.io/), '  no installer' );

    reset_host( start_to => 'failed' );
    ok( !eval { start_server( distribution => $dist ); 1 }, 'a service that fails: dies' );
    like( $@, qr/\Q$svc\E is failed.*journalctl/s, '  with the journal tail' );

    reset_host();
    ok( !eval { start_server( distribution => 'k8s' ); 1 }, 'unknown distribution: dies' );
    is_deeply( \@log, [], '  before the host is touched' );
  };
}

# ---- stop_server ----------------------------------------------------------------

for my $dist (qw( rke2 k3s )) {
  my $svc = $SERVICE{$dist};

  subtest "$dist: stop_server" => sub {
    reset_host( state => 'active' );
    is( eval { stop_server( distribution => $dist ) }, 1, 'returns 1' ) or diag $@;
    is_deeply( \@log, [ "command -v $KILLALL{$dist}", "'/usr/local/bin/$KILLALL{$dist}' 2>&1",
      "systemctl is-active $svc 2>/dev/null" ], "  $KILLALL{$dist}, then the service state" );
    ok( !ran(qr/^systemctl stop /), '  no bare systemctl stop: the killall script stops it and its pods' );

    reset_host( state => 'inactive' );
    is( eval { stop_server( distribution => $dist ) }, 1, 'already stopped: returns 1' ) or diag $@;
    ok( ran(qr/killall\.sh' 2>&1/), '  the killall script still runs (shims a plain stop left behind)' );

    reset_host( state => 'active', killall_exit => 1 );
    is( eval { stop_server( distribution => $dist ) }, 1, 'killall exits non-zero, service stopped: returns 1' )
      or diag $@;
    like( join( "\n", logged('warn') ), qr/\Q$KILLALL{$dist}\E.*exited 1/s, '  with a warning' );
  };

  subtest "$dist: stop_server dies" => sub {
    for my $state (qw( active activating deactivating )) {
      reset_host( state => 'active', after_killall => $state );
      ok( !eval { stop_server( distribution => $dist ); 1 }, "still $state after the killall script: dies" );
      like( $@, qr/\Q$svc\E.*\Q$state\E/s, '  naming the state' );
    }

    reset_host( state => 'active', killall => 0 );
    ok( !eval { stop_server( distribution => $dist ); 1 }, 'no killall script on the host: dies' );
    like( $@, qr/\Q$KILLALL{$dist}\E/, '  naming it' );
    is_deeply( \@log, ["command -v $KILLALL{$dist}"], '  nothing else run' );

    reset_host();
    ok( !eval { stop_server( distribution => 'k8s' ); 1 }, 'unknown distribution: dies' );
    is_deeply( \@log, [], '  before the host is touched' );
  };
}

is_deeply( \@perl_warnings, [], 'no Perl warnings' );

done_testing;
