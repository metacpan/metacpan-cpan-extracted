# ABSTRACT: Save, fetch and delete RKE2/K3s etcd snapshots, and restore one into a cluster

package Rex::Rancher::Etcd;
our $VERSION = '0.005';
use v5.14.4;
use warnings;

use Digest::SHA ();
use MIME::Base64 qw( decode_base64 encode_base64 );
use Rex::Commands::Run ();
use Rex::Logger ();
use Rex::Rancher::Distribution;
use Rex::Rancher::Etcd::SnapshotError;
use Rex::Rancher::ExitStatus ();
use Scalar::Util qw( openhandle );

require Rex::Exporter;
use base qw(Rex::Exporter);

use vars qw(@EXPORT);

@EXPORT = qw(
  save_etcd_snapshot
  fetch_etcd_snapshot
  delete_etcd_snapshot
  upload_etcd_snapshot
  reset_etcd_cluster
  wipe_etcd_db
);

# k127 (kubernetes-ocp k483). The distribution's own etcd-snapshot does the
# snapshot; this module finds the file it wrote, brings it home over the exec
# channel and removes it. Verified against v1.37.3+k3s1 / v1.37.3+rke2r1
# (rke2's etcd-snapshot is k3s' pkg/cli/etcdsnapshot): the CLI only posts the
# request to the server's supervisor, which writes NAME-NODE-UNIXTS (+ .zip
# with etcd-snapshot-compress) into its etcd-snapshot-dir; S3 is used for the
# request only when the CLI's own etcd-s3 is on, so --etcd-s3=false keeps it
# local even when config.yaml configures S3; delete takes file names.

# A snapshot name: it goes into a root shell and a file name, and K3s
# appends -NODE-UNIXTS to it.
use constant SNAPSHOT_NAME => qr/\A[A-Za-z0-9][A-Za-z0-9._-]{0,99}\z/;

# A snapshot file name as K3s writes them: NAME-NODE-UNIXTS[.zip], node names
# are DNS names. Never a leading dash, never a shell character.
use constant SNAPSHOT_FILE => qr/\A[A-Za-z0-9][A-Za-z0-9._-]*\z/;

# One chunk is one exec round trip, held twice in memory (base64 and bytes).
use constant DEFAULT_CHUNK_SIZE => 1024 * 1024;
use constant MIN_CHUNK_SIZE     => 1024;
use constant MAX_CHUNK_SIZE     => 16 * 1024 * 1024;

# Upload (k128): one chunk is one command line, base64 in it, and the whole
# line is the one argument of the remote `sh -c`, which Linux caps at
# MAX_ARG_STRLEN (32 pages: 131072 bytes with its NUL at 4 KiB pages). 90
# KiB raw is 120 KiB of base64, which leaves room for the paths, Rex's
# LC_ALL/PATH prefix and a sudo wrapper. Not an execve argument itself:
# printf is a builtin of sh.
use constant UPLOAD_DEFAULT_CHUNK_SIZE => 64 * 1024;
use constant UPLOAD_MAX_CHUNK_SIZE     => 90 * 1024;

# The temporary file next to the target adds 21 characters; 255 is the
# file name limit of every Linux file system.
use constant UPLOAD_NAME_MAX => 200;

# What `timeout` exits with when it stopped the command: 124 after the TERM,
# 137 (128 + KILL) when the command outlived the -k grace too.
use constant RESET_KILL_AFTER => 60;
use constant DEFAULT_RESET_TIMEOUT => 600;

# K3s' pkg/etcd/etcd.go Reset() hands this to signals.RequestShutdown once the
# snapshot is restored and the membership reset, which logs it; RKE2 runs
# the same code. The process then exits 0.
use constant RESET_DONE => qr/Managed etcd cluster membership has been reset, restart without --cluster-reset flag now/;
# K3s' pkg/cluster/managed.go, for --cluster-reset without a restore path
# while server/db/reset-flag is there. Not reached with a restore path in
# the v1.30.0, v1.32.0, v1.34.1 and v1.37.3 sources; kept for a release that
# checks it there too.
use constant RESET_FLAG => qr/Managed etcd cluster membership was previously reset/;



sub save_etcd_snapshot {
  my ( %opts ) = @_;
  my $dist = Rex::Rancher::Distribution->new_for($opts{distribution});
  my $name = _check_snapshot_name($opts{name});

  _require_etcd($dist);
  my $dir = $dist->etcd_snapshot_dir;
  my %before = map { $_ => 1 } _list_snapshots($dir, $name);

  Rex::Logger::info('Saving etcd snapshot '.$name.' on the '.$dist->label.' server in '.$dir);
  # From here on a snapshot file may be on the host: every die carries what
  # is known about it (k130).
  my ( $out, $status );
  eval {
    $out = Rex::Commands::Run::run(_etcd_snapshot_cmd($dist, 'save', '--name '._quote($name)).' 2>&1',
      auto_die => 0);
    $status = $?;
    1;
  } or _die_save("$@");    # it may still be writing: nothing to list yet

  # undef when the listing itself fails, never an empty list
  my $new = eval { [ grep { !$before{$_} } _list_snapshots($dir, $name) ] };
  my $list_error = $@;

  if ($status) {
    my $message = $dist->binary.' etcd-snapshot save exited '.Rex::Rancher::ExitStatus::exit_code($status)
      . ', no snapshot taken:'."\n"._tail($out);
    # A failure in the server comes back as "etcd-snapshot error ID NNNNN"
    # only, the reason is in its log (k3s v1.37.3, pkg/util/apierrors.go):
    # a save refused because another one runs looks like one that failed
    # after writing, so no new file is known to be this save's (k130).
    if ( $out =~ /etcd-snapshot error ID/ ) {
      _die_save($message.'The server gives only an error ID (its log has the reason), so whether a'
        . ' new file is this save\'s cannot be told. '
        . ( !$new ? 'The directory '.$dir.' could not be listed.'
          : @{$new} ? 'New '.$name.'-* files in '.$dir.', of unknown origin: '.join(', ', @{$new})
          : 'No new '.$name.'-* file in '.$dir.' was listed.' )."\n",
        new_files => $new);
    }
    _die_save($message, paths => $new, new_files => $new);
  }
  _die_save("$list_error") unless $new;
  # Exit 0 and nothing new: the file is somewhere else, not nowhere.
  _die_save('No new snapshot file '.$name.'-* in '.$dir.' after '.$dist->binary.' etcd-snapshot save'
    . ' (is etcd-snapshot-dir in config.yaml what the running server was started with?)'."\n",
    new_files => $new) unless @{$new};
  _die_save('More than one new snapshot file '.$name.'-* in '.$dir.' after '.$dist->binary
    . ' etcd-snapshot save, so which one this save wrote is unknown: '.join(', ', @{$new})."\n",
    paths => $new, new_files => $new) if @{$new} > 1;

  Rex::Logger::info('Saved etcd snapshot '.$new->[0]);
  return $new->[0];
}


sub fetch_etcd_snapshot {
  my ( %opts ) = @_;
  my $dist  = Rex::Rancher::Distribution->new_for($opts{distribution});
  my $sink  = _sink($opts{to});
  my $chunk = _check_chunk_size($opts{chunk_size});
  my $path  = _check_snapshot_path($opts{path});

  _check_snapshot_file($dist, $path);
  my $size = _remote_size($path);
  my $want = _remote_sha256($path);

  Rex::Logger::info('Fetching etcd snapshot '.$path.' ('.$size.' bytes)');
  my $sha = Digest::SHA->new(256);
  my $got = 0;
  for ( my $n = 0; $got < $size; $n++ ) {
    my $bytes  = _read_chunk($path, $chunk, $n);
    my $expect = $size - $got < $chunk ? $size - $got : $chunk;
    die 'Short read of '.$path.' at byte '.$got.': got '.length($bytes).' bytes, expected '
      . $expect.'. Discard what was received: it is not the snapshot.'."\n"
      unless length $bytes == $expect;
    $sha->add($bytes);
    $sink->($bytes);
    $got += $expect;
  }
  my $have = $sha->hexdigest;
  die 'The sha256 of what was received from '.$path.' ('.$have.') is not the host\'s ('.$want
    . '). Discard what was received: it is not the snapshot.'."\n" unless $have eq $want;

  Rex::Logger::info('Fetched etcd snapshot '.$path.', sha256 '.$have);
  return { path => $path, size => $size, sha256 => $have };
}


sub delete_etcd_snapshot {
  my ( %opts ) = @_;
  my $dist = Rex::Rancher::Distribution->new_for($opts{distribution});
  my $path = _check_snapshot_path($opts{path});
  my ( undef, $file ) = _check_snapshot_file($dist, $path);

  Rex::Logger::info('Deleting etcd snapshot '.$path);
  my $out  = Rex::Commands::Run::run(_etcd_snapshot_cmd($dist, 'delete', _quote($file)).' 2>&1',
    auto_die => 0);
  my $exit = Rex::Rancher::ExitStatus::exit_code($?);
  Rex::Commands::Run::run('test -e '._quote($path).' || test -L '._quote($path), auto_die => 0);
  die 'The etcd snapshot '.$path.' is still there after '.$dist->binary.' etcd-snapshot delete'
    . ' (exited '.$exit.'):'."\n"._tail($out) if $? == 0;
  Rex::Logger::info('The etcd snapshot '.$path.' is gone, but '.$dist->binary
    . ' etcd-snapshot delete exited '.$exit.':'."\n"._tail($out), 'warn') if $exit;
  return 1;
}


sub upload_etcd_snapshot {
  my ( %opts ) = @_;
  my $dist   = Rex::Rancher::Distribution->new_for($opts{distribution});
  my $name   = _check_upload_name($opts{name});
  my $source = _source($opts{from});
  my $chunk  = _check_chunk_size($opts{chunk_size}, UPLOAD_DEFAULT_CHUNK_SIZE, UPLOAD_MAX_CHUNK_SIZE);
  my $given  = _check_sha256($opts{sha256});

  my $dir    = _upload_dir($dist);
  my $target = $dir.'/'.$name;
  die 'The etcd snapshot '.$target.' is already there: upload under another name, or remove it'
    . ' first. Nothing was uploaded.'."\n" if _exists($target);

  # 0600 from the moment it exists; set -C: never someone else's file.
  my $tmp = $dir.'/.'.$name.'.upload-'.sprintf('%04x%08x', $$ & 0xffff, int rand 0xffffffff);
  my $out = Rex::Commands::Run::run('umask 077 && set -C && : > '._quote($tmp), auto_die => 0);
  die 'Could not create '.$tmp.' (exited '.Rex::Rancher::ExitStatus::exit_code($?).'). Nothing was uploaded:'."\n"._tail($out)
    unless $? == 0;

  Rex::Logger::info('Uploading etcd snapshot '.$name.' to '.$dir);
  my $done = eval {
    my $sha  = Digest::SHA->new(256);
    my ( $buf, $size, $n, $end ) = ( '', 0, 0, 0 );
    while ( 1 ) {
      while ( !$end && length $buf < $chunk ) {
        my $piece = $source->();
        if ( !defined $piece || !length $piece ) { $end = 1; last }
        die 'upload_etcd_snapshot: from delivered characters, not bytes (wide character)'."\n"
          if $piece =~ /[^\x00-\xFF]/;
        $buf .= $piece;
      }
      last unless length $buf;
      my $bytes = substr $buf, 0, $chunk, '';
      $sha->add($bytes);
      _append_chunk($bytes, $tmp, $n++);
      $size += length $bytes;
    }
    die 'Nothing to upload: from delivered no bytes'."\n" unless $size;
    my $sent = $sha->hexdigest;
    my $have = _remote_sha256($tmp);
    die 'The sha256 of '.$tmp.' on the host ('.$have.') is not the one of what was sent ('.$sent
      . ')'."\n" unless $have eq $sent;
    die 'The sha256 of what from delivered ('.$sent.') is not the sha256 given ('.$given.'):'
      . ' it is not the snapshot expected'."\n" if defined $given && $given ne $sent;
    $out = Rex::Commands::Run::run('mv -T -- '._quote($tmp).' '._quote($target), auto_die => 0);
    die 'Could not move '.$tmp.' to '.$target.' (exited '.Rex::Rancher::ExitStatus::exit_code($?).'):'."\n"._tail($out)
      unless $? == 0;
    { path => $target, size => $size, sha256 => $sent };
  };
  unless ( $done ) {
    my $err = $@ || 'Unknown error'."\n";
    Rex::Commands::Run::run('rm -f -- '._quote($tmp), auto_die => 0);
    my $removed = $? == 0 ? 'Removed '.$tmp : 'Could not remove '.$tmp.', remove it by hand';
    chomp $err;
    die $err."\n".$removed.'; nothing was uploaded to '.$target.'.'."\n";
  }

  Rex::Logger::info('Uploaded etcd snapshot '.$target.' ('.$done->{size}.' bytes), sha256 '
    . $done->{sha256});
  return $done;
}


sub reset_etcd_cluster {
  my ( %opts ) = @_;
  my $dist    = Rex::Rancher::Distribution->new_for($opts{distribution});
  my $path    = _check_snapshot_path($opts{path});
  my $timeout = _check_timeout($opts{timeout});

  _require_stopped($dist, 'reset_etcd_cluster');
  _check_snapshot_file($dist, $path);

  my $bin = $dist->binary;
  Rex::Logger::info('Resetting the etcd cluster of the '.$dist->label.' server on this host from '
    . $path.' (at most '.$timeout.' s)...');
  my $out = Rex::Commands::Run::run('timeout -k '.RESET_KILL_AFTER.' '.$timeout.' '.$bin
    . ' server --cluster-reset --cluster-reset-restore-path='._quote($path).' --etcd-s3=false 2>&1',
    auto_die => 0);
  my $exit = Rex::Rancher::ExitStatus::exit_code($?);
  $out //= '';

  if ( $out =~ RESET_DONE ) {
    Rex::Logger::info($bin.' server --cluster-reset logged its success line but exited '.$exit.':'
      . "\n"._tail($out), 'warn') if $exit;
    Rex::Logger::info('The etcd cluster is reset to '.$path.': start the server (start_server),'
      . ' then wipe_etcd_db and start_server on every other server');
    return 1;
  }
  die $bin.' server --cluster-reset did not finish within '.$timeout.' s (timeout, exited '.$exit
    . '). The server is stopped; the data in '.$dist->server_db_dir.' may be half restored: run'
    . ' reset_etcd_cluster again, with a longer timeout:'."\n"._tail($out)
    if $exit == 124 || $exit == 137;
  die $bin.' server --cluster-reset refused: this server was reset before and has not been started'
    . ' since. Start it normally first (start_server), or remove '.$dist->server_db_dir
    . '/reset-flag, then reset again:'."\n"._tail($out) if $out =~ RESET_FLAG;
  die $bin.' server --cluster-reset exited '.$exit.' without reporting a reset; the etcd cluster'
    . ' is not restored:'."\n"._tail($out);
}


sub wipe_etcd_db {
  my ( %opts ) = @_;
  my $dist   = Rex::Rancher::Distribution->new_for($opts{distribution});
  my $backup = exists $opts{backup} ? $opts{backup} : 1;

  _require_stopped($dist, 'wipe_etcd_db');
  my $db = $dist->server_db_dir;
  unless ( _exists($db) ) {
    Rex::Logger::info('No '.$db.' on this host: nothing to wipe');
    return undef;
  }
  # Only an etcd member's: on K3s without cluster-init server/db holds the
  # SQLite datastore, the cluster's only copy.
  my $datastore = $dist->datastore // '';
  die 'The '.$dist->name.' server on this host runs on SQLite ('.$dist->sqlite_db.'): '.$db
    . ' holds its only datastore, and wipe_etcd_db is for the servers of a cluster on embedded'
    . ' etcd. Nothing was changed.'."\n" if $datastore eq 'sqlite';
  die $db.' on this host holds no embedded etcd ('.$dist->etcd_dir.' is not there), so it is not'
    . ' an etcd member\'s datastore and wipe_etcd_db leaves it alone. Nothing was changed.'."\n"
    unless $datastore eq 'etcd';

  unless ( $backup ) {
    Rex::Logger::info('Removing '.$db);
    my $out = Rex::Commands::Run::run('rm -rf -- '._quote($db), auto_die => 0);
    die 'Could not remove '.$db.' (exited '.Rex::Rancher::ExitStatus::exit_code($?).'):'."\n"._tail($out) unless $? == 0;
    return undef;
  }

  my $to = $db.'.before-reset-'._now();
  die $to.' is already there: wipe_etcd_db ran within the same second before. '.$db
    . ' is unchanged.'."\n" if _exists($to);
  Rex::Logger::info('Moving '.$db.' to '.$to);
  my $out = Rex::Commands::Run::run('mv -T -- '._quote($db).' '._quote($to), auto_die => 0);
  die 'Could not move '.$db.' to '.$to.' (exited '.Rex::Rancher::ExitStatus::exit_code($?).'):'."\n"._tail($out)
    unless $? == 0;
  return $to;
}

#### Helpers

sub _check_snapshot_name {
  my ( $name ) = @_;
  die 'save_etcd_snapshot needs a name: 1 to 100 characters of A-Z, a-z, 0-9, ".", "_" and "-",'
    . ' starting with a letter or digit'."\n"
    unless defined $name && $name =~ SNAPSHOT_NAME;
  return $name;
}

# Pure: an absolute path whose last component is a snapshot file name and
# that has no . or .. component and no //. Where it is comes next.
sub _check_snapshot_path {
  my ( $path ) = @_;
  my ( $file ) = defined $path ? $path =~ m{\A/.+/([^/]+)\z} : ();
  die 'The etcd snapshot path '.( $path // 'undef' ).' is not an absolute path without . or ..'
    . ' to a snapshot file (A-Z, a-z, 0-9, ".", "_", "-", starting with a letter or digit)'."\n"
    unless defined $file && $file =~ SNAPSHOT_FILE && $path !~ m{//|(?:\A|/)\.\.?(?:/|\z)};
  return $path;
}

# Reads the host: the path is directly in the snapshot directory and a
# regular file there, not a symlink. Returns the directory and the file name.
sub _check_snapshot_file {
  my ( $dist, $path ) = @_;
  my ( $in, $file ) = $path =~ m{\A(.+)/([^/]+)\z};
  my $dir = $dist->etcd_snapshot_dir;
  die 'The etcd snapshot path '.$path.' is not in the snapshot directory of the '.$dist->name
    . ' server on this host, '.$dir."\n" unless $in eq $dir;
  Rex::Commands::Run::run('test -f '._quote($path).' && test ! -L '._quote($path), auto_die => 0);
  die 'The etcd snapshot path '.$path.' is not a regular file (missing, or a symlink)'."\n"
    unless $? == 0;
  return ( $dir, $file );
}

# Etcd on the host, or why not.
sub _require_etcd {
  my ( $dist ) = @_;
  my $datastore = $dist->datastore;
  return if defined $datastore && $datastore eq 'etcd';
  my $name = $dist->name;
  die 'The '.$name.' server on this host runs on SQLite ('.$dist->sqlite_db.'), which has no etcd'
    . ' to snapshot. Start the first server with cluster_init => 1 (install_server), which'
    . ' converts it to embedded etcd, then save again. Nothing was changed.'."\n"
    if defined $datastore && $datastore eq 'sqlite';
  die 'No '.$name.' server on embedded etcd on this host (no '.$dist->etcd_dir.'), so there is'
    . ' no etcd to snapshot. Nothing was changed.'."\n";
}

# The die of a save_etcd_snapshot that may have left files. new_files: what
# the listing after the save showed; paths: what of it is this save's. Either
# is left out, or undef, when unknown.
sub _die_save {
  my ( $message, %files ) = @_;
  die Rex::Rancher::Etcd::SnapshotError->new(
    message => $message,
    map { $files{$_} ? ( $_ => [ @{ $files{$_} } ] ) : () } qw( paths new_files ),
  );
}

# The NAME-* regular files in $dir, as absolute paths; none while $dir is
# not there (K3s creates its default directory at the first save).
sub _list_snapshots {
  my ( $dir, $name ) = @_;
  Rex::Commands::Run::run('test -d '._quote($dir), auto_die => 0);
  unless ( $? == 0 ) {
    # "no" only when the host says so: a test that could not run is no
    # empty directory. Asked, not read from $?, whose shape differs
    # between Rex's connection types.
    Rex::Commands::Run::run('test ! -d '._quote($dir), auto_die => 0);
    die 'Could not list '.$dir.' (test -d failed)'."\n" unless $? == 0;
    return;
  }
  # -H: a snapshot directory that is a symlink is listed, not taken as empty.
  my $out = Rex::Commands::Run::run('find -H '._quote($dir)
    .' -mindepth 1 -maxdepth 1 -type f -name '._quote($name.'-*'), auto_die => 0);
  die 'Could not list '.$dir.' (find exited '.Rex::Rancher::ExitStatus::exit_code($?).')'."\n" unless $? == 0;
  return grep { length } split /\n/, $out // '';
}

# S3 off for this one command, whatever config.yaml says (see the top).
# $args is shell text: quote what goes into it.
sub _etcd_snapshot_cmd {
  my ( $dist, $sub, $args ) = @_;
  return join ' ', $dist->binary, 'etcd-snapshot', $sub, '--etcd-s3=false', $args;
}

sub _remote_size {
  my ( $path ) = @_;
  my $out = Rex::Commands::Run::run('stat -c %s '._quote($path), auto_die => 0);
  die 'Could not read the size of '.$path.' (stat exited '.Rex::Rancher::ExitStatus::exit_code($?).')'."\n"
    unless $? == 0 && defined $out && $out =~ /\A\s*(\d+)\s*\z/;
  return $1;
}

sub _remote_sha256 {
  my ( $path ) = @_;
  my $out = Rex::Commands::Run::run('sha256sum '._quote($path), auto_die => 0);
  die 'Could not read the sha256 of '.$path.' (sha256sum exited '.Rex::Rancher::ExitStatus::exit_code($?).')'."\n"
    unless $? == 0 && defined $out && $out =~ /\A([0-9a-f]{64})\b/;
  return $1;
}

# Chunk $n of $size bytes, raw. Binary-safe: base64 on the wire, nothing
# else accepted.
sub _read_chunk {
  my ( $path, $size, $n ) = @_;
  my $out = Rex::Commands::Run::run('dd if='._quote($path).' bs='.$size.' skip='.$n
    .' count=1 iflag=fullblock status=none | base64 -w0', auto_die => 0);
  die 'Could not read chunk '.$n.' of '.$path.' (exited '.Rex::Rancher::ExitStatus::exit_code($?).'). Discard what was'
    . ' received: it is not the snapshot.'."\n" unless $? == 0;
  $out //= '';
  $out =~ s/\s+//g;
  die 'Chunk '.$n.' of '.$path.' did not come back as base64. Discard what was received: it is'
    . ' not the snapshot.'."\n" unless $out =~ m{\A[A-Za-z0-9+/]*={0,2}\z} && length($out) % 4 == 0;
  return decode_base64($out);
}

sub _sink {
  my ( $to ) = @_;
  return $to if ref $to eq 'CODE';
  my $fh = defined $to && ref $to ? openhandle($to) : undef;
  die 'fetch_etcd_snapshot needs to: an open filehandle or a code ref'."\n" unless $fh;
  return sub {
    print {$fh} $_[0] or die 'Could not write the etcd snapshot to the filehandle in to: '.$!."\n";
  };
}

# fetch's limits unless the upload's are given.
sub _check_chunk_size {
  my ( $size, $default, $max ) = @_;
  $default //= DEFAULT_CHUNK_SIZE;
  $max     //= MAX_CHUNK_SIZE;
  return $default unless defined $size;
  die 'chunk_size must be an integer from '.MIN_CHUNK_SIZE.' to '.$max.' (bytes)'."\n"
    unless $size =~ /\A[0-9]+\z/ && $size >= MIN_CHUNK_SIZE && $size <= $max;
  return 0 + $size;
}

sub _check_upload_name {
  my ( $name ) = @_;
  die 'upload_etcd_snapshot needs a name: a file name of 1 to '.UPLOAD_NAME_MAX.' characters of A-Z,'
    . ' a-z, 0-9, ".", "_" and "-", starting with a letter or digit'."\n"
    unless defined $name && $name =~ SNAPSHOT_FILE && length $name <= UPLOAD_NAME_MAX;
  return $name;
}

sub _check_sha256 {
  my ( $sha ) = @_;
  return unless defined $sha;
  die 'sha256 must be 64 hex digits'."\n" unless $sha =~ /\A[0-9A-Fa-f]{64}\z/;
  return lc $sha;
}

sub _check_timeout {
  my ( $timeout ) = @_;
  return DEFAULT_RESET_TIMEOUT unless defined $timeout;
  die 'timeout must be a positive integer (seconds)'."\n" unless $timeout =~ /\A[1-9][0-9]*\z/;
  return 0 + $timeout;
}

# The upload's source as a code ref returning the next bytes, or undef at
# the end.
sub _source {
  my ( $from ) = @_;
  return $from if ref $from eq 'CODE';
  my $fh = defined $from && ref $from ? openhandle($from) : undef;
  die 'upload_etcd_snapshot needs from: an open filehandle or a code ref'."\n" unless $fh;
  return sub {
    my $got = read $fh, my $buf, UPLOAD_DEFAULT_CHUNK_SIZE;
    die 'Could not read the etcd snapshot from the filehandle in from: '.$!."\n" unless defined $got;
    return $got ? $buf : undef;
  };
}

# The snapshot directory, there. The default one is created as RKE2/K3s do
# at their first snapshot (0700); a configured one must exist, as they
# require.
sub _upload_dir {
  my ( $dist ) = @_;
  my $dir = $dist->etcd_snapshot_dir;
  Rex::Commands::Run::run('test -d '._quote($dir), auto_die => 0);
  return $dir if $? == 0;
  die 'The etcd snapshot directory '.$dir.' (etcd-snapshot-dir in config.yaml) is not there:'
    . ' create it first, as '.$dist->label.' needs for a configured one. Nothing was uploaded.'."\n"
    unless $dir eq $dist->default_etcd_snapshot_dir;
  Rex::Logger::info('Creating '.$dir);
  my $out = Rex::Commands::Run::run('mkdir -p -- '._quote($dist->data_dir).' && umask 077 && mkdir -p -- '
    . _quote($dir), auto_die => 0);
  die 'Could not create '.$dir.' (exited '.Rex::Rancher::ExitStatus::exit_code($?).'). Nothing was uploaded:'."\n"._tail($out)
    unless $? == 0;
  return $dir;
}

# One chunk onto the end of $path, base64 on the command line. printf is a
# builtin of sh: the line is only the one argument of the remote sh -c.
sub _append_chunk {
  my ( $bytes, $path, $n ) = @_;
  my $out = Rex::Commands::Run::run('printf %s '._quote(encode_base64($bytes, ''))
    . ' | base64 -d >> '._quote($path), auto_die => 0);
  die 'Could not append chunk '.$n.' to '.$path.' (exited '.Rex::Rancher::ExitStatus::exit_code($?).'):'."\n"._tail($out)
    unless $? == 0;
  return;
}

# Something at $path, a dangling symlink included.
sub _exists {
  my ( $path ) = @_;
  Rex::Commands::Run::run('test -e '._quote($path).' || test -L '._quote($path), auto_die => 0);
  return $? == 0;
}

sub _require_stopped {
  my ( $dist, $what ) = @_;
  my $state = $dist->service_running or return;
  die $what.' needs the '.$dist->service.' service stopped, but it is '.$state.' on this host:'
    . ' run stop_server (Rex::Rancher::Server) first, on every server of the cluster. Nothing was'
    . ' changed.'."\n";
}

# The time in the backup name; a seam for the tests.
sub _now { time }

# The last lines of a command's output, for a die message.
sub _tail {
  my ( $out ) = @_;
  my @lines = split /\n/, $out // '';
  @lines = @lines[ -20 .. -1 ] if @lines > 20;
  return join '', map { '  '.$_."\n" } @lines;
}

# One shell word, whatever it holds.
sub _quote {
  my ( $word ) = @_;
  $word =~ s/'/'\\''/g;
  return "'".$word."'";
}

1;

__END__

=pod

=encoding UTF-8

=head1 NAME

Rex::Rancher::Etcd - Save, fetch and delete RKE2/K3s etcd snapshots, and restore one into a cluster

=head1 VERSION

version 0.005

=head1 SYNOPSIS

  use Rex::Rancher::Etcd;

  task 'snapshot', group => 'first_server', sub {
    my $path = save_etcd_snapshot(
      distribution => 'k3s',
      name         => 'ocp-20261215',
    );

    # Encrypt on the fly: no plaintext copy on disk, here or there.
    my $enc = My::Encryptor->new(recipient => $key, out => 'ocp-20261215.db.age');
    my $got = fetch_etcd_snapshot(
      distribution => 'k3s',
      path         => $path,
      to           => sub { $enc->add($_[0]) },
    );
    $enc->finish;     # only now: fetch_etcd_snapshot died on a bad transfer

    delete_etcd_snapshot(distribution => 'k3s', path => $path);
    print "$got->{path}: $got->{size} bytes, sha256 $got->{sha256}\n";
  };

=head1 DESCRIPTION

Etcd snapshots of an RKE2 or K3s control plane, as steps a Rexfile puts
together: save one on the server Rex is connected to, stream it to the
operator's machine (into a filehandle or a code ref, so it can be
encrypted on the way and never lands in plain text), delete it on the host;
and to restore one, upload it to a server, reset the cluster to it there
and wipe the datastore of the other servers (see L</Restore>). All of them
speak to the host over the exec channel only: no SFTP, as everywhere in
L<Rex::Rancher>.

Saving and deleting run on a server node with embedded etcd and its
service running: RKE2 always, K3s when its first server was started with
C<cluster_init> (see L<Rex::Rancher::Server/install_server>). K3s on SQLite
has no etcd and is refused. The restore steps run with the service
stopped.

These functions have not been run live through Rex::Rancher yet: the
commands and the file layout follow RKE2/K3s v1.37 (their C<etcd-snapshot>
help and source, their backup and restore documentation), the offline
tests fake the host.

=head2 Restore

A restore is a sequence across all servers of the cluster, in this order;
the functions here and in L<Rex::Rancher::Server> are its steps on one
host, and the caller keeps the order (kubernetes-ocp does). It follows the
restore procedure of the RKE2 and K3s documentation:

=over

=item 1. L<Rex::Rancher::Server/stop_server> on B<every> server, before
anything else.

=item 2. L<upload_etcd_snapshot|/"upload_etcd_snapshot(%opts)"> on the
first server, the one the cluster is restored on (not needed when the
snapshot is still in its snapshot directory).

=item 3. L<reset_etcd_cluster|/"reset_etcd_cluster(%opts)"> on it, with the
path the upload returned.

=item 4. L<Rex::Rancher::Server/start_server> on it.

=item 5. On each other server, one after the other:
L<wipe_etcd_db|/"wipe_etcd_db(%opts)">, then
L<Rex::Rancher::Server/start_server>. It rejoins the restored first server
through the C<server> in its C<config.yaml>.

=back

Onto new hosts, after the old cluster is gone, each server is installed
first with L<Rex::Rancher::Server/install_server> and C<start =E<gt> 0>,
then the steps above follow (C<stop_server> finds nothing running there).
Every server gets the cluster's original C<token>: the snapshot's data is
encrypted with it. The version is the one that took the snapshot or a newer
one, the same on every server. The first server is installed without
C<server>: RKE2 and K3s refuse a cluster reset of a server that joins
another. The others get C<server> pointing at it, as in the cluster before.

=head1 FUNCTIONS

=head2 save_etcd_snapshot(%opts)

  my $path = save_etcd_snapshot(distribution => 'k3s', name => 'ocp-20261215');
  # /var/lib/rancher/k3s/server/db/snapshots/ocp-20261215-cp1-1765756800

Take an on-demand etcd snapshot on the server Rex is connected to with the
distribution's own C<rke2 etcd-snapshot save> / C<k3s etcd-snapshot save>,
and return the absolute path of the file it wrote on the host.

Run it on a server node whose service is running: the command asks the
running server to take the snapshot. The file is named C<NAME-NODE-UNIXTS>
(C<.zip> appended with C<etcd-snapshot-compress>), owned by root, and stays
on the host until L<delete_etcd_snapshot|/"delete_etcd_snapshot(%opts)">
removes it: an on-demand snapshot has no retention.

The snapshot is always written locally, never to S3: the command runs with
C<--etcd-s3=false>, which turns S3 off for this one save even when
C<config.yaml> configures C<etcd-s3>. Scheduled snapshots and their S3
uploads are not affected.

A failure once the save command was sent may leave snapshot files on the
host. It dies then with a L<Rex::Rancher::Etcd::SnapshotError>, which
stringifies to the error text and whose C<paths> names the C<NAME-*> files
that are new in the snapshot directory, or says that they are unknown. That
is a snapshot of the directory, not a proof of what this save wrote: another
save of the same name (scheduled, or running in parallel) may have
contributed a file, and after a client timeout the server may still be
writing. Check that before deleting anything.

When the server fails a save, C<rke2>/C<k3s> print only an
C<etcd-snapshot error ID> and keep the reason in the server's log. A save
refused because another one is running cannot then be told from one that
failed after writing its file, so C<paths> is unknown. The error's
C<new_files> and its text still name the new files, for looking at them.

The path is found, not guessed: the snapshot directory
(L<Rex::Rancher::Distribution/etcd_snapshot_dir>: C<etcd-snapshot-dir> from
C<config.yaml> and its drop-ins, else
C</var/lib/rancher/rke2/server/db/snapshots> /
C</var/lib/rancher/k3s/server/db/snapshots>) is listed for regular files
named C<NAME-*> before and after the save, and the one file that is new is
the result.

Options:

=over

=item C<distribution>

C<rke2> (default) or C<k3s>.

=item C<name>

Required. The snapshot's base name: 1 to 100 characters of C<A-Z>,
C<a-z>, C<0-9>, C<.>, C<_> and C<->, starting with a letter or digit. It
goes into a root shell and into a file name, so nothing else is accepted.

=back

Dies, before the host is touched, on an unknown C<distribution> and a
missing or invalid C<name>. Then, before the save runs, when the server on
the host is K3s on SQLite (it has no etcd: start the first server with
C<cluster_init =E<gt> 1>, see L<Rex::Rancher::Server/install_server>), when
there is no server on embedded etcd there at all (see
L<Rex::Rancher::Server/server_datastore>), and when the snapshot directory
cannot be determined. After it, with a
L<Rex::Rancher::Etcd::SnapshotError>: when the command exits non-zero (the
message carries the last lines of its output), when the snapshot directory
cannot be listed, when the connection fails while the command runs, or when
not exactly one new C<NAME-*> file turned up (none, or several, named in the
message: a scheduled snapshot of the same name at the same moment, a file of
the same name and second that was overwritten). Nothing is deleted on the
host in any of these cases.

=head2 fetch_etcd_snapshot(%opts)

  my $got = fetch_etcd_snapshot(
    distribution => 'k3s',
    path         => $path,                  # from save_etcd_snapshot
    to           => sub { $encrypt->add($_[0]) },
  );
  # { path => $path, size => 73748512, sha256 => '9f86d081...' }

Stream a snapshot file from the host to the caller, without SFTP, C<scp> or
a temporary file on either side: it is read in chunks over the exec channel
(C<dd ... | base64 -w0> per chunk) and each chunk's raw bytes are handed to
C<to> as they arrive. Returns a hashref with the C<path>, its C<size> in
bytes and the C<sha256> (hex) of what was delivered, which is the host's
C<sha256sum> of the file.

B<Integrity:> every chunk must have the length the file's size (C<stat>)
says, and at the end the SHA-256 of all bytes delivered must equal the
host's C<sha256sum>. On a short or long chunk, a failing read or a
mismatch it dies, and what C<to> received up to then is B<not> the
snapshot: the caller must discard it. A C<to> that dies stops the transfer
with its error, likewise. The file on the host is never changed.

Options:

=over

=item C<distribution>

C<rke2> (default) or C<k3s>.

=item C<path>

Required. The absolute path of a snapshot file, as
L<save_etcd_snapshot|/"save_etcd_snapshot(%opts)"> returns it. It must be a
regular file (not a symlink) directly in the snapshot directory
(L<Rex::Rancher::Distribution/etcd_snapshot_dir>), with no C<.> or C<..>
component, and its name made of C<A-Z>, C<a-z>, C<0-9>, C<.>, C<_> and
C<->, starting with a letter or digit.

=item C<to>

Required. An open filehandle as a reference (C<$fh>, C<\*STDOUT>, an
L<IO::Handle>), printed to (its C<binmode> is the caller's business; a
failing print dies), or a code ref, called with each chunk of
raw bytes, in order, never with an empty one.

=item C<chunk_size>

Bytes per exec round trip: an integer from 1024 to 16777216 (16 MiB),
default 1048576 (1 MiB). Larger chunks mean fewer round trips but more
memory (each chunk is held as base64 and as bytes); a 100 MB snapshot is
100 round trips at the default.

=back

Dies, before the host is touched, on an unknown C<distribution>, a C<to>
that is neither an open filehandle nor a code ref, an invalid
C<chunk_size>, and a C<path> that is not absolute, has a C<.> or C<..>
component or another file name; then, before anything is read, when the
C<path> is not directly in the snapshot directory, or not a regular file
there. With Rex's debug logging on, Rex logs each chunk's base64 as command
output.

=head2 delete_etcd_snapshot(%opts)

  delete_etcd_snapshot(distribution => 'k3s', path => $path);

Remove a snapshot file from the host with the distribution's own
C<rke2 etcd-snapshot delete> / C<k3s etcd-snapshot delete> (with
C<--etcd-s3=false>: only the local file, never an S3 object of that name),
so the server drops its C<ETCDSnapshotFile> record and the snapshot's
metadata file along with it. Run it on the server node that wrote the
snapshot, with its service running. Returns C<1> once the file is gone.

Options:

=over

=item C<distribution>

C<rke2> (default) or C<k3s>.

=item C<path>

Required. A snapshot file as for
L<fetch_etcd_snapshot|/"fetch_etcd_snapshot(%opts)">: a regular file, not a
symlink, directly in the snapshot directory.

=back

Dies before anything is removed on what
L<fetch_etcd_snapshot|/"fetch_etcd_snapshot(%opts)"> refuses a C<path> for,
a file that is not there included. After the command, when the file is
still there (the message carries the command's exit status and the last
lines of its output); a command that exits non-zero although the file is
gone only warns.

=head2 upload_etcd_snapshot(%opts)

  open my $fh, '<:raw', 'ocp-20261215.db' or die $!;
  my $up = upload_etcd_snapshot(
    distribution => 'k3s',
    name         => 'ocp-20261215-cp1-1765756800',
    from         => $fh,                    # or sub { $decrypt->next }
    sha256       => $got->{sha256},         # what fetch_etcd_snapshot returned
  );
  # { path => '/var/lib/rancher/k3s/server/db/snapshots/ocp-20261215-cp1-1765756800',
  #   size => 73748512, sha256 => '9f86d081...' }

The counterpart of L<fetch_etcd_snapshot|/"fetch_etcd_snapshot(%opts)">:
put a snapshot file from the caller onto the host, without SFTP or C<scp>,
into the snapshot directory, for
L<reset_etcd_cluster|/"reset_etcd_cluster(%opts)">. The bytes go over the
exec channel in chunks, each as base64 on one command line into
C<base64 -d E<gt>E<gt>>, appended to a temporary file next to the target
(C<.NAME.upload-HEX>) that is created C<0600> (C<umask 077>) and never
replaces an existing file. Then the host's C<sha256sum> of it must equal
the SHA-256 of all bytes sent, and C<sha256>, if given, too; only then is
it renamed to C<NAME> (C<mv -T>, the same directory). On any failure the
temporary file is removed and nothing is at C<NAME>. Returns a hashref with
the C<path> on the host, the C<size> in bytes and the C<sha256> (hex).

It does not need a running server: it is meant for a stopped one. The
snapshot directory is L<Rex::Rancher::Distribution/etcd_snapshot_dir>
(C<etcd-snapshot-dir> from C<config.yaml> and its drop-ins, else the
default); the default one is created when it is not there yet
(C</var/lib/rancher/rke2/server/db/snapshots> /
C</var/lib/rancher/k3s/server/db/snapshots>, the missing directories below
the data directory C<0700>, as RKE2 and K3s create it), a configured one
must exist, as RKE2 and K3s require. A running server lists every regular
file in that directory as a local snapshot, the temporary file included
while it is there.

Options:

=over

=item C<distribution>

C<rke2> (default) or C<k3s>.

=item C<name>

Required. The file name on the host: 1 to 200 characters of C<A-Z>,
C<a-z>, C<0-9>, C<.>, C<_> and C<->, starting with a letter or digit, as
the snapshot files RKE2 and K3s write. A file of that name (or a symlink)
already there is refused.

=item C<from>

Required. An open filehandle as a reference (C<$fh>, an L<IO::Handle>),
read until its end (its C<binmode> is the caller's business; a failing read
dies), or a code ref, called for the next bytes until it returns C<undef>
or an empty string; one that dies stops the upload with its error. Pieces
of any size are re-cut into C<chunk_size> chunks. Bytes only: a character
above C<0xFF> dies. A source that delivers nothing dies.

=item C<sha256>

The SHA-256 (64 hex digits, either case) the bytes must have, for instance
what L<fetch_etcd_snapshot|/"fetch_etcd_snapshot(%opts)"> returned when the
snapshot was taken. Without it, only the host's copy is checked against
what was sent.

=item C<chunk_size>

Bytes per command line: an integer from 1024 to 92160 (90 KiB), default
65536 (64 KiB). The upper limit keeps one command line (120 KiB of base64
at 90 KiB) under Linux' limit for the one argument of the remote shell,
128 KiB (C<MAX_ARG_STRLEN>); a 100 MB snapshot is about 1600 round trips
at the default.

=back

Dies, before the host is touched, on an unknown C<distribution>, a missing
or invalid C<name>, a C<from> that is neither an open filehandle nor a code
ref, an invalid C<chunk_size> or C<sha256>. Then, before anything is
written, when the snapshot directory cannot be determined, a configured
one is not there, or a file C<NAME> is. While uploading, when the temporary
file cannot be created, an append fails on the host (the message carries
its output), the source fails or delivers nothing, the sums differ or the
rename fails; the temporary file is removed then. With Rex's debug logging
on, Rex logs each command line, base64 included.

Not run live through Rex::Rancher yet; the offline tests fake the host.

=head2 reset_etcd_cluster(%opts)

  reset_etcd_cluster(distribution => 'rke2', path => $up->{path});

Restore a snapshot into the server on the host and make it the only member
of a new etcd cluster: RKE2's and K3s' own cluster reset,

  timeout -k 60 TIMEOUT rke2 server --cluster-reset \
    --cluster-reset-restore-path=PATH --etcd-s3=false

(C<k3s server ...> on K3s) in the foreground, which reads C<config.yaml>,
restores the snapshot, resets the membership and exits. C<--etcd-s3=false>:
the file is local even when C<config.yaml> configures S3. Success is the
line it logs when done, "Managed etcd cluster membership has been reset,
restart without --cluster-reset flag now"; the exit status alone does not
count. Returns C<1>. The service is not started:
L<Rex::Rancher::Server/start_server> is the next step, see L</Restore>.

The server's service must be stopped
(L<Rex::Rancher::Server/stop_server>). The C<config.yaml> on the host must
not have C<server> (RKE2 and K3s refuse a cluster reset of a server that
joins another) and must hold the token the snapshot's cluster was set up
with (its data is encrypted with it).

Options:

=over

=item C<distribution>

C<rke2> (default) or C<k3s>.

=item C<path>

Required. The snapshot file on the host, as
L<upload_etcd_snapshot|/"upload_etcd_snapshot(%opts)"> or
L<save_etcd_snapshot|/"save_etcd_snapshot(%opts)"> return it: a regular
file, not a symlink, directly in the snapshot directory, as for
L<fetch_etcd_snapshot|/"fetch_etcd_snapshot(%opts)">.

=item C<timeout>

Seconds the reset may take, a positive integer, default C<600>; then it is
sent C<TERM>, and C<KILL> 60 seconds later.

=back

Dies, before the host is touched, on an unknown C<distribution>, a C<path>
that is not absolute, has a C<.> or C<..> component or another file name,
and an invalid C<timeout>. Then, before the reset runs, when the service is
running (C<active>, C<activating>, C<deactivating>, C<reloading>), naming
C<stop_server>, and on what
L<fetch_etcd_snapshot|/"fetch_etcd_snapshot(%opts)"> refuses a C<path> for.
After it, with the last lines of its output, when it timed out (naming the
timeout), when its output has no success line, and when it refuses because
of an earlier reset's C<server/db/reset-flag> (the K3s sources of v1.30.0,
v1.32.0, v1.34.1 and v1.37.3 check it only without a restore path; the
message says to start the service normally first). A success line with a non-zero exit only warns.

Not run live through Rex::Rancher yet; the offline tests fake the host.

=head2 wipe_etcd_db(%opts)

  my $moved = wipe_etcd_db(distribution => 'rke2');
  # /var/lib/rancher/rke2/server/db.before-reset-1765756800

Clear the datastore of a server so it rejoins a restored cluster as a new
member: its C<server/db> (C</var/lib/rancher/rke2/server/db> /
C</var/lib/rancher/k3s/server/db>, which holds etcd's data, the default
snapshot directory and the reset flag) is moved aside to
C<server/db.before-reset-UNIXTS> (the time on this machine) and that path
returned. RKE2's and K3s' restore procedure removes it on every server but
the restored one; this keeps it by default, so a mistaken wipe can be
undone, until the caller removes it. With C<backup =E<gt> 0> it is removed
(C<rm -rf> of exactly that directory) and C<undef> returned: that it is
kept by default is a decision of Rex::Rancher's (for kubernetes-ocp),
not RKE2's or K3s'. No C<server/db> on the host returns C<undef> with a log
line. Only an embedded etcd member's C<server/db> is touched
(L<Rex::Rancher::Distribution/datastore>: C<etcd>, its C<etcd/> there): a K3s
server on SQLite (C<server/db/state.db>, the cluster's only copy) and a
C<server/db> without C<etcd/> (an external datastore, or something else)
are refused. Snapshots in the default snapshot directory go along with it: move
any still needed out of the way first.

The server's service must be stopped
(L<Rex::Rancher::Server/stop_server>). Start it with
L<Rex::Rancher::Server/start_server> afterwards, see L</Restore>.

Options:

=over

=item C<distribution>

C<rke2> (default) or C<k3s>.

=item C<backup>

C<1> (default): move C<server/db> aside. C<0>: remove it.

=back

Dies on an unknown C<distribution> before the host is touched; when the
service is running (C<active>, C<activating>, C<deactivating>,
C<reloading>), naming C<stop_server>; when C<server/db> is not an etcd
member's (K3s on SQLite, no C<etcd/> in it); when the backup path is
already there (a second wipe within the same second); and when the move or
removal fails. Nothing is changed in any of these cases but the last: a
removal that fails part way may have removed part of C<server/db>.

Not run live through Rex::Rancher yet; the offline tests fake the host.

=head1 SEE ALSO

L<Rex::Rancher>, L<Rex::Rancher::Server>, L<Rex::Rancher::Distribution>,
L<https://docs.k3s.io/datastore/backup-restore>,
L<https://docs.rke2.io/datastore/backup_restore>,
L<https://docs.rke2.io/upgrades/roll-back>

=head1 SUPPORT

=head2 Issues

Please report bugs and feature requests at
L<https://github.com/Getty/rex-rancher/issues>.

=head1 CONTRIBUTING

Contributions are welcome! Please fork the repository and submit a pull request.

=head1 AUTHOR

Torsten Raudssus <getty@cpan.org>

=head1 COPYRIGHT AND LICENSE

This software is copyright (c) 2026 by Torsten Raudssus <torsten@raudssus.de> L<https://raudssus.de/>.

This is free software; you can redistribute it and/or modify it under
the same terms as the Perl 5 programming language system itself.

=cut
