package main;
use strict;
use warnings;
use Carp qw(croak);
use Test2::V0;
use File::Find ();
use File::Spec ();
use File::Temp qw(tempfile);
use FindBin    ();
use Pod::Checker;
use Math::RiceMath::Padic ();

my $root = File::Spec->catdir( $FindBin::Bin, File::Spec->updir );
my $lib  = File::Spec->catdir( $root,         'lib' );
my $main = File::Spec->catfile( $lib, qw(Math RiceMath Padic.pm) );

sub slurp {
    my ($path) = @_;
    open my $fh, '<', $path or croak "$path: $!";
    local $/ = undef;
    my $text = <$fh>;
    close $fh or croak "close $path: $!";
    return $text;
}

my @modules;
File::Find::find( { wanted => sub { push @modules, $_ if /[.]pm\z/msx }, no_chdir => 1 }, $lib );
ok( scalar(@modules) >= 11, 'found the module files' );
for my $file ( sort @modules ) {
    my $checker = Pod::Checker->new( -warnings => 2 );
    open my $null, '>', File::Spec->devnull or croak "devnull: $!";
    $checker->parse_from_file( $file, $null );
    close $null or croak "close devnull: $!";
    is( [ $checker->num_errors, $checker->num_warnings ],
        [ 0,                    0 ],
        "$file: no POD error or warning"
    );
}

my $source = slurp($main);
my @heads  = $source =~ /^=head1[ ]+(.+?)\s*$/gmsx;
my @wanted = (
    'NAME',                      'VERSION',  'SYNOPSIS',  'DESCRIPTION',
    'INSTALLATION',              'EXPORTS',  'FUNCTIONS', 'ERRORS',
    'NUMBER TYPES AND ACCURACY', 'SEE ALSO', 'SUPPORT',   'AUTHOR',
    'COPYRIGHT AND LICENSE'
);
is( \@heads, \@wanted, 'all 13 =head1 sections, in order' );
like( $source, qr{https://justanyone[.]com}msx, 'the owner site is named' );

for my $name (@Math::RiceMath::Padic::EXPORT_OK) {
    my ($body) = $source =~ /^=head2[ ]+\Q$name\E\s*\n(.*?)(?=^=head[12]|\z)/msx;
    ok( defined $body && $body =~ /\S/msx, "$name has a =head2 section with text" );
}

my ($section) = $source =~ /^=head1[ ]+SYNOPSIS\n(.*?)(?=^=head1)/msx;
my $code      = join q{}, map {s/^[ ]{4}//msxr} grep {/^(?:[ ]{4}|\n)/msx} split /(?<=\n)/msx,
    $section // q{};
ok( $code =~ /\S/msx, 'SYNOPSIS has a code block' );
my ( $fh, $script ) = tempfile( 'synopsis-XXXXXX', TMPDIR => 1, UNLINK => 1 );
print {$fh} $code or croak "write $script: $!";
close $fh         or croak "close $script: $!";
open my $run, '-|', $^X, "-I$lib", $script or croak "run synopsis: $!";
my $output = do { local $/ = undef; <$run> };
ok( close($run),              'SYNOPSIS exits 0' );
ok( length( $output // q{} ), 'SYNOPSIS prints output' );
isnt( $output, "$Math::RiceMath::Padic::VERSION\n", 'SYNOPSIS does not only print the version' );

my $changes = File::Spec->catfile( $root, 'Changes' );
ok( -f $changes, 'Changes exists' );
my $version = $Math::RiceMath::Padic::VERSION =~ s/\Av//msxr;
like( slurp($changes), qr/\Q$version\E/msx, 'Changes names the current version' );

done_testing;

1;
