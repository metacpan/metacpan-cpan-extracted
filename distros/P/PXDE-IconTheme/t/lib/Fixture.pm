package Fixture;
use v5.36;
use Exporter 'import';
use File::Path qw(make_path);
use File::Basename qw(dirname);
our @EXPORT = qw(write_file icon index_file);
sub write_file ($file, $text = '') {
    make_path(dirname($file));
    open my $fh, '>:raw', $file or die "$file: $!";
    print {$fh} $text;
    close $fh or die "$file: $!";
    return $file;
}
sub icon ($root, $theme, $dir, $name, $ext = 'png') {
    return write_file("$root/$theme/$dir/$name.$ext");
}
sub index_file ($root, $theme, $dirs, $parents = '', $scaled = '') {
    my $text = "[Icon Theme]\nName=$theme\nComment=Fixture\nDirectories=" .
        join(',', map { $_->[0] } grep { $_->[1] !~ /^Scale=[2-9]/m } @$dirs) .
        "\nInherits=$parents\nScaledDirectories=$scaled\n";
    for my $dir (@$dirs) {
        $text .= "\n[$dir->[0]]\n$dir->[1]\n";
    }
    return write_file("$root/$theme/index.theme", $text);
}
1;
