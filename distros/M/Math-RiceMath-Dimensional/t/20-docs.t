package main;
use 5.020;
use strict;
use warnings;
use Test2::V0;
use Carp    qw(croak);
use FindBin qw($Bin);
use lib "$Bin/../lib";
use Math::RiceMath::Dimensional;

plan( skip_all => 'repository checkout required' )
    if !-f "$Bin/../../docs/perl.md" || !-f 'perl/Makefile.PL';

sub read_text {
    my ($path) = @_;
    open my $in, '<:encoding(UTF-8)', $path or croak "Cannot open $path: $!";
    local $/ = undef;
    my $text = <$in>;
    close $in or croak "Cannot close $path: $!";
    return $text;
}

subtest 'Given the example, when run, then every output line equals the document' => sub {
    my $doc        = read_text("$Bin/../../docs/perl.md");
    my $marker     = quotemeta '<!-- expected output of perl/examples/example.pl -->';
    my ($expected) = $doc =~ m{$marker\s*```text\n(.*?)```}msx;
    ok( defined $expected, 'marked output block exists' );
    open my $run, '-|', $^X, "-I$Bin/../lib", "$Bin/../examples/example.pl"
        or croak "Cannot run example: $!";
    my @actual = <$run>;
    ok( close($run), 'example exits successfully' );
    my @expected = split /(?<=\n)/x, $expected // q{};
    is( scalar @actual, scalar @expected, 'output line count' );

    for my $at ( 0 .. $#expected ) {
        is( $actual[$at], $expected[$at], 'example output line ' . ( $at + 1 ) );
    }
    my ($script) = $doc =~ m{```perl\n(package[ ]main;.*?)``` }msx;
    is( $script, read_text("$Bin/../examples/example.pl"),
        'Perl block equals the complete script' );
};

subtest 'Given the API exports, when read, then the document names every export' => sub {
    my $doc = read_text("$Bin/../../docs/perl.md");
    for my $module (@Math::RiceMath::Dimensional::EXPORT_OK) {
        like( $doc, qr/\Q$module\E/x, "$module is documented" );
        next if !$module->can('import');
        no strict 'refs';    ## no critic (TestingAndDebugging::ProhibitNoStrict) -- Read each loaded module's export inventory.
        my @names = @{ $module . '::EXPORT_OK' };
        for my $name (@names) {
            like( $doc, qr/`\Q$name\E`/x, "$module export $name is documented" );
        }
    }
};
done_testing;
1;
