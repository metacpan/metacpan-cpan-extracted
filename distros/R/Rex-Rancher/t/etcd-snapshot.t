#!/usr/bin/env perl
use strict;
use warnings;
use Test::More;
use Digest::SHA qw( sha256_hex );
use MIME::Base64 qw( encode_base64 );

# -----------------------------------------------------------------------------
# k127 (kubernetes-ocp k483): save an etcd snapshot on a server with the
# distribution's own etcd-snapshot, stream the file to the caller over the
# exec channel (no SFTP, no local temp file), delete it on the host.
#
# - save: the name is checked before the host is touched; K3s on SQLite and a
#   host without a server on etcd are refused; the snapshot directory is
#   etcd-snapshot-dir from config.yaml (and its drop-ins), else the
#   distribution's default; the path returned is the one NAME-* file that is
#   new in it after the save, never a guess. S3 is off for this save
#   (--etcd-s3=false), so the file lands locally.
# - fetch: the path has to be a regular file directly in the snapshot
#   directory, no symlink, no `..`; read in chunks (dd | base64), checked
#   chunk by chunk for length and at the end against the host's sha256sum.
# - delete: the same path check, then `DIST etcd-snapshot delete`, then the
#   file has to be gone.
#
# run and the logger are faked. This proves the decisions, the commands and
# the byte handling -- not that a real RKE2/K3s writes its snapshot where and
# how these fakes do; only a live run does.
# -----------------------------------------------------------------------------

use Rex::Rancher::Etcd;
use Rex::Rancher::Distribution;

my $D = 'Rex::Rancher::Distribution';

my @perl_warnings;
$SIG{__WARN__} = sub { push @perl_warnings, @_ };

# %host:
#   etcd, sqlite      server/db/etcd, server/db/state.db there
#   config            path => content, for config.yaml and its drop-ins
#   dirs              directories there (the snapshot directory)
#   snaps             regular file path => content
#   links             symlink path => 1
#   save              code ref ($dist, $name) -> ( $output, $exit ); adds snaps
#   test_d_exit       exit status of every `test -d` of the snapshot
#                     directory once the save command ran
#   find_exit         exit status of every NAME-* listing once the save ran
#   sha               path => a sha256sum to report instead of the real one
#   chunk             code ref ($bytes, $n) -> what dd delivers for chunk $n
#   delete_keeps      the delete command leaves the file
#   delete_exit       exit status of the delete command
my ( @log, @msg, @unknown, %host );

sub q1 { my ( $w ) = @_; $w =~ s/'/'\\''/g; "'$w'" }

{
  no warnings 'redefine';
  *Rex::Commands::Run::run = sub {
    my ( $cmd ) = @_;
    push @log, $cmd;
    $? = 0;
    my $config = $host{config} // {};
    my $snaps  = $host{snaps}  //= {};
    my $links  = $host{links}  // {};
    my $fail   = sub { $? = ( $_[0] // 1 ) << 8; return $_[1] // '' };

    if ( $cmd =~ m{^test -d '([^']+)'\z} ) {
      my $p = $1;
      return $fail->( $host{test_d_exit} )
        if $host{test_d_exit} && $p =~ m{/snapshots\z} && grep { /etcd-snapshot save/ } @log;
      return $fail->() unless
        ( $host{etcd} && $p =~ m{\A/var/lib/rancher/(?:rke2|k3s)/server/db/etcd\z} )
        || $host{dirs}{$p}
        || ( $p =~ m{/config\.yaml\.d\z} && grep { m{\A\Q$p\E/} } keys %{$config} );
      return '';
    }
    if ( $cmd =~ m{^test ! -d '([^']+)'\z} ) {
      my $p = $1;
      return $fail->( $host{test_d_exit} )
        if $host{test_d_exit} && grep { /etcd-snapshot save/ } @log;
      return $fail->() if $host{dirs}{$p};
      return '';
    }
    if ( $cmd =~ m{^test -e '([^']+)'\z} ) {
      my $p = $1;
      return $fail->() unless exists $config->{$p}
        || ( $host{sqlite} && $p =~ m{\A/var/lib/rancher/k3s/server/db/state\.db\z} );
      return '';
    }
    if ( $cmd =~ m{^find '([^']+)' -mindepth 1 -maxdepth 1 ! -type d\z} ) {
      my $d = $1;
      return join "\n", grep { m{\A\Q$d\E/[^/]+\z} } sort keys %{$config};
    }
    if ( $cmd =~ m{^cat '([^']+)'\z} ) {
      return $fail->() unless exists $config->{$1};
      return $config->{$1};
    }
    if ( $cmd =~ m{^find -H '([^']+)' -mindepth 1 -maxdepth 1 -type f -name '([^']+)-\*'\z} ) {
      my ( $d, $prefix ) = ( $1, $2 );
      return $fail->( $host{find_exit} ) if $host{find_exit} && grep { /etcd-snapshot save/ } @log;
      return join "\n", grep { m{\A\Q$d\E/\Q$prefix\E-[^/]*\z} } sort keys %{$snaps};
    }
    if ( $cmd =~ m{^(rke2|k3s) etcd-snapshot save --etcd-s3=false --name '([^']+)' 2>&1\z} ) {
      my ( $out, $exit ) = $host{save} ? $host{save}->( $1, $2 ) : ( '', 0 );
      return $fail->( $exit, $out ) if $exit;
      return $out;
    }
    if ( $cmd =~ m{^test -f '([^']+)' && test ! -L '([^']+)'\z} && $1 eq $2 ) {
      return $fail->() unless exists $snaps->{$1} && !$links->{$1};
      return '';
    }
    if ( $cmd =~ m{^stat -c %s '([^']+)'\z} ) {
      return $fail->() unless exists $snaps->{$1};
      return length $snaps->{$1};
    }
    if ( $cmd =~ m{^sha256sum '([^']+)'\z} ) {
      return $fail->() unless exists $snaps->{$1};
      return ( $host{sha}{$1} // sha256_hex( $snaps->{$1} ) ) . "  $1";
    }
    if ( $cmd =~ m{^dd if='([^']+)' bs=(\d+) skip=(\d+) count=1 iflag=fullblock status=none \| base64 -w0\z} ) {
      my ( $p, $bs, $n ) = ( $1, $2, $3 );
      return '' unless exists $snaps->{$p};
      my $content = $snaps->{$p};
      my $bytes = $bs * $n < length $content ? substr( $content, $bs * $n, $bs ) : '';
      $bytes = $host{chunk}->( $bytes, $n ) if $host{chunk};
      return encode_base64( $bytes, '' );
    }
    if ( $cmd =~ m{^(rke2|k3s) etcd-snapshot delete --etcd-s3=false '([^']+)' 2>&1\z} ) {
      my $base = $2;
      unless ( $host{delete_keeps} ) {
        delete $snaps->{$_} for grep { m{/\Q$base\E\z} } keys %{$snaps};
      }
      return $fail->( $host{delete_exit}, "delete output\n" ) if $host{delete_exit};
      return "Snapshot $base deleted.\n";
    }
    if ( $cmd =~ m{^test -e '([^']+)' \|\| test -L '([^']+)'\z} && $1 eq $2 ) {
      return $fail->() unless exists $snaps->{$1} || $links->{$1};
      return '';
    }
    push @unknown, $cmd;
    return $fail->( 127, "unknown command in the fake: $cmd" );
  };
  *Rex::Logger::info = sub { push @msg, [ $_[0], $_[1] // 'info' ] };
}

sub reset_host { %host = @_; ( @log, @msg, @unknown ) = () }
sub logged     { my ( $level ) = @_; map { $_->[0] } grep { $_->[1] eq $level } @msg }
sub ran        { my ( $re ) = @_; scalar grep { $_ =~ $re } @log }

my %default_dir = map { $_ => "/var/lib/rancher/$_/server/db/snapshots" } qw( rke2 k3s );

# A save that writes NAME-NODE-TS (and anything in @extra) into $dir.
sub saves_into {
  my ( $dir, %o ) = @_;
  return sub {
    my ( $bin, $name ) = @_;
    my @new = $o{files} ? @{ $o{files} } : ( "$name-node1-1765756800" . ( $o{suffix} // '' ) );
    $host{snaps}{"$dir/$_"} = 'snapshot bytes' for @new;
    return ( "INFO Snapshot $name saved.\n", 0 );
  };
}

# ---- exports and the distribution's part ------------------------------------

subtest 'exports and etcd_snapshot_dir defaults' => sub {
  ok( defined &main::save_etcd_snapshot,   'save_etcd_snapshot exported' );
  ok( defined &main::fetch_etcd_snapshot,  'fetch_etcd_snapshot exported' );
  ok( defined &main::delete_etcd_snapshot, 'delete_etcd_snapshot exported' );
  for my $dist (qw( rke2 k3s )) {
    is( $D->new_for($dist)->default_etcd_snapshot_dir, $default_dir{$dist}, "$dist default_etcd_snapshot_dir" );
    reset_host();
    is( $D->new_for($dist)->etcd_snapshot_dir, $default_dir{$dist}, "$dist: no config.yaml: the default" );
  }
};

# ---- save ------------------------------------------------------------------

for my $dist (qw( rke2 k3s )) {
  my $dir = $default_dir{$dist};
  my $cfg = "/etc/rancher/$dist/config.yaml";

  subtest "$dist: save" => sub {
    reset_host( etcd => 1, dirs => { $dir => 1 }, save => saves_into($dir),
      config => { $cfg => "token: s3cr3t\n" } );
    my $path = eval { save_etcd_snapshot( distribution => $dist, name => 'ocp-20261215' ) };
    is( $path, "$dir/ocp-20261215-node1-1765756800", 'returns the new file' ) or diag $@;
    my @save = grep { /etcd-snapshot save/ } @log;
    is_deeply( \@save, [ "$dist etcd-snapshot save --etcd-s3=false --name 'ocp-20261215' 2>&1" ],
      "  ran $dist etcd-snapshot save once, S3 off, with the name" );
    my ($i_save)  = grep { $log[$_] =~ /etcd-snapshot save/ } 0 .. $#log;
    my @i_list    = grep { $log[$_] =~ /-type f -name 'ocp-20261215-\*'/ } 0 .. $#log;
    is( scalar @i_list, 2, '  listed NAME-* twice' );
    ok( @i_list == 2 && $i_list[0] < $i_save && $i_list[1] > $i_save, '  before and after the save' );
    ok( !grep( { /s3cr3t/ } map { $_->[0] } @msg ), '  config.yaml content never logged' );
    is_deeply( \@unknown, [], '  no command the fake does not know' );

    # An older file of the same name stays out of it.
    reset_host( etcd => 1, dirs => { $dir => 1 }, save => saves_into($dir),
      snaps => { "$dir/ocp-20261215-node1-1700000000" => 'old', "$dir/ocp-20261215x-node1-1" => 'x' } );
    is( eval { save_etcd_snapshot( distribution => $dist, name => 'ocp-20261215' ) },
      "$dir/ocp-20261215-node1-1765756800", 'an earlier NAME-* file: only the new one' ) or diag $@;

    reset_host( etcd => 1, dirs => { $dir => 1 }, save => saves_into( $dir, suffix => '.zip' ) );
    is( eval { save_etcd_snapshot( distribution => $dist, name => 'ocp' ) },
      "$dir/ocp-node1-1765756800.zip", 'etcd-snapshot-compress: the .zip file' ) or diag $@;

    # The default directory is created by the first save.
    reset_host( etcd => 1, save => sub { $host{dirs}{$dir} = 1; saves_into($dir)->(@_) } );
    is( eval { save_etcd_snapshot( distribution => $dist, name => 'first' ) },
      "$dir/first-node1-1765756800", 'no snapshot directory before the save: found after it' ) or diag $@;
  };

  subtest "$dist: save finds no new file, or more than one" => sub {
    reset_host( etcd => 1, dirs => { $dir => 1 }, save => sub { ( "ok\n", 0 ) } );
    ok( !eval { save_etcd_snapshot( distribution => $dist, name => 'ocp' ); 1 }, 'none: dies' );
    like( $@, qr/no new snapshot file ocp-\* in \Q$dir\E/i, '  naming the directory and pattern' );

    reset_host( etcd => 1, dirs => { $dir => 1 },
      save => saves_into( $dir, files => [ 'ocp-node1-1', 'ocp-node1-2' ] ) );
    ok( !eval { save_etcd_snapshot( distribution => $dist, name => 'ocp' ); 1 }, 'two: dies' );
    like( $@, qr/\Q$dir\E\/ocp-node1-1.*\Q$dir\E\/ocp-node1-2/s, '  naming both' );
  };

  subtest "$dist: save fails" => sub {
    reset_host( etcd => 1, dirs => { $dir => 1 },
      save => sub { ( join( '', map { "line $_\n" } 1 .. 40 ) . "FATA failed to save\n", 1 ) } );
    ok( !eval { save_etcd_snapshot( distribution => $dist, name => 'ocp' ); 1 }, 'non-zero exit: dies' );
    like( $@, qr/exited 1/, '  with the exit status' );
    like( $@, qr/FATA failed to save/, '  and the tail of the output' );
    unlike( $@, qr/^line 5$/m, '  only the tail' );
    is( ran(qr/-type f -name/), 2, '  listed again after it, for the files it left' );
  };

  subtest "$dist: a failure after the save names the files it left" => sub {
    my $class = 'Rex::Rancher::Etcd::SnapshotError';
    my $old   = "$dir/ocp-node1-1700000000";
    my $err;
    my $save = sub {
      my ( %h ) = @_;
      reset_host( etcd => 1, dirs => { $dir => 1 }, snaps => { $old => 'old' }, %h );
      $err = eval { save_etcd_snapshot( distribution => $dist, name => 'ocp' ); 1 } ? undef : $@;
      ok( ref $err && $err->isa($class), '  a SnapshotError' ) or diag $err;
      ok( !ran(qr/etcd-snapshot delete|^rm /), '  nothing deleted' );
      return ref $err ? $err : bless {}, 'No::Error';
    };

    # Two new files.
    my $e = $save->( save => saves_into( $dir, files => [ 'ocp-node1-2', 'ocp-node1-1' ] ) );
    ok( eval { $e->paths_known }, 'two new files: paths known' );
    is_deeply( eval { $e->paths }, [ "$dir/ocp-node1-1", "$dir/ocp-node1-2" ], '  both, not the older one' );
    is( "$e", "More than one new snapshot file ocp-* in $dir after $dist etcd-snapshot save,"
      . " so which one this save wrote is unknown: $dir/ocp-node1-1, $dir/ocp-node1-2\n",
      '  the text as before' );

    # Non-zero exit after the file was written.
    my $writes_then_fails = sub { saves_into($dir)->(@_); ( "FATA boom\n", 1 ) };
    $e = $save->( save => $writes_then_fails );
    ok( eval { $e->paths_known }, 'non-zero exit after writing: paths known' );
    is_deeply( eval { $e->paths }, [ "$dir/ocp-node1-1765756800" ], '  the written file' );
    is( "$e", "$dist etcd-snapshot save exited 1, no snapshot taken:\n  FATA boom\n", '  the text as before' );

    # Non-zero exit, nothing written.
    $e = $save->( save => sub { ( "FATA boom\n", 1 ) } );
    ok( eval { $e->paths_known }, 'non-zero exit, nothing written: paths known' );
    is_deeply( eval { $e->paths }, [], '  none' );

    # Exit 0 and no new file: it was written somewhere else.
    $e = $save->( save => sub { ( "ok\n", 0 ) } );
    ok( ref $e && !eval { $e->paths_known }, 'exit 0, no new file: paths unknown' );
    is( eval { $e->paths }, undef, '  undef, not an empty list' );
    like( "$e", qr/\ANo new snapshot file ocp-\* in \Q$dir\E after/, '  the text as before' );

    # The listing after the save fails itself.
    for my $case (
      [ 'find fails'                  => ( find_exit   => 1 ) ],
      [ 'test -d fails on the channel' => ( test_d_exit => 255 ) ],
    ) {
      my ( $what, %h ) = @{$case};
      $e = $save->( save => saves_into($dir), %h );
      ok( ref $e && !eval { $e->paths_known }, "$what after the save: paths unknown" );
      is( eval { $e->paths }, undef, '  undef, not an empty list' );
      like( "$e", qr/\ACould not list \Q$dir\E \((?:find exited \d+|test -d failed)\)\n\z/, '  naming the listing' );

      $e = $save->( save => $writes_then_fails, %h );
      ok( ref $e && !eval { $e->paths_known }, "$what after a failed save: paths unknown" );
      like( "$e", qr/\A$dist etcd-snapshot save exited 1,.*FATA boom/s, '  the failed save stays the message' );
    }

    # The channel dies while the save runs: it may still be writing.
    $e = $save->( save => sub { saves_into($dir)->(@_); die "connection lost\n" } );
    ok( ref $e && !eval { $e->paths_known }, 'run dies during the save: paths unknown' );
    is( "$e", "connection lost\n", '  its own text' );

    # What the client prints when the server failed: only an error ID, the
    # reason is in the server's log (k3s v1.37.3+k3s1, pkg/util/apierrors.go).
    # "another save is running" and a failed upload after the write look alike.
    my $client = 'time="2026-12-24T09:00:00Z" level=fatal msg="Error: see server log for details:'
      . ' Internal error occurred: etcd-snapshot error ID 04711"' . "\n";
    my $text = "$dist etcd-snapshot save exited 1, no snapshot taken:\n  $client";
    my $new  = "$dir/ocp-node1-1765756800";

    $e = $save->( save => sub { saves_into($dir)->(@_); ( $client, 1 ) } );
    ok( ref $e && !eval { $e->paths_known }, 'server error ID: paths unknown' );
    is( eval { $e->paths }, undef, '  undef' );
    is_deeply( eval { $e->new_files }, [$new], '  new_files names what is new, not the older one' );
    like( "$e", qr/\A\Q$text\E.*cannot be told.*unknown origin: \Q$new\E\n\z/s,
      '  the text: as before, then the files and that their origin is unclear' );

    $e = $save->( save => sub { ( $client, 1 ) } );
    ok( ref $e && !eval { $e->paths_known }, 'server error ID, nothing new: paths unknown' );
    is_deeply( eval { $e->new_files }, [], '  new_files empty' );
    like( "$e", qr/No new ocp-\* file in \Q$dir\E was listed/, '  said so' );

    $e = $save->( save => sub { saves_into($dir)->(@_); ( $client, 1 ) }, find_exit => 1 );
    ok( ref $e && !eval { $e->paths_known }, 'server error ID, listing fails: paths unknown' );
    is( eval { $e->new_files }, undef, '  new_files undef' );
    like( "$e", qr/\A\Q$text\E.*could not be listed/s, '  said so' );

    # new_files in the other failures after the save.
    $e = $save->( save => saves_into( $dir, files => [ 'ocp-node1-1', 'ocp-node1-2' ] ) );
    is_deeply( eval { $e->new_files }, [ "$dir/ocp-node1-1", "$dir/ocp-node1-2" ], 'two new files: new_files' );
    $e = $save->( save => $writes_then_fails );
    is_deeply( eval { $e->new_files }, [$new], 'non-zero exit, no error ID: new_files' );
    $e = $save->( save => sub { ( "ok\n", 0 ) } );
    is_deeply( eval { $e->new_files }, [], 'exit 0, no new file: new_files empty' );
    $e = $save->( save => saves_into($dir), find_exit => 1 );
    is( eval { $e->new_files }, undef, 'listing fails: new_files undef' );
    $e = $save->( save => sub { die "connection lost\n" } );
    is( eval { $e->new_files }, undef, 'run dies: new_files undef' );

    # A failure before the save is no SnapshotError: nothing was written.
    reset_host();
    ok( !eval { save_etcd_snapshot( distribution => $dist, name => 'ocp' ); 1 } && !ref $@,
      'refused before the save: a plain string' );
  };

  subtest "$dist: etcd-snapshot-dir from config.yaml" => sub {
    reset_host( etcd => 1, dirs => { '/srv/etcd-snaps' => 1 }, save => saves_into('/srv/etcd-snaps'),
      config => { $cfg => "token: s3cr3t\netcd-snapshot-dir: /srv/etcd-snaps/\n" } );
    is( eval { save_etcd_snapshot( distribution => $dist, name => 'ocp' ) },
      '/srv/etcd-snaps/ocp-node1-1765756800', 'config.yaml: that directory (trailing / dropped)' ) or diag $@;
    ok( !ran(qr/\Q$dir\E/), '  the default directory is not looked at' );

    reset_host( etcd => 1, dirs => { '/srv/b' => 1 }, save => saves_into('/srv/b'),
      config => { $cfg => "etcd-snapshot-dir: /srv/a\n", "$cfg.d/50-snap.yaml" => "etcd-snapshot-dir: /srv/b\n" } );
    is( eval { save_etcd_snapshot( distribution => $dist, name => 'ocp' ) },
      '/srv/b/ocp-node1-1765756800', 'a config.yaml.d drop-in wins, as in the distribution' ) or diag $@;

    for my $bad ( 'snaps', '/srv/../etc', "[ /a, /b ]" ) {
      reset_host( etcd => 1, save => saves_into('/srv'), config => { $cfg => "etcd-snapshot-dir: $bad\n" } );
      ok( !eval { save_etcd_snapshot( distribution => $dist, name => 'ocp' ); 1 }, "etcd-snapshot-dir $bad: dies" );
      like( $@, qr/etcd-snapshot-dir/, '  naming the key' );
      ok( !ran(qr/etcd-snapshot save/), '  before the save' );
    }

    reset_host( etcd => 1, config => { $cfg => "token: s3cr3t\n  bad: [\n" } );
    ok( !eval { save_etcd_snapshot( distribution => $dist, name => 'ocp' ); 1 }, 'unparsable config.yaml: dies' );
    unlike( $@, qr/s3cr3t/, '  never quoting its content' );
    ok( !ran(qr/etcd-snapshot save/), '  before the save' );
  };

  subtest "$dist: no server on etcd" => sub {
    reset_host();
    ok( !eval { save_etcd_snapshot( distribution => $dist, name => 'ocp' ); 1 }, 'nothing set up: dies' );
    like( $@, qr/no \Q$dist\E server on embedded etcd/i, '  saying so' );
    ok( !ran(qr/etcd-snapshot/), '  nothing run' );
  };
}

subtest 'k3s on SQLite' => sub {
  reset_host( sqlite => 1 );
  ok( !eval { save_etcd_snapshot( distribution => 'k3s', name => 'ocp' ); 1 }, 'dies' );
  like( $@, qr/SQLite/, '  naming SQLite' );
  like( $@, qr/cluster_init/, '  and the way out' );
  ok( !ran(qr/etcd-snapshot|find /), '  nothing listed or run' );

  reset_host( sqlite => 1 );
  ok( !eval { save_etcd_snapshot( distribution => 'rke2', name => 'ocp' ); 1 }, 'rke2 with a state.db only: dies' );
  unlike( $@, qr/SQLite/, '  not as SQLite: rke2 has none' );
};

subtest 'save: name and distribution checked before the host' => sub {
  for my $bad ( undef, '', '-x', '.x', 'a b', 'a;rm -rf /', 'a/b', '../x', "a\nb", 'a*', "a'b", 'x' x 101 ) {
    reset_host( etcd => 1 );
    ok( !eval { save_etcd_snapshot( distribution => 'k3s', name => $bad ); 1 },
      'name ' . ( defined $bad ? "'" . ( $bad =~ s/\n/\\n/r ) . "'" : 'undef' ) . ': dies' );
    like( $@, qr/name/, '  about the name' );
    is_deeply( \@log, [], '  before the host is touched' );
  }
  for my $good ( 'a', 'ocp-20261215', 'Ocp_1.2-x', 'x' x 100 ) {
    reset_host( etcd => 1, dirs => { $default_dir{k3s} => 1 }, save => saves_into( $default_dir{k3s} ) );
    ok( eval { save_etcd_snapshot( distribution => 'k3s', name => $good ); 1 }, "name '$good': taken" ) or diag $@;
  }

  reset_host( etcd => 1 );
  ok( !eval { save_etcd_snapshot( distribution => 'microk8s', name => 'ocp' ); 1 }, 'unknown distribution: dies' );
  like( $@, qr/^Unknown distribution: microk8s/, '  naming it' );
  is_deeply( \@log, [], '  before the host is touched' );

  reset_host( etcd => 1, dirs => { $default_dir{rke2} => 1 }, save => saves_into( $default_dir{rke2} ) );
  is( eval { save_etcd_snapshot( name => 'ocp' ) }, "$default_dir{rke2}/ocp-node1-1765756800",
    'rke2 is the default distribution' ) or diag $@;
};

# ---- fetch -----------------------------------------------------------------

# Every byte value, newlines and NULs, not a multiple of the chunk size.
my $content = join '', map { chr( ( $_ * 7 + 3 ) % 256 ) } 0 .. 4096 * 2 + 1234;

for my $dist (qw( rke2 k3s )) {
  my $dir  = $default_dir{$dist};
  my $path = "$dir/ocp-node1-1765756800";

  subtest "$dist: fetch to a filehandle and to a code ref" => sub {
    reset_host( snaps => { $path => $content } );
    my $buf = '';
    open my $fh, '>', \$buf or die;
    binmode $fh;
    my $got = eval { fetch_etcd_snapshot( distribution => $dist, path => $path, to => $fh, chunk_size => 4096 ) };
    close $fh;
    ok( $got, 'to a filehandle: returns' ) or diag $@;
    ok( $buf eq $content, '  the bytes, unchanged' );
    is_deeply( $got, { path => $path, size => length $content, sha256 => sha256_hex($content) },
      '  path, size and sha256' );
    is( ran(qr/^dd /), 3, '  in three chunks' );
    is_deeply( [ map { /skip=(\d+)/ ? $1 : () } @log ], [ 0, 1, 2 ], '  one after the other' );
    ok( ran(qr/^sha256sum /), '  compared with the host\'s sha256sum' );
    is_deeply( \@unknown, [], '  no command the fake does not know' );

    reset_host( snaps => { $path => $content } );
    my @chunks;
    $got = eval { fetch_etcd_snapshot( distribution => $dist, path => $path, to => sub { push @chunks, $_[0] },
      chunk_size => 4096 ) };
    ok( $got, 'to a code ref: returns' ) or diag $@;
    is_deeply( [ map { length } @chunks ], [ 4096, 4096, 1235 ], '  called once per chunk' );
    ok( join( '', @chunks ) eq $content, '  the bytes, unchanged' );
    is( $got->{sha256}, sha256_hex($content), '  sha256' );

    my $exact = substr( $content, 0, 8192 );
    reset_host( snaps => { $path => $exact } );
    @chunks = ();
    ok( eval { fetch_etcd_snapshot( distribution => $dist, path => $path, to => sub { push @chunks, $_[0] },
      chunk_size => 4096 ); 1 }, 'a multiple of the chunk size' ) or diag $@;
    is( scalar @chunks, 2, '  no empty chunk after it' );

    reset_host( snaps => { $path => $content } );
    @chunks = ();
    ok( eval { fetch_etcd_snapshot( distribution => $dist, path => $path, to => sub { push @chunks, $_[0] } ); 1 },
      'default chunk size' ) or diag $@;
    like( $log[ ( grep { $log[$_] =~ /^dd / } 0 .. $#log )[0] ], qr/ bs=1048576 /, '  1 MiB' );
    is( scalar @chunks, 1, '  one chunk for a small file' );

    reset_host( snaps => { $path => '' } );
    @chunks = ();
    $got = eval { fetch_etcd_snapshot( distribution => $dist, path => $path, to => sub { push @chunks, $_[0] } ) };
    is( $got && $got->{size}, 0, 'an empty file: size 0' ) or diag $@;
    is( scalar @chunks, 0, '  nothing delivered' );
  };

  subtest "$dist: fetch integrity" => sub {
    reset_host( snaps => { $path => $content }, sha => { $path => 'ab' x 32 } );
    my $n = 0;
    ok( !eval { fetch_etcd_snapshot( distribution => $dist, path => $path, to => sub { $n++ }, chunk_size => 4096 ); 1 },
      'sha256 mismatch: dies' );
    like( $@, qr/sha256/i, '  naming it' );
    like( $@, qr/discard/i, '  telling the caller to discard what it got' );

    reset_host( snaps => { $path => $content }, chunk => sub { $_[1] == 1 ? substr( $_[0], 0, 100 ) : $_[0] } );
    my @chunks;
    ok( !eval { fetch_etcd_snapshot( distribution => $dist, path => $path, to => sub { push @chunks, $_[0] },
      chunk_size => 4096 ); 1 }, 'a short chunk: dies' );
    like( $@, qr/short read|got 100 bytes/i, '  saying so' );
    like( $@, qr/discard/i, '  discard' );
    is( scalar @chunks, 1, '  the short chunk is not delivered' );

    reset_host( snaps => { $path => $content }, chunk => sub { $_[1] == 0 ? "x$_[0]" : $_[0] } );
    ok( !eval { fetch_etcd_snapshot( distribution => $dist, path => $path, to => sub { }, chunk_size => 4096 ); 1 },
      'a long chunk: dies' );

    reset_host( snaps => { $path => $content }, chunk => sub { my $b = $_[0]; substr( $b, 10, 1 ) ^= "\x01"; $b } );
    ok( !eval { fetch_etcd_snapshot( distribution => $dist, path => $path, to => sub { }, chunk_size => 4096 ); 1 },
      'a flipped bit: dies on the sha256' );
    like( $@, qr/sha256/i, '  naming it' );
  };

  subtest "$dist: fetch refuses a path outside the snapshot directory" => sub {
    my %bad = (
      'another directory'   => '/tmp/ocp-node1-1',
      'the token'           => "/var/lib/rancher/$dist/server/token",
      'with ..'             => "$dir/../token",
      'a subdirectory'      => "$dir/sub/ocp-node1-1",
      'relative'            => "ocp-node1-1",
      'the directory'       => $dir,
      'double slash'        => "/var/lib/rancher/$dist/server/db//snapshots/ocp-node1-1",
      'shell characters'    => "$dir/ocp;reboot",
      'a leading dash'      => "$dir/-rf",
      'undef'               => undef,
    );
    for my $what ( sort keys %bad ) {
      reset_host( snaps => { ( defined $bad{$what} ? ( $bad{$what} => 'x' ) : () ) } );
      ok( !eval { fetch_etcd_snapshot( distribution => $dist, path => $bad{$what}, to => sub { } ); 1 }, "$what: dies" );
      like( $@, qr/path/i, '  about the path' );
      ok( !ran(qr/^(?:dd|stat|sha256sum) /), '  before anything is read' );
    }

    reset_host( snaps => { "$dir/ocp-node1-1" => 'x' }, links => { "$dir/ocp-node1-1" => 1 } );
    ok( !eval { fetch_etcd_snapshot( distribution => $dist, path => "$dir/ocp-node1-1", to => sub { } ); 1 },
      'a symlink: dies' );
    like( $@, qr/not a regular file/i, '  saying so' );
    ok( !ran(qr/^(?:dd|stat|sha256sum) /), '  before anything is read' );

    reset_host();
    ok( !eval { fetch_etcd_snapshot( distribution => $dist, path => "$dir/ocp-node1-1", to => sub { } ); 1 },
      'not there: dies' );
    ok( !ran(qr/^(?:dd|stat|sha256sum) /), '  before anything is read' );

    my $cfg = "/etc/rancher/$dist/config.yaml";
    reset_host( snaps => { $path => $content, '/srv/snaps/ocp-node1-1' => $content },
      config => { $cfg => "etcd-snapshot-dir: /srv/snaps\n" } );
    ok( !eval { fetch_etcd_snapshot( distribution => $dist, path => $path, to => sub { } ); 1 },
      'the default directory when config.yaml names another: dies' );
    ok( eval { fetch_etcd_snapshot( distribution => $dist, path => '/srv/snaps/ocp-node1-1', to => sub { } ); 1 },
      '  the configured one: fetched' ) or diag $@;
  };
}

subtest 'fetch: options checked before the host' => sub {
  my $path = "$default_dir{k3s}/ocp-node1-1";
  my $closed;
  open $closed, '<', \'' or die;
  close $closed;
  for my $case (
    [ 'no to',              {} ],
    [ 'to a string',        { to => 'file.db' } ],
    [ 'to a hash',          { to => {} } ],
    [ 'to a closed handle', { to => $closed } ],
    [ 'chunk_size 0',       { to => sub { }, chunk_size => 0 } ],
    [ 'chunk_size -1',      { to => sub { }, chunk_size => -1 } ],
    [ 'chunk_size 1.5',     { to => sub { }, chunk_size => 1.5 } ],
    [ 'chunk_size abc',     { to => sub { }, chunk_size => 'abc' } ],
    [ 'chunk_size 1023',    { to => sub { }, chunk_size => 1023 } ],
    [ 'chunk_size 64 MiB',  { to => sub { }, chunk_size => 64 * 1024 * 1024 } ],
  ) {
    my ( $what, $o ) = @{$case};
    reset_host( snaps => { $path => 'x' } );
    ok( !eval { fetch_etcd_snapshot( distribution => 'k3s', path => $path, %{$o} ); 1 }, "$what: dies" );
    like( $@, $what =~ /chunk/ ? qr/chunk_size/ : qr/\bto\b/, '  naming the option' );
    is_deeply( \@log, [], '  before the host is touched' );
  }
  reset_host( snaps => { $path => 'x' } );
  ok( !eval { fetch_etcd_snapshot( distribution => 'microk8s', path => $path, to => sub { } ); 1 },
    'unknown distribution: dies' );
  is_deeply( \@log, [], '  before the host is touched' );

  reset_host( snaps => { $path => 'x' } );
  ok( eval { fetch_etcd_snapshot( distribution => 'k3s', path => $path, to => sub { }, chunk_size => 1024 ); 1 },
    'chunk_size 1024: taken' ) or diag $@;
  reset_host( snaps => { $path => 'x' } );
  ok( eval { fetch_etcd_snapshot( distribution => 'k3s', path => $path, to => sub { }, chunk_size => 16 * 1024 * 1024 ); 1 },
    'chunk_size 16 MiB: taken' ) or diag $@;
};

# ---- delete ----------------------------------------------------------------

for my $dist (qw( rke2 k3s )) {
  my $dir  = $default_dir{$dist};
  my $path = "$dir/ocp-node1-1765756800.zip";

  subtest "$dist: delete" => sub {
    reset_host( snaps => { $path => 'x', "$dir/other-node1-1" => 'y' } );
    is( eval { delete_etcd_snapshot( distribution => $dist, path => $path ) }, 1, 'returns 1' ) or diag $@;
    is_deeply( [ grep { /etcd-snapshot delete/ } @log ],
      [ "$dist etcd-snapshot delete --etcd-s3=false 'ocp-node1-1765756800.zip' 2>&1" ],
      "  $dist etcd-snapshot delete with the file name, S3 off" );
    ok( !exists $host{snaps}{$path}, '  the file is gone' );
    ok( exists $host{snaps}{"$dir/other-node1-1"}, '  nothing else' );
    ok( ran(qr/^test -e '\Q$path\E' \|\| test -L /), '  checked afterwards' );
    is_deeply( \@unknown, [], '  no command the fake does not know' );

    reset_host( snaps => { $path => 'x' }, delete_keeps => 1 );
    ok( !eval { delete_etcd_snapshot( distribution => $dist, path => $path ); 1 }, 'still there afterwards: dies' );
    like( $@, qr/still there/i, '  saying so' );

    reset_host( snaps => { $path => 'x' }, delete_keeps => 1, delete_exit => 1 );
    ok( !eval { delete_etcd_snapshot( distribution => $dist, path => $path ); 1 }, 'command fails, file stays: dies' );
    like( $@, qr/delete output/, '  with its output' );

    reset_host( snaps => { $path => 'x' }, delete_exit => 1 );
    is( eval { delete_etcd_snapshot( distribution => $dist, path => $path ) }, 1,
      'command fails, file gone: returns 1' ) or diag $@;
    ok( scalar( grep { /exited 1/ } logged('warn') ), '  with a warning' );

    for my $bad ( "$dir/../token", "/tmp/ocp-node1-1", "$dir/sub/x" ) {
      reset_host( snaps => { $bad => 'x' } );
      ok( !eval { delete_etcd_snapshot( distribution => $dist, path => $bad ); 1 }, "$bad: dies" );
      ok( !ran(qr/etcd-snapshot delete|^rm /), '  nothing deleted' );
    }

    reset_host( snaps => { $path => 'x' }, links => { $path => 1 } );
    ok( !eval { delete_etcd_snapshot( distribution => $dist, path => $path ); 1 }, 'a symlink: dies' );
    ok( !ran(qr/etcd-snapshot delete/), '  nothing deleted' );
  };
}

is_deeply( \@perl_warnings, [], 'no Perl warnings' );

done_testing;
