use strict;
use warnings;
use File::Spec;
use File::Temp qw(tempfile tempdir);
use Test::More;
use GO::Utils::File;

for my $format (['LF', "\n"], ['CRLF', "\r\n"], ['CR', "\r"]) {
    my ($name, $separator) = @$format;
    my ($file, $path) = tempfile(UNLINK => 1);
    binmode $file or die "Cannot set binary mode for $path: $!";
    print {$file} join($separator, '', '  0  ', '  ', "\tGENE1\t", '', 'GENE2')
        or die "Cannot write $path: $!";
    close $file or die "Cannot close $path: $!";

    is_deeply(
        [GO::Utils::File::GenesFromFile($path)],
        ['0', 'GENE1', 'GENE2'],
        "$name preserves zero and the final unterminated line while skipping blank lines",
    );
}

my $directory = tempdir(CLEANUP => 1);
my $missing = File::Spec->catfile($directory, 'missing.txt');
eval { GO::Utils::File::GenesFromFile($missing) };
like($@, qr/Cannot open \Q$missing\E/, 'Missing input reports its path');

my ($empty, $empty_path) = tempfile(UNLINK => 1);
close $empty or die "Cannot close $empty_path: $!";
is_deeply([GO::Utils::File::GenesFromFile($empty_path)], [], 'An empty file contains no genes');

done_testing();
