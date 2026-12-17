package main;
use strict;
use warnings;
use Test2::V0;
use Carp qw(croak);
use Cwd  qw(abs_path);
use File::Find;
use File::Spec;
use File::Temp qw(tempdir);
use FindBin    qw($Bin);
use Pod::Checker;
use Math::RiceMath::Conjunction ();

sub read_text {
    my ($path) = @_;
    open my $fh, '<:encoding(UTF-8)', $path or croak "Cannot open $path: $!";
    my $text = do { local $/ = undef; <$fh> };
    close $fh or croak "Cannot close $path: $!";
    return $text;
}

sub check_module_pod {
    my ($file) = @_;
    my $report = q{};
    open my $out, '>', \$report or croak "Cannot open report: $!";
    my $checker = Pod::Checker->new( -warnings => 2 );
    $checker->parse_from_file( $file, $out );
    close $out or croak "Cannot close report: $!";
    is( $checker->num_errors,   0, "no POD errors in $file" )   or diag($report);
    is( $checker->num_warnings, 0, "no POD warnings in $file" ) or diag($report);
    return;
}

sub synopsis_code {
    my ($section) = @_;
    my @code;
    for my $line ( split /\n/xms, $section // q{} ) {
        if ( $line =~ /^[ ]{4}(.*)\z/xms ) { push @code, $1;           next }
        if ( $line =~ /^\s*\z/xms )        { push @code, q{} if @code; next }
        last if @code;
    }
    return join( "\n", @code ) . "\n";
}

my $dist = abs_path( File::Spec->catdir( $Bin, q{..} ) );
my $lib  = File::Spec->catdir( $dist, 'lib' );
my $main = File::Spec->catfile( $lib, 'Math', 'RiceMath', 'Conjunction.pm' );

my @modules;
find( { wanted => sub { push @modules, $File::Find::name if /\.pm\z/xms }, no_chdir => 1 }, $lib );
@modules = sort @modules;

# Given every module under lib, When Pod::Checker runs, Then it reports 0 errors and 0 warnings.
ok( scalar @modules, 'modules found under lib' );
check_module_pod($_) for @modules;

# Given the main module, When reading its headings, Then the 13 CPAN sections are in order.
my $text     = read_text($main);
my @required = (
    'NAME',                      'VERSION',  'SYNOPSIS',  'DESCRIPTION',
    'INSTALLATION',              'EXPORTS',  'FUNCTIONS', 'ERRORS',
    'NUMBER TYPES AND ACCURACY', 'SEE ALSO', 'SUPPORT',   'AUTHOR',
    'COPYRIGHT AND LICENSE',
);
my @found  = $text =~ /^=head1 [ ] (.+?) \s*$/xmsg;
my @wanted = @required;
my @order  = grep { my $h = $_; @wanted && $h eq $wanted[0] ? shift(@wanted) : 0 } @found;
is( \@order, \@required, 'all 13 required =head1 sections exist in order' );
like( $text, qr{https://justanyone\.com}xms, 'copyright section links justanyone.com' );
like(
    $text,
    qr/^This [ ] document [ ] describes [ ] version [ ] v0\.1\.2/xms,
    'VERSION states v0.1.2'
);

# Given EXPORT_OK, When reading the POD, Then each function has a non-empty =head2 entry.
for my $name (@Math::RiceMath::Conjunction::EXPORT_OK) {
    my ($body) = $text =~ /^=head2 [ ] \Q$name\E \s*\n (.*?) (?= ^=head[12] | ^=cut | \z)/xmsg;
    ok( defined $body && $body =~ /\S/xms, "POD documents $name" );
}

# Given the SYNOPSIS, When running it with this Perl, Then it exits 0 and prints output.
my ($section) = $text =~ /^=head1 [ ] SYNOPSIS \s*\n (.*?) (?= ^=head1 )/xms;
ok( defined $section, 'SYNOPSIS section found' );
my $snippet = synopsis_code($section);
like( $snippet, qr/use [ ] Math::RiceMath::Conjunction [ ] qw/xms, 'SYNOPSIS imports functions' );
unlike( $snippet, qr/[\$]VERSION/xms, 'SYNOPSIS does not only print VERSION' );
like( $snippet, qr/printf|print/xms, 'SYNOPSIS prints results' );
my $have_library = eval { Math::RiceMath::Conjunction::library_path(); 1 };
SKIP: {
    skip 'native library not present', 2 if !$have_library;
    my $tmp  = tempdir( CLEANUP => 1 );
    my $path = File::Spec->catfile( $tmp, 'synopsis.pl' );
    open my $fh, '>:encoding(UTF-8)', $path or croak "Cannot write $path: $!";
    print {$fh} $snippet or croak "Cannot print: $!";
    close $fh            or croak "Cannot close $path: $!";
    open my $child, '-|', $^X, "-I$lib", $path or croak "Cannot run SYNOPSIS: $!";
    my $output = do { local $/ = undef; <$child> };
    close $child;
    is( $?, 0, 'SYNOPSIS exits 0' );
    ok( length( $output // q{} ), 'SYNOPSIS prints non-empty output' );
}

# Given Changes, When reading it, Then it mentions the current version.
my $changes = File::Spec->catfile( $dist, 'Changes' );
ok( -f $changes, 'Changes exists' );
my $version = $Math::RiceMath::Conjunction::VERSION;
$version =~ s/\Av//xms;
like( read_text($changes), qr/^v? \Q$version\E \b/xms, 'Changes mentions the current version' );

done_testing;
1;
