package main;
use strict;
use warnings;
use Carp qw(croak);
use if !$^C, 'Test2::V0';
## no critic (Modules::ProhibitConditionalUseStatements) -- Syntax checks run without optional test dependencies.
use Cwd            qw(abs_path);
use File::Basename qw(dirname);
my $dist = dirname( dirname( abs_path(__FILE__) ) );
my $repo = dirname($dist);
plan( skip_all => 'repository checkout required' ) if !-e "$repo/.git";
chdir $repo or croak $!;
use File::Temp qw(tempfile);
use IPC::Open3 qw(open3);
use Symbol     qw(gensym);
require Math::RiceMath::Roots;

sub read_text {
    my ($path) = @_;
    open my $file, '<', $path or croak "$path: $!";
    my $text = do { local $/ = undef; <$file> };
    close $file or croak "$path: $!";
    return $text;
}

my $doc = read_text('docs/perl.md');
my ($program) = $doc =~ /```perl\n((?:(?!```).)*)```\s*<!--[ ]expected[ ]output/sx;
is( $program, read_text('perl/examples/example.pl'), 'document contains the complete script' );
my $marker = '<!-- expected output of perl/examples/example.pl -->';
my ($expected) = $doc =~ /\Q$marker\E\s*```text\n(.*?)```/sx;
ok( defined $expected, 'document has marked expected output' );
my $output = gensym;
my $pid    = open3( undef, $output, $output, $^X, '-Iperl/lib', 'perl/examples/example.pl' );
my $actual = do { local $/ = undef; <$output> };
close $output or croak $!;
waitpid $pid, 0;
is( $?, 0, 'example exits successfully' );
my @actual   = split /\n/x, $actual, -1;
my @expected = split /\n/x, $expected // q{}, -1;
is( scalar @actual, scalar @expected, 'example output line count' );

for my $index ( 0 .. $#expected ) {
    is( $actual[$index], $expected[$index], 'example output line ' . ( $index + 1 ) );
}
for my $name (@Math::RiceMath::Roots::EXPORT_OK) {
    like( $doc, qr/`\Q$name\E`/x, "document names $name" );
}
for my $section (
    'Install',      'Quick start', 'Functions',     'Errors',
    'Number types', 'Accuracy',    'Release notes', 'Help',
    'Technical notes'
    )
{
    my $heading = "## $section";
    like( $doc, qr/^\Q$heading\E$/mx, "section: $section" );
}
for my $name (@Math::RiceMath::Roots::EXPORT_OK) {
    next if $name =~ /_f32\z/x;
    like( $doc, qr/^[#]{3}[ ]`\Q$name\E`$/mx, "function section: $name" );
}

# Each page example (a perl block, then a text block) runs; its output must equal the text block.
my $count = 0;
while ( $doc =~ /```perl\n((?:(?!```).)*)```\s*```text\n((?:(?!```).)*)```/gsx ) {
    my ( $code, $want ) = ( $1, $2 );
    $count++;
    my ( $handle, $path ) = tempfile( SUFFIX => '.pl', UNLINK => 1 );
    print {$handle} $code or croak $!;
    close $handle         or croak $!;
    my $out   = gensym;
    my $child = open3( undef, $out, $out, $^X, '-Iperl/lib', $path );
    my $got   = do { local $/ = undef; <$out> };
    close $out or croak $!;
    waitpid $child, 0;
    is( $?,   0,     "page example $count exits successfully" );
    is( $got, $want, "page example $count output" );
}
cmp_ok( $count, '>=', 12, 'page has an example for each function and the quick start' );
unlike( $doc, qr/\bTODO\b/x, 'document has no unfinished markers' );
done_testing();
1;
