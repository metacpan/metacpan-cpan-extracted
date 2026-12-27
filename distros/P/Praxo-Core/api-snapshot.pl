#!/usr/bin/env perl

use strict;
use warnings;
use FindBin;
use lib "$FindBin::Bin/lib";
use File::Spec;
use Cwd qw(abs_path);
use Praxo::Core ();

my $SELF = abs_path($FindBin::Bin);
my $ROOT = abs_path(File::Spec->catdir($SELF, '..', '..'));

sub read_text {
    my ($path) = @_;
    open my $fh, '<:raw', $path or die "read $path: $!\n";
    local $/;
    my $text = <$fh>;
    close $fh;
    $text =~ s/\r\n/\n/g;
    return $text;
}

my $version = read_text(File::Spec->catfile($SELF, 'VERSION'));
$version =~ s/^\s+|\s+$//g;
my $spec = Praxo::Core::spec_version();

my @entries;
my @sources = (
    glob(File::Spec->catfile($SELF, 'lib', 'Praxo', '*.pm')),
    glob(File::Spec->catfile($SELF, 'lib', 'Praxo', 'Candidate', '*.pm')),
    map { File::Spec->catfile($SELF, 'lib', 'Praxo', 'Contract04', "$_.pm") }
        qw(Assembly Config Delegation),
);
for my $path (sort @sources) {
    my $text = read_text($path);
    my $package = 'main';
    for my $line (split /\n/, $text) {
        $package = $1 if $line =~ /^package\s+([A-Za-z0-9_:]+)/;
        if ($line =~ /^sub\s+([A-Za-z_][A-Za-z0-9_]*)/) {
            next if $1 =~ /^_/;
            push @entries, "$package\::$1";
        }
    }
}
@entries = sort @entries;
my %seen;
@entries = grep { !$seen{$_}++ } @entries;

my $content = join "\n",
    "# PRAXO-CORE Perl API $version",
    "# SPEC_VERSION $spec",
    "",
    @entries,
    "";

my $check = grep { $_ eq '--check' } @ARGV;
my $target = File::Spec->catfile($SELF, 'api', "$version.txt");
if ($check) {
    if (!-f $target) {
        print STDERR "missing snapshot: $target\n";
        exit 1;
    }
    if (read_text($target) ne $content) {
        print STDERR "snapshot is stale: $target\n";
        exit 1;
    }
    print "snapshot is current: $target\n";
} else {
    my $dir = File::Spec->catdir($SELF, 'api');
    mkdir $dir unless -d $dir;
    open my $fh, '>:raw', $target or die "write $target: $!\n";
    print {$fh} $content;
    close $fh;
    print "wrote $target\n";
}
