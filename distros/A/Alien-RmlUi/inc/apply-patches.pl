use strict;
use warnings;
use Digest::SHA qw(sha256_hex);
use Text::Patch qw(patch);
use FindBin;
use File::Spec;

my $source = shift or die "Usage: perl inc/apply-patches.pl RMLUI_SOURCE\n";
my @patches = (
    ['0001-svg-render-manager.patch', 'Source/SVG/SVGCache.cpp',
     '9141d75743798e499fad9c27c51a52274dfc9aec2151250c76a3ff885e547149',
     'd3545310d9610589f9cf60a0c488245e43f08f0c6e37d2423cdc6318b97a4bdc'],
    ['0002-svg-threads.patch', 'CMake/Dependencies.cmake',
     '8f1e237d78a426c61dcd2cc03468d40103db853c8c0236fd95767e47d8590e5d',
     'af4f05d6f4e82875d97aa1b63e198f679b96e40fd865526fda5bd0e386d3fece'],
);
sub read_file {
    open my $fh, '<:raw', $_[0] or die "Read $_[0]: $!";
    local $/;
    my $text = <$fh>;
    $text =~ s/\r\n/\n/g;
    return $text;
}
for my $entry (@patches) {
    my ($name, $relative, $before, $after) = @$entry;
    my $file = File::Spec->catfile($source, split m{/}, $relative);
    my $old = read_file($file);
    next if sha256_hex($old) eq $after; # Safe build retry.
    die "Unexpected upstream source for $relative; review patch before updating RmlUi\n"
        unless sha256_hex($old) eq $before;
    my $diff = read_file("$FindBin::Bin/../patches/$name");
    my $new = patch($old, $diff, STYLE => 'Unified');
    die "Patch verification failed: $name\n" unless sha256_hex($new) eq $after;
    open my $fh, '>:raw', $file or die "Write $file: $!";
    print {$fh} $new;
    close $fh or die $!;
    print "Applied and verified $name\n";
}
