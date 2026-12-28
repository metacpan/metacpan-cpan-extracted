package Compiled;
use v5.38;
use Exporter 'import';
use File::Temp ();
use B::SourceMap;

our @EXPORT_OK = qw(write_module operators_of places_of);

# Not newdir: the end of a thread would remove the directory, with its copy of the object
my $directory = File::Temp::tempdir(CLEANUP => 1);
my $count     = 0;

# Writes a file that can be required, and returns its path
sub write_module ($code) {
    my $path = sprintf '%s/Case%d.pm', $directory, ++$count;
    open my $out, '>:raw', $path or die "$path: $!";
    print $out $code, "\n;1;\n";
    close $out or die "$path: $!";
    return $path;
}

sub operators_of ($code) {
    my $path = write_module($code);
    return B::SourceMap->record($path, sub { require $path });
}

# The same, as text: "&& 1:5", or "concat: in a quote"
sub places_of ($code) {
    return [ map { $_->{unknown} ? "$_->{op}: $_->{unknown}" : "$_->{text} $_->{line}:$_->{column}" } operators_of($code)->@* ];
}

1;
