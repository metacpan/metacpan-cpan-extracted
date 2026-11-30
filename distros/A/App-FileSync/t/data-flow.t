#!/usr/bin/env perl
# Data-flow tests: follow each critical value from where it is defined (D),
# through every use (U), to where it is destroyed or released (K), and check
# that nothing on the way changes it, aliases it, or leaks it.
#
# Define-use map of what is traced here:
#
#	file bytes     D Scan (lstat, hash) -> U manifest entry -> U upload
#	               announce (s, h) -> U Server _append_upload (sha, got) ->
#	               U _commit_upload check -> D index and base entry
#	manifest       D Scan::scan -> U cache of the next scan (read only) ->
#	               U Merge::plan (read only) -> K end of session
#	signature      D Delta::signature -> U encode -> wire -> U decode ->
#	               U Delta::diff -> U Delta::apply -> D restored file
#	payload        D Protocol::send_data (deflate) -> wire -> U read_data
#	               (inflate) -> counters bytes_sent / bytes_received
#	config         D save_client / save_repo -> file -> U load (a fresh
#	               structure each time) -> U Ignore->new (patterns copied)
#	handles        O open_file / temp_file -> U read or print -> C close, on
#	               success and on every raised error (lexical handles close
#	               when the scope unwinds; stored ones must be closed by hand)
#	temp files     D temp_file -> U print -> K rename over the target, or
#	               unlink on failure, or the stale-temp sweep when even the
#	               unlink is refused
#	locks          O Lock::acquire -> held for the session -> C release; a
#	               second holder is refused (nonblock) or waits (blocking)
#
# Anomalies this analysis found and fixed in the same change (each has a
# subtest below; the old behaviour is in its comment): a dead "my $problem"
# in Verify::_compare (D~), json_decode reading undef before any check (~U),
# a Scan entry pairing a pre-read size and mtime with a post-write hash
# (TOCTOU), a clear_target that failed when the target vanished between test
# and removal (TOCTOU), and a Server temp file orphaned when installing an
# already-verified upload failed (O~).
#
# Private subs are callable here because Sub::Private allows it under
# HARNESS_ACTIVE; run this file with prove, not perl.
use strict;
use warnings;

use Digest::SHA ();
use Errno qw(EACCES ENOENT EPERM);
use File::Basename ();
use File::Path qw(make_path);
use File::Spec;
use File::Temp qw(tempdir);
use FindBin qw($Bin);
use lib "$Bin/lib";
use IPC::Open2 ();
use Readonly;
use Scalar::Util qw(refaddr weaken);
use Storable qw(dclone);
use Test::Mockingbird;
use Test::Most;
use Test::Permissions qw(:revoke :guard);
use Test::Returns;
use Time::HiRes ();

use App::FileSync::Platform;
use App::FileSync;
use App::FileSync::Admin;
use App::FileSync::Config;
use App::FileSync::Delta;
use App::FileSync::I18N qw(strip_location);
use App::FileSync::IO;
use App::FileSync::Ignore;
use App::FileSync::Lock;
use App::FileSync::Merge;
use App::FileSync::Protocol;
use App::FileSync::Scan;
use App::FileSync::Server;
use App::FileSync::Store;
use TestSync;

BEGIN {
	plan skip_all => 'run under prove: private subs need HARNESS_ACTIVE' unless $ENV{HARNESS_ACTIVE};
}

Readonly my %CONFIG => (
	win32        => 'MSWin32',
	sentinel     => 'sentinel: must survive the call',
	delta_bytes  => 300_000,	# past Delta's 64 KiB minimum, several blocks
	edit_at      => 100_000,
	big_payload  => 1024 * 1024,
	files        => 4,
	client_id    => 'test-1',
	hold_seconds => 1,	# how long the child keeps the lock
	min_wait     => 0.5,	# a blocking acquire must have waited at least this
	stale_now    => 0,	# max_age for the sweep: every temp is stale
	mtime        => 1_700_000_000,
	random_seed  => 20_261_128,
);

# ---------------------------------------------------------------------------
# Helpers
# ---------------------------------------------------------------------------

sub scratch { return tempdir(CLEANUP => 1) }
sub verbose { diag(@_) if $ENV{TEST_VERBOSE}; return }
sub errno_text { my ($errno) = @_; local $! = $errno; return "$!" }

# Purpose: the text of a "permission refused" error, whichever of the two
# errnos Test::Permissions found the OS gives.
sub refused_pattern { return qr/(?:\Q${\ errno_text(EACCES)}\E|\Q${\ errno_text(EPERM)}\E)/ }

sub put_file {
	my ($path, $content, $mtime) = @_;
	make_path(File::Basename::dirname($path));
	open my $fh, '>', $path or die "Cannot write $path: $!";
	binmode $fh;
	print {$fh} $content;
	close $fh or die "Cannot close $path: $!";
	utime($mtime, $mtime, $path) if defined $mtime;
	return $path;
}

sub slurp {
	my ($path) = @_;
	open my $fh, '<', $path or die "Cannot read $path: $!";
	binmode $fh;
	local $/;
	my $content = <$fh>;
	close $fh;
	return $content;
}

# Purpose: the error text of $code, without its location, or undef.
sub error_of {
	my ($code) = @_;
	return eval { $code->(); 1 } ? undef : strip_location($@);
}

# Purpose: deterministic pseudo-random bytes, so a failure reproduces.
sub noise {
	my ($length, $seed) = @_;
	my $state = $seed;
	my $bytes = '';
	while (length $bytes < $length) {
		$state = ($state * 1_103_515_245 + 12_345) % 2**31;
		$bytes .= pack('N', $state);
	}
	return substr($bytes, 0, $length);
}

# Purpose: count this process's open descriptors where the OS can say.
# Returns undef elsewhere, and the caller skips.
sub open_fds {
	my $dir = '/proc/self/fd';
	return undef unless -d $dir;	## no critic (Subroutines::ProhibitExplicitReturnUndef)
	opendir(my $dh, $dir) or return undef;	## no critic (Subroutines::ProhibitExplicitReturnUndef)
	my $count = grep { /\A\d+\z/ } readdir $dh;
	closedir $dh;
	return $count - 1;	# not the handle on /proc/self/fd itself
}

# Purpose: record every handle open_file hands out in the given packages,
# weakly, so the record does not keep a handle alive that the code relies on
# Perl to close when the scope unwinds.
# Returns (\@handles, \@guards); keep the guards for as long as tracking runs.
my $REAL_OPEN = \&App::FileSync::IO::open_file;
my $REAL_TEMP = \&App::FileSync::IO::temp_file;
sub track_handles {
	my (@packages) = @_;
	my (@handles, @guards);
	for my $package (@packages) {
		push @guards, mock_scoped "${package}::open_file" => sub {
			my $fh = $REAL_OPEN->(@_);
			push @handles, $fh;
			weaken($handles[-1]);
			return $fh;
		};
	}
	push @guards, mock_scoped 'App::FileSync::IO::temp_file' => sub {
		my $pair = $REAL_TEMP->(@_);
		push @handles, $pair->[0];
		weaken($handles[-1]);
		return $pair;
	};
	return (\@handles, \@guards);
}

# Purpose: how many tracked handles are still open.
sub still_open { my ($handles) = @_; return scalar grep { defined $_ && defined fileno($_) } @{$handles} }

# Purpose: temporary files under $dir.
sub temps {
	my ($dir) = @_;
	opendir(my $dh, $dir) or return [];
	my @found = grep { /\A\.filesync-tmp-/ } readdir $dh;
	closedir $dh;
	return \@found;
}

# Purpose: a white-box server over a fresh root, as t/function.t builds one,
# ready to have _commit_upload called directly.
{
	package DataFlow::Logger;
	sub new { return bless {}, shift }
	for my $level (qw(trace debug info notice warn warning error)) {
		no strict 'refs';
		*{$level} = sub { return 1 };
	}
}
{
	package DataFlow::Connection;
	sub new { return bless { sent => [] }, shift }
	sub send { push @{ $_[0]{sent} }, $_[1]; return 1 }
	sub recv { die "connection closed\n" }
	sub transport_failed { return 0 }
	sub bytes_received { return 0 }
}
sub new_server {
	my $admin = App::FileSync::Admin->new(root => scratch(), logger => DataFlow::Logger->new());
	$admin->repo_create(name => 'docs');
	my $server = App::FileSync::Server->new(root => $admin->root(), repo => 'docs', client => 'pc', role => 'client',
		connection => DataFlow::Connection->new(), logger => DataFlow::Logger->new());
	$server->{store} = App::FileSync::Store->new(root => $admin->root(), repo => 'docs');
	return $server;
}

# Purpose: an upload record for $bytes, received in full and ready to commit.
sub received_upload {
	my ($server, $path, $bytes) = @_;
	my $upload = $server->_open_upload($path, { s => length $bytes, h => Digest::SHA::sha256_hex($bytes) });
	delete $server->{uploads}{$path};
	print { $upload->{fh} } $bytes;
	$upload->{sha}->add($bytes);
	$upload->{got} = length $bytes;
	return $upload;
}

# Purpose: start a separate process that holds $path's lock until it is
# told to let go (or, with $seconds, for that long).  A separate process,
# not a fork, so it is a real second holder on every platform.
# Returns ($pid, $to_child, $from_child) once the lock is held.
sub lock_holder {
	my ($path, $seconds) = @_;
	# The script goes in a file rather than "perl -e": Windows rebuilds the
	# child's command line from the argument list, and the quotes and "$"
	# in a one-liner do not survive that.
	my $script = File::Spec->catfile(scratch(), 'hold-lock.pl');
	put_file($script, join("\n",
		'use strict; use warnings;',
		'use App::FileSync::Lock;',
		'my $fh = App::FileSync::Lock::acquire(path => $ARGV[0]) or die "not held\n";',
		'$| = 1;',
		'print "held\n";',
		'if ($ARGV[1]) { select(undef, undef, undef, $ARGV[1]) } else { my $wait = <STDIN> }',
		''));
	my $lib = File::Spec->rel2abs('lib');
	my $pid = IPC::Open2::open2(my $from_child, my $to_child, $^X, "-I$lib", $script, $path, $seconds // 0);
	my $line = <$from_child>;
	die "the lock holder did not start\n" unless defined $line && $line =~ /\Aheld\r?\n\z/;
	return ($pid, $to_child, $from_child);
}

my $IS_WIN32 = $^O eq $CONFIG{win32};

# ===========================================================================
# Structures: defined once, used read-only, never aliased into results
# ===========================================================================

subtest 'Ignore->new copies its patterns (no scope leak either way)' => sub {
	# D: the repo config's ignore list.  U: Ignore->new strips "!" and
	# blanks.  The server sends the same list on to the client, so the
	# stripping must happen on a copy, and a later change to the list must
	# not reach the compiled object.
	my @patterns = ('*.log', '  !keep.log  ', ' build/ ');
	my @before = @patterns;
	my $ignore = App::FileSync::Ignore->new(patterns => \@patterns);
	is_deeply(\@patterns, \@before, 'the caller\'s list is untouched');
	push @patterns, '*.txt';
	$patterns[0] = 'nothing';
	is($ignore->match('notes.txt'), 0, 'adding a pattern afterwards does not reach the object');
	is($ignore->match('debug.log'), 1, 'changing one afterwards does not either');
	is($ignore->match('keep.log'), 0, 'the negation was compiled from the copy');
};

subtest 'Config: every load is a fresh structure; a save is a snapshot' => sub {
	my $path = File::Spec->catfile(scratch(), 'config.json');
	my $config = App::FileSync::Config::default_client_config();
	$config->{client_id} = 'pc';
	$config->{repos}{docs} = { root => '/tmp/docs' };
	App::FileSync::Config::save_client($config, $path);

	$config->{repos}{docs}{root} = '/changed';
	my $first = App::FileSync::Config::load_client($path);
	is($first->{repos}{docs}{root}, '/tmp/docs', 'changing the structure after the save does not change the file');
	$first->{repos}{docs}{root} = '/mutated';
	my $second = App::FileSync::Config::load_client($path);
	is($second->{repos}{docs}{root}, '/tmp/docs', 'changing one load does not change the next');
	isnt(refaddr($first->{repos}), refaddr($second->{repos}), '... they share nothing');

	my $default_a = App::FileSync::Config::default_client_config();
	push @{ $default_a->{ssh}{extra_args} }, '-v';
	is_deeply(App::FileSync::Config::default_client_config()->{ssh}{extra_args}, [], 'the default is built afresh, not a shared constant');
};

subtest 'Scan: the cache is read, never written; results are new hashes' => sub {
	# D: the first scan's manifest.  U: the second scan's cache.  The cache
	# is the client's saved state, so the scan must neither change it nor
	# hand back its entries, which a caller could then mutate.
	my $root = scratch();
	put_file(File::Spec->catfile($root, "f$_.txt"), "content $_\n", $CONFIG{mtime}) for 1 .. $CONFIG{files};
	my $first = App::FileSync::Scan::scan(root => $root);
	is($first->{stats}{hashed}, $CONFIG{files}, 'the first scan hashes everything');

	put_file(File::Spec->catfile($root, 'f1.txt'), "changed\n", $CONFIG{mtime} + 10);
	my $cache = $first->{manifest};
	my $frozen = dclone($cache);
	my $second = App::FileSync::Scan::scan(root => $root, cache => $cache);
	is($second->{stats}{cached}, $CONFIG{files} - 1, 'unchanged files reuse the cached hash');
	is($second->{stats}{hashed}, 1, '... and only the changed one is read');
	is_deeply($cache, $frozen, 'the cache is not modified');
	is($second->{manifest}{'f1.txt'}{h}, Digest::SHA::sha256_hex("changed\n"), 'the changed file has its new hash');
	isnt(refaddr($second->{manifest}{'f2.txt'}), refaddr($cache->{'f2.txt'}), 'a cached entry is copied, not aliased');
	returns_ok($second->{manifest}{'f2.txt'}, { type => 'hashref', schema => {
		t => { type => 'string' }, s => { type => 'integer' }, m => { type => 'number' },
		h => { type => 'string', matches => qr/\A[0-9a-f]{64}\z/ }, mode => { type => 'integer' },
	} }, 'a cached entry has every field');

	# A cache entry that lies about the hash, with the right size and mtime,
	# is trusted: that is the documented cost of the cache.  A lie about the
	# size is not.
	my %lying = %{ dclone($cache) };
	$lying{'f2.txt'}{s} = 999;
	is(App::FileSync::Scan::scan(root => $root, cache => \%lying)->{manifest}{'f2.txt'}{h}, Digest::SHA::sha256_hex("content 2\n"), 'a cache entry with the wrong size is not used');
};

subtest 'Merge::plan reads its three manifests and writes none of them' => sub {
	my $entry = sub { { t => 'f', s => length $_[0], m => $CONFIG{mtime}, h => Digest::SHA::sha256_hex($_[0]), mode => oct(644) } };
	my %base   = (same => $entry->('a'), gone => $entry->('b'), edited => $entry->('c'));
	my %client = (same => $entry->('a'), edited => $entry->('c2'), new => $entry->('d'));
	my %master = (same => $entry->('a'), gone => $entry->('b'), edited => $entry->('c'), theirs => $entry->('e'));
	my @frozen = map { dclone($_) } \%base, \%client, \%master;
	my $plan = App::FileSync::Merge::plan(base => \%base, client => \%client, master => \%master, client_id => 'pc', now => $CONFIG{mtime});
	is_deeply([ \%base, \%client, \%master ], \@frozen, 'base, client and master are unchanged');
	returns_ok($plan, { type => 'hashref' }, 'a plan');
	verbose(explain($plan));
};

subtest 'Store: index and per-client bases are separate, saved by value' => sub {
	my $admin = App::FileSync::Admin->new(root => scratch(), logger => DataFlow::Logger->new());
	$admin->repo_create(name => 'docs');
	my $store = App::FileSync::Store->new(root => $admin->root(), repo => 'docs');
	my %entries = (a => { t => 'f', h => 'x' x 64, s => 1 });
	$store->save_index(\%entries);
	$entries{a}{s} = 2;
	is($store->load_index()->{a}{s}, 1, 'the index holds what was saved, not a live reference');
	$store->save_base('pc1', { a => { t => 'f' } });
	$store->save_base('pc2', { b => { t => 'f' } });
	is_deeply([ sort keys %{ $store->load_base('pc1') } ], [ 'a' ], 'one client\'s base does not leak into another\'s');
	is_deeply($store->load_base('pc3'), {}, 'a client with no base starts empty');
};

# ===========================================================================
# Bytes: unchanged end to end
# ===========================================================================

subtest 'JSON: bytes survive encode and decode exactly' => sub {
	my %names = (latin1 => "caf\xe9", utf8 => "caf\xc3\xa9", invalid => "\xff\xfe\xc3", nul => "a\0b", newline => "a\nb");
	local $_ = $CONFIG{sentinel};
	local $@ = $CONFIG{sentinel};
	my $back = App::FileSync::json_decode(App::FileSync::json_encode(\%names));
	is_deeply($back, \%names, 'every byte string comes back as itself');
	ok(!grep({ utf8::is_utf8($_) } values %{$back}), '... as byte strings');
	is($_, $CONFIG{sentinel}, '$_ is untouched');
	is($@, $CONFIG{sentinel}, '$@ is untouched');

	# Old: json_decode(undef) warned "Use of uninitialized value" before
	# failing, because the text was used before anything checked it.
	my @warnings;
	local $SIG{__WARN__} = sub { push @warnings, @_ };
	dies_ok { App::FileSync::json_decode(undef) } 'undef is still malformed';
	is_deeply(\@warnings, [], '... without an uninitialized-value warning');
};

subtest 'Protocol: payloads and counters across a real stream' => sub {
	# D: send_data, compressed when that helps.  U: read_data on the other
	# side.  The counters must count payload bytes on the wire only, the same
	# number on both sides.
	my $wire = File::Spec->catfile(scratch(), 'wire');
	my @payloads = ('', '0', 'small', "\0" x $CONFIG{big_payload}, noise($CONFIG{big_payload}, $CONFIG{random_seed}), "\xff\xfe\xc3");
	open my $out, '>', $wire or die $!;
	open my $nothing, '<', File::Spec->devnull() or die $!;
	my $sender = App::FileSync::Protocol->new(in => $nothing, out => $out);
	$sender->send_data({ cmd => 'data', n => $_ }, $payloads[$_]) for 0 .. $#payloads;
	$sender->close();

	open my $in, '<', $wire or die $!;
	open my $sink, '>', File::Spec->devnull() or die $!;
	my $receiver = App::FileSync::Protocol->new(in => $in, out => $sink);
	local $_ = $CONFIG{sentinel};
	for my $index (0 .. $#payloads) {
		my $header = $receiver->recv();
		is($header->{n}, $index, "frame $index arrives in order");
		ok(!exists $header->{_payload}, '... with no stray fields');
		is($receiver->read_data($header), $payloads[$index], '... and its payload byte for byte');
	}
	is($_, $CONFIG{sentinel}, '$_ is untouched by the transfer');
	is($receiver->bytes_received(), $sender->bytes_sent(), 'both sides count the same wire bytes');
	cmp_ok($sender->bytes_sent(), '<', $CONFIG{big_payload} * 2, 'the zeros went compressed');
	my $eof = error_of(sub { $receiver->recv() });
	is($eof, 'Protocol: connection closed by the peer', 'the stream ends cleanly after the last frame');
};

subtest 'Delta: old file + signature + diff = new file, through the wire form' => sub {
	# The signature's whole lifecycle: built from the receiver's old file,
	# encoded, decoded as the peer would, used to diff the new file, and the
	# diff applied to the old file must give the new one exactly.
	my $dir = scratch();
	my $old_bytes = noise($CONFIG{delta_bytes}, $CONFIG{random_seed});
	my $new_bytes = $old_bytes;
	substr($new_bytes, $CONFIG{edit_at}, 0, 'inserted bytes');
	substr($new_bytes, 0, 10, 'X' x 10);
	$new_bytes .= 'appended';
	my $old = put_file(File::Spec->catfile($dir, 'old'), $old_bytes);
	my $new = put_file(File::Spec->catfile($dir, 'new'), $new_bytes);

	local $_ = $CONFIG{sentinel};
	my $signature = App::FileSync::Delta::signature($old);
	my $encoded = App::FileSync::Delta::encode_signature($signature);
	my $blocks = App::FileSync::Delta::decode_signature($encoded, scalar @{ $signature->{blocks} });
	is_deeply($blocks, $signature->{blocks}, 'the signature survives its wire form');

	my $delta = '';
	open my $delta_out, '>', \$delta or die $!;
	my $stats = App::FileSync::Delta::diff($new, { blocklen => $signature->{blocklen}, blocks => $blocks }, $delta_out);
	close $delta_out;
	is($stats->{literal} + $stats->{copy}, length $new_bytes, 'literal and copied bytes add up to the new file');
	cmp_ok($stats->{literal}, '<', length($new_bytes) / 2, 'most of it was copied, not sent');

	my $restored = '';
	open my $delta_in, '<', \$delta or die $!;
	open my $restored_out, '>', \$restored or die $!;
	my $result = App::FileSync::Delta::apply($old, $delta_in, $restored_out);
	close $restored_out;
	is($result->{size}, length $new_bytes, 'apply reports the new size');
	ok($restored eq $new_bytes, 'the restored file is the new file, byte for byte');
	is(slurp($old), $old_bytes, 'the old file is only read');
	is($_, $CONFIG{sentinel}, '$_ is untouched');
};

subtest 'Sync: one file\'s hash and size agree at every hop' => sub {
	# End to end: the client's bytes, the master file, the index entry and
	# the client's base must all describe the same content.
	my $env = TestSync->new_env(client_id => $CONFIG{client_id});
	$env->write_file('client', 'docs/a.txt', "hello\n", $CONFIG{mtime});
	my $result = $env->sync();
	is($result->{exit}, 0, 'the sync succeeds');
	my $store = App::FileSync::Store->new(root => $env->{server}, repo => 'docs');
	my $hash = Digest::SHA::sha256_hex("hello\n");
	is(Digest::SHA->new(256)->addfile($store->abs_path('docs/a.txt'), 'b')->hexdigest(), $hash, 'the master file has the client\'s bytes');
	my $index = $store->load_index()->{'docs/a.txt'};
	my $base = $store->load_base($CONFIG{client_id})->{'docs/a.txt'};
	is_deeply([ @{$index}{qw(h s m)} ], [ $hash, length("hello\n"), $CONFIG{mtime} ], 'the index entry matches the file');
	is_deeply([ @{$base}{qw(h s m)} ], [ @{$index}{qw(h s m)} ], 'the client\'s base matches the index');
	is_deeply(temps($store->master_dir()), [], 'no temporary is left in the master');
};

# ===========================================================================
# Handles: opened, used and closed, on success and on failure
# ===========================================================================

subtest 'Open-use-close: every handle is closed when the routine returns' => sub {
	my $dir = scratch();
	my $file = put_file(File::Spec->catfile($dir, 'f'), noise($CONFIG{delta_bytes}, $CONFIG{random_seed}));
	my ($handles, $guards) = track_handles(qw(App::FileSync::IO App::FileSync::Delta App::FileSync::Lock));
	my $fds = open_fds();

	App::FileSync::IO::read_text($file);
	App::FileSync::IO::write_atomic(File::Spec->catfile($dir, 'w'), 'data');
	App::FileSync::IO::append_line(File::Spec->catfile($dir, 'log'), 'one');
	App::FileSync::IO::append_line(File::Spec->catfile($dir, 'log'), 'two');
	my $signature = App::FileSync::Delta::signature($file);
	open my $null, '>', File::Spec->devnull() or die $!;
	App::FileSync::Delta::diff($file, $signature, $null);
	close $null;
	cmp_ok(scalar @{$handles}, '>=', 6, 'the routines opened their handles through open_file and temp_file');
	is(still_open($handles), 0, 'every one of them is closed');

	my $lock = App::FileSync::Lock::acquire(path => File::Spec->catfile($dir, 'x.lock'));
	is(still_open($handles), 1, 'a lock keeps its handle: that is the lock');
	undef $lock;
	is(still_open($handles), 0, '... and releasing it closes it');
	SKIP: {
		skip 'no /proc/self/fd to count descriptors', 1 unless defined $fds;
		is(open_fds(), $fds, 'the process has as many descriptors open as before');
	}
};

subtest 'Open-use-close: failures close what they opened' => sub {
	# Each routine is made to fail after it has opened something.  Lexical
	# handles close as the error unwinds the scope; nothing may hold on to
	# one (an exception object, a cache, a closure).
	my $dir = scratch();
	my ($handles, $guards) = track_handles(qw(App::FileSync::IO App::FileSync::Delta App::FileSync::Lock));
	my $fds = open_fds();

	my $short = put_file(File::Spec->catfile($dir, 'short'), 'abc');
	my $copy_past_end = 'C' . pack('NN', 0, 100);
	open my $delta, '<', \$copy_past_end or die $!;
	open my $null, '>', File::Spec->devnull() or die $!;
	like(error_of(sub { App::FileSync::Delta::apply($short, $delta, $null) }), qr/\AUnexpected end of /, 'apply fails part-way');

	my $locked = File::Spec->catfile($dir, 'held.lock');
	my $holder = App::FileSync::Lock::acquire(path => $locked);
	is(App::FileSync::Lock::acquire(path => $locked, nonblock => 1), undef, 'a refused lock');
	is(still_open($handles), 1, '... closes its handle, leaving only the holder\'s');
	undef $holder;

	SKIP: {
		skip 'Windows cannot open a directory as a file', 1 if $IS_WIN32;
		like(error_of(sub { App::FileSync::IO::read_text($dir) }), qr/\ACannot read /, 'reading a directory fails');
	}
	is(still_open($handles), 0, 'no failed call left a handle open');
	SKIP: {
		skip 'no /proc/self/fd to count descriptors', 1 unless defined $fds;
		close $delta;
		close $null;
		is(open_fds(), $fds, 'the process has as many descriptors open as before');
	}
};

subtest 'Server: a verified upload that cannot be installed leaves no temp' => sub {
	# Old: _commit_upload removed the upload from {uploads} before
	# installing it, and a failure while installing (a symlinked parent, the
	# trash refusing a directory, the rename) left the temporary file in the
	# master until the stale-temp sweep, an hour later.
	my $server = new_server();
	my $master = $server->{store}->master_dir();
	for my $failure ([ 'App::FileSync::Store::commit_temp', 'rename refused' ], [ 'App::FileSync::Store::abs_path', 'path refused' ]) {
		my ($routine, $text) = @{$failure};
		my $upload = received_upload($server, 'up.txt', 'payload');
		ok(-e $upload->{temp}, "($text) the temporary exists before the commit");
		my $guard = mock_scoped $routine => sub { die "$text\n" };
		is(error_of(sub { $server->_commit_upload('up.txt', $upload) }), $text, "($text) the error reaches the caller unchanged");
		ok(!-e $upload->{temp}, "($text) the temporary is removed");
		ok(!defined fileno($upload->{fh}), "($text) its handle is closed");
	}
	is_deeply(temps($master), [], 'the master holds no temporary at all');
	ok(!exists $server->{index}{'up.txt'}, 'and the index never recorded the file');
};

# ===========================================================================
# Permission lockouts in the middle of an operation
# ===========================================================================

subtest 'write_atomic: the directory locks between the temp and the rename' => sub {
	my $dir = scratch();
	SKIP: {
		skip_unless_can_revoke('create', 6, $dir);
		my $target = put_file(File::Spec->catfile($dir, 'state.json'), 'old');
		my ($handles, $guards) = track_handles(qw(App::FileSync::IO));
		my $real_rename = \&App::FileSync::IO::_rename_or_discard;
		my $guard = mock_scoped 'App::FileSync::IO::_rename_or_discard' => sub {
			my @args = @_;
			return with_revoked(create => $dir, sub { $real_rename->(@args) });
		};
		my $error = error_of(sub { App::FileSync::IO::write_atomic($target, 'new') });
		like($error, qr/\ACannot move .+ to \Q$target\E: ${\ refused_pattern()}/, 'the rename is refused with the OS reason');
		is(slurp($target), 'old', 'the target keeps its old contents');
		is(still_open($handles), 0, 'the temporary\'s handle was closed before the rename');

		# The unlink of the temporary was refused too (same directory), so
		# the stale-temp sweep is what finally removes it.
		my $left = temps($dir);
		verbose("temporaries left while locked: @{$left}");
		cmp_ok(scalar @{$left}, '<=', 1, 'at most the one temporary is left');
		my $swept = App::FileSync::Scan::clean_stale_temps(root => $dir, max_age => $CONFIG{stale_now});
		is($swept, scalar @{$left}, 'the sweep removes it');
		is_deeply(temps($dir), [], 'nothing is left');
	}
};

subtest 'append_line: the file becomes read-only after it was examined' => sub {
	my $dir = scratch();
	SKIP: {
		skip_unless_can_revoke('write', 3, $dir);
		my $log = put_file(File::Spec->catfile($dir, 'journal'), "first\n");
		my ($handles, $guards) = track_handles(qw(App::FileSync::IO));
		my $fds = open_fds();
		# _ends_mid_line opens the file to read its last byte; the lockout
		# comes between that and the append.
		my $guard = mock_scoped 'App::FileSync::IO::open_file' => sub {
			my ($path, $mode) = @_;
			return $REAL_OPEN->(@_) unless $mode eq '>>';
			return with_revoked(write => $path, sub { $REAL_OPEN->($path, $mode) });
		};
		like(error_of(sub { App::FileSync::IO::append_line($log, 'second') }), qr/\ACannot append to \Q$log\E: ${\ refused_pattern()}/, 'the append is refused');
		is(slurp($log), "first\n", 'the file is unchanged');
		is(defined $fds ? open_fds() : 0, $fds // 0, 'no descriptor leaked');
	}
};

subtest 'Lock and Store: a lock directory or meta directory that refuses files' => sub {
	my $dir = scratch();
	SKIP: {
		skip_unless_can_revoke('create', 4, $dir);
		my $locks = File::Spec->catdir($dir, 'locks');
		make_path($locks);
		my $fds = open_fds();
		with_revoked(create => $locks, sub {
			like(error_of(sub { App::FileSync::Lock::acquire(path => File::Spec->catfile($locks, 'repo.lock')) }),
				qr/\ACannot append to .+: ${\ refused_pattern()}/, 'a lock that cannot be created is an error, not "held by someone else"');
		});
		is(defined $fds ? open_fds() : 0, $fds // 0, 'no descriptor leaked');

		my $admin = App::FileSync::Admin->new(root => File::Spec->catdir($dir, 'server'), logger => DataFlow::Logger->new());
		$admin->repo_create(name => 'docs');
		my $store = App::FileSync::Store->new(root => $admin->root(), repo => 'docs');
		$store->save_index({ a => { t => 'f' } });
		my $meta = File::Basename::dirname($store->index_path());
		with_revoked(create => $meta, sub {
			like(error_of(sub { $store->save_index({ b => { t => 'f' } }) }), qr/\ACannot create a temporary file in /, 'an index save into a locked directory fails');
		});
		is_deeply([ keys %{ $store->load_index() } ], [ 'a' ], 'the old index is intact');
	}
};

subtest 'Scan: a file locked against reading while the scan is under way' => sub {
	my $root = scratch();
	SKIP: {
		skip_unless_can_revoke('read', 3, $root);
		my $file = put_file(File::Spec->catfile($root, 'secret.txt'), 'x');
		put_file(File::Spec->catfile($root, 'open.txt'), 'y');
		my $real_addfile = \&Digest::SHA::addfile;
		my $guard = mock_scoped 'Digest::SHA::addfile' => sub {
			my ($sha, $path, @rest) = @_;
			return $real_addfile->($sha, $path, @rest) unless $path eq $file;
			return with_revoked(read => $path, sub { $real_addfile->($sha, $path, @rest) });
		};
		my $scan = App::FileSync::Scan::scan(root => $root);
		ok(!exists $scan->{manifest}{'secret.txt'}, 'the locked file is not described');
		ok($scan->{unreadable}{'secret.txt'}, '... it is unknown, so it is never taken for a deletion');
		ok(exists $scan->{manifest}{'open.txt'}, 'the rest of the tree is still scanned');
	}
};

# ===========================================================================
# Time of check to time of use
# ===========================================================================

subtest 'TOCTOU: Scan, a file written between the stat and the hash' => sub {
	# Old: the size and mtime came from an lstat before the read, the hash
	# from the read, so a write in between gave an entry pairing the old
	# size with the new hash.  No upload could satisfy it (the server checks
	# both), and the sync failed on that file until the writer stopped.
	my $root = scratch();
	my $file = put_file(File::Spec->catfile($root, 'growing.log'), "line 1\n", $CONFIG{mtime});
	my $real_addfile = \&Digest::SHA::addfile;
	{
		my $guard = mock_scoped 'Digest::SHA::addfile' => sub {
			put_file($file, "line 1\nline 2\n", $CONFIG{mtime} + 1);
			return $real_addfile->(@_);
		};
		my $scan = App::FileSync::Scan::scan(root => $root);
		ok(!exists $scan->{manifest}{'growing.log'}, 'a file that changed while being read is not described');
		is($scan->{skipped}{'growing.log'}, 'changed while being read', '... and says why');
		ok($scan->{unreadable}{'growing.log'}, '... and is unknown this run, not deleted');
	}
	my $settled = App::FileSync::Scan::scan(root => $root)->{manifest}{'growing.log'};
	is_deeply([ @{$settled}{qw(s h)} ], [ -s $file, Digest::SHA::sha256_hex(slurp($file)) ], 'once it settles, size and hash agree');

	{
		my $guard = mock_scoped 'Digest::SHA::addfile' => sub { unlink $file; return $real_addfile->(@_) };
		my $scan = App::FileSync::Scan::scan(root => $root);
		like($scan->{skipped}{'growing.log'} // '', qr/\Acannot read: /, 'a file deleted between the stat and the hash is unreadable');
		ok($scan->{unreadable}{'growing.log'}, '... unknown, not a deletion: the next scan decides');
	}
};

subtest 'TOCTOU: Delta::signature, a file truncated after it was sized' => sub {
	my $dir = scratch();
	my $file = put_file(File::Spec->catfile($dir, 'big'), noise($CONFIG{delta_bytes}, $CONFIG{random_seed}));
	my ($handles, $guards) = track_handles(qw(App::FileSync::Delta));
	my $guard = mock_scoped 'App::FileSync::Delta::open_file' => sub {
		put_file($file, 'tiny');
		my $fh = $REAL_OPEN->(@_);
		push @{$handles}, $fh;
		weaken($handles->[-1]);
		return $fh;
	};
	is(error_of(sub { App::FileSync::Delta::signature($file) }), "Unexpected end of $file", 'a clean io.short, not a short signature');
	is(still_open($handles), 0, 'the handle is closed');
};

subtest 'TOCTOU: a store index or client config deleted after the -e test' => sub {
	my $admin = App::FileSync::Admin->new(root => scratch(), logger => DataFlow::Logger->new());
	$admin->repo_create(name => 'docs');
	my $store = App::FileSync::Store->new(root => $admin->root(), repo => 'docs');
	$store->save_index({ a => { t => 'f' } });
	my $index = $store->index_path();
	my $real_read = \&App::FileSync::IO::read_text;
	{
		my $guard = mock_scoped 'App::FileSync::Store::read_text' => sub { unlink $_[0]; return $real_read->(@_) };
		is(error_of(sub { $store->load_index() }), "Cannot read $index: ${\ errno_text(ENOENT) }", 'the index: a catalogued error, not an empty index');
	}

	my $config = File::Spec->catfile(scratch(), 'config.json');
	App::FileSync::Config::save_client(App::FileSync::Config::default_client_config(), $config);
	{
		my $guard = mock_scoped 'App::FileSync::Config::read_text' => sub { unlink $_[0]; return $real_read->(@_) };
		is(error_of(sub { App::FileSync::Config::load_client($config) }), "Cannot read $config: ${\ errno_text(ENOENT) }", 'the config: the same');
	}
};

subtest 'TOCTOU: clear_target when the target is already gone' => sub {
	# Old: a target removed by another process between the test and the
	# unlink raised io.remove ("No such file or directory"), failing an
	# install whose only aim was for the target not to be there.  The race
	# itself cannot be forced from a test (autodie calls CORE::unlink), so
	# this checks the outcomes on each side of it.
	my $dir = scratch();
	is(App::FileSync::IO::clear_target(File::Spec->catfile($dir, 'never-was')), 1, 'a missing target is already clear');
	my $file = put_file(File::Spec->catfile($dir, 'file'), 'x');
	is(App::FileSync::IO::clear_target($file), 1, 'a file is removed');
	ok(!-e $file, '... and gone');
	my $empty = File::Spec->catdir($dir, 'empty');
	make_path($empty);
	is(App::FileSync::IO::clear_target($empty), 1, 'an empty directory is removed');
	my $full = File::Spec->catdir($dir, 'full');
	put_file(File::Spec->catfile($full, 'child'), 'x');
	is(error_of(sub { App::FileSync::IO::clear_target($full) }), "Cannot replace non-empty directory $full", 'a directory that still exists and is not empty is still an error');
};

# ===========================================================================
# Locks: enforced across processes; collisions fail cleanly
# ===========================================================================

subtest 'Lock: a second process is refused, then let in' => sub {
	my $path = File::Spec->catfile(scratch(), 'locks', 'repo.lock');
	my ($pid, $to_child) = lock_holder($path);
	is(App::FileSync::Lock::acquire(path => $path, nonblock => 1), undef, 'a non-blocking acquire is refused while another process holds it');
	print {$to_child} "release\n";
	close $to_child;
	waitpid($pid, 0);
	ok(App::FileSync::Lock::acquire(path => $path, nonblock => 1), 'and granted once that process has gone');

	my ($waiter) = lock_holder($path, $CONFIG{hold_seconds});
	my $start = Time::HiRes::time();
	my $fh = App::FileSync::Lock::acquire(path => $path);
	my $waited = Time::HiRes::time() - $start;
	ok($fh, 'a blocking acquire is granted in the end');
	cmp_ok($waited, '>=', $CONFIG{min_wait}, sprintf('... after waiting for the holder (%.2fs)', $waited));
	waitpid($waiter, 0);
};

subtest 'Sync: a session while another holds the repo lock fails cleanly' => sub {
	# The collision a cron job meets when the previous run is still going:
	# exit 2, nothing changed on either side, nothing left behind.
	my $env = TestSync->new_env(client_id => $CONFIG{client_id});
	$env->write_file('client', 'a.txt', "a\n", $CONFIG{mtime});
	my $store = App::FileSync::Store->new(root => $env->{server}, repo => 'docs');
	my ($pid, $to_child) = lock_holder($store->lock_path());
	my $result = $env->sync();
	is($result->{exit}, 2, 'the second session exits 2 (locked)');
	ok($result->{locked}, '... and says so');
	ok(!$env->exists_in('server', 'a.txt'), 'nothing reached the master');
	is_deeply($store->load_index(), {}, 'the index is untouched');
	is_deeply(temps($store->master_dir()), [], 'no temporary was left');
	print {$to_child} "release\n";
	close $to_child;
	waitpid($pid, 0);
	is($env->sync()->{exit}, 0, 'once the lock is free the same sync succeeds');
	ok($env->exists_in('server', 'a.txt'), '... and the file arrives');
};

done_testing();
