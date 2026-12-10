package SyncTrace;

# Records every flush to the disk and every rename App::FileSync::IO makes, in
# order, one line per event ("PID file PATH", "PID dir PATH", "PID rename FROM
# TO"), so a test can check what reached the disk before what.
#
# In the test's own process call SyncTrace::start($log).  To trace the
# filesync-server a sync starts, load it there with
#	local $ENV{PERL5OPT} = "-I$t_lib -MSyncTrace";
#	local $ENV{FILESYNC_SYNC_TRACE} = $log;
# It wraps in an INIT block, once the program has loaded App::FileSync::IO
# from its own lib (an old copy, when FILESYNC_SERVER_BIN points at one), so
# it loads nothing itself and an old server is traced as it is.
# It wraps private subs, which Sub::Private allows under HARNESS_ACTIVE (the
# server inherits it from prove).

use strict;
use warnings;

my $log;

sub start {
	($log) = @_;
	return 0 unless defined &App::FileSync::IO::_rename_or_discard;
	no strict 'refs';	## no critic (TestingAndDebugging::ProhibitNoStrict)
	no warnings 'redefine';
	# An IO without the flush helpers (before fsync) never calls them.
	my %original = map { $_ => (defined &{"App::FileSync::IO::$_"} ? \&{"App::FileSync::IO::$_"} : sub { 1 }) }
		qw(_sync_handle _sync_dir _rename_or_discard);
	# _sync_dir flushes through _sync_handle: record a directory once.
	*{'App::FileSync::IO::_sync_handle'} = sub { note("file $_[1]") unless -d $_[1]; goto &{ $original{_sync_handle} } };
	*{'App::FileSync::IO::_sync_dir'} = sub { note("dir $_[0]"); goto &{ $original{_sync_dir} } };
	*{'App::FileSync::IO::_rename_or_discard'} = sub { note("rename $_[0] $_[1]"); goto &{ $original{_rename_or_discard} } };
	return 1;
}

sub note {
	my ($event) = @_;
	return 0 unless defined $log;
	open my $fh, '>>', $log or die "Cannot append to $log: $!";
	print {$fh} "$$ $event\n";
	close $fh or die "Cannot append to $log: $!";
	return 1;
}

# The events in $log: [ pid, event ] pairs.
sub events {
	my ($file) = @_;
	open my $fh, '<', $file or return [];
	my @events = map { chomp; [ split / /, $_, 2 ] } <$fh>;
	close $fh;
	return \@events;
}

INIT { start($ENV{FILESYNC_SYNC_TRACE}) if $ENV{FILESYNC_SYNC_TRACE} }

1;
