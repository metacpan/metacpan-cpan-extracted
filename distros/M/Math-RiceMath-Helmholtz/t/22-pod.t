package main;
use strict;
use warnings;
use Carp qw(croak);
use Test2::V0;
use File::Find                ();
use File::Spec                ();
use File::Temp                qw(tempfile);
use FindBin                   ();
use Pod::Checker              ();
use Math::RiceMath::Helmholtz ();
my $base = File::Spec->rel2abs( File::Spec->catdir( $FindBin::Bin, File::Spec->updir ) );
my $lib  = File::Spec->catdir( $base, 'lib' );
my $main = File::Spec->catfile( $lib, qw(Math RiceMath Helmholtz.pm) );

sub read_text {
    my ($path) = @_;
    open my $fh, '<', $path or croak "cannot open $path: $!";
    my $text = do { local $/ = undef; <$fh> };
    close $fh or croak "cannot close $path: $!";
    return $text;
}

my @files;
File::Find::find(
    { wanted => sub { push @files, $File::Find::name if /\.pm\z/xms }, no_chdir => 1 }, $lib );
ok( scalar @files, 'found .pm files' );
for my $file ( sort @files ) {
    my $checker = Pod::Checker->new( -warnings => 2 );
    open my $null, '>', File::Spec->devnull or croak "cannot open null: $!";
    $checker->parse_from_file( $file, $null );
    close $null or croak "cannot close null: $!";
    is( [ $checker->num_errors, $checker->num_warnings ], [ 0, 0 ], "POD clean: $file" );
}

my $text     = read_text($main);
my @required = split /,/xms,
    'NAME,VERSION,SYNOPSIS,DESCRIPTION,INSTALLATION,EXPORTS,FUNCTIONS,ERRORS,'
    . 'NUMBER TYPES AND ACCURACY,SEE ALSO,SUPPORT,AUTHOR,COPYRIGHT AND LICENSE';
my @found = $text =~ /^=head1[ ]+(.+?)\s*$/gxms;
is( \@found, \@required, 'required =head1 sections in order' );
like( $text, qr{https://justanyone[.]com}xms, 'author URL present' );

my @exports     = @Math::RiceMath::Helmholtz::EXPORT_OK;
my ($functions) = $text =~ /^=head1[ ]FUNCTIONS\n(.*?)^=head1[ ]/xms;
my %body        = ( $functions // q{} ) =~ /^=head2[ ]+(\S+)\n(.*?)(?=^=head2|\z)/gxms;
for my $name (@exports) {
    ok( defined $body{$name} && $body{$name} =~ /\S/xms, "$name has =head2 documentation" );
}

my ($synopsis) = $text =~ /^=head1[ ]SYNOPSIS\n(.*?)^=head1[ ]/xms;
my $code = q{};
for my $line ( split /^/xms, $synopsis // q{} ) {
    next if $line !~ s/\A[ ]{4}//xms;
    $code .= $line;
}
ok( length $code, 'SYNOPSIS has a code block' );
like( $code, qr/printf?\s/xms, 'SYNOPSIS prints results' );
unlike( $code, qr/\bprint\w*\s+\$(?:Math::RiceMath::Helmholtz::)?VERSION/xms, 'no VERSION print' );
my $lib_file = eval { Math::RiceMath::Helmholtz::library_path() };
my $have_lib = defined $lib_file && -f $lib_file;
SKIP: {
    skip 'no native library present', 2 if !$have_lib;
    my ( $fh, $name ) = tempfile( 'synopsis-XXXXXX', SUFFIX => '.pl', TMPDIR => 1, UNLINK => 1 );
    print {$fh} $code or croak "cannot write: $!";
    close $fh         or croak "cannot close: $!";
    open my $pipe, '-|', $^X, "-I$lib", $name or croak "cannot run SYNOPSIS: $!";
    my $output = do { local $/ = undef; <$pipe> };
    ok( close($pipe),             'SYNOPSIS exits 0' );
    ok( length( $output // q{} ), 'SYNOPSIS prints output' );
}

my $changes = File::Spec->catfile( $base, 'Changes' );
ok( -f $changes, 'Changes exists' );
( my $version = $Math::RiceMath::Helmholtz::VERSION ) =~ s/\Av//xms;
like( read_text($changes), qr/\bv?\Q$version\E\b/xms, 'Changes mentions version' );
done_testing;
1;
