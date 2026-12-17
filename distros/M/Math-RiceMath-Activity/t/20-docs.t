package main;

use strict;
use warnings;
use Carp       qw(croak);
use File::Temp ();
use IPC::Open3 qw(open3);
use Test2::V0;

my $in_perl = -d 'perl';
my $root    = $in_perl ? q{.}       : q{..};
my $lib     = $in_perl ? 'perl/lib' : 'lib';
my $script  = "$root/perl/examples/example.pl";
my $marker  = '<!-- expected output of perl/examples/example.pl -->';

plan( skip_all => 'repository checkout required' ) if !-e "$root/.git";

sub slurp {
    my ($path) = @_;
    open my $fh, '<', $path or croak "$path: $!";
    local $/ = undef;
    my $text = <$fh>;
    close $fh or croak "close: $!";
    return $text;
}

my $doc = slurp("$root/docs/perl.md");

# Given the document, when the perl block is read, then it equals the script.
my ($perl_block) = $doc =~ m{^```perl\n(.*?)^```\n}xmsg;
is( $perl_block, slurp($script), 'the perl block equals perl/examples/example.pl' );

# Given the marker, when the example runs, then each output line equals the document line.
my ($expected) = $doc =~ m{\Q$marker\E\n+```text\n(.*?)^```\n}xms;
ok( defined $expected, 'the document has the marker and a text block' );
my $pid = open3( '<&STDIN', my $out, undef, $^X, "-I$lib", $script );
my $got = do { local $/ = undef; <$out> };
waitpid $pid, 0;
$got //= q{};
my @got_lines      = split /\n/xms, $got;
my @expected_lines = split /\n/xms, $expected // q{};
my $count          = @got_lines > @expected_lines ? scalar @got_lines : scalar @expected_lines;

for my $i ( 0 .. $count - 1 ) {
    is( $got_lines[$i], $expected_lines[$i], 'output line ' . ( $i + 1 ) . ' equals the document' );
}

# Given each perl block that a text block follows, when it runs, then its output equals the text block.
my $perl_open = qr{^```perl\n}xms;
my $fence_end = qr{^```\n\n}xms;
my $comment   = qr{(?:<!--[^\n]*-->\n\n)?}xms;
my $text_open = qr{```text\n}xms;
my @pairs     = $doc =~ m{$perl_open(.*?)$fence_end$comment$text_open(.*?)^```\n}xmsg;
ok( @pairs >= 60, 'the document has at least 30 example pairs' );
my $tmp = File::Temp->new( SUFFIX => '.pl' );

while ( my ( $code, $want ) = splice @pairs, 0, 2 ) {
    seek $tmp, 0, 0;
    truncate $tmp, 0;
    print {$tmp} $code or croak "write: $!";
    $tmp->flush;
    open my $fh, '-|', $^X, "-I$lib", $tmp->filename or croak "run: $!";
    my $have = do { local $/ = undef; <$fh> };
    close $fh;    # an example may end with an uncaught error
    is( $have // q{}, $want,
        'example output equals the document: ' . ( split /\n/xms, $code )[-2] );
}

# Given the export list, when the document is read, then it names every function.
require Math::RiceMath::Activity;
my @missing = grep { $doc !~ m{\b\Q$_\E\b}xms } @Math::RiceMath::Activity::EXPORT_OK;
is( \@missing, [], 'the document names every name of @EXPORT_OK' );

done_testing;

1;
