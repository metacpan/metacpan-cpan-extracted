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
use File::Temp qw(tempfile);
use Pod::Checker;
use Math::RiceMath::Expmath ();

my $dist = abs_path( File::Spec->catdir( dirname(__FILE__), '..' ) );
my $lib  = File::Spec->catdir( $dist, 'lib' );

sub read_text {
    my ($path) = @_;
    open my $handle, '<', $path or croak "Cannot read $path: $!";
    local $/ = undef;
    my $text = <$handle>;
    close $handle or croak "Cannot close $path: $!";
    return $text;
}

# Given all modules, when checked, then each has valid POD and standard sections.
my @modules;
find(
    {   no_chdir => 1,
        wanted   => sub {
            push @modules, $File::Find::name if -f $_ && m{[.]pm\z}xms;
            return;
        },
    },
    $lib
);
ok( scalar @modules, 'the distribution contains modules' );
for my $file ( sort @modules ) {
    my $diagnostics = q{};
    open my $output, '>', \$diagnostics or croak "Cannot capture POD diagnostics: $!";
    my $checker = Pod::Checker->new( -warnings => 2 );
    $checker->parse_from_file( $file, $output );
    close $output or croak "Cannot close POD diagnostics: $!";
    is( $checker->num_errors,   0, "$file has no POD errors" );
    is( $checker->num_warnings, 0, "$file has no POD warnings" );
    diag $diagnostics if $checker->num_errors || $checker->num_warnings;
    my $pod = read_text($file);

    for my $section (qw(NAME SYNOPSIS DESCRIPTION AUTHOR)) {
        like( $pod, qr/^=head1[ ]\Q$section\E\s*$/xms, "$file has $section" );
    }
    like(
        $pod,
        qr/^=head1[ ](?:LICENSE|COPYRIGHT[ ]AND[ ]LICENSE)\s*$/xms,
        "$file has license terms"
    );
}

# Given the public API, when its POD is read, then sections and exports are complete.
my $text     = read_text( File::Spec->catfile( $lib, 'Math', 'RiceMath', 'Expmath.pm' ) );
my @sections = $text =~ /^=head1[ ]([^\n]+)/xmsg;
is( \@sections,
    [   'NAME',                      'VERSION',  'SYNOPSIS',  'DESCRIPTION',
        'INSTALLATION',              'EXPORTS',  'FUNCTIONS', 'ERRORS',
        'NUMBER TYPES AND ACCURACY', 'SEE ALSO', 'SUPPORT',   'AUTHOR',
        'COPYRIGHT AND LICENSE'
    ],
    'all thirteen CPAN sections occur in order'
);
like( $text, qr{https://justanyone[.]com}xms, 'POD links to the author home page' );
for my $name (@Math::RiceMath::Expmath::EXPORT_OK) {
    my $heading = qr/^=head2[ ]\Q$name\E(?:\([^\n]*\))?\s*\n/xms;
    my $end     = qr/(?=^=head[12]|^=cut|\z)/xms;
    my ($entry) = $text =~ /$heading(.*?)$end/xms;
    like( $entry // q{}, qr/\S/xms, "$name has nonempty function documentation" );
}

# Given the SYNOPSIS, when executed, then it succeeds and prints useful results.
my ($synopsis) = $text =~ /^=head1[ ]SYNOPSIS\s*\n(.*?)(?=^=head1)/xms;
my ($block)    = ( $synopsis // q{} ) =~ /\A((?:[ \t]+[^\n]*\n|\n)+)/xms;
my @code       = ( $block // q{} ) =~ /^([ \t]+\S[^\n]*)/xmsg;
ok( scalar @code, 'SYNOPSIS contains a code block' );
my ( $script, $path ) = tempfile( SUFFIX => '.pl', UNLINK => 1 );
print {$script} join( "\n", @code ), "\n" or croak "Cannot write SYNOPSIS: $!";
close $script or croak "Cannot close SYNOPSIS: $!";
open my $pipe, '-|', $^X, "-I$lib", $path or croak "Cannot run SYNOPSIS: $!";
my $result  = do { local $/ = undef; <$pipe> };
my $success = close $pipe;
ok( $success, 'SYNOPSIS exits successfully' );
like( $result // q{}, qr/\S/xms, 'SYNOPSIS prints output' );
( my $bare_version = $Math::RiceMath::Expmath::VERSION ) =~ s/\Av//xms;
unlike(
    $result // q{},
    qr/\A\s*v?\Q$bare_version\E\s*\z/xms,
    'SYNOPSIS does more than print the version'
);

# Given Changes, when read, then it records the current module version.
my $changes = File::Spec->catfile( $dist, 'Changes' );
ok( -f $changes, 'Changes exists' );
like(
    read_text($changes),
    qr/(?<![\d.])v?\Q$bare_version\E(?![\d.])/xms,
    'Changes names the current version'
);

done_testing;

1;
