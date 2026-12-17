#!/usr/bin/env perl
use 5.020;
use strict;
use warnings;
use Test2::V0;
use English qw( -no_match_vars );
use FindBin qw($Bin);
use Cwd     qw(abs_path);
use Carp    qw(croak);

# Outside a git clone the repository files are missing.
plan( skip_all => 'repository checkout required' )
    if !-e "$Bin/../../.git" || !-f "$Bin/../../Cargo.toml";

my $root   = abs_path("$Bin/../..");
my $marker = '<!-- expected output of perl/examples/example.pl -->';

sub slurp {
    my ($path) = @_;
    open my $handle, q{<}, $path or croak "Cannot open $path: $OS_ERROR";
    local $INPUT_RECORD_SEPARATOR = undef;
    my $text = <$handle>;
    close $handle or croak "Cannot close $path: $OS_ERROR";
    return $text;
}

my $doc    = slurp("$root/docs/perl.md");
my $script = slurp("$root/perl/examples/example.pl");

# Given the document, when its perl block is read, then it equals the example script.
my ($perl_block) = $doc =~ /^```perl\n(.*?)^```$/xmsg;
is $perl_block, $script, 'perl block equals perl/examples/example.pl';

# Given the example, when run, then its output equals the text block after the marker.
my ($expected) = $doc =~ /\Q$marker\E\n```text\n(.*?)^```$/xms;
ok defined $expected, 'document has the marker and a text block';
my $pid = open my $pipe, q{-|};
croak "Cannot fork: $OS_ERROR" if !defined $pid;
if ( !$pid ) {
    exec $EXECUTABLE_NAME, '-I', "$root/perl/lib", "$root/perl/examples/example.pl"
        or croak "Cannot run example: $OS_ERROR";
}
my $output = do { local $INPUT_RECORD_SEPARATOR = undef; <$pipe> }
    // q{};
close $pipe;    ## no critic (InputOutput::RequireCheckedClose) -- status is read from CHILD_ERROR
is $CHILD_ERROR, 0, 'example exits with status 0';
my @want = split /\n/xms, $expected // q{}, -1;
my @got  = split /\n/xms, $output, -1;
for my $index ( 0 .. ( @want > @got ? $#want : $#got ) ) {
    is $got[$index], $want[$index], 'output line ' . ( $index + 1 );
}

# Given @EXPORT_OK, when compared with the document, then every name is in it.
require Math::RiceMath::OptimSmall;
for my $name (@Math::RiceMath::OptimSmall::EXPORT_OK) {
    like $doc, qr/`\Q$name\E`/xms, "document names $name";
}

done_testing;
