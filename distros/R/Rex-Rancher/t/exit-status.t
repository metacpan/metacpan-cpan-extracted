#!/usr/bin/env perl
use strict;
use warnings;
use Test::More;

# -----------------------------------------------------------------------------
# k133: what Rex's run leaves in $? differs by connection type. Local, OpenSSH
# and Net::SSH2 leave the plain exit code (3), Rex::LibSSH leaves it shifted
# (3 << 8). Every decision and every message has to read both.
#
# Faked run for both forms; the last subtest goes through Rex's real local
# exec, with harmless commands.
# -----------------------------------------------------------------------------

use Rex::Commands::Run ();
use Rex::Rancher::ExitStatus ();
use Rex::Rancher::Etcd;
use Rex::Rancher::Server ();
use Rex::Rancher::Uninstall;

my ( @msg, @perl_warnings );
$SIG{__WARN__} = sub { push @perl_warnings, @_ };

# run faked: the first matching [ regex, exit code, output ] answers, else
# exit 0 and no output. $shift: the form, 0 (plain) or 8 (Rex::LibSSH).
sub fake_run {
  my ( $shift, @answers ) = @_;
  return sub {
    my ( $cmd, @args ) = @_;
    my ( $code, $out ) = ( 0, '' );
    for my $a (@answers) {
      next unless $cmd =~ $a->[0];
      ( $code, $out ) = ( $a->[1], $a->[2] // '' );
      last;
    }
    my ($cb) = grep { ref $_ eq 'CODE' } @args;
    $out = $cb->( $out, '' ) if $cb;
    $? = $code << $shift;
    return $out;
  };
}

no warnings 'redefine';
local *Rex::Logger::info = sub { push @msg, [ $_[0], $_[1] // 'info' ] };
sub warned { join "\n", map { $_->[0] } grep { $_->[1] eq 'warn' } @msg }

subtest 'exit_code' => sub {
  for my $case ( [ 0, 0 ], [ 1, 1 ], [ 3, 3 ], [ 255, 255 ], [ 1 << 8, 1 ], [ 3 << 8, 3 ], [ 255 << 8, 255 ] ) {
    is( Rex::Rancher::ExitStatus::exit_code( $case->[0] ), $case->[1], "$case->[0] => $case->[1]" );
  }
};

for my $shift ( 0, 8 ) {
  my $form = $shift ? '3 << 8' : '3';

  subtest "uninstall_node, \$? = $form" => sub {
    local *Rex::Commands::Run::run = fake_run( $shift, [ qr/./, 3 ] );
    ok( !eval { uninstall_node(); 1 }, 'a failed uninstall dies' );
    like( $@, qr/failed \(exit 3\)/, '  with the exit code' );
  };

  subtest "Cilium probe, \$? = $form" => sub {
    @msg = ();
    local *Rex::Commands::Run::run = fake_run( $shift, [ qr/./, 3 ] );
    ok( eval { Rex::Rancher::Uninstall->check_cilium_residue; 1 }, 'goes on' ) or diag $@;
    like( warned(), qr/Could not check this host .*the probe exited 3\)/, '  but not as a clean host' );

    # After clearing: a probe that did not run is no clean host either.
    my @probes = ( [ 0, "cilium_host\n" ], [ 3, '' ] );
    my $probe  = Rex::Rancher::Uninstall->cilium_residue_probe_cmd;
    local *Rex::Rancher::Uninstall::cilium_residue_in = sub { $_[1] =~ /(\S+)/g };
    local *Rex::Commands::Run::run = sub {
      my ( $cmd ) = @_;
      my ( $code, $out ) = $cmd eq $probe ? @{ shift @probes } : ( 0, '' );
      $? = $code << $shift;
      return $out;
    };
    ok( !eval { Rex::Rancher::Uninstall->check_cilium_residue( clean => 1 ); 1 }, 'cleared, probe fails: dies' );
    like( $@, qr/could not check the host afterwards \(the probe exited 3\)/, '  naming the exit code' );
  };

  subtest "messages, \$? = $form" => sub {
    local *Rex::Commands::Run::run = fake_run( $shift,
      [ qr/^test -d '.*snapshots'/, 0 ],
      [ qr/^find /, 3 ] );
    ok( !eval { Rex::Rancher::Etcd::_list_snapshots( '/x/snapshots', 'ocp' ); 1 }, 'a failed listing dies' );
    like( $@, qr/find exited 3\)/, '  naming the exit code' );

    # A warning that depends on the code: delete fails, the file is gone.
    @msg = ();
    my $path = '/var/lib/rancher/k3s/server/db/snapshots/ocp-node1-1';
    local *Rex::Commands::Run::run = fake_run( $shift,
      [ qr/etcd-snapshot delete/, 3 ],
      [ qr/^test -f /, 0 ],
      [ qr/^test /, 1 ] );
    is( eval { delete_etcd_snapshot( distribution => 'k3s', path => $path ) }, 1, 'delete returns' ) or diag $@;
    like( warned(), qr/is gone, but k3s etcd-snapshot delete exited 3:/, '  with a warning' );

    local *Rex::Rancher::Server::run = fake_run( $shift,
      [ qr/^command -v /, 0, "/usr/local/bin/k3s-killall.sh\n" ],
      [ qr/killall/, 3 ] );
    local *Rex::Rancher::Distribution::service_running = sub { 'active' };
    ok( !eval { Rex::Rancher::Server::stop_server( distribution => 'k3s' ); 1 }, 'stop_server dies' );
    like( $@, qr/\(exited 3\)/, '  naming the exit code' );
  };

  subtest "cluster reset timeout, exit 124 and 137, form " . ( $shift ? 'shifted' : 'plain' ) => sub {
    local *Rex::Rancher::Distribution::service_running = sub { undef };
    for my $code ( 124, 137 ) {
      local *Rex::Commands::Run::run = fake_run( $shift,
        [ qr/--cluster-reset/, $code ],
        [ qr/^test -f /, 0 ],
        [ qr/^test /, 1 ] );
      ok( !eval { reset_etcd_cluster( distribution => 'k3s',
        path => '/var/lib/rancher/k3s/server/db/snapshots/ocp-node1-1' ); 1 }, "exit $code: dies" );
      like( $@, qr/did not finish within 600 s \(timeout, exited $code\)/, '  as a timeout' );
    }
  };
}

subtest "Rex's real local exec" => sub {
  plan skip_all => 'needs /bin/sh' if $^O eq 'MSWin32' || !-x '/bin/sh';

  Rex::Commands::Run::run( q{sh -c 'exit 3'}, auto_die => 0 );
  my $status = $?;
  is( Rex::Rancher::ExitStatus::exit_code($status), 3, 'exit 3 is read as 3' );

  @msg = ();
  local *Rex::Rancher::Uninstall::cilium_residue_probe_cmd = sub { q{sh -c 'exit 3'} };
  ok( eval { Rex::Rancher::Uninstall->check_cilium_residue; 1 }, 'a probe that fails: goes on' ) or diag $@;
  like( warned(), qr/the probe exited 3\)/, '  saying it did not run' );
};

is_deeply( \@perl_warnings, [], 'no Perl warnings' );

done_testing;
