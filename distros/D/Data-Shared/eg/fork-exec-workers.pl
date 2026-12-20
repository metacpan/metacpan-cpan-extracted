#!/usr/bin/env perl
use strict;
use warnings;
use FindBin;
use lib "$FindBin::Bin/../blib/lib", "$FindBin::Bin/../blib/arch";
use File::Temp qw(tempdir);
use POSIX ();
use Data::Shared ();

if (@ARGV && $ARGV[0] eq '--worker') {
    my $handles = Data::Shared->import_fds;
    $handles->{frame}->set(0, 42);
    $handles->{ready}->set(0);
    exit 0;
}

my $dir = tempdir(CLEANUP => 1);
my $root = Data::Shared->new($dir);
my $frame = $root->mount('frame', 'buffer:i64', undef, 16);
my $ready_type = Data::Shared::Registry::resolve_spec('bitset');
Data::Shared::Storage::_load($ready_type);
my $ready = $ready_type->{class}->new_memfd('ready', 64);
my $spec = Data::Shared->export_fds(frame => $frame, ready => $ready);
my $pid = fork();
if (defined($pid) && !$pid) {
    $ENV{DATA_SHARED_FDS} = $spec;
    exec {$^X} $^X, $0, '--worker' or POSIX::_exit(127);
}
POSIX::close($_) for $spec =~ /=(\d+)/g;
die "fork: $!" unless defined $pid;
waitpid($pid, 0) == $pid or die "waitpid: $!";
die "worker failed: $?" if $?;
die "worker did not publish a frame\n" unless $ready->test(0);
print "frame: ", $frame->get(0), "\n";
