package main;

use strict;
use warnings;
use Test2::V0;
use Carp                      qw(croak);
use File::Spec                ();
use File::Temp                qw(tempfile);
use FindBin                   ();
use Math::RiceMath::Sequences ();

sub _read {
    my ($path) = @_;
    open my $fh, '<', $path or croak "$path: $!";
    my $text = do { local $/ = undef; <$fh> };
    close $fh or croak "close $path: $!";
    return $text;
}

my $root = File::Spec->catdir( $FindBin::Bin, File::Spec->updir, File::Spec->updir );
plan skip_all => 'repository checkout required'
    if !-f File::Spec->catfile( $root, 'docs', 'perl.md' );
my $doc = _read( File::Spec->catfile( $root, 'docs', 'perl.md' ) );

# Given each public function, when the page is read, then its complete section exists.
for my $name (@Math::RiceMath::Sequences::EXPORT_OK) {
    my ($section) = $doc =~ /^[#]{3}[ ]`\Q$name\E`\n(.*?)(?=^[#]{2}|\z)/xms;
    ok( defined $section, "section: $name" );
    for my $field ( 'In plain words', 'Call', 'Inputs', 'Result', 'Errors', 'Example', 'Method' ) {
        like( $section // q{}, qr/\*\*\Q$field\E:\*\*/xms, "$name: $field" );
    }
}

# Given the page, when its headings are read, then install and the quick start precede functions.
my @headings = $doc =~ /^([#]{2}[ ][^\n]+)$/gxms;
is( \@headings,
    [   map {"## $_"} (
            'Install',      'Quick start', 'Functions',     'Errors',
            'Number types', 'Accuracy',    'Release notes', 'Help',
            'Technical notes'
        )
    ],
    'page section order'
);

# Given all page examples, when Perl executes them, then each shown output agrees.
my @blocks = $doc =~ /^```perl\n(.*?)^```\n\n```text\n(.*?)^```/gxms;
is( scalar @blocks, 80, '40 executable examples with output' );
my @code_blocks = $doc =~ /^```perl$/gxms;
is( scalar @code_blocks, scalar @blocks / 2, 'every code block has checked output' );
is( $blocks[0],
    _read( File::Spec->catfile( $root, 'perl', 'examples', 'example.pl' ) ),
    'quick start keeps the complete example script'
);
my ( $fh, $path ) = tempfile( SUFFIX => '.pl', UNLINK => 1 );
print {$fh} "use strict;\nuse warnings;\nuse Math::RiceMath::Sequences ();\n" or croak "print: $!";
my $expected = q{};
my $index    = 0;

while (@blocks) {
    my ( $code, $output ) = splice @blocks, 0, 2;
    print {$fh} "{\n$code\n}\nprint qq(example $index end\\n);\n" or croak "print: $!";
    $expected .= $output . "example $index end\n";
    $index++;
}
close $fh or croak "close: $!";
alarm 45;
open my $pipe, '-|', $^X, "-I$root/perl/lib", $path or croak "example: $!";
my $actual = do { local $/ = undef; <$pipe> };
ok( close($pipe), 'examples exit successfully' );
alarm 0;
my @expected = split /\n/xms, $expected, -1;
my @actual   = split /\n/xms, $actual // q{}, -1;
is( scalar @actual, scalar @expected, 'output line count including final newline' );

for my $i ( 0 .. $#expected ) {
    is( $actual[$i], $expected[$i], 'combined example output line ' . ( $i + 1 ) );
}

done_testing;

1;
