#!/usr/bin/env perl
# Build the crate in this directory with cargo and copy its shared
# library to the path given as the first argument. Called from the
# Makefile written by Makefile.PL; further arguments go to cargo.
use strict;
use warnings;
use Cwd qw(abs_path);
use File::Basename qw(dirname);
use File::Compare qw(compare);
use File::Copy qw(copy);
use File::Path qw(make_path);
use JSON::PP qw(decode_json);

my ($dest, @cargo_args) = @ARGV;
defined $dest or die "Usage: $0 DEST [cargo build options]\n";

# libperl-config and libperl-sys build against the perl named by PERL.
# It must be the perl that will load the result: the one running this.
$ENV{PERL} = $^X;

my $manifest = abs_path('Cargo.toml') or die "$0: no Cargo.toml here\n";

# Diagnostics go to the terminal; stdout carries one JSON message per
# line, which says where cargo put each artifact. Asking cargo is the
# only reliable way to learn that: the directory depends on
# CARGO_TARGET_DIR, cargo configuration and --target, and the file
# name on the platform.
open my $cargo, '-|', $ENV{CARGO} || 'cargo', 'build', '--release',
    '--message-format=json-render-diagnostics', @cargo_args
    or die "$0: cannot run cargo: $!\n";

my $built;
while (my $line = <$cargo>) {
    next unless $line =~ /^\{/;
    my $msg = eval { decode_json($line) } or next;
    next unless ($msg->{reason} // '') eq 'compiler-artifact';
    # Dependencies report artifacts too; take the one of this crate.
    next unless abs_path($msg->{manifest_path} // '') eq $manifest;
    next unless grep { $_ eq 'cdylib' } @{ $msg->{target}{kind} || [] };
    ($built) = grep { /\.(?:so|dylib|dll)$/ } @{ $msg->{filenames} || [] };
}
close $cargo or die "$0: cargo build failed\n";
defined $built
    or die "$0: cargo reported no shared library; is crate-type [\"cdylib\"]?\n";

# Keep the timestamp of an unchanged file, so that nothing depending
# on it is rebuilt.
if (-e $dest and compare($built, $dest) == 0) {
    print "$dest is up to date\n";
    exit 0;
}
make_path(dirname($dest));
copy($built, $dest) or die "$0: cannot copy $built to $dest: $!\n";
chmod 0755, $dest;
print "$built -> $dest\n";
