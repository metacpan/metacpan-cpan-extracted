package main;
use 5.020;
use strict;
use warnings;
use Test2::V0;
use Carp           qw(croak);
use Cwd            qw(abs_path);
use File::Basename qw(dirname);
use File::Find     qw(find);
use File::Spec;
use Pod::Checker;
use Math::RiceMath::Algebras ();
my $dist = abs_path( File::Spec->catdir( dirname(__FILE__), '..' ) );
my $lib  = File::Spec->catdir( $dist, 'lib' );

sub read_file {
    my ($path) = @_;
    open my $handle, '<:raw', $path or croak "Cannot read $path: $!";
    local $/ = undef;
    my $text = <$handle>;
    close $handle or croak "Cannot close $path: $!";
    return $text;
}

# Given distribution modules, each POD must parse without errors or warnings.
my @modules;
find(
    {   no_chdir => 1,
        wanted   => sub {
            push @modules, $File::Find::name if -f $_ && /[.]pm\z/xms;
        },
    },
    $lib
);
ok( scalar @modules, 'distribution contains modules' );
for my $path ( sort @modules ) {
    my $checker = Pod::Checker->new( -warnings => 2, -quiet => 1 );
    $checker->parse_from_file($path);
    is( $checker->num_errors,   0, "$path has no POD errors" );
    is( $checker->num_warnings, 0, "$path has no POD warnings" );
    my $pod      = ( split /^__END__\n/xms, read_file($path), 2 )[1] // q{};
    my @required = qw(NAME SYNOPSIS DESCRIPTION AUTHOR LICENSE);
    next if $path eq File::Spec->catfile( $lib, 'Math', 'RiceMath', 'Algebras.pm' );
    like( $pod, qr/^=head1[ ]\Q$_\E$/xms, "$path has $_" ) for @required;
}

# Given the main POD, standard sections and all exported functions must be present.
my $pod = read_file( File::Spec->catfile( $lib, 'Math', 'RiceMath', 'Algebras.pm' ) );
$pod = ( split /^__END__\n/xms, $pod, 2 )[1] // q{};
my @sections = $pod =~ /^=head1[ ]([^\n]+)$/xmsg;
is( \@sections,
    [   'NAME',                      'VERSION',  'SYNOPSIS',  'DESCRIPTION',
        'INSTALLATION',              'EXPORTS',  'FUNCTIONS', 'ERRORS',
        'NUMBER TYPES AND ACCURACY', 'SEE ALSO', 'SUPPORT',   'AUTHOR',
        'COPYRIGHT AND LICENSE'
    ],
    'all 13 CPAN sections occur in order'
);
like( $pod, qr{https://justanyone[.]com}xms, 'POD includes the required license link' );
my %functions = $pod =~ /^=head2[ ](\w+)\n(.*?)(?=^=head[12]\b|^=cut\b|\z)/xmsg;
for my $name (@Math::RiceMath::Algebras::EXPORT_OK) {
    like( $functions{$name} // q{}, qr/\S/xms, "$name has nonempty documentation" );
}

# Given the SYNOPSIS, the copied program must run and print a useful result.
my ($synopsis) = $pod =~ /^=head1[ ]SYNOPSIS\n(.*?)(?=^=head1)/xms;
my $program = join q{}, ( $synopsis // q{} ) =~ /^([ \t]+[^\n]*\n)/xmsg;
$program =~ s/^[ ]{4}//xmsg;
like( $program, qr/use[ ]strict;/xms,   'SYNOPSIS enables strict' );
like( $program, qr/use[ ]warnings;/xms, 'SYNOPSIS enables warnings' );
unlike( $program, qr/\$VERSION/xms, 'SYNOPSIS does more than print the version' );
open my $child, '-|', $^X, '-I', $lib, '-e', $program or croak "Cannot run SYNOPSIS: $!";
my $output  = do { local $/ = undef; <$child> };
my $success = close $child;
ok( $success, 'SYNOPSIS exits successfully' );
like( $output // q{}, qr/\S/xms, 'SYNOPSIS prints results' );

# Given the distribution, its Changes file must name the current release.
my $changes = File::Spec->catfile( $dist, 'Changes' );
ok( -f $changes, 'Changes is included' );
my $version = $Math::RiceMath::Algebras::VERSION;
$version =~ s/\Av//xms;
like(
    read_file($changes),
    qr/(?<![\d.])v?\Q$version\E(?![\d.])/xms,
    'Changes mentions the current version'
);
done_testing;
1;
