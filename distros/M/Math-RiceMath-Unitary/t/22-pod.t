package main;
use strict;
use warnings;
use FindBin    qw($Bin);
use File::Find qw(find);
use File::Temp qw(tempfile);
use Pod::Checker;
use Test2::V0;

# Given the lib folder, when Pod::Checker reads each .pm file, then it finds 0 errors and 0 warnings.
my $lib = "$Bin/../lib";
my @files;
find( sub { push @files, $File::Find::name if /\.pm\z/x }, $lib );
ok( @files >= 1, 'there are module files' );

sub slurp {
    my ($path) = @_;
    open my $fh, '<', $path or die "cannot read $path\n";
    my $text = do { local $/ = undef; <$fh> };
    close $fh or die "cannot close $path\n";
    return $text;
}

sub pod_clean {
    my ($file) = @_;
    my $checker = Pod::Checker->new( -warnings => 2 );
    open my $null, '>', File::Spec->devnull or die "cannot open null device\n";
    $checker->parse_from_file( $file, $null );
    close $null or die "cannot close null device\n";
    return is( [ $checker->num_errors, $checker->num_warnings ], [ 0, 0 ], "POD clean: $file" );
}

pod_clean($_) for sort @files;

my $main  = "$lib/Math/RiceMath/Unitary.pm";
my $text  = slurp($main);
my ($pod) = $text =~ m{^__END__\n(.*)\z}msx;
ok( defined $pod, 'the module has POD after __END__' ) or bail_out('no POD');

# Given the main module, when its =head1 lines are read, then the 13 sections are in order.
my @want = (
    'NAME',                      'VERSION',  'SYNOPSIS',  'DESCRIPTION',
    'INSTALLATION',              'EXPORTS',  'FUNCTIONS', 'ERRORS',
    'NUMBER TYPES AND ACCURACY', 'SEE ALSO', 'SUPPORT',   'AUTHOR',
    'COPYRIGHT AND LICENSE',
);
my @got = $pod =~ m{^=head1[ ]+(.+?)\s*$}gmx;
is( \@got, \@want, 'the 13 =head1 sections are in order' );
like( $pod, qr{https://justanyone[.]com}x, 'the copyright section names the author site' );

# Given @EXPORT_OK, when the =head2 lines are read, then each function has a non-empty section.
my $module_ok    = eval { require Math::RiceMath::Unitary; 1 };
my ($module_why) = $module_ok ? () : split /\n/x, "$@";
my %body;
for my $part ( split m{^(?==head2[ ])}mx, $pod ) {
    my ( $title, $rest ) = $part =~ m{\A=head2[ ]+([^\n]+)\n(.*)\z}sx;
    next if !defined $rest;
    $rest =~ s{^=head1.*}{}msx;
    $body{$_} = $rest for $title =~ m{(\w+)}gx;
}
SKIP: {
    skip "Math::RiceMath::Unitary does not load: $module_why", 1 if !$module_ok;
    ok( @Math::RiceMath::Unitary::EXPORT_OK > 0, 'the module has exports' );
    for my $name (@Math::RiceMath::Unitary::EXPORT_OK) {
        ok( defined $body{$name} && $body{$name} =~ m{\S}x, "POD for $name" );
    }
}

# Given the SYNOPSIS code block, when it runs, then it exits 0 and prints text.
my ($syn)   = $pod =~ m{^=head1[ ]SYNOPSIS\n(.*?)^=head1}msx;
my ($block) = $syn =~ m{((?:^[ ]{4}[^\n]*\n|^\n)+)}mx;
$block =~ s{^[ ]{4}}{}gmx;
unlike( $block, qr{\A\s*(?:print|say)[^\n]*\$VERSION}x, 'the SYNOPSIS is not a version print' );
unlike( $block, qr{\$VERSION}x,                         'the SYNOPSIS does not use $VERSION' );
my $have_lib
    = eval { require Math::RiceMath::Unitary::FFI; Math::RiceMath::Unitary::FFI::find_library(); 1 };
SKIP: {
    skip 'no native library on this machine', 2 if !$have_lib;
    my ( $fh, $file ) = tempfile( SUFFIX => '.pl', UNLINK => 1 );
    print {$fh} $block;
    close $fh or die "cannot close $file\n";
    open my $run, '-|', "\"$^X\" \"-I$lib\" \"$file\" 2>&1" or die "cannot run $file\n";
    my $got = do { local $/ = undef; <$run> };
    my $ok  = close $run;
    ok( $ok, 'the SYNOPSIS exits 0' );
    like( $got, qr{\S}x, 'the SYNOPSIS prints output' );
}

# Given the dist folder, when Changes is read, then it names the current version.
SKIP: {
    skip "Math::RiceMath::Unitary does not load: $module_why", 1 if !$module_ok;
    my $version = $Math::RiceMath::Unitary::VERSION;
    $version =~ s{\Av}{}x;
    my $changes = slurp("$Bin/../Changes");
    like( $changes, qr{^v?\Q$version\E\b}mx, 'Changes names the version' );
}

done_testing;

1;
