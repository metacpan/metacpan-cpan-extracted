package main;

use strict;
use warnings;
use Test2::V0;
use Carp       qw(croak);
use Cwd        ();
use File::Copy ();
use File::Find ();
use File::Path ();
use File::Spec ();
use File::Temp ();
use FindBin    ();
use CPAN::Meta ();

BEGIN {
    my $up = File::Spec->catdir( $FindBin::Bin, File::Spec->updir, File::Spec->updir );
    if ( !-e File::Spec->catfile( $up, '.git' ) ) {
        plan( skip_all => 'repository checkout required' );
    }
}

my $make = $ENV{MAKE} // 'make';
if ( system("$make --version >/dev/null 2>&1") != 0 ) {
    skip_all('make is not installed');
}

my $perl_dir = Cwd::abs_path( File::Spec->catdir( $FindBin::Bin, File::Spec->updir ) );
my $tmp      = File::Temp->newdir( TEMPLATE => 'orthopoly-dist-XXXXXX', TMPDIR => 1 );
my $copy     = File::Spec->catdir( $tmp->dirname, 'perl' );

File::Find::find(
    {   no_chdir => 1,
        wanted   => sub {
            my $rel = File::Spec->abs2rel( $File::Find::name, $perl_dir );
            my $to  = File::Spec->catfile( $copy, $rel );
            if ( -d $File::Find::name ) { File::Path::make_path($to) }
            else { File::Copy::copy( $File::Find::name, $to ) or croak "copy: $!" }
        },
    },
    $perl_dir,
);

sub run_in_copy {
    my (@command) = @_;
    my $here = Cwd::getcwd();
    chdir $copy or croak "chdir: $!";
    my $status = system(@command);
    chdir $here or croak "chdir: $!";
    return $status;
}

is( run_in_copy( $^X,   'Makefile.PL' ), 0, 'perl Makefile.PL works' );
is( run_in_copy( $make, 'distcheck' ),   0, 'make distcheck works' );
is( run_in_copy( $make, 'distmeta' ),    0, 'make distmeta works' );
my $meta
    = CPAN::Meta->load_file(
    File::Spec->catfile( $copy, 'Math-RiceMath-Orthopoly-v0.1.2', 'META.json' ),
    { lazy_validation => 0 } );
my $data = $meta->as_struct;
is( $data->{'meta-spec'}{version}, 2,                       'metadata uses meta-spec 2' );
is( $data->{author}, ['Kevin J. Rice <info@ricemath.com>'], 'metadata names the author' );
my %licenses = map { $_ => 1 } @{ $data->{license} };
is( [ sort keys %licenses ], [qw(apache_2_0 mit)], 'metadata permits either licence' );
my $project = 'https://github.com/ricemath/ricemath-orthopoly';
is( $data->{resources},
    {   homepage   => "$project/blob/HEAD/docs/perl.md",
        repository => { type => 'git', url => "$project.git", web => $project },
        bugtracker => { web  => "$project/issues" },
    },
    'metadata gives the project resources'
);
is( run_in_copy( $make, 'dist' ), 0, 'make dist works' );
my @tarballs = glob File::Spec->catfile( $copy, '*.tar.gz' );
is( scalar @tarballs, 1, 'make dist wrote one tarball' );
is( [ map { ( File::Spec->splitpath($_) )[2] } @tarballs ],
    ['Math-RiceMath-Orthopoly-v0.1.2.tar.gz'],
    'the tarball has the strict version name'
);

done_testing;

1;
