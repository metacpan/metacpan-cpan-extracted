package main;
use 5.020;
use strict;
use warnings;
use Carp                  qw(croak);
use Cwd                   qw(getcwd);
use English               qw(-no_match_vars);
use File::Copy            qw(copy);
use File::Find            qw(find);
use File::Path            qw(make_path);
use File::Spec            ();
use File::Temp            qw(tempdir);
use FindBin               qw($Bin);
use Archive::Tar          ();
use CPAN::Meta            ();
use CPAN::Meta::Validator ();
require Test2::V0;
Test2::V0->import;
if ( !-e "$Bin/../../.git" ) { plan( skip_all => 'repository checkout required' ); }

my ($make) = grep { -f $_ && -x $_ }
    map { File::Spec->catfile( $_, 'make' ) } File::Spec->path();
if ( !$make ) { skip_all('make is not installed'); }

# Given the dist sources, when built outside the tree, then distcheck and dist succeed.
my $source = File::Spec->rel2abs("$Bin/..");
my $temp   = tempdir( CLEANUP => 1 );
find(
    {   no_chdir => 1,
        wanted   => sub {
            my $path        = $File::Find::name;
            my $relative    = File::Spec->abs2rel( $path, $source );
            my $destination = File::Spec->catfile( $temp, $relative );
            if    ( -d $path ) { make_path($destination); }
            elsif ( -f $path ) {
                copy( $path, $destination ) or croak "Cannot copy $path: $OS_ERROR";
            }
            return;
        },
    },
    $source,
);
my $original = getcwd();
chdir $temp or croak "Cannot enter temporary dist: $OS_ERROR";
for my $command (
    [ $EXECUTABLE_NAME, 'Makefile.PL' ],
    [ $make, '-j2', 'distcheck' ],
    [ $make, '-j2', 'dist' ]
    )
{
    open my $process, '-|', @{$command} or croak "Cannot run @{$command}: $OS_ERROR";
    my $output  = do { local $INPUT_RECORD_SEPARATOR = undef; <$process> };
    my $success = close $process;
    ok( $success, "@{$command} succeeds" ) or diag($output);
    unlike( $output, qr/(?:Not\s+in\s+MANIFEST|No\s+such\s+file)/xms, 'no missing dist files' );
}

# Given the tarball, when inspected, then the checked example and tests ship with the module.
my @archives = glob '*.tar.gz';
is( \@archives,
    ['Math-RiceMath-FluidChannel-v0.1.2.tar.gz'],
    'strict-version distribution tarball'
);
if (@archives) {
    my $archive     = Archive::Tar->new( $archives[0], 1 );
    my @files       = $archive->list_files;
    my ($meta_file) = grep {m{/META[.]json\z}xms} @files;
    ok( defined $meta_file, 'META.json ships in tarball' );
    my $meta      = CPAN::Meta->load_json_string( $archive->get_content($meta_file) );
    my $data      = $meta->as_struct;
    my $validator = CPAN::Meta::Validator->new($data);
    ok( $validator->is_valid, 'meta-spec 2 validates' ) or diag( $validator->errors );
    is( $data->{'meta-spec'}{version}, 2,                                     'metadata version' );
    is( $data->{author},               ['Kevin J. Rice <info@ricemath.com>'], 'author' );
    my %licenses = map { $_ => 1 } @{ $data->{license} };
    is( [ sort keys %licenses ], [qw(apache_2_0 mit)], 'dual license' );
    is( $data->{resources},
        {   homepage => 'https://github.com/ricemath/ricemath-fluid-channel/blob/HEAD/docs/perl.md',
            repository => {
                type => 'git',
                url  => 'https://github.com/ricemath/ricemath-fluid-channel.git',
                web  => 'https://github.com/ricemath/ricemath-fluid-channel',
            },
            bugtracker => { web => 'https://github.com/ricemath/ricemath-fluid-channel/issues' },
        },
        'CPAN resources'
    );

    for my $file (
        qw(examples/example.pl t/01-smoke.t t/20-docs.t t/21-dist.t lib/Math/RiceMath/FluidChannel.pm)
        )
    {
        ok( scalar( grep {m{/\Q$file\E\z}xms} @files ), "$file is in the tarball" );
    }

    # Given an unpacked tarball outside the checkout, when tested, then standalone tests pass.
    my $unpack = tempdir( CLEANUP => 1 );
    chdir $unpack                             or croak "Cannot enter unpack directory: $OS_ERROR";
    $archive->extract()                       or croak 'Cannot extract distribution';
    chdir 'Math-RiceMath-FluidChannel-v0.1.2' or croak "Cannot enter distribution: $OS_ERROR";
    local $ENV{RICEMATH_FLUID_CHANNEL_RESULTS} = undef;
    local $ENV{PERL5OPT}                       = undef;
    for my $command ( [ $EXECUTABLE_NAME, 'Makefile.PL' ], [ $make, '-j2', 'test' ] ) {
        is( system( @{$command} ), 0, "standalone @{$command} succeeds" );
    }

}
chdir $original or croak "Cannot restore working directory: $OS_ERROR";

done_testing();
1;
