package main;

use strict;
use warnings;
use Carp       qw(croak);
use File::Find ();
use File::Temp ();
use File::Spec;
use FindBin      qw($Bin);
use Pod::Checker ();
require Test2::V0;

my $dist = File::Spec->rel2abs( File::Spec->catdir( $Bin, q{..} ) );
my $lib  = File::Spec->catdir( $dist, 'lib' );
my $main = File::Spec->catfile( $lib, qw(Math RiceMath FiniteFieldsCodes.pm) );

sub slurp {
    my ($path) = @_;
    open my $in, '<', $path or croak "Cannot open $path: $!";
    my $text = do { local $/ = undef; <$in> };
    close $in or croak "Cannot close $path: $!";
    return $text;
}

# Every module file passes Pod::Checker with no error and no warning.
my @modules;
File::Find::find(
    { wanted => sub { push @modules, $File::Find::name if m{ [.]pm \z }xms }, no_chdir => 1 },
    $lib );
Test2::V0::ok( scalar @modules, 'module files found under lib/' );
for my $file ( sort @modules ) {
    my $checker = Pod::Checker->new( -warnings => 2 );
    open my $null, '>', File::Spec->devnull or croak "Cannot open null device: $!";
    $checker->parse_from_file( $file, $null );
    close $null or croak "Cannot close null device: $!";
    Test2::V0::is( $checker->num_errors,   0, "$file has no POD error" );
    Test2::V0::is( $checker->num_warnings, 0, "$file has no POD warning" );
}

# The main module has the 13 required sections in order.
my $text     = slurp($main);
my @heads    = $text =~ m{ ^ =head1 \s+ ( [^\n]+ ) $ }xmsg;
my @required = (
    'NAME',                      'VERSION',  'SYNOPSIS',  'DESCRIPTION',
    'INSTALLATION',              'EXPORTS',  'FUNCTIONS', 'ERRORS',
    'NUMBER TYPES AND ACCURACY', 'SEE ALSO', 'SUPPORT',   'AUTHOR',
    'COPYRIGHT AND LICENSE',
);
Test2::V0::is( \@heads, \@required, 'the 13 =head1 sections are present and in order' );
Test2::V0::like(
    $text,
    qr{ https://justanyone[.]com }xms,
    'the license section links the author site'
);

# Every exported function has a =head2 section with text.
require lib;
lib->import($lib);
require Math::RiceMath::FiniteFieldsCodes;
my $version = $Math::RiceMath::FiniteFieldsCodes::VERSION;
my @exports = @Math::RiceMath::FiniteFieldsCodes::EXPORT_OK;
Test2::V0::ok( scalar @exports, 'EXPORT_OK is not empty' );
my ($functions) = $text =~ m{ ^ =head1 \s+ FUNCTIONS \s* $ (.*?) ^ =head1 \s+ ERRORS }xmsg;
$functions = q{} if !defined $functions;
my %body;

while ( $functions =~ m{ ^ =head2 \s+ ( \S+ ) [ \t]* \n ( .*? ) (?= ^ =head[12] | \z ) }xmsg ) {
    $body{$1} = $2;
}
for my $name (@exports) {
    my $section = $body{$name};
    Test2::V0::ok( defined $section && $section =~ m{ \w }xms,
        "$name has a non-empty =head2 section" );
}

# The SYNOPSIS code runs and prints something other than the version.
my ($synopsis) = $text =~ m{ ^ =head1 \s+ SYNOPSIS \s* $ (.*?) ^ =head1 \s }xmsg;
my $code = q{};
for my $block ( $synopsis =~ m{ ( (?: ^ [ ]{4} [^\n]* \n | ^ \n )+ ) }xmsg ) {
    next if $block !~ m{ use \s+ strict }xms || $code ne q{};
    $code = join "\n", map {s{ \A [ ]{4} }{}xmsr} split /\n/xms, $block;
}
Test2::V0::ok( length $code, 'SYNOPSIS has a code block' );
my $script = File::Spec->catfile( File::Temp::tempdir( CLEANUP => 1 ), 'synopsis.pl' );
open my $out, '>', $script or croak "Cannot write $script: $!";
print {$out} $code, "\n" or croak "Cannot write $script: $!";
close $out or croak "Cannot close $script: $!";
open my $run, '-|', $^X, "-I$lib", $script or croak "Cannot run SYNOPSIS: $!";
my $output = do { local $/ = undef; <$run> };
my $exit   = close $run;
Test2::V0::ok( $exit, 'SYNOPSIS exits 0' );
Test2::V0::ok( length $output && $output =~ m{ \S }xms, 'SYNOPSIS prints output' );
Test2::V0::isnt( $output =~ s{ \s+ \z }{}xmsr,
    $version, 'SYNOPSIS does not only print the version' );

# Changes names the current version.
my $changes = File::Spec->catfile( $dist, 'Changes' );
Test2::V0::ok( -f $changes, 'Changes exists' );
my $bare = $version =~ s{ \A v }{}xmsr;
Test2::V0::like( slurp($changes), qr{ \b v? \Q$bare\E \b }xms, "Changes mentions $version" );

Test2::V0::done_testing();

1;
