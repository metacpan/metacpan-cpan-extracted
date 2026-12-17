package main;
use 5.020;
use strict;
use warnings;
use autodie;
use Archive::Tar;
use CPAN::Meta;
use JSON::PP qw(decode_json);
use Config;
use Cwd        qw(getcwd);
use File::Copy qw(copy);
use File::Find qw(find);
use File::Path qw(make_path);
use File::Spec;
use File::Temp qw(tempdir);
use FindBin    qw($Bin);
use Test2::V0;
use Math::RiceMath::Qmc;

if ( !-e File::Spec->catfile( $Bin, q{..}, q{..}, '.git' ) ) {
    skip_all('repository checkout required');
}
my $make       = $Config{make} || 'make';
my @candidates = map { File::Spec->catfile( $_, $make ) } File::Spec->path();
if ( !grep { -f $_ && -x _ } @candidates ) {
    skip_all('make is missing; distribution checks need make');
}
my $original  = getcwd();
my $dist      = File::Spec->rel2abs( File::Spec->catdir( $Bin, q{..} ) );
my $temp      = tempdir( CLEANUP => 1 );
my $copy_root = File::Spec->catdir( $temp, 'perl' );
find(
    {   no_chdir => 1,
        wanted   => sub {
            my $relative = File::Spec->abs2rel( $File::Find::name, $dist );
            my $target   = File::Spec->catfile( $copy_root, $relative );
            if    ( -d $File::Find::name ) { make_path($target); }
            elsif ( -f $File::Find::name ) { copy( $File::Find::name, $target ); }
            return;
        },
    },
    $dist
);
my $ran = eval {
    chdir $copy_root;
    for my $command ( [ $^X, 'Makefile.PL' ], [ $make, 'distcheck' ], [ $make, 'dist' ] ) {
        open my $child, '-|', @{$command};
        my $output  = do { local $/ = undef; <$child> };
        my $success = close $child;
        ok( $success,
                  'Given a temporary dist copy, when '
                . join( q{ }, @{$command} )
                . ' runs, then it succeeds' );
        diag($output) if !$success;
    }
    my $archive = File::Spec->catfile( $copy_root, 'Math-RiceMath-Qmc-v0.1.2.tar.gz' );
    ok( -s $archive,
        'Given make dist, when complete, then a nonempty tarball exists in the temporary copy' );
    if ( -s $archive ) {
        my $tar = Archive::Tar->new;
        ok( $tar->read( $archive, 1 ),
            'Given the tarball, when read, then it is a valid compressed archive' );
        my $metadata
            = CPAN::Meta->new(
            decode_json( $tar->get_content('Math-RiceMath-Qmc-v0.1.2/META.json') ),
            { lazy_validation => 0 } );
        my $meta = $metadata->as_struct;
        is( $meta->{'meta-spec'}{version},
            2, 'Given make distmeta, when validated, then metadata uses spec 2' );
        is( $meta->{author}, ['Kevin J. Rice <info@ricemath.com>'], 'Metadata names the author' );

        # MakeMaker can retain LICENSE when it merges the additional license array.
        my %licenses = map { $_ => 1 } @{ $meta->{license} };
        is( [ sort keys %licenses ], [qw(apache_2_0 mit)], 'Metadata lists both licenses' );
        is( $meta->{resources},
            {   homepage   => 'https://github.com/ricemath/ricemath-qmc/blob/HEAD/docs/perl.md',
                repository => {
                    type => 'git',
                    url  => 'https://github.com/ricemath/ricemath-qmc.git',
                    web  => 'https://github.com/ricemath/ricemath-qmc',
                },
                bugtracker => { web => 'https://github.com/ricemath/ricemath-qmc/issues' },
            },
            'Given make distmeta, when read, then all resource URLs match'
        );
        my @members = $tar->list_files;

        for my $required (qw(examples/example.pl t/20-docs.t t/21-dist.t lib/Math/RiceMath/Qmc.pm))
        {
            ok( scalar( grep {m{ / \Q$required\E \z }xms} @members ),
                "Given the tarball, when inspected, then it contains $required"
            );
        }
    }
    1;
};
my $error = $@;
chdir $original;
ok( $ran, 'Given distribution commands, when complete, then the working directory is restored' );
diag($error) if !$ran;
done_testing();
1;
