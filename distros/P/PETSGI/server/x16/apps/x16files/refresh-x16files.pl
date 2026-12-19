#!/usr/bin/perl
use strict;
use warnings;
use Cwd qw(abs_path);
use Digest::SHA;
use Fcntl qw(:flock);
use File::Temp qw(tempfile);
use FindBin ();
use HTTP::Tiny;

my ($output, $review, $audit) = @ARGV;
die "usage: $0 OUTPUT_DIRECTORY REVIEWED.json [AUDIT.json]\n"
    unless (@ARGV == 2 || @ARGV == 3) && -d $output;

$_ = abs_path($_) for grep { defined } ($output, $review, $audit);
chdir $output or die "enter catalog directory: $!\n";
open my $lock, '>>', "$output/.refresh.lock" or die "open refresh lock: $!\n";
exit unless flock($lock, LOCK_EX | LOCK_NB);

# A feed 304 must not suppress a changed local review or audit policy.
my $policy = Digest::SHA->new(256);
for my $path (grep { defined } ($review, $audit, "$FindBin::RealBin/prepare-x16files.pl",
                               "$FindBin::RealBin/../../../../lib/PETSGI/Target/X16.pm")) {
    open my $input, '<:raw', $path or die "open $path: $!\n";
    $policy->addfile($input);
    close $input or die "close $path: $!\n";
}
my $fingerprint = $policy->hexdigest;
my $previous = '';
if (open my $old, '<', "$output/.review-fingerprint") {
    chomp($previous = <$old> // '');
    close $old;
}
my %headers;
if ($previous eq $fingerprint && open my $meta, '<', "$output/.feed-last-modified") {
    chomp(my $modified = <$meta> // '');
    $headers{'If-Modified-Since'} = $modified if $modified =~ /\A[\x20-\x7e]+\z/ && -s "$output/index.json";
    close $meta;
}
my $response = HTTP::Tiny->new(
    agent => 'PETSGI-x16files/1',
    verify_SSL => 1,
    timeout => 8,
    max_size => 4 * 1024 * 1024,
    max_redirect => 0,
)->get('https://x16files.com/directory/data/launcher.json', { headers => \%headers });
exit if $response->{status} == 304;
die "launcher feed fetch failed (HTTP $response->{status})\n" unless $response->{success};

my ($file, $path) = tempfile(DIR => $output, UNLINK => 1);
binmode $file, ':raw' or die "binmode: $!\n";
print {$file} $response->{content} or die "write feed: $!\n";
close $file or die "close feed: $!\n";
system($^X, "$FindBin::RealBin/prepare-x16files.pl", $path, $review, $output,
    defined $audit ? ($audit) : ()) == 0 or die "catalog refresh failed\n";

my ($meta, $meta_path) = tempfile(DIR => $output, UNLINK => 1);
print {$meta} ($response->{headers}{'last-modified'} // ''), "\n" or die "write refresh metadata: $!\n";
close $meta or die "close refresh metadata: $!\n";
rename $meta_path, "$output/.feed-last-modified" or die "publish refresh metadata: $!\n";


my ($policy_file, $policy_path) = tempfile(DIR => $output, UNLINK => 1);
print {$policy_file} "$fingerprint\n" or die "write review fingerprint: $!\n";
close $policy_file or die "close review fingerprint: $!\n";
rename $policy_path, "$output/.review-fingerprint" or die "publish review fingerprint: $!\n";
