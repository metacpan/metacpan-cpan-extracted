package main;
use strict;
use warnings;

use File::Find ();
use File::Spec;
use File::Temp   qw(tempdir);
use FindBin      qw($RealBin);
use Pod::Checker ();
use Test2::V0;

# The distribution root is the parent of t/, in the repository and in an unpacked tarball.
my $root = File::Spec->catdir( $RealBin, File::Spec->updir );
my $lib  = File::Spec->catdir( $root,    'lib' );
my $main = File::Spec->catfile( $lib, 'Math', 'RiceMath', 'GraphInvariants.pm' );

my @pm;
File::Find::find( { wanted => sub { push @pm, $File::Find::name if /[.]pm\z/x }, no_chdir => 1 },
    $lib );
@pm = sort @pm;

sub slurp {
    my ($path) = @_;
    open my $fh, '<', $path or die "Cannot read $path: $!\n";
    local $/ = undef;
    my $text = <$fh>;
    close $fh or die "Cannot close $path: $!\n";
    return $text;
}

# 1. Pod::Checker reports no error and no warning in each module.
cmp_ok( scalar @pm, '>=', 13, 'the module files are found' );
for my $file (@pm) {
    my $pod = slurp($file);
    for my $section (qw(NAME SYNOPSIS DESCRIPTION AUTHOR)) {
        like( $pod, qr/^=head1[ ]\Q$section\E\s*\n\s*\S/mx, "$file has nonempty $section POD" );
    }
    if ( $file ne $main ) {
        like( $pod, qr/^=head1[ ]LICENSE\s*\n\s*\S/mx, "$file has LICENSE POD" );
    }
    my $checker = Pod::Checker->new( -warnings => 2 );
    open my $null, '>', File::Spec->devnull or die "Cannot open null device: $!\n";
    $checker->parse_from_file( $file, $null );
    close $null or die "Cannot close null device: $!\n";
    is( $checker->num_errors,   0, "$file has no POD error" );
    is( $checker->num_warnings, 0, "$file has no POD warning" );
}

# 2. The 13 required head1 sections exist in order.
my $text     = slurp($main);
my @required = (
    'NAME',                      'VERSION',  'SYNOPSIS',  'DESCRIPTION',
    'INSTALLATION',              'EXPORTS',  'FUNCTIONS', 'ERRORS',
    'NUMBER TYPES AND ACCURACY', 'SEE ALSO', 'SUPPORT',   'AUTHOR',
    'COPYRIGHT AND LICENSE',
);
my @found = $text =~ /^=head1[ ](.+?)\s*$/mgx;
is( \@found, \@required, 'the 13 required head1 sections are in order' );
like( $text, qr{https://justanyone[.]com}x, 'the copyright section names the author site' );

# 3. POD coverage: every export has a head2 entry with text.
unshift @INC, $lib;
require Math::RiceMath::GraphInvariants;
my @exports = @Math::RiceMath::GraphInvariants::EXPORT_OK;
cmp_ok( scalar @exports, '>', 0, 'the module has exports' );
my ($functions) = $text =~ /^=head1[ ]FUNCTIONS\s*\n(.*?)^=head1[ ]/msx;
ok( defined $functions, 'the FUNCTIONS section is found' );
$functions //= q{};
my %body;
while ( $functions =~ /^=head2[ ](\w+)\s*\n(.*?)(?=^=head2[ ]|\z)/msgx ) { $body{$1} = $2; }

for my $name (@exports) {
    ok( defined $body{$name} && $body{$name} =~ /\S{3}/x, "$name has a head2 entry with text" );
    for my $field (qw(Inputs Errors)) {
        like( $body{$name} // q{}, qr/^\Q$field\E:[ ]*\S/mx, "$name documents $field" );
    }
    like( $body{$name} // q{}, qr/Returns:\s*\S/x,           "$name documents its return value" );
    like( $body{$name} // q{}, qr/^[ ]{4}.*\b\Q$name\E\(/mx, "$name has a call example" );
}

# 4. The SYNOPSIS code runs, exits 0 and prints something other than the version.
my ($synopsis) = $text =~ /^=head1[ ]SYNOPSIS\s*\n(.*?)^=head1[ ]/msx;
ok( defined $synopsis, 'the SYNOPSIS is found' );
$synopsis //= q{};
my ($code) = $synopsis =~ /\A(.*?)^This[ ]program[ ]prints:/msx;
$code //= $synopsis;
$code =~ s/^[ ]{4}//mgx;
like( $code, qr/^use[ ]strict;/mx,   'the SYNOPSIS code is self-contained' );
like( $code, qr/^use[ ]warnings;/mx, 'the SYNOPSIS enables warnings' );
my ($expected) = $synopsis =~ /^This[ ]program[ ]prints:\s*\n(.*)\z/msx;
ok( defined $expected, 'the SYNOPSIS gives expected output' );
$expected //= q{};
$expected =~ s/^[ ]{4}//mgx;
$expected =~ s/\s+\z/\n/x;
my $dir    = tempdir( CLEANUP => 1 );
my $script = File::Spec->catfile( $dir, 'synopsis.pl' );
open my $out, '>', $script or die "Cannot write $script: $!\n";
print {$out} $code;
close $out or die "Cannot close $script: $!\n";
open my $pipe, '-|', $^X, "-I$lib", $script or die "Cannot run $script: $!\n";
my $output = do { local $/ = undef; <$pipe> };
my $closed = close $pipe;
ok( $closed, 'the SYNOPSIS code exits 0' );
is( $?, 0, 'the exit status is 0' );
ok( length $output, 'the SYNOPSIS code prints output' );
is( $output, $expected, 'the SYNOPSIS output matches its documented results' );
isnt( $output, "$Math::RiceMath::GraphInvariants::VERSION\n",
    'the output is not only the version' );

# Given each function example, when run together, then all examples exit successfully.
my $examples = File::Spec->catfile( $dir, 'examples.pl' );
my $examples_code
    = "use strict;\nuse warnings;\n"
    . 'use Math::RiceMath::GraphInvariants qw('
    . join( q{ }, @exports )
    . ");\nuse Math::RiceMath::GraphInvariants::Graph ();\n";
for my $name (@exports) {
    my ($example) = ( $body{$name} // q{} ) =~ /(^[ ]{4}\S.*)\z/msx;
    $example //= q{};
    $examples_code .= "{ # $name\n";
    $examples_code .= "my \$g = Math::RiceMath::GraphInvariants::Graph->cycle(4);\n"
        if $example !~ /my[ ]\$g\b/x;
    $examples_code .= $example . "}\n";
}
open my $example_out, '>', $examples or die "Cannot write $examples: $!\n";
print {$example_out} $examples_code;
close $example_out or die "Cannot close $examples: $!\n";
open my $examples_pipe, '-|', $^X, "-I$lib", $examples or die "Cannot run $examples: $!\n";
my $examples_output = do { local $/ = undef; <$examples_pipe> };
ok( close($examples_pipe),   'all function examples exit successfully' );
ok( length $examples_output, 'function examples print output' );

# 5. Changes mentions the current version.
( my $version = $Math::RiceMath::GraphInvariants::VERSION ) =~ s/\Av//x;
my $changes = File::Spec->catfile( $root, 'Changes' );
ok( -f $changes, 'Changes exists' );
like( slurp($changes), qr/\Q$version\E/x, "Changes mentions $version" );

done_testing;

1;
