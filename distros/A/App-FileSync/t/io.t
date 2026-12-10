use strict;
use warnings;
use Test::Most;

use Errno qw(EINVAL EIO ENOSPC);
use File::Spec;
use File::Temp qw(tempdir);

use App::FileSync::IO qw(clear_target defer_dir_syncs ensure_dir install_file temp_file write_atomic read_text);

# The names in a directory, so a test can see that no temporary file is left.
sub names {
	my ($dir) = @_;
	opendir my $dh, $dir or die "Cannot read $dir: $!";
	my @names = sort grep { !/\A\.\.?\z/ } readdir $dh;
	closedir $dh;
	return \@names;
}

# --- write_atomic on a full disk ---------------------------------------------

# /dev/full refuses every write with ENOSPC.  temp_file still makes its real
# temporary file (which write_atomic must then remove), but the handle it
# returns writes to /dev/full.  A short write only fails when close flushes
# the buffer; a large one fails in print itself.
SKIP: {
	skip 'no /dev/full here', 12 unless -c '/dev/full' && -w _;

	my $real = \&App::FileSync::IO::temp_file;
	my $full = sub {
		my $pair = $real->(@_);
		close $pair->[0];
		open my $fh, '>', '/dev/full' or die "Cannot open /dev/full: $!";
		binmode $fh;
		return [ $fh, $pair->[1] ];
	};
	my $enospc = do { local $! = ENOSPC; "$!" };

	my %data = (
		'a short write (close fails)' => "new\n",
		'a large write (print fails)' => 'x' x (4 * 1024 * 1024),
	);
	for my $case (sort keys %data) {
		my $dir = tempdir(CLEANUP => 1);
		my $path = File::Spec->catfile($dir, 'state.json');
		write_atomic($path, "old\n");

		{
			no warnings 'redefine';
			local *App::FileSync::IO::temp_file = $full;
			throws_ok { write_atomic($path, $data{$case}) }
				qr/\ACannot write \Q$dir\E\S+: \Q$enospc\E$/m, "$case: io.write with the OS reason";
		}
		is(read_text($path), "old\n", "$case: the old contents are untouched");
		is_deeply(names($dir), ['state.json'], "$case: the temporary file is discarded");

		lives_ok { write_atomic($path, "after\n") } "$case: a later write succeeds";
		is(read_text($path), "after\n", "$case: with the new contents");
		is_deeply(names($dir), ['state.json'], "$case: and leaves no temporary file");
	}
}

# --- write_atomic when the rename fails ----------------------------------------

# A directory in the way cannot be replaced by a file.
{
	my $dir = tempdir(CLEANUP => 1);
	my $path = File::Spec->catfile($dir, 'state.json');
	mkdir $path or die "Cannot mkdir $path: $!";
	open my $fh, '>', File::Spec->catfile($path, 'keep') or die $!;
	close $fh;

	throws_ok { write_atomic($path, "new\n") }
		qr/\ACannot move \Q$dir\E\S+ to \Q$path\E: /, 'a failed rename is io.rename';
	ok(-d $path && -e File::Spec->catfile($path, 'keep'), 'the directory in the way is untouched');
	is_deeply(names($dir), ['state.json'], 'and the temporary file is discarded');
}

# --- clear_target --------------------------------------------------------------

# install_file clears whatever is at the target before the rename: a file or
# a symlink is unlinked, an empty directory removed, and a directory that
# still holds anything is refused rather than emptied.
{
	my $dir = tempdir(CLEANUP => 1);
	my $at = sub { File::Spec->catfile($dir, @_) };
	my $touch = sub { open my $fh, '>', $_[0] or die "Cannot write $_[0]: $!"; close $fh };

	is(clear_target($at->('missing')), 1, 'nothing there: nothing to do');

	$touch->($at->('file'));
	clear_target($at->('file'));
	ok(!-e $at->('file'), 'a file is removed');

	mkdir $at->('empty') or die $!;
	clear_target($at->('empty'));
	ok(!-e $at->('empty'), 'an empty directory is removed');

	mkdir $at->('full') or die $!;
	$touch->($at->('full', 'keep'));
	throws_ok { clear_target($at->('full')) }
		qr/\ACannot replace non-empty directory \Q${\ $at->('full') }\E$/m, 'a non-empty directory is io.replace_dir';
	ok(-e $at->('full', 'keep'), 'and nothing in it is touched');

	SKIP: {
		mkdir $at->('target') or die $!;
		$touch->($at->('target', 'inside'));
		skip 'symlinks are not available here', 4
			unless eval { symlink $at->('target'), $at->('to-dir') } && eval { symlink $at->('none'), $at->('dangling') };
		clear_target($at->('to-dir'));
		ok(!-l $at->('to-dir'), 'a symlink to a directory is unlinked, not followed');
		ok(-e $at->('target', 'inside'), 'and its target keeps its contents');
		clear_target($at->('dangling'));
		ok(!-l $at->('dangling'), 'a dangling symlink is unlinked');
		is_deeply(names($dir), [qw(full target)], 'only the refused directory and the link target remain');
	}
}

# --- flushing to the disk ------------------------------------------------------

# Record each flush and rename, in order, by wrapping the private helpers
# (Sub::Private allows that under HARNESS_ACTIVE).  _sync_dir flushes through
# _sync_handle, so a directory there is recorded once, by _sync_dir.
sub traced {
	my ($code) = @_;
	my @events;
	my %original = map { $_ => \&{"App::FileSync::IO::$_"} } qw(_sync_handle _sync_dir _rename_or_discard);
	{
		no strict 'refs';	## no critic (TestingAndDebugging::ProhibitNoStrict)
		no warnings 'redefine';
		local *{'App::FileSync::IO::_sync_handle'} = sub { push @events, "file $_[1]" unless -d $_[1]; goto &{ $original{_sync_handle} } };
		local *{'App::FileSync::IO::_sync_dir'} = sub { push @events, "dir $_[0]"; goto &{ $original{_sync_dir} } };
		local *{'App::FileSync::IO::_rename_or_discard'} = sub { push @events, "rename $_[0] $_[1]"; goto &{ $original{_rename_or_discard} } };
		$code->();
	}
	return \@events;
}

# Make IO::Handle::sync fail, with $! = $errno or by dying with $croak.
sub failing_sync {
	my ($errno, $croak) = @_;
	return sub {
		die $croak if defined $croak;
		$! = $errno;
		return;
	};
}

{
	my $dir = tempdir(CLEANUP => 1);
	my $path = File::Spec->catfile($dir, 'state.json');
	my $events = traced(sub { write_atomic($path, "new\n") });
	is(scalar @{$events}, 3, 'write_atomic: three steps');
	like($events->[0], qr/\Afile \Q$dir\E[\\\/]\.filesync-tmp-/, 'write_atomic: the temporary file is flushed first');
	my ($temp) = $events->[0] =~ /\Afile (.*)\z/;
	is($events->[1], "rename $temp $path", 'write_atomic: then renamed over the target');
	is($events->[2], "dir $dir", 'write_atomic: then its directory is flushed');

	my ($fh, $other) = @{ temp_file($dir) };
	print {$fh} "installed\n";
	close $fh;
	my $target = File::Spec->catfile($dir, 'target.txt');
	$events = traced(sub { install_file($other, $target, 1_700_000_000, oct(444)) });
	is_deeply($events, [ "file $other", "rename $other $target", "dir $dir" ],
		'install_file: flushes the file, renames it, then flushes the directory');
	is(read_text($target), "installed\n", 'install_file: even when the mode it sets is read-only');

	my $deep = File::Spec->catdir($dir, qw(a b c));
	$events = traced(sub { ensure_dir($deep) });
	is_deeply($events, [ map { "dir $_" } $dir, File::Spec->catdir($dir, 'a'), File::Spec->catdir($dir, qw(a b)) ],
		'ensure_dir: flushes the directory holding each new one');
	is_deeply(traced(sub { ensure_dir($deep) }), [], 'ensure_dir: and nothing when the directory exists');
}

{
	my $dir = tempdir(CLEANUP => 1);
	my $path = File::Spec->catfile($dir, 'state.json');
	write_atomic($path, "old\n");
	my $eio = do { local $! = EIO; "$!" };

	{
		no warnings 'redefine';
		local *IO::Handle::sync = failing_sync(EIO);
		throws_ok { write_atomic($path, "new\n") } qr/\ACannot flush \Q$dir\E[\\\/]\.filesync-tmp-\w+ to the disk: \Q$eio\E/,
			'write_atomic: a failed flush is an error';
	}
	is(read_text($path), "old\n", 'write_atomic: and the old version is kept');
	is_deeply(names($dir), ['state.json'], 'write_atomic: and no temporary file is left');

	my ($fh, $temp) = @{ temp_file($dir) };
	print {$fh} "new\n";
	close $fh;
	{
		no warnings 'redefine';
		local *IO::Handle::sync = failing_sync(EIO);
		throws_ok { install_file($temp, $path) } qr/\ACannot flush \Q$temp\E to the disk: \Q$eio\E/,
			'install_file: a failed flush is an error';
	}
	is(read_text($path), "old\n", 'install_file: and the old version is kept');
	is_deeply(names($dir), ['state.json'], 'install_file: and the temporary file is removed');

	for my $case ([ 'a file system that cannot flush (EINVAL)', EINVAL ], [ 'a Perl without fsync', undef, "IO::Handle::sync not implemented on this architecture\n" ]) {
		my ($label, $errno, $croak) = @{$case};
		no warnings 'redefine';
		local *IO::Handle::sync = failing_sync($errno, $croak);
		lives_ok { write_atomic($path, "$label\n") } "write_atomic: $label is no error";
		is(read_text($path), "$label\n", 'write_atomic: and the file is written');
	}
}

{
	# A batch: files are still flushed one by one, directories once, at flush.
	my $dir = tempdir(CLEANUP => 1);
	my @temps = map {
		my ($fh, $temp) = @{ temp_file($dir) };
		print {$fh} "file $_\n";
		close $fh;
		$temp;
	} 1 .. 3;
	my $sub = File::Spec->catdir($dir, 'sub');
	my $batch;
	my $events = traced(sub {
		$batch = defer_dir_syncs();
		ensure_dir($sub);
		install_file($temps[$_ - 1], File::Spec->catfile($dir, "$_.txt")) for 1 .. 3;
	});
	is_deeply([ grep { /\A(?:file|dir) / } @{$events} ], [ map { "file $_" } @temps ],
		'defer_dir_syncs: each file is flushed before its rename, but no directory yet');
	$events = traced(sub { is($batch->flush(), 1, 'defer_dir_syncs: flush flushes each directory once') });
	is_deeply($events, [ "dir $dir" ], 'defer_dir_syncs: the one the files went to (sub was made in it)');
	is($batch->flush(), 0, 'defer_dir_syncs: a second flush has nothing to do');
	is_deeply(traced(sub { ensure_dir(File::Spec->catdir($dir, 'after')) }), [ "dir $dir" ], 'defer_dir_syncs: and the batch has ended');

	{
		my $dropped = defer_dir_syncs();
		my $inner = defer_dir_syncs();
		ensure_dir(File::Spec->catdir($dir, 'both'));
		$events = traced(sub { $inner->flush() });
		is_deeply($events, [ "dir $dir" ], 'defer_dir_syncs: overlapping batches each record the change');
	}
	is_deeply(traced(sub { ensure_dir(File::Spec->catdir($dir, 'later')) }), [ "dir $dir" ],
		'defer_dir_syncs: a batch dropped without flush stops deferring');
}

done_testing();
