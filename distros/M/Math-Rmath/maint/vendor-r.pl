#!/usr/bin/env perl
# Author: Dr Suman Khanal
use v5.36;
use Getopt::Long qw(GetOptions);
use Digest::SHA;
use Archive::Tar;
use File::Find qw(find);
use File::Path qw(make_path);
use File::Spec;

my ($archive,$sha,$version,$check,$output);
GetOptions('archive=s'=>\$archive,'sha256=s'=>\$sha,'version=s'=>\$version,
    'check=s'=>\$check,'output=s'=>\$output) or die "Invalid arguments\n";
die "Usage: perl maint/vendor-r.pl --archive FILE --sha256 SHA256 --version X.Y.Z (--check TREE | --output NEW_TREE)\n"
    unless !@ARGV && defined($archive) && defined($sha) && defined($version) &&
        $sha =~ /\A[0-9a-fA-F]{64}\z/ && $version =~ /\A\d+\.\d+\.\d+\z/ &&
        (defined($check) xor defined($output));
die "Output must not already exist\n" if defined($output) && (-e $output || -l $output);
open my $input,'<:raw',$archive or die "$archive: $!";
my $actual = Digest::SHA->new(256)->addfile($input)->hexdigest;
close $input;
die "Archive SHA256 mismatch\n" unless $actual eq lc($sha);

# Stream the archive without extracting or following links. Selection rules are
# deliberate: all top-level nmath C/headers/make templates, standalone manifests,
# the four standalone R_ext dependencies (plus the upstream Makefile reference),
# and the original RNG/stream sources used by configure.
sub selected ($path) {
    return $path =~ m{\A(?:
        VERSION|SVN-REVISION|
        src/nmath/[^/]+\.(?:c|h|in|win)|
        src/nmath/standalone/(?:README|test\.c|sunif\.c|Makefile\.in|Makefile\.win|libRmath\.pc\.in)|
        src/include/Rmath\.h0\.in|src/include/R_ext/(?:(?:Boolean|Print|Random|RS)\.h|Makefile\.in)|
        src/main/RNG\.c|src/library/base/R/TAOCP\.R|src/library/parallel/src/rngstream\.c
    )\z}x;
}
my $next = Archive::Tar->iter($archive,1) or die "Cannot read archive\n";
my %source;
while (my $member = $next->()) {
    my $path = $member->full_path;
    next unless $path =~ s{\AR-\Q$version\E/}{};
    # Check lexical safety before allowlisting: narrowing the header selection
    # must not turn an unsafe archive path into silently ignored input.
    die "Unsafe archive path: $path\n"
        if $path =~ /[\\:\0]/ || $path =~ m{(?:\A|/)\.\.?(?:/|\z)};
    next unless selected($path);
    die "Unsafe selected archive entry: $path\n"
        unless $member->is_file && !$member->is_symlink && !$member->is_hardlink &&
            !length($member->linkname // '') && !exists($source{$path});
    $source{$path} = $member->get_content;
}
for my $required (qw(VERSION SVN-REVISION src/include/Rmath.h0.in
    src/include/R_ext/Boolean.h src/include/R_ext/Print.h
    src/include/R_ext/Random.h src/include/R_ext/RS.h
    src/main/RNG.c src/library/base/R/TAOCP.R src/library/parallel/src/rngstream.c
    src/nmath/standalone/Makefile.in src/nmath/standalone/test.c src/nmath/standalone/sunif.c)) {
    die "Missing required upstream file: $required\n" unless exists $source{$required};
}
my $identity = $source{VERSION}; $identity =~ s/\s+\z//;
die "Archive VERSION does not match requested release\n" unless $identity eq $version;
if (defined $check) {
    die "Check tree does not exist\n" unless -d $check;
    my %existing;
    find({no_chdir=>1,wanted=>sub {
        return if -d $_ && !-l $_;
        die "Check tree contains symlink: $_\n" if -l $_;
        my $relative = File::Spec->abs2rel($_,$check);
        $relative =~ s{\\}{/}g;
        die "Unselected vendored file: $relative\n" unless exists $source{$relative};
        $existing{$relative} = 1;
    }},$check);
    for my $path (keys %source) {
        die "Missing vendored file: $path\n" unless $existing{$path};
        open my $fh,'<:raw',File::Spec->catfile($check,split m{/},$path) or die "$path: $!";
        my $content = do { local $/; <$fh> };
        die "Vendored file differs from archive: $path\n" unless $content eq $source{$path};
    }
    say "Verified ".scalar(keys %source)." unmodified files against R $version ($actual)";
} else {
    make_path($output);
    for my $path (keys %source) {
        my @parts = split m{/},$path;
        my $file = pop @parts;
        my $dir = File::Spec->catdir($output,@parts);
        make_path($dir);
        open my $fh,'>:raw',File::Spec->catfile($dir,$file) or die "$path: $!";
        print {$fh} $source{$path} or die "$path: $!";
        close $fh or die "$path: $!";
    }
    say "Staged ".scalar(keys %source)." files from R $version; active vendor tree unchanged.";
}
