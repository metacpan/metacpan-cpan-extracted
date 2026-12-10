#!/usr/bin/perl -w

use strict;
use warnings;

use Proc::InvokeEditor;
use File::Spec;
use File::Temp qw(tempfile);
use Test::More tests => 9;

# --- Finding 8: argument validation must always run (no assert() no-ops) ---
my $e = Proc::InvokeEditor->new(editors => ['/bin/cat']);
eval { $e->editors('not-an-arrayref') };
like($@, qr/array reference/, 'editors() croaks on non-arrayref');
eval { $e->editors_prepend('not-an-arrayref') };
like($@, qr/array reference/, 'editors_prepend() croaks on non-arrayref');
eval { $e->editors_env('not-an-arrayref') };
like($@, qr/array reference/, 'editors_env() croaks on non-arrayref');

# --- Finding 3: keep_file path must not follow symlinks, must stay 0600 ---
my $kept = Proc::InvokeEditor->new(editors => ['/bin/cat'], keep_file => 1);
my $r1 = $kept->edit("first\n");
my $fname = $kept->{'filename'};
is($r1, "first\n", 'keep_file first edit round-trips');
printf "kept file perms after write: %04o\n", (stat($fname))[2] & 07777;
is((stat($fname))[2] & 07777, 0600, 'kept file is mode 0600');
my $r2 = $kept->edit("second\n");
is($r2, "second\n", 'keep_file second edit reuses the file');

# attacker replaces the kept file with a symlink to a victim file
my ($vfh, $victim) = tempfile(UNLINK => 0);
print $vfh "ORIGINAL\n";
close $vfh;
unlink $fname;
symlink $victim, $fname or die "symlink: $!";
eval { $kept->edit("ATTACKER\n") };
ok($@, 'keep_file edit dies when the file is a symlink');
{
  open my $c, '<', $victim or die "victim: $!";
  local $/;
  is(<$c>, "ORIGINAL\n", 'victim file was not overwritten');
}

# --- Finding 4: read-back must not follow a symlink planted by the editor ---
# editor that replaces the temp file with a symlink to /etc/hostname
my $swap_editor = join ' ', $^X, '-e',
  'unlink($ARGV[0]);symlink("/etc/hostname",$ARGV[0])';
my $swap = Proc::InvokeEditor->new(editors => [$swap_editor]);
eval { $swap->edit("data\n") };
ok($@, 'edit dies when the editor swaps the temp file for a symlink');
