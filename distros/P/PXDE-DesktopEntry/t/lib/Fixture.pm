package Fixture;
use v5.36;
use Exporter 'import';
use File::Path qw(make_path);
use File::Basename qw(dirname);
our @EXPORT = qw(write_file desktop);
sub write_file ($path, $text) {
    make_path(dirname($path));
    open my $fh, '>:raw', $path or die "$path: $!";
    print $fh $text or die "write $path: $!";
    close $fh or die "close $path: $!";
    return $path;
}
sub desktop ($name, $extra = '') { "[Desktop Entry]\nType=Application\nName=$name\nExec=app\n$extra" }
1;
