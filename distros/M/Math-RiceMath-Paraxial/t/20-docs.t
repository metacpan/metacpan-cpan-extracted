package main;

use 5.020;
use strict;
use warnings;

use Carp       qw(croak);
use English    qw(-no_match_vars);
use FindBin    qw($Bin);
use IPC::Open3 qw(open3);
use Symbol     qw(gensym);
use lib "$Bin/../lib";
require Test2::V0;
Test2::V0->import;

skip_all('repository checkout required') if !-e "$Bin/../../.git";
require Math::RiceMath::Paraxial;

my $root   = "$Bin/../..";
my $script = "$root/perl/examples/example.pl";
my $marker = '<!-- expected output of perl/examples/example.pl -->';

sub read_text {
    my ($path) = @_;
    open my $handle, '<', $path or croak "Cannot open $path: $OS_ERROR";
    local $INPUT_RECORD_SEPARATOR = undef;
    my $text = <$handle>;
    close $handle or croak "Cannot close $path: $OS_ERROR";
    return $text;
}

sub capture {
    my (@command) = @_;
    my $err       = gensym;
    my $pid       = open3( my $in, my $out, $err, @command );
    close $in or croak "Cannot close stdin: $OS_ERROR";
    local $INPUT_RECORD_SEPARATOR = undef;
    my $output = <$out>;
    my $errors = <$err>;
    close $out or croak "Cannot close stdout: $OS_ERROR";
    close $err or croak "Cannot close stderr: $OS_ERROR";
    waitpid $pid, 0;
    return ( $output // q{}, $errors // q{}, $CHILD_ERROR );
}

my $document = read_text("$root/docs/perl.md");
my $source   = read_text($script);

# Given the document, when its perl block is read, then it equals the example script.
my @perl_blocks = $document =~ /```perl\n(.*?)```/gxms;
is( scalar( grep { $_ eq $source } @perl_blocks ), 1, 'one perl block equals the script' );

# Given each example block of the page, when it runs, then its output equals the printed block.
my $code_re  = qr/```perl\n((?:(?!```).)*?)```\n\n/xms;
my $print_re = qr/Printed[ ]result:\n\n```text\n(.*?)```/xms;
my @examples = $document =~ /$code_re$print_re/gxms;
ok( @examples >= 80, 'the page has the examples' );
my $count = 0;
while ( my ( $code, $want ) = splice @examples, 0, 2 ) {
    $count++;
    my ( $got, $err, $state ) = capture( $EXECUTABLE_NAME, "-I$Bin/../lib", '-e', $code );
    is( $got,   $want, "example $count prints the page result" ) or diag($err);
    is( $state, 0,     "example $count exits 0" );
}

# Given the example, when it runs, then each output line matches the document.
my @markers = $document =~ /\Q$marker\E/gxms;
is( scalar @markers, 1, 'one expected-output marker' );
my ($expected) = $document =~ /\Q$marker\E\n```text\n(.*?)```/xms;
ok( defined $expected, 'expected output is a text block' );
my ( $output, $errors, $status ) = capture( $EXECUTABLE_NAME, $script );
is( $status, 0,   'example exits 0' ) or diag($errors);
is( $errors, q{}, 'example writes no stderr' );
my @got   = split /\n/xms, $output   // q{};
my @want  = split /\n/xms, $expected // q{};
my $lines = @got > @want ? @got : @want;

for my $index ( 0 .. $lines - 1 ) {
    my $number = $index + 1;
    is( $got[$index], $want[$index], "output line $number" );
}

# Given the document, when export names are read, then every @EXPORT_OK name appears.
for my $name (@Math::RiceMath::Paraxial::EXPORT_OK) {
    like( $document, qr/\b\Q$name\E\b/xms, "document names $name" );
}

done_testing();

1;
