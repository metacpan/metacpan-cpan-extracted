#!/usr/bin/env perl
use strict;
use warnings;
use Test::More;

# -----------------------------------------------------------------------------
# k126 (kubernetes-ocp k490): cluster_init for a first K3s server, and
# server_datastore, the read-only question which datastore a server set up on
# the host runs on.
#
# - K3s without cluster-init runs on SQLite (kine, server/db/state.db); with
#   it, embedded etcd (server/db/etcd). RKE2 always runs etcd, in
#   server/db/etcd. server_datastore says 'etcd', 'sqlite' (K3s only) or
#   undef (nothing set up there, or an external datastore).
# - config.yaml is written whole on every run. A re-run without cluster_init
#   keeps the cluster-init config.yaml holds (as node_ip keeps node-ip, k100),
#   so leaving the option out does not drop it.
# - cluster_init => 0 against a server on etcd dies before anything is
#   written: K3s cannot go back from etcd to SQLite. cluster_init => 1 against
#   one on SQLite is K3s' documented conversion (restart with cluster-init):
#   allowed, with a warning.
# - A joining server (server given) takes the datastore of the cluster it
#   joins: neither kept nor checked there.
#
# run, file and the logger are faked. This proves the decision, the commands
# and the messages -- not that a real K3s converts its datastore or that the
# paths are where a given K3s/RKE2 release puts them; only a live run does.
# -----------------------------------------------------------------------------

use YAML::PP;
use Rex::Rancher::Server;
use Rex::Rancher::Distribution;

my $D = 'Rex::Rancher::Distribution';

my @perl_warnings;
$SIG{__WARN__} = sub { push @perl_warnings, @_ };

my %VERSION = ( rke2 => 'v1.30.4+rke2r1', k3s => 'v1.30.4+k3s1' );

# %host: active (the server service), version (running and installed), etcd
# (server/db/etcd there), sqlite (server/db/state.db there), files (path =>
# content).
my ( @log, @msg, %host, %written );

{
  no warnings 'redefine';
  my $run = sub {
    my ( $cmd ) = @_;
    push @log, $cmd;
    $? = 0;
    my $files = $host{files} // {};
    if ( $cmd =~ /^systemctl is-active --quiet \S+\z/ ) { $? = ( $host{active} ? 0 : 3 ) << 8; return '' }
    return "active\n" if $cmd =~ /^systemctl is-active \S+\z/;
    return 'MainPID='.( $host{active} ? 42 : 0 )."\n" if $cmd =~ /^systemctl show -p MainPID /;
    return "exe version $host{version} (abc)\n" if $cmd =~ m{^/proc/42/exe --version};
    return( $host{active} ? "$1 version $host{version} (abc)\n" : '' ) if $cmd =~ /^(rke2|k3s) --version/;
    if ( $cmd =~ m{^curl -fsSL -o /dev/null } ) { $? = 6 << 8; return '' }
    if ( $cmd =~ m{^test -d '([^']+)'\z} ) {
      $? = ( $host{etcd} && $1 =~ m{\A/var/lib/rancher/(?:rke2|k3s)/server/db/etcd\z} ) ? 0 : 1 << 8;
      return '';
    }
    if ( $cmd =~ m{^test -e '([^']+)'\z} ) {
      my $p = $1;
      $? = ( exists $files->{$p}
          || ( $host{active} && $p =~ m{/server/token\z} )
          || ( $host{sqlite} && $p =~ m{\A/var/lib/rancher/(?:rke2|k3s)/server/db/state\.db\z} ) )
        ? 0 : 1 << 8;
      return '';
    }
    if ( $cmd =~ m{^cat '?([^' ]+)'?(?: 2>/dev/null)?\z} ) {
      unless ( exists $files->{$1} ) { $? = 1 << 8; return '' }
      return $files->{$1};
    }
    return "/usr/local/bin/rke2\n" if $cmd =~ /^command -v rke2/;
    return "yes\n" if $cmd =~ /^test -f /;
    return '';
  };
  *Rex::Commands::Run::run    = $run;
  *Rex::Rancher::Server::run  = $run;
  # One sub for both: Rex::Exporter aliases the whole glob.
  my $file = sub { my ( $p, %o ) = @_; push @log, "file $p"; $written{$p} = $o{content} if exists $o{content} };
  *Rex::Commands::File::file  = $file;
  *Rex::Rancher::Server::file = $file;
  *Rex::Commands::File::get_tmp_file_name = sub { '/tmp/.rex.tmp' };
  *Rex::Logger::info = sub { push @msg, [ $_[0], $_[1] // 'info' ] };
}

sub reset_host { %host = @_; ( @log, @msg ) = (); %written = () }
sub logged     { my ( $level ) = @_; map { $_->[0] } grep { $_->[1] eq $level } @msg }

# Anything install_server writes, installs or starts.
sub touched { grep { /^file |^install -m |^chown |get\.(?:rke2|k3s)\.io|^systemctl (?:enable|start|restart) / } @log }

sub server { my ( $dist, %o ) = @_; install_server( distribution => $dist, token => 't', %o ) }

sub config_of {
  my ( $dist ) = @_;
  my $text = $written{"/etc/rancher/$dist/config.yaml"};
  return defined $text ? YAML::PP->new( boolean => 'JSON::PP' )->load_string($text) : undef;
}

sub has_cluster_init {
  my ( $dist ) = @_;
  my $c = config_of($dist) // return;
  return exists $c->{'cluster-init'} ? ( $c->{'cluster-init'} ? 'true' : 'false' ) : 'none';
}

# ---- server_datastore -------------------------------------------------------

subtest 'server_datastore' => sub {
  ok( defined &main::server_datastore, 'exported by Rex::Rancher::Server' );

  my %cases = (
    'rke2, etcd'               => [ rke2 => { etcd => 1 },             'etcd' ],
    'rke2, nothing'            => [ rke2 => {},                        undef ],
    'rke2, a state.db only'    => [ rke2 => { sqlite => 1 },           undef ],
    'k3s, etcd'                => [ k3s  => { etcd => 1 },             'etcd' ],
    'k3s, SQLite'              => [ k3s  => { sqlite => 1 },           'sqlite' ],
    'k3s, both (state.db left)' => [ k3s => { etcd => 1, sqlite => 1 }, 'etcd' ],
    'k3s, nothing'             => [ k3s  => {},                        undef ],
  );
  for my $name ( sort keys %cases ) {
    my ( $dist, $state, $want ) = @{ $cases{$name} };
    reset_host( %{$state} );
    is( scalar server_datastore( distribution => $dist ), $want, "$name: " . ( $want // 'undef' ) );
  }

  reset_host( sqlite => 1 );
  is( scalar server_datastore(), undef, 'rke2 is the default distribution' );
  is_deeply( \@log, [ "test -d '/var/lib/rancher/rke2/server/db/etcd'" ],
    '  rke2 asks for server/db/etcd only' );

  reset_host();
  server_datastore( distribution => 'k3s' );
  is_deeply( \@log, [ "test -d '/var/lib/rancher/k3s/server/db/etcd'",
    "test -e '/var/lib/rancher/k3s/server/db/state.db'" ], 'k3s: etcd first, then state.db' );
  is_deeply( [ touched() ], [], 'reads only' );

  my @got = server_datastore( distribution => 'k3s' );
  is_deeply( \@got, [undef], 'list context: one undef, not an empty list' );

  ok( !eval { server_datastore( distribution => 'microk8s' ); 1 }, 'unknown distribution: dies' );
  like( $@, qr/^Unknown distribution: microk8s \(expected 'rke2' or 'k3s'\)/, '  naming it' );

  is( $D->new_for('k3s')->etcd_dir,   '/var/lib/rancher/k3s/server/db/etcd',     'k3s etcd_dir' );
  is( $D->new_for('k3s')->sqlite_db,  '/var/lib/rancher/k3s/server/db/state.db', 'k3s sqlite_db' );
  is( $D->new_for('rke2')->etcd_dir,  '/var/lib/rancher/rke2/server/db/etcd',    'rke2 etcd_dir' );
  is( $D->new_for('rke2')->sqlite_db, undef,                                      'rke2: no sqlite_db' );
};

# ---- install_server on k3s --------------------------------------------------

my $cfg = '/etc/rancher/k3s/config.yaml';
my %up  = ( active => 1, version => $VERSION{k3s} );

subtest 'k3s, a fresh host' => sub {
  reset_host( version => $VERSION{k3s} );
  ok( eval { server( 'k3s', cluster_init => 1 ); 1 }, 'cluster_init 1: installs' ) or diag $@;
  is( has_cluster_init('k3s'), 'true', 'config.yaml: cluster-init: true' );
  like( $written{$cfg}, qr/^cluster-init: true$/m, '  a YAML boolean' );
  is_deeply( [ grep { /cluster-init|etcd|SQLite/ } logged('warn') ], [], '  no warning' );

  reset_host( version => $VERSION{k3s} );
  ok( eval { server('k3s'); 1 }, 'not given: installs' ) or diag $@;
  is( has_cluster_init('k3s'), 'none', 'config.yaml: no cluster-init, as before' );

  reset_host( version => $VERSION{k3s} );
  ok( eval { server( 'k3s', cluster_init => 0 ); 1 }, 'cluster_init 0: installs' ) or diag $@;
  is( has_cluster_init('k3s'), 'none', 'config.yaml: no cluster-init' );
};

subtest 'k3s re-run without cluster_init: config.yaml\'s cluster-init is kept' => sub {
  reset_host( %up, etcd => 1, files => { $cfg => "token: t\ncluster-init: true\n" } );
  ok( eval { server('k3s'); 1 }, 'installs' ) or diag $@;
  is( has_cluster_init('k3s'), 'true', 'cluster-init: true kept' );
  is_deeply( [ grep { /cluster-init/ } logged('info') ],
    [ "Keeping cluster-init from $cfg (cluster_init not given)" ], '  with a log line' );

  for my $spelled ( '"true"', 'TRUE', '1' ) {
    reset_host( %up, etcd => 1, files => { $cfg => "token: t\ncluster-init: $spelled\n" } );
    ok( eval { server('k3s'); 1 }, "cluster-init: $spelled: installs" ) or diag $@;
    is( has_cluster_init('k3s'), 'true', '  kept as true' );
  }

  for my $off ( 'false', '"false"', '0' ) {
    reset_host( %up, sqlite => 1, files => { $cfg => "token: t\ncluster-init: $off\n" } );
    ok( eval { server('k3s'); 1 }, "cluster-init: $off: installs" ) or diag $@;
    is( has_cluster_init('k3s'), 'none', '  nothing to keep' );
  }

  reset_host( %up, sqlite => 1, files => { $cfg => "token: t\n" } );
  ok( eval { server('k3s'); 1 }, 'none in config.yaml: installs' ) or diag $@;
  is( has_cluster_init('k3s'), 'none', '  none written' );

  # Not set up (no service, no server/token): on a set-up server the
  # cluster-cidr check already dies on such a file (t/cluster-cidr-established.t).
  reset_host( version => $VERSION{k3s},
    files => { $cfg => "token: t: K10dead::server:s3cr3t\ncluster-init: true\n" } );
  ok( eval { server('k3s'); 1 }, 'unparsable leftover config.yaml: installs' ) or diag $@;
  is( has_cluster_init('k3s'), 'none', '  nothing kept' );
  is_deeply( [ grep { /cluster-init/ } logged('warn') ],
    [ "Could not parse $cfg as YAML (line 1), so a cluster-init in it is not kept: pass "
      . "cluster_init to keep it" ], '  with a warning naming the file and the line' );
  ok( !( grep { /s3cr3t/ } map { $_->[0] } @msg ), '  never its content: it holds the token' );

  reset_host( version => $VERSION{k3s}, files => { $cfg => "- cluster-init\n- true\n" } );
  ok( eval { server('k3s'); 1 }, 'config.yaml not a mapping: installs' ) or diag $@;
  is( has_cluster_init('k3s'), 'none', '  nothing kept' );
  is_deeply( [ grep { /cluster-init/ } logged('warn') ],
    [ "$cfg is not a YAML mapping, so a cluster-init in it is not kept: pass cluster_init to keep it" ],
    '  with a warning' );

  reset_host( %up, etcd => 1, files => { $cfg => "token: t\ncluster-init: true\n" } );
  ok( eval { server( 'k3s', server => 'https://cp1:6443' ); 1 }, 'a joining server: installs' ) or diag $@;
  is( has_cluster_init('k3s'), 'none', '  cluster-init not kept: a joining server has none' );
};

subtest 'k3s re-run with cluster_init 0 on etcd: dies, nothing touched' => sub {
  reset_host( %up, etcd => 1, files => { $cfg => "token: t\ncluster-init: true\n" } );
  ok( !eval { server( 'k3s', cluster_init => 0 ); 1 }, 'dies' );
  is( $@, "Refusing to install k3s with cluster_init => 0: the k3s server on this host runs "
    . "on embedded etcd (/var/lib/rancher/k3s/server/db/etcd), and K3s cannot go back from "
    . "etcd to SQLite. Pass cluster_init => 1 or leave it out. config.yaml is unchanged and "
    . "nothing was installed.\n", 'message: why and the way out' );
  is_deeply( [ touched() ], [], 'nothing written, installed or started' );

  reset_host( %up, etcd => 1, files => { $cfg => "token: t\n" } );
  ok( !eval { Rex::Rancher::Server::preflight_server( distribution => 'k3s', cluster_init => 0 ); 1 },
    'preflight_server dies the same' );
  like( $@, qr/^Refusing to install k3s with cluster_init => 0: /, '  same message' );

  reset_host( %up, etcd => 1, files => { $cfg => "token: t\n" } );
  ok( eval { server( 'k3s', cluster_init => 0, server => 'https://cp1:6443' ); 1 },
    'a joining server on etcd with cluster_init 0: installs (its datastore is the cluster\'s)' )
    or diag $@;
  ok( !( grep { m{server/db/} } @log ), '  the datastore is not asked' );
};

subtest 'k3s re-run with cluster_init 1 on SQLite: the conversion, with a warning' => sub {
  reset_host( %up, sqlite => 1, files => { $cfg => "token: t\n" } );
  ok( eval { server( 'k3s', cluster_init => 1 ); 1 }, 'installs' ) or diag $@;
  is( has_cluster_init('k3s'), 'true', 'cluster-init: true written' );
  is_deeply( [ grep { /SQLite/ } logged('warn') ],
    [ "cluster_init on the k3s server on this host, which runs on SQLite "
      . "(/var/lib/rancher/k3s/server/db/state.db): K3s converts its datastore to embedded "
      . "etcd when it restarts with cluster-init, and cannot go back to SQLite afterwards" ],
    '  a warning names the conversion' );
  ok( ( grep { /^systemctl restart --no-block k3s\z/ } @log ), '  and k3s is restarted onto it' );

  reset_host( %up, etcd => 1, files => { $cfg => "token: t\ncluster-init: true\n" } );
  ok( eval { server( 'k3s', cluster_init => 1 ); 1 }, 'already on etcd: installs' ) or diag $@;
  is_deeply( [ grep { /SQLite|etcd/ } logged('warn') ], [], '  without a warning' );

  reset_host( %up, sqlite => 1, files => { $cfg => "token: t\n" } );
  ok( eval { server( 'k3s', cluster_init => 0 ); 1 }, 'SQLite, cluster_init 0: installs' ) or diag $@;
  is_deeply( [ grep { /SQLite|etcd/ } logged('warn') ], [], '  without a warning' );
};

subtest 'preflight_server returns cluster_init' => sub {
  reset_host( version => $VERSION{k3s} );
  is( Rex::Rancher::Server::preflight_server( distribution => 'k3s', cluster_init => 'yes' )->{cluster_init},
    1, 'true: 1' );
  is( Rex::Rancher::Server::preflight_server( distribution => 'k3s', cluster_init => 0 )->{cluster_init},
    0, 'false: 0' );
  my $checked = Rex::Rancher::Server::preflight_server( distribution => 'k3s' );
  ok( exists $checked->{cluster_init} && !defined $checked->{cluster_init}, 'not given: undef' );
};

# ---- rke2 -------------------------------------------------------------------

subtest 'rke2: cluster_init 0 or none on etcd installs, nothing written or asked' => sub {
  my $rcfg = '/etc/rancher/rke2/config.yaml';
  for my $given ( [], [ cluster_init => 0 ] ) {
    reset_host( active => 1, version => $VERSION{rke2}, etcd => 1,
      files => { $rcfg => "token: t\ncluster-init: true\n" } );
    ok( eval { server( 'rke2', @{$given} ); 1 }, 'cluster_init ' . ( $given->[1] // 'not given' ) . ': installs' )
      or diag $@;
    is( has_cluster_init('rke2'), 'none', '  no cluster-init in config.yaml' );
    ok( !( grep { m{server/db/} } @log ), '  the datastore is not asked' );
  }
};

is_deeply( \@perl_warnings, [], 'no Perl warnings' );

done_testing;
