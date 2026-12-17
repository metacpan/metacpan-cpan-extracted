#!/usr/bin/env perl

use 5.020;
use strict;
use warnings;

use Carp       qw(croak);
use Cwd        qw(abs_path);
use English    qw(-no_match_vars);
use File::Find qw(find);
use File::Spec;
use FindBin qw($Bin);
use Pod::Checker;

require Test2::V0;
Test2::V0->import();
require Math::RiceMath::PlatesShells;

my $dist = abs_path( File::Spec->catdir( $Bin, '..' ) );
my $lib  = File::Spec->catdir( $dist, 'lib' );

sub read_text {
    my ($path) = @_;
    open my $handle, '<', $path or croak "Cannot open $path: $OS_ERROR";
    local $INPUT_RECORD_SEPARATOR = undef;
    my $text = <$handle>;
    close $handle or croak "Cannot close $path: $OS_ERROR";
    return $text;
}

# Given the library modules, when POD is checked, then errors and warnings are zero.
my @modules;
find(
    {   no_chdir => 1,
        wanted   => sub {
            push @modules, $File::Find::name
                if -f $File::Find::name && $File::Find::name =~ /[.]pm\z/xms;
        },
    },
    $lib
);
ok( scalar @modules, 'Library contains modules' );
for my $path ( sort @modules ) {
    my $checker = Pod::Checker->new( -warnings => 2 );
    $checker->parse_from_file($path);
    is( $checker->num_errors(),   0, "$path has no POD errors" );
    is( $checker->num_warnings(), 0, "$path has no POD warnings" );
}

# Given the main module, when sections and exports are read, then POD covers the API.
my $source = read_text( File::Spec->catfile( $lib, qw(Math RiceMath PlatesShells.pm) ) );
my ( $code, $pod ) = split /^__END__\n/xms, $source, 2;
$pod //= q{};
my @sections = $pod =~ /^=head1 [ ] (.+) $/xmg;
is( \@sections,
    [   'NAME',                      'VERSION',  'SYNOPSIS',  'DESCRIPTION',
        'INSTALLATION',              'EXPORTS',  'FUNCTIONS', 'ERRORS',
        'NUMBER TYPES AND ACCURACY', 'SEE ALSO', 'SUPPORT',   'AUTHOR',
        'COPYRIGHT AND LICENSE'
    ],
    'All 13 CPAN sections occur in order'
);
like( $pod, qr{https://justanyone[.]com}xms, 'POD includes the author website' );
my %documented;

while ( $pod =~ /^=head2 [ ] ([^\n]+) \n (.*?) (?=^=head[12][ ]|^=cut|\z)/xmsg ) {
    my ( $heading, $body ) = ( $1, $2 );
    next if $body !~ /\S/xms;
    $documented{$_} = 1 for split /,\s*/xms, $heading;
}
for my $name (@Math::RiceMath::PlatesShells::EXPORT_OK) {
    ok( $documented{$name}, "$name has nonempty function POD" );
}

# Given the version, when Changes is read, then it contains the current release.
my $changes = File::Spec->catfile( $dist, 'Changes' );
ok( -f $changes, 'Changes exists' );
( my $version = $Math::RiceMath::PlatesShells::VERSION ) =~ s/\Av//xms;
like( read_text($changes), qr/^v?\Q$version\E(?:\s|\z)/xms,
    'Changes mentions the current version' );

# Given the SYNOPSIS, when extracted and run, then it prints calculation results.
my ($synopsis) = $pod =~ /^=head1 [ ] SYNOPSIS\n(.*?)(?=^=head1[ ])/xms;
$synopsis //= q{};
my $snippet = join q{}, map {s/^[ ]{4}//xmsr}
    grep {/^[ ]{4}/xms} split /(?<=\n)/xms, $synopsis;
like( $snippet, qr/use[ ]strict;/xms,   'SYNOPSIS enables strict' );
like( $snippet, qr/use[ ]warnings;/xms, 'SYNOPSIS enables warnings' );
like( $snippet, qr/use[ ]Math::RiceMath::PlatesShells[ ]qw\(/xms,
    'SYNOPSIS imports its functions' );
unlike( $snippet, qr/\$VERSION/xms, 'SYNOPSIS does not just print VERSION' );
my @calls = grep { $snippet =~ /\b\Q$_\E\s*\(/xms } @Math::RiceMath::PlatesShells::EXPORT_OK;
ok( @calls >= 2 && @calls <= 3, 'SYNOPSIS calls two or three public functions' );
my $found = eval { Math::RiceMath::PlatesShells::find_library() };
my $error = $EVAL_ERROR;
SKIP: {
    if ( !defined $found ) {
        my $bare
            = ( !defined $ENV{RICEMATH_PLATES_SHELLS_LIB}
                || $ENV{RICEMATH_PLATES_SHELLS_LIB} eq q{} )
            && ref $error
            && $error->isa('Math::RiceMath::PlatesShells::Error::LibraryNotFound');
        skip( 'No native library is installed', 2 ) if $bare;
    }
    open my $child, '-|', $EXECUTABLE_NAME, '-I' . $lib, '-e', $snippet
        or croak "Cannot run SYNOPSIS: $OS_ERROR";
    my @output  = <$child>;
    my $success = close $child;
    ok( $success, 'SYNOPSIS exits successfully' );
    like( join( q{}, @output ), qr/\S/xms, 'SYNOPSIS prints nonempty output' );
}

done_testing();
