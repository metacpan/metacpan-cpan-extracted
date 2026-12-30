#!/usr/bin/env perl
use strict;
use warnings;
use Test::More;
use Digest::SHA qw( sha256_hex );
use MIME::Base64 qw( decode_base64 );

# -----------------------------------------------------------------------------
# k128 (kubernetes-ocp k484): the per-host steps of an etcd restore in
# Rex::Rancher::Etcd. OCP keeps the order across hosts.
#
# - upload_etcd_snapshot: the counterpart of fetch. Bytes from a filehandle
#   or a code ref go to the host over the exec channel, base64 on the command
#   line into `base64 -d >>`, chunk by chunk, into a temporary file in the
#   snapshot directory that is 0600 from the moment it exists; then the
#   host's sha256sum must match what was sent (and a sha256 given), else the
#   temporary file is removed and it dies; then mv into place. An existing
#   target is refused. One chunk's command stays well under MAX_ARG_STRLEN
#   (128 KiB on Linux), the limit of the single `sh -c CMD` argument.
# - reset_etcd_cluster: only with the server service stopped, only a regular
#   file directly in the snapshot directory; `timeout DIST server
#   --cluster-reset --cluster-reset-restore-path=PATH --etcd-s3=false`, and
#   the membership-reset line K3s logs (k3s pkg/etcd/etcd.go, shared by RKE2)
#   decides success; a timeout, a missing line and the reset-flag refusal die.
# - wipe_etcd_db: only with the service stopped; server/db moved aside to
#   server/db.before-reset-UNIXTS (default) or removed with backup => 0.
#
# run and the logger are faked. This proves the decisions, the commands and
# the byte handling -- not that a real RKE2/K3s restores; only a live run does.
# -----------------------------------------------------------------------------

use Rex::Rancher::Etcd;
use Rex::Rancher::Distribution;

my @perl_warnings;
$SIG{__WARN__} = sub { push @perl_warnings, @_ };

my %SERVICE = ( rke2 => 'rke2-server', k3s => 'k3s' );
my %DIR     = map { $_ => "/var/lib/rancher/$_/server/db/snapshots" } qw( rke2 k3s );
my %DB      = map { $_ => "/var/lib/rancher/$_/server/db" } qw( rke2 k3s );

# %host:
#   state        what `systemctl is-active SERVICE` prints (default inactive)
#   config       path => content (config.yaml and its drop-ins)
#   dirs         directories there
#   files        regular file path => content
#   modes        path => mode a file or directory was created with
#   links        symlink path => 1
#   sha          path => a sha256sum to report instead of the real one
#   append_fail  chunk number (from 0) whose `base64 -d >>` fails
#   reset        code ref ($bin, $timeout, $path) -> ( $output, $exit )
#   mv_fail      the mv fails
my ( @log, @msg, @unknown, %host, @chunks );

{
  no warnings 'redefine';
  *Rex::Commands::Run::run = sub {
    my ( $cmd ) = @_;
    push @log, $cmd;
    $? = 0;
    my $config = $host{config} // {};
    my $files  = $host{files}  //= {};
    my $dirs   = $host{dirs}   //= {};
    my $links  = $host{links}  // {};
    my $fail   = sub { $? = ( $_[0] // 1 ) << 8; return $_[1] // '' };

    if ( $cmd =~ m{^systemctl is-active (\S+) 2>/dev/null\z} ) {
      my $state = $host{state} // 'inactive';
      $? = ( $state eq 'active' ? 0 : 3 ) << 8;
      return "$state\n";
    }
    # etcd_snapshot_dir: config.yaml and its drop-ins; datastore: state.db.
    if ( $cmd =~ m{^test -e '([^']+)'\z} ) {
      return $fail->() unless exists $config->{$1} || exists $files->{$1} || $dirs->{$1};
      return '';
    }
    if ( $cmd =~ m{^test -d '([^']+)'\z} ) {
      my $p = $1;
      return $fail->() unless $dirs->{$p}
        || ( $p =~ m{/config\.yaml\.d\z} && grep { m{\A\Q$p\E/} } keys %{$config} );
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
    if ( $cmd =~ m{^mkdir -p -- '([^']+)' && umask 077 && mkdir -p -- '([^']+)'\z} ) {
      $dirs->{$_} = 1 for $1, $2;
      $host{modes}{$2} = '0700';
      return '';
    }
    if ( $cmd =~ m{^test -e '([^']+)' \|\| test -L '([^']+)'\z} && $1 eq $2 ) {
      my $p = $1;
      return $fail->() unless exists $files->{$p} || $dirs->{$p} || $links->{$p};
      return '';
    }
    if ( $cmd =~ m{^umask 077 && set -C && : > '([^']+)'\z} ) {
      return $fail->( 2, "cannot create $1: File exists\n" ) if exists $files->{$1};
      $files->{$1} = '';
      $host{modes}{$1} = '0600';
      return '';
    }
    if ( $cmd =~ m{^printf %s '([A-Za-z0-9+/=]*)' \| base64 -d >> '([^']+)'\z} ) {
      my ( $b64, $p ) = ( $1, $2 );
      my $n = scalar @chunks;
      push @chunks, decode_base64($b64);
      return $fail->( 1, "base64: write error: No space left on device\n" )
        if defined $host{append_fail} && $host{append_fail} == $n;
      return $fail->( 1, "no such file\n" ) unless exists $files->{$p};
      $files->{$p} .= $chunks[-1];
      return '';
    }
    if ( $cmd =~ m{^sha256sum '([^']+)'\z} ) {
      return $fail->() unless exists $files->{$1};
      return ( $host{sha}{$1} // sha256_hex( $files->{$1} ) ) . "  $1";
    }
    if ( $cmd =~ m{^rm -f -- '([^']+)'\z} ) {
      delete $files->{$1};
      return '';
    }
    if ( $cmd =~ m{^mv -T -- '([^']+)' '([^']+)'\z} ) {
      my ( $from, $to ) = ( $1, $2 );
      return $fail->( 1, "mv: cannot move\n" ) if $host{mv_fail};
      if ( exists $files->{$from} ) { $files->{$to} = delete $files->{$from} }
      elsif ( delete $dirs->{$from} ) { $dirs->{$to} = 1 }
      else { return $fail->( 1, "mv: cannot stat '$from'\n" ) }
      return '';
    }
    if ( $cmd =~ m{^rm -rf -- '([^']+)'\z} ) {
      delete $dirs->{$1};
      return '';
    }
    if ( $cmd =~ m{^test -f '([^']+)' && test ! -L '([^']+)'\z} && $1 eq $2 ) {
      return $fail->() unless exists $files->{$1} && !$links->{$1};
      return '';
    }
    if ( $cmd =~ m{^timeout -k 60 (\d+) (rke2|k3s) server --cluster-reset --cluster-reset-restore-path='([^']+)' --etcd-s3=false 2>&1\z} ) {
      my ( $out, $exit ) = $host{reset} ? $host{reset}->( $2, $1, $3 ) : ( '', 0 );
      return $fail->( $exit, $out ) if $exit;
      return $out;
    }
    push @unknown, $cmd;
    return $fail->( 127, "unknown command in the fake: $cmd" );
  };
  *Rex::Logger::info = sub { push @msg, [ $_[0], $_[1] // 'info' ] };
}

sub reset_host { %host = @_; ( @log, @msg, @unknown, @chunks ) = () }
sub logged     { my ( $level ) = @_; map { $_->[0] } grep { $_->[1] eq $level } @msg }
sub ran        { my ( $re ) = @_; scalar grep { $_ =~ $re } @log }
sub first_at   { my ( $re ) = @_; ( grep { $log[$_] =~ $re } 0 .. $#log )[0] }

# A code ref handing out $content in pieces of $size bytes.
sub pieces {
  my ( $content, $size ) = @_;
  my $at = 0;
  return sub {
    return if $at >= length $content;
    my $piece = substr( $content, $at, $size );
    $at += length $piece;
    return $piece;
  };
}

# Binary, every byte value, not a multiple of anything.
my $SNAP = join '', map { chr( $_ % 256 ) } 0 .. 3700;

# The line K3s logs once the reset is done (pkg/etcd/etcd.go, through
# signals.RequestShutdown), as RKE2 and K3s print it to stderr.
my $RESET_LINE = 'time="2026-12-15T04:00:00Z" level=error msg="Shutdown request received: '
  . '\"Managed etcd cluster membership has been reset, restart without --cluster-reset flag now. '
  . 'Backup and delete ${datadir}/server/db on each peer etcd server and rejoin the nodes\""';

subtest 'exports' => sub {
  ok( defined &main::upload_etcd_snapshot, 'upload_etcd_snapshot exported' );
  ok( defined &main::reset_etcd_cluster,   'reset_etcd_cluster exported' );
  ok( defined &main::wipe_etcd_db,         'wipe_etcd_db exported' );
  is( Rex::Rancher::Distribution->new_for($_)->server_db_dir, $DB{$_}, "$_ server_db_dir" ) for qw( rke2 k3s );
};

# ---- upload ------------------------------------------------------------------

for my $dist (qw( rke2 k3s )) {
  my $dir = $DIR{$dist};

  subtest "$dist: upload across several chunks" => sub {
    reset_host( dirs => { $dir => 1 } );
    my $got = eval {
      upload_etcd_snapshot( distribution => $dist, name => 'ocp-20261215-cp1-1765756800',
        from => pieces( $SNAP, 700 ), chunk_size => 1024 );
    };
    my $target = "$dir/ocp-20261215-cp1-1765756800";
    is_deeply( $got, { path => $target, size => length $SNAP, sha256 => sha256_hex($SNAP) },
      'returns path, size and sha256' ) or diag $@;
    is( $host{files}{$target}, $SNAP, '  the file on the host holds exactly the bytes sent' );
    is( scalar @chunks, 4, '  3701 bytes at chunk_size 1024: four appends' );
    is_deeply( [ map { length } @chunks ], [ 1024, 1024, 1024, 629 ], '  re-chunked to chunk_size, whatever the source hands out' );
    is( join( '', @chunks ), $SNAP, '  what reached base64 -d, in order, is the snapshot' );

    my ($tmp) = grep { m{\A\Q$dir\E/\.} } keys %{ $host{modes} };
    ok( defined $tmp, '  a temporary file in the snapshot directory' );
    like( $tmp // '', qr{\A\Q$dir\E/\.ocp-20261215-cp1-1765756800\.upload-[0-9a-f]+\z},
      '  hidden, named after the target' );
    is( $host{modes}{ $tmp // '' }, '0600', '  created 0600 (umask 077, noclobber)' );
    my $create = first_at(qr/^umask 077 && set -C && : > /);
    my $append = first_at(qr/base64 -d >> /);
    my $sum    = first_at(qr/^sha256sum /);
    my $mv     = first_at(qr/^mv -T -- /);
    ok( defined $create && defined $append && $create < $append, '  created before the first byte goes in' );
    ok( $append < $sum && $sum < $mv, '  then the host\'s sha256sum, then mv into place' );
    ok( !exists $host{files}{ $tmp // '' }, '  the temporary file is gone' );
    ok( !ran(qr/^mkdir /), '  an existing snapshot directory is not created' );
    is_deeply( \@unknown, [], '  no command the fake does not know' );
  };

  subtest "$dist: upload from a filehandle, with a matching sha256" => sub {
    reset_host( dirs => { $dir => 1 } );
    open my $fh, '<', \$SNAP or die;
    my $got = eval {
      upload_etcd_snapshot( distribution => $dist, name => 'snap.db', from => $fh,
        sha256 => uc sha256_hex($SNAP), chunk_size => 2048 );
    };
    is( $got && $got->{sha256}, sha256_hex($SNAP), 'uploaded, sha256 given in upper case accepted' ) or diag $@;
    is( $host{files}{"$dir/snap.db"}, $SNAP, '  the bytes on the host' );
    is( scalar @chunks, 2, '  two chunks of at most 2048 bytes' );
  };

  subtest "$dist: upload: default chunk size and the command-line limit" => sub {
    my $big = 'x' x ( 64 * 1024 + 1 );
    reset_host( dirs => { $dir => 1 } );
    ok( eval { upload_etcd_snapshot( distribution => $dist, name => 'big', from => pieces( $big, 100_000 ) ) },
      'uploaded with the default chunk size' ) or diag $@;
    is_deeply( [ map { length } @chunks ], [ 65536, 1 ], '  default: 64 KiB per chunk' );

    # The largest chunk allowed, with a long snapshot directory: one command
    # line, which is one argv string to the remote sh -c, stays well under
    # MAX_ARG_STRLEN (131072 with the NUL) and leaves room for Rex's wrapper.
    my $long = '/srv/' . ( 'd' x 200 ) . '/snapshots';
    reset_host( dirs => { $long => 1 }, config => { "/etc/rancher/$dist/config.yaml" => "etcd-snapshot-dir: $long\n" } );
    ok( eval { upload_etcd_snapshot( distribution => $dist, name => 'max', from => pieces( 'y' x 92160, 92160 ),
      chunk_size => 92160 ) }, 'chunk_size 92160 (90 KiB) is accepted' ) or diag $@;
    my ($line) = grep { /base64 -d >> / } @log;
    cmp_ok( length( $line // '' ), '<', 131072 - 4096, '  its command line stays 4 KiB under MAX_ARG_STRLEN' );
    is( $host{files}{"$long/max"}, 'y' x 92160, '  etcd-snapshot-dir from config.yaml is the target directory' );
  };

  subtest "$dist: upload: host sha256 mismatch" => sub {
    my $wrong = '0' x 64;
    # Whatever the temporary file is called, the host reports another sum.
    reset_host( dirs => { $dir => 1 }, sha => Tie::SHA->new($wrong) );
    ok( !eval { upload_etcd_snapshot( distribution => $dist, name => 'snap', from => pieces( $SNAP, 4096 ) ); 1 },
      'dies' );
    like( $@, qr/sha256.*$wrong|$wrong.*sha256/s, '  naming the host\'s sum' );
    ok( ran(qr/^rm -f -- '\Q$dir\E\/\.snap\.upload-/), '  the temporary file is removed' );
    is_deeply( [ grep { m{\A\Q$dir\E/} } keys %{ $host{files} } ], [], '  nothing left in the directory' );
    ok( !ran(qr/^mv /), '  nothing moved into place' );
  };

  subtest "$dist: upload: sha256 given does not match what was sent" => sub {
    reset_host( dirs => { $dir => 1 } );
    ok( !eval { upload_etcd_snapshot( distribution => $dist, name => 'snap', from => pieces( $SNAP, 4096 ),
      sha256 => 'a' x 64 ); 1 }, 'dies' );
    like( $@, qr/a{64}/, '  naming the sha256 given' );
    like( $@, qr/\Q${\ sha256_hex($SNAP)}\E/, '  and the one of what was sent' );
    ok( ran(qr/^rm -f -- /), '  the temporary file is removed' );
    ok( !exists $host{files}{"$dir/snap"}, '  no target' );
  };

  subtest "$dist: upload: refusals before the host is touched" => sub {
    my @bad = (
      [ 'no name',          { from => pieces( 'x', 1 ) } ],
      [ 'name with a /',    { name => 'a/b', from => pieces( 'x', 1 ) } ],
      [ 'leading dot',      { name => '.hidden', from => pieces( 'x', 1 ) } ],
      [ 'leading dash',     { name => '-rf', from => pieces( 'x', 1 ) } ],
      [ 'shell character',  { name => "a'b", from => pieces( 'x', 1 ) } ],
      [ 'no from',          { name => 'snap' } ],
      [ 'from a string',    { name => 'snap', from => 'file.db' } ],
      [ 'from a hashref',   { name => 'snap', from => {} } ],
      [ 'chunk_size 1023',  { name => 'snap', from => pieces( 'x', 1 ), chunk_size => 1023 } ],
      [ 'chunk_size 92161', { name => 'snap', from => pieces( 'x', 1 ), chunk_size => 92161 } ],
      [ 'chunk_size 1.5k',  { name => 'snap', from => pieces( 'x', 1 ), chunk_size => '1536.5' } ],
      [ 'sha256 too short', { name => 'snap', from => pieces( 'x', 1 ), sha256 => 'abc' } ],
      [ 'sha256 not hex',   { name => 'snap', from => pieces( 'x', 1 ), sha256 => 'g' x 64 } ],
      [ 'unknown distribution', { name => 'snap', from => pieces( 'x', 1 ), distribution => 'k8s' } ],
    );
    for my $case (@bad) {
      my ( $what, $o ) = @$case;
      reset_host( dirs => { $dir => 1 } );
      ok( !eval { upload_etcd_snapshot( distribution => $dist, %$o ); 1 }, "$what: dies" );
      is_deeply( \@log, [], "  $what: nothing run on the host" );
    }
  };

  subtest "$dist: upload: an existing target is refused" => sub {
    reset_host( dirs => { $dir => 1 }, files => { "$dir/snap" => 'old' } );
    ok( !eval { upload_etcd_snapshot( distribution => $dist, name => 'snap', from => pieces( $SNAP, 4096 ) ); 1 },
      'dies' );
    like( $@, qr/\Q$dir\E\/snap.*already there/, '  naming the file' );
    ok( !ran(qr/^umask 077/), '  no temporary file created' );
    is( $host{files}{"$dir/snap"}, 'old', '  the file is untouched' );

    reset_host( dirs => { $dir => 1 }, links => { "$dir/snap" => 1 } );
    ok( !eval { upload_etcd_snapshot( distribution => $dist, name => 'snap', from => pieces( $SNAP, 4096 ) ); 1 },
      'a symlink of that name: dies too' );
  };

  subtest "$dist: upload: the snapshot directory" => sub {
    reset_host();
    ok( eval { upload_etcd_snapshot( distribution => $dist, name => 'snap', from => pieces( $SNAP, 4096 ) ) },
      'the default directory, missing: uploaded' ) or diag $@;
    ok( ran(qr{^mkdir -p -- '/var/lib/rancher/\Q$dist\E' && umask 077 && mkdir -p -- '\Q$dir\E'\z}),
      '  created: the data dir as the host would, the rest 0700 as RKE2/K3s create it' );
    ok( first_at(qr/^mkdir /) < first_at(qr/^umask 077 && set -C/), '  before the temporary file' );
    is( $host{files}{"$dir/snap"}, $SNAP, '  the bytes there' );

    my $custom = '/srv/etcd-snapshots';
    reset_host( config => { "/etc/rancher/$dist/config.yaml" => "etcd-snapshot-dir: $custom\n" } );
    ok( !eval { upload_etcd_snapshot( distribution => $dist, name => 'snap', from => pieces( $SNAP, 4096 ) ); 1 },
      'a configured etcd-snapshot-dir that is missing: dies' );
    like( $@, qr/\Q$custom\E.*(?:not there|does not exist)/, '  naming it' );
    ok( !ran(qr/^mkdir |^umask /), '  nothing created' );
  };

  subtest "$dist: upload: a failing source, a failing append, nothing to send" => sub {
    reset_host( dirs => { $dir => 1 } );
    my $n = 0;
    my $src = sub { die "decrypt failed\n" if ++$n == 3; return 'z' x 1024 };
    ok( !eval { upload_etcd_snapshot( distribution => $dist, name => 'snap', from => $src, chunk_size => 1024 ); 1 },
      'a source that dies: dies' );
    like( $@, qr/decrypt failed/, '  with its error' );
    ok( ran(qr/^rm -f -- /), '  the temporary file is removed' );
    is_deeply( [ grep { m{\A\Q$dir\E/} } keys %{ $host{files} } ], [], '  nothing left' );

    reset_host( dirs => { $dir => 1 }, append_fail => 1 );
    ok( !eval { upload_etcd_snapshot( distribution => $dist, name => 'snap', from => pieces( $SNAP, 4096 ),
      chunk_size => 1024 ); 1 }, 'an append that fails on the host: dies' );
    like( $@, qr/No space left on device/, '  with the host\'s output' );
    ok( ran(qr/^rm -f -- /), '  the temporary file is removed' );
    is( scalar @chunks, 2, '  nothing sent after the failing chunk' );

    reset_host( dirs => { $dir => 1 } );
    ok( !eval { upload_etcd_snapshot( distribution => $dist, name => 'snap', from => sub { return } ); 1 },
      'an empty source: dies' );
    like( $@, qr/nothing|empty|no bytes/i, '  saying so' );
    ok( ran(qr/^rm -f -- /), '  the temporary file is removed' );

    reset_host( dirs => { $dir => 1 }, mv_fail => 1 );
    ok( !eval { upload_etcd_snapshot( distribution => $dist, name => 'snap', from => pieces( $SNAP, 4096 ) ); 1 },
      'a failing mv: dies' );
    ok( ran(qr/^rm -f -- /), '  the temporary file is removed' );
  };
}

# ---- reset -------------------------------------------------------------------

for my $dist (qw( rke2 k3s )) {
  my $dir  = $DIR{$dist};
  my $path = "$dir/ocp-20261215-cp1-1765756800";
  my %snap = ( dirs => { $dir => 1 }, files => { $path => 'snap' } );

  subtest "$dist: reset_etcd_cluster" => sub {
    my @args;
    reset_host( %snap, reset => sub { @args = @_; ( "INFO starting\n$RESET_LINE\n", 0 ) } );
    is( eval { reset_etcd_cluster( distribution => $dist, path => $path ) }, 1, 'the reset line: returns 1' )
      or diag $@;
    is_deeply( \@args, [ $dist, 600, $path ], '  default timeout 600, the path' );
    is_deeply( [ grep { /--cluster-reset/ } @log ],
      [ "timeout -k 60 600 $dist server --cluster-reset --cluster-reset-restore-path='$path' --etcd-s3=false 2>&1" ],
      '  one run: S3 off, output captured' );
    my $state = first_at(qr/^systemctl is-active \Q$SERVICE{$dist}\E /);
    ok( defined $state && $state < first_at(qr/--cluster-reset/), '  the service state is asked first' );
    ok( !ran(qr/^systemctl (?:start|restart|enable)/), '  the service is not started' );

    reset_host( %snap, reset => sub { @args = @_; ( "$RESET_LINE\n", 0 ) } );
    is( eval { reset_etcd_cluster( distribution => $dist, path => $path, timeout => 1800 ) }, 1,
      'timeout => 1800' ) or diag $@;
    is( $args[1], 1800, '  handed to timeout' );

    reset_host( %snap, reset => sub { ( "$RESET_LINE\nlevel=fatal msg=\"shutdown: context deadline\"\n", 1 ) } );
    is( eval { reset_etcd_cluster( distribution => $dist, path => $path ) }, 1,
      'the reset line but a non-zero exit: returns 1' ) or diag $@;
    like( join( "\n", logged('warn') ), qr/exited 1/, '  with a warning' );
  };

  subtest "$dist: reset_etcd_cluster dies" => sub {
    reset_host( %snap, reset => sub { ( "INFO restoring\n", 124 ) } );
    ok( !eval { reset_etcd_cluster( distribution => $dist, path => $path ); 1 }, 'timeout (exit 124): dies' );
    like( $@, qr/600 s/, '  naming the timeout' );
    like( $@, qr/INFO restoring/, '  with the output tail' );

    reset_host( %snap, reset => sub { ( "INFO restoring\n", 137 ) } );
    ok( !eval { reset_etcd_cluster( distribution => $dist, path => $path, timeout => 30 ); 1 },
      'killed after the grace (exit 137): dies' );
    like( $@, qr/30 s/, '  naming the timeout' );

    reset_host( %snap, reset => sub {
      ( "level=fatal msg=\"Error: cannot perform cluster-reset while server URL is set - remove server from configuration before resetting\"\n", 1 ) } );
    ok( !eval { reset_etcd_cluster( distribution => $dist, path => $path ); 1 }, 'no reset line: dies' );
    like( $@, qr/cannot perform cluster-reset while server URL is set/, '  with the output tail' );

    reset_host( %snap, reset => sub { ( "INFO all fine\n", 0 ) } );
    ok( !eval { reset_etcd_cluster( distribution => $dist, path => $path ); 1 }, 'exit 0 without the line: dies too' );

    reset_host( %snap, reset => sub {
      ( "level=fatal msg=\"Error: Managed etcd cluster membership was previously reset, please remove the "
        . "cluster-reset flag and start $dist normally. If you need to perform another cluster reset, you must "
        . "first manually delete the file at /var/lib/rancher/$dist/server/db/reset-flag\"\n", 1 ) } );
    ok( !eval { reset_etcd_cluster( distribution => $dist, path => $path ); 1 }, 'the reset-flag refusal: dies' );
    like( $@, qr/start_server/, '  saying to start the service normally first' );
    like( $@, qr{server/db/reset-flag}, '  with the output tail' );

    for my $state (qw( active activating )) {
      reset_host( %snap, state => $state, reset => sub { ( "$RESET_LINE\n", 0 ) } );
      ok( !eval { reset_etcd_cluster( distribution => $dist, path => $path ); 1 }, "service $state: dies" );
      like( $@, qr/stop_server/, '  naming stop_server' );
      ok( !ran(qr/--cluster-reset/), '  no reset run' );
    }

    reset_host( %snap, reset => sub { ( "$RESET_LINE\n", 0 ) } );
    for my $bad ( '/tmp/snap', "$dir/../snap", 'snap', "$dir/sub/snap", "$dir/-rf" ) {
      ok( !eval { reset_etcd_cluster( distribution => $dist, path => $bad ); 1 }, "path $bad: dies" );
    }
    ok( !ran(qr/--cluster-reset/), '  no reset run' );

    reset_host( %snap, links => { $path => 1 }, reset => sub { ( "$RESET_LINE\n", 0 ) } );
    ok( !eval { reset_etcd_cluster( distribution => $dist, path => $path ); 1 }, 'a symlink: dies' );
    reset_host( dirs => { $dir => 1 }, reset => sub { ( "$RESET_LINE\n", 0 ) } );
    ok( !eval { reset_etcd_cluster( distribution => $dist, path => $path ); 1 }, 'a missing file: dies' );
    ok( !ran(qr/--cluster-reset/), '  no reset run' );

    for my $bad ( 0, -5, 'ten', '1.5' ) {
      reset_host( %snap );
      ok( !eval { reset_etcd_cluster( distribution => $dist, path => $path, timeout => $bad ); 1 },
        "timeout $bad: dies" );
      is_deeply( \@log, [], '  before the host is touched' );
    }
  };
}

# ---- wipe --------------------------------------------------------------------

for my $dist (qw( rke2 k3s )) {
  my $db   = $DB{$dist};
  # A server on embedded etcd: server/db with etcd/ in it.
  my %etcd = ( $db => 1, "$db/etcd" => 1 );

  subtest "$dist: wipe_etcd_db" => sub {
    reset_host( dirs => {%etcd} );
    my $moved = eval { wipe_etcd_db( distribution => $dist ) };
    like( $moved // $@, qr{\A\Q$db\E\.before-reset-\d+\z}, 'backup by default: returns where db/ went' );
    ok( defined $moved && $host{dirs}{$moved}, '  moved there' );
    ok( !$host{dirs}{$db}, '  server/db is gone' );
    ok( ran(qr{^mv -T -- '\Q$db\E' '\Q$db\E\.before-reset-\d+'\z}), '  with mv -T' );
    ok( !ran(qr/^rm /), '  nothing removed' );
    my $state = first_at(qr/^systemctl is-active \Q$SERVICE{$dist}\E /);
    ok( defined $state && $state < first_at(qr/^mv /), '  the service state is asked first' );

    reset_host( dirs => {%etcd} );
    my @r = ( eval { wipe_etcd_db( distribution => $dist, backup => 0 ) } );
    is_deeply( \@r, [undef], 'backup => 0: returns undef' ) or diag $@;
    is_deeply( [ grep { /^rm / } @log ], ["rm -rf -- '$db'"], '  rm -rf of exactly server/db, no glob' );
    ok( !$host{dirs}{$db}, '  gone' );
    ok( !ran(qr/^mv /), '  nothing moved' );

    reset_host();
    @r = ( eval { wipe_etcd_db( distribution => $dist ) } );
    is_deeply( \@r, [undef], 'no server/db: returns undef' ) or diag $@;
    ok( !ran(qr/^mv |^rm /), '  nothing moved or removed' );
    like( join( "\n", logged('info') ), qr/\Q$db\E/, '  a log line naming it' );
  };

  # Only an etcd member's server/db is wiped: on K3s without cluster-init it
  # holds the SQLite datastore, the only copy of the cluster; without etcd/
  # or state.db (an external datastore, something unknown) it is not ours.
  subtest "$dist: wipe_etcd_db refuses a server/db that is not etcd's" => sub {
    my @cases = (
      ( $dist eq 'k3s'
        ? [ 'K3s on SQLite', { dirs => { $db => 1 }, files => { "$db/state.db" => 'x' } }, qr/SQLite/ ]
        : () ),
      [ 'no etcd/ in it', { dirs => { $db => 1 } }, qr/\Q$db\E.*etcd/s ],
    );
    for my $case (@cases) {
      my ( $what, $host, $re ) = @$case;
      for my $backup ( 1, 0 ) {
        reset_host(%$host);
        ok( !eval { wipe_etcd_db( distribution => $dist, backup => $backup ); 1 }, "$what, backup => $backup: dies" );
        like( $@, $re, '  saying why' );
        ok( !ran(qr/^mv |^rm /), '  nothing moved or removed' );
        ok( $host{dirs}{$db}, '  server/db still there' );
      }
    }
  };

  subtest "$dist: wipe_etcd_db dies" => sub {
    for my $state (qw( active activating )) {
      reset_host( dirs => {%etcd}, state => $state );
      ok( !eval { wipe_etcd_db( distribution => $dist ); 1 }, "service $state: dies" );
      like( $@, qr/stop_server/, '  naming stop_server' );
      ok( !ran(qr/^mv |^rm /), '  nothing moved or removed' );
      ok( $host{dirs}{$db}, '  server/db still there' );
    }

    reset_host( dirs => {%etcd}, mv_fail => 1 );
    ok( !eval { wipe_etcd_db( distribution => $dist ); 1 }, 'a failing mv: dies' );

    # The backup name is taken: the same second twice.
    no warnings 'redefine';
    local *Rex::Rancher::Etcd::_now = sub { 1765756800 };
    reset_host( dirs => { %etcd, "$db.before-reset-1765756800" => 1 } );
    ok( !eval { wipe_etcd_db( distribution => $dist ); 1 }, 'the backup name already there: dies' );
    like( $@, qr/\Q$db\E\.before-reset-1765756800/, '  naming it' );
    ok( !ran(qr/^mv |^rm /), '  nothing moved or removed' );
  };
}

is_deeply( \@perl_warnings, [], 'no Perl warnings' );

done_testing;

# A sha map that reports $wrong for any path asked.
package Tie::SHA;
sub new { my ( $class, $wrong ) = @_; my %h; tie %h, $class, $wrong; return \%h }
sub TIEHASH { my ( $class, $wrong ) = @_; bless { wrong => $wrong }, $class }
sub FETCH   { $_[0]{wrong} }
sub EXISTS  { 1 }
